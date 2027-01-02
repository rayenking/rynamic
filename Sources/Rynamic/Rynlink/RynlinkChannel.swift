import CryptoKit
import Foundation
import Network

/// One encrypted connection: frames, the handshake, hello and pings.
final class RynlinkChannel: @unchecked Sendable {
    enum Event { case message(RynlinkMessage), data(Data) }

    let connection: NWConnection
    private let queue = DispatchQueue(label: "rynamic.rynlink.connection")
    private(set) var handshakeHash = Data()
    private(set) var remoteKey = Data()
    private var out: Out?
    private var incoming: NoiseCipher?
    private let clock = Clock()
    private var pinger: Task<Void, Never>?

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var sent = Date(), received = Date()
        func didSend() { lock.withLock { sent = Date() } }
        func didReceive() { lock.withLock { received = Date() } }
        var quiet: (sent: TimeInterval, received: TimeInterval) { lock.withLock { (-sent.timeIntervalSinceNow, -received.timeIntervalSinceNow) } }
    }

    /// Sealing and handing over to the connection happen in one go, so messages from different
    /// tasks keep the order of their nonces.
    private actor Out {
        private var cipher: NoiseCipher
        private let connection: NWConnection
        private let clock: Clock

        init(_ cipher: NoiseCipher, _ connection: NWConnection, _ clock: Clock) {
            self.cipher = cipher
            self.connection = connection
            self.clock = clock
        }

        private var ended = false

        func send(kind: UInt8, _ body: Data, last: Bool) async throws {
            guard !ended else { throw RynlinkError.lost }
            ended = last
            var wire = Data()
            var rest = body[...]
            repeat {
                let part = rest.prefix(RynlinkLimits.chunk)
                rest = rest.dropFirst(part.count)
                let sealed = try cipher.seal(Data([kind == 1 && !rest.isEmpty ? 0 : kind]) + part)
                wire += RynlinkChannel.frame(sealed)
            } while !rest.isEmpty
            clock.didSend()
            // Handed over before anything is awaited: another send could get ahead otherwise, and the
            // other side couldn't decrypt what follows.
            let (sent, done) = AsyncThrowingStream<Never, Error>.makeStream()
            connection.send(content: wire, completion: .contentProcessed { done.finish(throwing: $0 == nil ? nil : RynlinkError.lost) })
            for try await _ in sent {}
        }
    }

    init(_ connection: NWConnection) { self.connection = connection }

    deinit { connection.cancel() }

    /// Lets what was sent go out first, but doesn't wait for it forever.
    func close() {
        pinger?.cancel()
        connection.cancel()
        queue.asyncAfter(deadline: .now() + 10) { [connection] in connection.forceCancel() }
    }

    // MARK: - Opening

    /// Connect, or take a connection that came in, and do the handshake. `expected`: the key the
    /// other side must have; without it the answer isn't trusted (pairing).
    func open(initiator: Bool, own: NoiseXX.Key, expected: Data? = nil) async throws {
        try await ready()
        var noise = NoiseXX(initiator: initiator, own: own)
        for step in 0..<3 {
            if (step % 2 == 0) == initiator {
                if step == 2, let expected, noise.remoteStatic != expected { throw RynlinkError.stranger }
                try await Self.write(Self.frame(noise.write()), to: connection)
            } else {
                let n = try await readLength()
                guard n == NoiseXX.sizes[step] else { throw RynlinkError.broken("handshake length") }
                try await noise.read(read(n))
            }
        }
        let keys = try noise.split()
        (handshakeHash, remoteKey, incoming) = (noise.hash, noise.remoteStatic, keys.receive)
        out = Out(keys.send, connection, clock)
        clock.didReceive()
        pinger = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                guard let self, !Task.isCancelled else { return }
                let quiet = self.clock.quiet
                if quiet.received > 45 { self.connection.forceCancel(); return }
                if quiet.sent > 12 { try? await self.send(.init(type: "ping")) }
            }
        }
    }

    private func ready() async throws {
        let once = Once()
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, Error>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: once.run { c.resume() }
                case .failed, .cancelled: once.run { c.resume(throwing: RynlinkError.unreachable) }
                case .waiting(let e):
                    // Nobody listens there. Other reasons (the permission question) may still pass.
                    if case .posix(let p) = e, [.ECONNREFUSED, .EHOSTUNREACH, .ENETUNREACH, .EHOSTDOWN].contains(p) {
                        once.run { c.resume(throwing: RynlinkError.unreachable) }
                    }
                default: break
                }
            }
            connection.start(queue: queue)
        }
    }

    final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func run(_ f: () -> Void) {
            lock.lock()
            let first = !done
            done = true
            lock.unlock()
            if first { f() }
        }
    }

    /// Run `work`, and cut the connection if it takes longer than this.
    func within<T>(_ seconds: TimeInterval, _ work: () async throws -> T) async throws -> T {
        let cut = DispatchWorkItem { [connection] in connection.forceCancel() }
        queue.asyncAfter(deadline: .now() + seconds, execute: cut)
        defer { cut.cancel() }
        return try await work()
    }

    // MARK: - Messages

    /// Nothing can be sent after "cancel", "error" and "bye", so they aren't lost behind file data.
    func send(_ m: RynlinkMessage) async throws {
        guard let out else { throw RynlinkError.lost }
        try await out.send(kind: 1, m.encoded(), last: ["cancel", "error", "bye"].contains(m.type))
    }

    func send(data: Data) async throws {
        guard let out, !data.isEmpty, data.count <= RynlinkLimits.chunk else { throw RynlinkError.lost }
        try await out.send(kind: 2, data, last: false)
    }

    /// Tell the other side what went wrong, then close.
    func fail(_ code: String) async {
        try? await send(.init(type: "error", code: code))
        close()
    }

    /// The next message or piece of a file. One reader at a time. Pings and unknown types are
    /// skipped; an "error" is thrown.
    func next() async throws -> Event {
        var json = Data(), open = false
        while true {
            let n = try await readLength()
            guard n > 16 else { throw RynlinkError.broken("length") }
            let sealed = try await read(n)
            guard let plain = try incoming?.open(sealed), let kind = plain.first else { throw RynlinkError.broken("empty") }
            clock.didReceive()
            let body = Data(plain.dropFirst())
            switch kind {
            case 2:
                guard !open, !body.isEmpty else { throw RynlinkError.broken("data") }
                return .data(body)
            case 0, 1:
                guard json.count + body.count <= RynlinkLimits.json else { throw RynlinkError.broken("json size") }
                json += body
                open = kind == 0
                if open { continue }
                let m = try RynlinkMessage.decode(json)
                json = Data()
                guard let m, m.type != "ping" else { continue }
                if m.type == "error" { throw RynlinkError.refused(m.code ?? "internal") }
                return .message(m)
            default: throw RynlinkError.broken("kind")
            }
        }
    }

    /// The next message, which has to be of this type. Cancelling is always allowed.
    func expect(_ type: String) async throws -> RynlinkMessage {
        guard case .message(let m) = try await next() else { throw RynlinkError.broken("data instead of \(type)") }
        if m.type == type { return m }
        switch m.type {
        case "cancel": throw RynlinkError.cancelled(m.reason ?? "user")
        case "pairCancel": throw RynlinkError.pairingStopped
        case "bye": throw RynlinkError.lost
        default: throw RynlinkError.broken("\(m.type) instead of \(type)")
        }
    }

    // MARK: - Bytes

    fileprivate static func frame(_ d: Data) -> Data { Data([UInt8(d.count >> 8), UInt8(d.count & 255)]) + d }

    fileprivate static func write(_ d: Data, to c: NWConnection) async throws {
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            c.send(content: d, completion: .contentProcessed { $0 == nil ? k.resume() : k.resume(throwing: RynlinkError.lost) })
        }
    }

    private func readLength() async throws -> Int {
        let b = try await read(2)
        return Int(b[0]) << 8 | Int(b[1])
    }

    private func read(_ n: Int) async throws -> Data {
        try await withCheckedThrowingContinuation { k in
            connection.receive(minimumIncompleteLength: n, maximumLength: n) { d, _, _, _ in
                if let d, d.count == n { k.resume(returning: Data(d)) } else { k.resume(throwing: RynlinkError.lost) }
            }
        }
    }

    /// Where the other side is, for the next time.
    var remoteHost: (host: String, port: UInt16)? {
        guard case .hostPort(let host, let port)? = connection.currentPath?.remoteEndpoint else { return nil }
        switch host {
        case .ipv4(let a):
            return ("\(a)".components(separatedBy: "%")[0], port.rawValue)
        case .ipv6(let a):
            if let v4 = a.asIPv4 { return ("\(v4)".components(separatedBy: "%")[0], port.rawValue) }
            return (a.isLinkLocal ? "\(a)" : "\(a)".components(separatedBy: "%")[0], port.rawValue)
        case .name(let n, _): return (n, port.rawValue)
        @unknown default: return nil
        }
    }
}

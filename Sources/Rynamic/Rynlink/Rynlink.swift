import AppKit
import Foundation
import Network
import SwiftUI

/// Sends files to and from paired computers on the network, without a server.
/// Off until the user switches it on; until then nothing listens and nothing is looked for.
/// Everything published is used on the main thread; connections run in tasks of their own.
final class Rynlink: ObservableObject, @unchecked Sendable {
    static let onKey = "rynlinkOn", nameKey = "rynlinkName", folderKey = "rynlinkFolder"

    struct Config {
        var store: RynlinkStore
        var name: () -> String
        var folder: () -> URL
        var port = RynlinkLimits.port
        var bonjour = true
        var retries: [TimeInterval] = [2, 5, 15]
    }

    static let shared = Rynlink(Config(
        store: RynlinkStore(folder: AppBridge.folder, key: RynlinkKeychain.key),
        name: {
            let n = UserDefaults.standard.string(forKey: nameKey) ?? ""
            return RynlinkName.device(n.isEmpty ? Host.current().localizedName ?? "Mac" : n)
        },
        folder: {
            let chosen = UserDefaults.standard.string(forKey: folderKey).map { URL(fileURLWithPath: $0) }
            if let chosen, (try? chosen.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { return chosen }
            return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }))

    struct Nearby: Equatable, Identifiable {
        let id: String
        let name: String
        let platform: String
        let version: String
        let endpoint: NWEndpoint
    }

    enum Pairing: Equatable {
        case open
        case connecting(String)
        case compare(name: String, code: String)
        case waiting(String)
        case done(String)
        case failed(String)
        var isActive: Bool { switch self { case .connecting, .compare, .waiting: return true; default: return false } }
    }

    struct Transfer: Equatable, Identifiable {
        enum Phase: Equatable { case connecting, waiting, asking, moving, reconnecting, done, failed(String) }
        let id: String
        let peer: RynlinkDevice
        let incoming: Bool
        let names: [String]
        let total: Int64
        var moved: Int64 = 0
        var phase: Phase
        var urls: [URL] = []
        /// Folders that were left out, files that arrived broken.
        var note: String?

        var fraction: Double { phase == .done ? 1 : total > 0 ? Double(moved) / Double(total) : 0 }
        var running: Bool { switch phase { case .done, .failed: return false; default: return true } }
        var what: String { names.count == 1 ? names[0] : "\(names.count) files" }
    }

    @Published private(set) var devices: [RynlinkDevice] = []
    @Published private(set) var nearby: [Nearby] = []
    @Published private(set) var pairing: Pairing?
    @Published private(set) var transfer: Transfer? {
        didSet { if (transfer?.id, transfer?.phase) != (oldValue?.id, oldValue?.phase) { onChange?() } }
    }
    /// Why it can't be reached or can't start, for Settings.
    @Published private(set) var trouble: String?
    @Published private(set) var port: UInt16?
    private(set) var isOn = false

    /// Somebody wants to send something, or it is done: the island shows it.
    var onAsk: (() -> Void)?
    /// Another transfer or another phase, not every step of the progress.
    var onChange: (() -> Void)?
    var onReceived: (([URL]) -> Void)?

    let config: Config
    private var key: NoiseXX.Key?
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var fresh = 0
    private var channel: RynlinkChannel?
    private var incomingTask: (key: String, id: String, task: Task<Void, Never>)?
    private var sendTask: Task<Void, Never>?
    private var queue: [(files: [RynlinkOutgoing], to: RynlinkDevice, note: String?)] = []
    private var retry: (files: [RynlinkOutgoing], to: RynlinkDevice, note: String?, id: String)?
    private var decision: CheckedContinuation<RynlinkProtocol.Answer, Never>?
    private var pairChannel: RynlinkChannel?
    private var codeAnswer: CheckedContinuation<Bool, Never>?
    private var pairTimer: DispatchWorkItem?
    private var clearWork: DispatchWorkItem?
    private var sweeper: Timer?
    /// Offers that were stopped here; they aren't asked about again.
    private var refused: Set<String> = []

    init(_ config: Config) {
        self.config = config
        devices = config.store.devices
    }

    /// Made-up devices and transfers for demo mode. Nothing touches the network.
    func demo(devices: [RynlinkDevice], transfer: Transfer?, pairing: Pairing? = nil, nearby: [Nearby] = []) {
        guard DemoMode.isOn else { return }
        isOn = true
        (self.devices, self.nearby, self.pairing) = (devices, nearby, pairing)
        withAnimation(NotchView.morph) { self.transfer = transfer }
        if transfer?.phase == .asking { onAsk?() }
    }

    // MARK: - On and off

    func setOn(_ on: Bool) {
        guard on != isOn else { return }
        isOn = on
        objectWillChange.send()
        if on {
            config.store.sweep()
            sweeper = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in self?.config.store.sweep() }
            // The keychain may ask, so not on the main thread.
            let store = config.store
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let r = Result { try store.key() }
                DispatchQueue.main.async {
                    guard let self, self.isOn else { return }
                    switch r {
                    case .success(let k): self.key = k; self.trouble = nil; self.refresh()
                    case .failure(let e):
                        Log.write("rynlink: no key (\(e))")
                        self.trouble = "Rynamic can't use its key in the keychain. Switch this off and on again."
                    }
                }
            }
        } else {
            sweeper?.invalidate()
            closePairing()
            cancel()
            queue = []
            refresh()
            trouble = nil
        }
    }

    /// Listens and looks around only while it's on and there is a paired device, or the pairing screen is open.
    private func refresh() {
        let want = isOn && key != nil && (!devices.isEmpty || pairing != nil)
        if want, listener == nil { listen(on: config.port) }
        if want, browser == nil, config.bonjour { browse() }
        if !want {
            listener?.cancel(); listener = nil; port = nil
            browser?.cancel(); browser = nil; nearby = []
        }
    }

    private var ownID: String { key.map { RynlinkDevice.shortID($0.publicKey.rawRepresentation) } ?? "" }

    static var parameters: NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.connectionTimeout = 10
        let p = NWParameters(tls: nil, tcp: tcp)
        p.preferNoProxies = true
        return p
    }

    private func listen(on wanted: UInt16) {
        guard let l = try? NWListener(using: Self.parameters, on: NWEndpoint.Port(rawValue: wanted) ?? .any) else { return }
        if config.bonjour {
            var txt = NWTXTRecord()
            txt["v"] = "1"; txt["id"] = ownID; txt["p"] = "macos"
            l.service = .init(name: RynlinkName.cut(config.name(), bytes: 63), type: RynlinkLimits.service, domain: nil, txtRecord: txt)
        }
        l.newConnectionHandler = { [weak self] c in self?.arrived(c) }
        l.stateUpdateHandler = { [weak self, weak l] state in
            guard let self, let l, self.listener === l else { return }
            switch state {
            case .ready: self.port = l.port?.rawValue; self.trouble = nil
            case .failed(let e), .waiting(let e):
                Log.write("rynlink: listener \(e)")
                l.cancel()
                self.listener = nil
                if case .posix(.EADDRINUSE) = e, wanted != 0 { self.listen(on: 0); return }
                self.trouble = "Other computers can't reach this Mac right now."
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.refresh() }
            default: break
            }
        }
        listener = l
        l.start(queue: .main)
    }

    /// The name changed: advertise the new one.
    func renamed() {
        listener?.cancel(); listener = nil
        refresh()
    }

    private func browse() {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: RynlinkLimits.service, domain: nil), using: Self.parameters)
        b.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            var seen: Set<String> = [self.ownID]
            self.nearby = results.compactMap { r in
                guard case .service(let name, _, _, _) = r.endpoint, case .bonjour(let txt) = r.metadata,
                      let id = txt["id"], seen.insert(id).inserted else { return nil }
                return Nearby(id: id, name: RynlinkName.device(name), platform: txt["p"] ?? "", version: txt["v"] ?? "1", endpoint: r.endpoint)
            }.sorted { $0.name < $1.name }
        }
        b.stateUpdateHandler = { [weak self, weak b] state in
            guard let self, let b, self.browser === b else { return }
            if case .failed(let e) = state {
                Log.write("rynlink: browser \(e)")
                b.cancel()
                self.browser = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 5) { self.refresh() }
            }
        }
        browser = b
        b.start(queue: .main)
    }

    func isNear(_ d: RynlinkDevice) -> Bool { nearby.contains { $0.id == d.id } }

    // MARK: - Connections that come in

    private func arrived(_ c: NWConnection) {
        guard let key, fresh < 4 else { c.cancel(); return }
        fresh += 1
        let ch = RynlinkChannel(c)
        Task {
            var mode: (hello: RynlinkMessage, device: RynlinkDevice?)?
            do {
                mode = try await ch.within(10) {
                    try await ch.open(initiator: false, own: key)
                    let hello = try await ch.expect("hello")
                    guard hello.protocol == 1 else { await ch.fail("protocol"); throw RynlinkError.broken("version") }
                    let remote = ch.remoteKey.hex
                    let known = await MainActor.run { self.devices.first { $0.key == remote } }
                    switch hello.mode {
                    case "pair":
                        // Claimed here, so that two can't pair at once.
                        let free = await MainActor.run { () -> Bool in
                            guard self.pairing == .open else { return false }
                            self.setPairing(.connecting(RynlinkName.device(hello.device)))
                            self.pairChannel = ch
                            return true
                        }
                        guard free else { await ch.fail("not-pairing"); throw RynlinkError.refused("not-pairing") }
                    case "send":
                        guard known != nil else { await ch.fail("not-paired"); throw RynlinkError.refused("not-paired") }
                    default: await ch.fail("protocol"); throw RynlinkError.broken("mode")
                    }
                    try await ch.send(self.hello(mode: nil))
                    return (hello, known)
                }
            } catch {
                Log.write("rynlink: refused a connection (\(Self.short(error)))")
                ch.close()
                await MainActor.run { if self.pairChannel === ch { self.pairingEnded(error) } }
            }
            await MainActor.run { self.fresh -= 1 }
            guard let mode else { return }
            if mode.hello.mode == "pair" { await self.runPairing(ch, initiator: false, hello: mode.hello, address: nil) } else if let d = mode.device { await self.receive(ch, from: d, hello: mode.hello) }
        }
    }

    private func hello(mode: String?) -> RynlinkMessage {
        .init(type: "hello", protocol: 1, app: "Rynamic", version: Updater.current, device: config.name(), platform: "macos", mode: mode)
    }

    /// For the log: never names, addresses or keys.
    static func short(_ e: Error) -> String { (e as? RynlinkError).map { "\($0)" } ?? "\(type(of: e))" }

    // MARK: - Pairing

    /// The pairing screen: open for two minutes.
    func openPairing() {
        guard isOn, !(pairing?.isActive ?? false) else { return }
        setPairing(.open)
        refresh()
    }

    func closePairing() {
        answerCode(false)
        if pairing?.isActive == true { pairChannel?.close() }
        pairChannel = nil
        setPairing(nil)
        refresh()
    }

    private func setPairing(_ p: Pairing?) {
        pairTimer?.cancel()
        pairing = p
        let seconds: TimeInterval
        switch p {
        case .open: seconds = 120
        case .compare: seconds = 60
        case .done: seconds = 6
        default: return
        }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.pairing == p else { return }
            if case .compare = p { self.answerCode(false) } else { self.closePairing() }
        }
        pairTimer = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    func pair(with n: Nearby) {
        guard n.version == "1" else {
            setPairing(.failed("\(n.name) has another version of file sharing. Update Rynamic and \(n.platform == "windows" ? "Rynbar" : "the app there")."))
            return
        }
        pair(name: n.name, endpoint: n.endpoint, address: nil)
    }

    func pair(address: RynlinkAddress) {
        pair(name: address.host, endpoint: Self.endpoint(address), address: address)
    }

    private func pair(name: String, endpoint: NWEndpoint, address: RynlinkAddress?) {
        guard isOn, let key, !(pairing?.isActive ?? false) else { return }
        let ch = RynlinkChannel(NWConnection(to: endpoint, using: Self.parameters))
        pairChannel = ch
        setPairing(.connecting(name))
        Task {
            do {
                let hello = try await ch.within(12) {
                    try await ch.open(initiator: true, own: key)
                    try await ch.send(self.hello(mode: "pair"))
                    return try await ch.expect("hello")
                }
                await runPairing(ch, initiator: true, hello: hello, address: address)
            } catch {
                ch.close()
                await MainActor.run { if self.pairChannel === ch { self.pairingEnded(error) } }
            }
        }
    }

    private func runPairing(_ ch: RynlinkChannel, initiator: Bool, hello: RynlinkMessage, address: RynlinkAddress?) async {
        let name = RynlinkName.device(hello.device)
        do {
            try await ch.within(90) {
                try await RynlinkProtocol.pair(ch, initiator: initiator) { code in
                    await withTaskCancellationHandler {
                        await withCheckedContinuation { c in
                            DispatchQueue.main.async {
                                guard self.pairChannel === ch else { c.resume(returning: false); return }
                                self.codeAnswer = c
                                self.setPairing(.compare(name: name, code: code))
                            }
                        }
                    } onCancel: { DispatchQueue.main.async { self.answerCode(false) } }
                }
            }
            let remote = ch.remoteHost
            await MainActor.run {
                guard self.pairChannel === ch else { return }
                var d = RynlinkDevice(key: ch.remoteKey.hex, name: name, platform: hello.platform == "windows" ? "windows" : "macos")
                if let address { (d.host, d.port) = (address.host, address.port) } else if let remote {
                    (d.host, d.port) = (remote.host, initiator ? remote.port : RynlinkLimits.port)
                }
                let at = d.addresses.first
                d.fixed = address?.text ?? (at?.isTailscale == true ? at?.text : nil) ?? self.devices.first { $0.key == d.key }?.fixed
                self.devices.removeAll { $0.key == d.key }
                self.devices.append(d)
                self.config.store.set(self.devices)
                self.pairChannel = nil
                self.setPairing(.done(name))
                Log.write("rynlink: paired, \(self.devices.count) devices")
            }
        } catch {
            ch.close()
            await MainActor.run { if self.pairChannel === ch { self.pairingEnded(error) } }
        }
    }

    /// The user compared the codes.
    func answerCode(_ same: Bool) {
        guard let c = codeAnswer else { return }
        codeAnswer = nil
        if same, case .compare(let name, _) = pairing { setPairing(.waiting(name)) }
        c.resume(returning: same)
    }

    private func pairingEnded(_ error: Error) {
        pairChannel = nil
        answerCode(false)
        Log.write("rynlink: not paired (\(Self.short(error)))")
        switch error as? RynlinkError {
        case .refused("not-pairing")?: setPairing(.failed("Open the pairing screen on the other computer first, then try again."))
        case .unreachable?: setPairing(.failed("Couldn't reach it. Check that both computers are on the same network and that no firewall is in the way."))
        case .pairingStopped?: setPairing(.failed("Pairing was stopped. Nothing was saved."))
        default: setPairing(.failed("Pairing didn't work. Nothing was saved."))
        }
    }

    /// The address to use when the device isn't on the same network; nil takes it away.
    func setFixed(_ a: RynlinkAddress?, for d: RynlinkDevice) {
        guard let i = devices.firstIndex(where: { $0.key == d.key }), devices[i].fixed != a?.text else { return }
        devices[i].fixed = a?.text
        config.store.set(devices)
    }

    func remove(_ d: RynlinkDevice) {
        if transfer?.peer.key == d.key { cancel() }
        devices.removeAll { $0.key == d.key }
        config.store.set(devices)
        refresh()
    }

    // MARK: - Sending

    /// Files dropped on a device. Folders are left out and named.
    func send(_ urls: [URL], to d: RynlinkDevice) {
        guard isOn, devices.contains(where: { $0.key == d.key }) else { return }
        let files = Array(urls.compactMap(RynlinkOutgoing.init).prefix(RynlinkLimits.files))
        let left = urls.filter { RynlinkOutgoing($0) == nil }.map(\.lastPathComponent)
        var note = left.isEmpty ? nil : left.count == 1 ? "\(left[0]) was left out: folders can't be sent yet." : "\(left.count) folders were left out: they can't be sent yet."
        if left.isEmpty, urls.count > files.count { note = "Only the first \(files.count) files were sent." }
        guard !files.isEmpty else {
            guard !(transfer?.running ?? false) else { return }
            show(Transfer(id: UUID().uuidString, peer: d, incoming: false, names: left, total: 0, phase: .failed("Folders can't be sent yet.")))
            return
        }
        if transfer?.running ?? false { queue.append((files, d, note)); return }
        start(files, to: d, note: note, id: Data((0..<16).map { _ in UInt8.random(in: 0...255) }).hex)
    }

    func tryAgain() {
        guard let r = retry, !(transfer?.running ?? false) else { return }
        start(r.files, to: r.to, note: r.note, id: r.id)
    }
    var canTryAgain: Bool { retry != nil }

    private func start(_ files: [RynlinkOutgoing], to d: RynlinkDevice, note: String?, id: String) {
        guard let key else { return }
        retry = nil
        show(Transfer(id: id, peer: d, incoming: false, names: files.map(\.name), total: files.reduce(0) { $0 + $1.size }, phase: .connecting, note: note))
        sendTask = Task {
            var accepted = false, tries = 0
            while true {
                do {
                    let bad = try await self.attempt(files, to: d, id: id, key: key) { accepted = true; tries = 0 }
                    await MainActor.run {
                        if !bad.isEmpty { self.update(id) { $0.note = "\(bad.count) of \(files.count) files arrived broken. Send them again." } }
                        self.finished(id, bad.count == files.count ? .failed("The files arrived broken. Send them again.") : .done)
                    }
                    return
                } catch {
                    let gone = await MainActor.run { self.transfer?.id != id || !(self.transfer?.running ?? false) }
                    if gone { return }
                    let e = error as? RynlinkError
                    if accepted, e == .lost || e == .unreachable, tries < self.config.retries.count {
                        await MainActor.run { self.update(id) { $0.phase = .reconnecting } }
                        try? await Task.sleep(nanoseconds: UInt64(self.config.retries[tries] * 1e9))
                        tries += 1
                        if await MainActor.run(body: { self.transfer?.id != id || !(self.transfer?.running ?? false) }) { return }
                        continue
                    }
                    await MainActor.run {
                        Log.write("rynlink: not sent (\(Self.short(error)))")
                        if e == .lost || e == .unreachable { self.retry = (files, d, note, id) }
                        self.finished(id, .failed(Self.words(error, d)))
                    }
                    return
                }
            }
        }
    }

    private func attempt(_ files: [RynlinkOutgoing], to d: RynlinkDevice, id: String, key: NoiseXX.Key, accepted: @escaping () -> Void) async throws -> [Int] {
        let (places, current) = await MainActor.run { () -> ([NWEndpoint], RynlinkDevice) in
            let now = self.devices.first { $0.key == d.key } ?? d
            return (self.nearby.filter { $0.id == d.id }.map(\.endpoint) + now.addresses.map(Self.endpoint), now)
        }
        var last: Error = RynlinkError.unreachable
        for (i, place) in places.enumerated() {
            let ch = RynlinkChannel(NWConnection(to: place, using: Self.parameters))
            do {
                // An old address may lead nowhere: don't wait long while there is another one.
                try await ch.within(i < places.count - 1 ? 4 : 12) {
                    try await ch.open(initiator: true, own: key, expected: Data(hex: d.key, count: 32))
                    try await ch.send(self.hello(mode: "send"))
                    _ = try await ch.expect("hello")
                }
            } catch {
                ch.close()
                // A wrong computer at an old address isn't the end: the next place may be right.
                if last as? RynlinkError == .unreachable || error as? RynlinkError != .unreachable { last = error }
                if case .refused? = error as? RynlinkError { throw error }
                continue
            }
            let at = ch.remoteHost
            let go = await MainActor.run { () -> Bool in
                guard self.transfer?.id == id, self.transfer?.running == true else { return false }
                self.channel = ch
                self.update(id) { $0.phase = .waiting }
                if let at, at.host != current.host || at.port != current.port, let i = self.devices.firstIndex(where: { $0.key == d.key }) {
                    (self.devices[i].host, self.devices[i].port) = (at.host, at.port)
                    self.config.store.set(self.devices)
                }
                return true
            }
            guard go else { ch.close(); throw RynlinkError.cancelled("user") }
            return try await RynlinkProtocol.send(ch, id: id, files: files, accepted: {
                accepted()
                DispatchQueue.main.async { self.update(id) { $0.phase = .moving } }
            }, progress: throttled(id))
        }
        throw last
    }

    /// Progress reaches the main thread at most ten times a second.
    private func throttled(_ id: String) -> (Int64) -> Void {
        var last = Date.distantPast
        return { [weak self] n in
            let now = Date()
            guard now.timeIntervalSince(last) > 0.1 else { return }
            last = now
            DispatchQueue.main.async { self?.update(id) { $0.moved = n } }
        }
    }

    // MARK: - Receiving

    private func receive(_ ch: RynlinkChannel, from d: RynlinkDevice, hello: RynlinkMessage) async {
        let offer: (id: String, files: [RynlinkMessage.File])
        do { offer = try await RynlinkProtocol.offer(ch) } catch {
            Log.write("rynlink: no offer (\(Self.short(error)))")
            await ch.fail("protocol")
            return
        }
        // The same offer again, while the old connection doesn't know yet that it's dead.
        if let old = await MainActor.run(body: { () -> Task<Void, Never>? in
            guard let t = self.incomingTask, t.key == d.key, t.id == offer.id else { return nil }
            self.channel?.connection.forceCancel()
            return t.task
        }) { await old.value }

        await withCheckedContinuation { (finish: CheckedContinuation<Void, Never>) in
            DispatchQueue.main.async {
                let resumed = self.config.store.receipt(key: d.key, id: offer.id)?.files == offer.files
                let mine = self.transfer?.id == offer.id
                // One that waits for its sender to come back doesn't stand in the way of something new.
                let free = !(self.transfer?.running ?? false) || (self.transfer?.incoming == true && self.transfer?.phase == .reconnecting)
                guard !self.refused.contains(offer.id), mine || free else {
                    let why = self.refused.contains(offer.id) ? "declined" : "busy"
                    Task { try? await ch.send(.init(type: "answer", id: offer.id, accept: false, reason: why)); ch.close(); finish.resume() }
                    return
                }
                self.channel = ch
                let total = offer.files.reduce(Int64(0)) { $0 + $1.size }
                self.show(Transfer(id: offer.id, peer: d, incoming: true, names: offer.files.map { RynlinkName.clean($0.name) }, total: total,
                                   phase: resumed ? .moving : .asking))
                if !resumed { self.onAsk?() }
                let task = Task { await self.runReceive(ch, from: d, offer: offer); finish.resume() }
                self.incomingTask = (d.key, offer.id, task)
            }
        }
    }

    private func runReceive(_ ch: RynlinkChannel, from d: RynlinkDevice, offer: (id: String, files: [RynlinkMessage.File])) async {
        let id = offer.id
        do {
            let got = try await RynlinkProtocol.receive(ch, key: d.key, id: id, files: offer.files, store: config.store, folder: config.folder(), ask: {
                await withTaskCancellationHandler {
                    await withCheckedContinuation { c in
                        DispatchQueue.main.async {
                            guard self.transfer?.id == id, self.transfer?.phase == .asking else { c.resume(returning: .decline("declined")); return }
                            self.decision = c
                            DispatchQueue.main.asyncAfter(deadline: .now() + 120) { if self.transfer?.id == id { self.decide(.decline("timeout")) } }
                        }
                    }
                } onCancel: { DispatchQueue.main.async { if self.transfer?.id == id { self.decide(.decline("declined")) } } }
            }, accepted: { DispatchQueue.main.async { self.update(id) { $0.phase = .moving } } }, progress: throttled(id))
            await MainActor.run {
                self.incomingTask = nil
                self.update(id) {
                    $0.urls = got.urls
                    if got.failed > 0 { $0.note = "\(got.failed) of \(offer.files.count) files arrived broken and were thrown away." }
                }
                self.finished(id, got.urls.isEmpty ? .failed("The files arrived broken and were thrown away.") : .done)
                if !got.urls.isEmpty { self.onReceived?(got.urls) }
            }
        } catch {
            await MainActor.run {
                if self.incomingTask?.id == id { self.incomingTask = nil }
                Log.write("rynlink: not received (\(Self.short(error)))")
                guard self.transfer?.id == id, self.transfer?.running == true else { return }
                switch error as? RynlinkError {
                case .declined("timeout")?, .declined("declined")?: self.dismiss()
                case .lost? where self.config.store.receipt(key: d.key, id: id) != nil:
                    self.update(id) { $0.phase = .reconnecting }
                    // The sender tries again by itself; if it doesn't, say so.
                    let wait = self.config.retries.reduce(20, +)
                    DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                        if self.transfer?.id == id, self.transfer?.phase == .reconnecting {
                            self.finished(id, .failed("The connection was lost. If \(d.name) sends it again today, it goes on from here."))
                        }
                    }
                default: self.finished(id, .failed(Self.words(error, d)))
                }
            }
        }
    }

    /// Accept or Decline in the island.
    func decide(_ a: RynlinkProtocol.Answer) {
        guard let c = decision else { return }
        decision = nil
        c.resume(returning: a)
    }

    // MARK: - What the island shows

    private func show(_ t: Transfer) {
        clearWork?.cancel()
        withAnimation(NotchView.morph) { transfer = t }
        if !t.running { clearLater(8) }
    }

    private func update(_ id: String, _ f: (inout Transfer) -> Void) {
        guard var t = transfer, t.id == id else { return }
        f(&t)
        if t != transfer { transfer = t }
    }

    private func finished(_ id: String, _ phase: Transfer.Phase) {
        guard transfer?.id == id else { return }
        channel = nil
        withAnimation(NotchView.morph) { update(id) { $0.phase = phase; if phase == .done { $0.moved = $0.total } } }
        if !queue.isEmpty {
            let q = queue.removeFirst()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                if self.transfer?.running ?? false { self.queue.insert(q, at: 0) } else {
                    self.start(q.files, to: q.to, note: q.note, id: Data((0..<16).map { _ in UInt8.random(in: 0...255) }).hex)
                }
            }
        }
        clearLater(phase == .done ? 8 : 20)
    }

    private func clearLater(_ seconds: TimeInterval) {
        clearWork?.cancel()
        let id = transfer?.id
        let w = DispatchWorkItem { [weak self] in if self?.transfer?.id == id { self?.dismiss() } }
        clearWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    /// Take a finished transfer off the island.
    func dismiss() {
        retry = nil
        withAnimation(NotchView.morph) { transfer = nil }
    }

    /// The user stops what runs.
    func cancel() {
        guard let t = transfer, t.running else { return }
        if t.phase == .asking { decide(.decline("declined")); return }
        if t.incoming {
            refused.insert(t.id)
            if let r = config.store.receipt(key: t.peer.key, id: t.id), incomingTask?.id != t.id { config.store.forget(r, deleteParts: true) }
        }
        let ch = channel, store = config.store, running = incomingTask?.id == t.id ? incomingTask?.task : nil
        channel = nil
        Task {
            try? await ch?.send(.init(type: "cancel", id: t.id, reason: "user"))
            // Closing with data still coming in would reset the connection, and the other side
            // might never read why. So the receiver goes on reading until the sender is gone.
            if let ch, let running { try? await ch.within(2) { await running.value } }
            ch?.close()
            await running?.value
            // Cutting the connection looks like losing it; here the user meant it.
            if t.incoming, let r = store.receipt(key: t.peer.key, id: t.id) { store.forget(r, deleteParts: true) }
        }
        dismiss()
        if let q = queue.first { queue.removeFirst(); start(q.files, to: q.to, note: q.note, id: Data((0..<16).map { _ in UInt8.random(in: 0...255) }).hex) }
    }

    func reveal() {
        guard let t = transfer, !t.urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(t.urls)
        dismiss()
    }

    private static func endpoint(_ a: RynlinkAddress) -> NWEndpoint {
        .hostPort(host: NWEndpoint.Host(a.host), port: NWEndpoint.Port(rawValue: a.port) ?? 47610)
    }

    static func words(_ error: Error, _ d: RynlinkDevice) -> String {
        switch error as? RynlinkError {
        case .unreachable?: return "Couldn't reach \(d.name). Is it on and on the same network?"
        case .stranger?: return "Another computer answered instead of \(d.name). Nothing was sent."
        case .refused("not-paired")?: return "\(d.name) no longer knows this Mac. Pair them again."
        case .declined("no-space")?, .cancelled("no-space")?: return "There isn't enough space on \(d.name)."
        case .declined("busy")?, .refused("busy")?: return "\(d.name) is busy with another transfer."
        case .declined("timeout")?: return "Nobody answered on \(d.name)."
        case .declined?: return "\(d.name) declined."
        case .cancelled("changed")?: return "A file changed while it was sent."
        case .cancelled?: return "\(d.name) cancelled."
        case .file("no-space")?: return "There isn't enough space on this Mac."
        case .file("changed")?: return "A file changed while it was sent. Try again."
        case .file("read")?: return "A file couldn't be read."
        case .file?: return "The file couldn't be saved."
        case .lost?: return "The connection to \(d.name) was lost."
        default: return "It didn't work. Check that both apps are up to date."
        }
    }
}

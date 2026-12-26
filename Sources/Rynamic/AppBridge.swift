import AppKit
import Darwin

/// A notification or call that came over the app bridge: which client sent it, and its own id.
struct BridgeRef: Equatable, Hashable {
    let client: Int
    let id: String
}

/// App bridge: apps send their notifications and calls straight to Rynamic, and Rynamic sends
/// the user's actions back (open, reply, dismiss, answer, …). No Notification Center database,
/// no Accessibility.
///
/// Transport: a Unix domain socket at ~/Library/Application Support/Rynamic/bridge.sock (folder
/// 0700, socket 0600), peers from another user are refused. Newline-delimited JSON, one object
/// per line, at most 512 KiB a line. Protocol v1 is documented in the README ("App bridge").
/// Message contents are private: the log only gets types, ids and lengths.
final class AppBridge: ObservableObject {
    static let shared = AppBridge()

    static let protocolVersion = 1
    static let maxLine = 512 * 1024
    static let actionTimeout: TimeInterval = 10

    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Rynamic")
    }
    static var socketPath: String { folder.appendingPathComponent("bridge.sock").path }

    /// An app that connected and said hello.
    struct Client: Identifiable, Equatable {
        let id: Int
        var app: String
        var bundleID: String
        var version: String
        var proto: Int
        var capabilities: [String]
        let pid: pid_t
        let connectedAt: Date
    }

    /// A call reported by an app.
    struct Call: Equatable {
        let ref: BridgeRef
        let bundleID: String
        var state: String          // incoming | ongoing
        var caller: String
        var kind: String           // voice | video
        var icon: NSImage?
        var since: Date
        var muted: Bool
        var canAnswer: Bool
        var canDecline: Bool
        var canHangUp: Bool
        var canMute: Bool
        static func == (a: Call, b: Call) -> Bool {
            a.ref == b.ref && a.state == b.state && a.caller == b.caller && a.kind == b.kind && a.since == b.since
                && a.muted == b.muted && a.canAnswer == b.canAnswer && a.canDecline == b.canDecline
                && a.canHangUp == b.canHangUp && a.canMute == b.canMute && (a.icon == nil) == (b.icon == nil)
        }
    }

    @Published private(set) var clients: [Client] = []
    /// Unread count per app (bundle id), from "unread" events.
    @Published private(set) var unread: [String: Int] = [:]
    /// Calls in progress, newest last.
    private(set) var calls: [Call] = []
    /// When the last bridge call ended (CoreAudio may still see the mic for a moment).
    private(set) var lastCallEnded: Date?

    /// A notification (new, or replacing one with the same id).
    var onNotification: ((NotifItem) -> Void)?
    /// The app took a notification back (read elsewhere).
    var onRetract: ((BridgeRef) -> Void)?
    /// A call started ringing (the island makes room for the call pill).
    var onIncomingCall: ((Int) -> Void)?

    var connectedBundleIDs: Set<String> { Set(clients.map(\.bundleID)) }
    var totalUnread: Int { unread.values.reduce(0, +) }

    private let io = DispatchQueue(label: "rynamic.bridge")
    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private var connections: [Int: Connection] = [:]   // io queue only
    private var nextClient = 1
    private var nextRequest = 1
    private var pending: [String: (Bool, String?) -> Void] = [:]   // main only
    private var nextItemID: Int64 = 1 << 52

    private final class Connection {
        let id: Int
        let fd: Int32
        let pid: pid_t
        var source: DispatchSourceRead?
        var buffer = Data()
        var hello = false
        init(id: Int, fd: Int32, pid: pid_t) { self.id = id; self.fd = fd; self.pid = pid }
    }

    // MARK: - Server

    func start() {
        io.async { self.listen() }
    }

    private func listen() {
        guard listenFD < 0 else { return }
        let path = Self.socketPath
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            chmod(Self.folder.path, 0o700)
        } catch {
            Log.write("bridge: cannot create folder: \(error.localizedDescription)")
            return
        }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < capacity else {
            Log.write("bridge: socket path too long (\(path.utf8.count) bytes)")
            return
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { Log.write("bridge: socket() failed errno=\(errno)"); return }
        unlink(path)   // a stale socket from a previous run
        // Created 0600 from the start (no window where another user could connect).
        let oldMask = umask(0o177)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(oldMask)
        guard bound == 0 else { Log.write("bridge: bind failed errno=\(errno)"); close(fd); return }
        chmod(path, 0o600)
        guard Darwin.listen(fd, 8) == 0 else { Log.write("bridge: listen failed errno=\(errno)"); close(fd); return }
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listenFD = fd

        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
        src.setEventHandler { [weak self] in self?.acceptAll() }
        src.resume()
        acceptSource = src
        Log.write("bridge: listening")
    }

    private func acceptAll() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 { return }
            // Same user only.
            var cred = xucred()
            var len = socklen_t(MemoryLayout<xucred>.size)
            guard getsockopt(fd, SOL_LOCAL, LOCAL_PEERCRED, &cred, &len) == 0, cred.cr_uid == getuid() else {
                Log.write("bridge: refused a peer from another user")
                close(fd)
                continue
            }
            var pid: pid_t = 0
            var plen = socklen_t(MemoryLayout<pid_t>.size)
            _ = getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, &pid, &plen)
            // Accepted sockets inherit O_NONBLOCK from the listener; with it a full buffer would
            // fail at once instead of waiting for the send timeout below.
            _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
            var on: Int32 = 1
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            // Writes block at most 2 s (a client that stopped reading doesn't freeze the bridge).
            var tv = timeval(tv_sec: 2, tv_usec: 0)
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

            let c = Connection(id: nextClient, fd: fd, pid: pid)
            nextClient += 1
            connections[c.id] = c
            let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: io)
            src.setEventHandler { [weak self] in self?.readFrom(c) }
            src.setCancelHandler { close(fd) }
            src.resume()
            c.source = src
            let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "?"
            Log.write("bridge: client \(c.id) connected pid=\(pid) bundle=\(bundle)")
        }
    }

    private func readFrom(_ c: Connection) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = read(c.fd, &chunk, chunk.count)
        if n <= 0 {
            if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
            drop(c, reason: n == 0 ? "closed" : "read error \(errno)")
            return
        }
        c.buffer.append(contentsOf: chunk[0..<n])
        while let nl = c.buffer.firstIndex(of: 0x0A) {
            let line = c.buffer[c.buffer.startIndex..<nl]
            c.buffer.removeSubrange(c.buffer.startIndex...nl)
            guard line.count <= Self.maxLine else { drop(c, reason: "line too long"); return }
            if line.isEmpty { continue }
            guard let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else {
                Log.write("bridge: client \(c.id) sent a line that isn't a JSON object (\(line.count) bytes)")
                continue
            }
            handle(obj, from: c)
            if connections[c.id] == nil { return }
        }
        if c.buffer.count > Self.maxLine { drop(c, reason: "line too long") }
    }

    private func drop(_ c: Connection, reason: String) {
        guard connections.removeValue(forKey: c.id) != nil else { return }
        c.source?.cancel()
        Log.write("bridge: client \(c.id) disconnected (\(reason))")
        DispatchQueue.main.async { self.clientGone(c.id) }
    }

    /// Write one message to a client (io queue).
    private func write(_ obj: [String: Any], to client: Int) -> Bool {
        guard let c = connections[client], var data = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        data.append(0x0A)
        let ok = data.withUnsafeBytes { buf -> Bool in
            var off = 0
            while off < buf.count {
                let w = Darwin.write(c.fd, buf.baseAddress! + off, buf.count - off)
                if w < 0 { if errno == EINTR { continue }; return false }
                off += w
            }
            return true
        }
        if !ok { drop(c, reason: "write error \(errno)") }
        return ok
    }

    // MARK: - Messages from apps (io queue)

    private func handle(_ m: [String: Any], from c: Connection) {
        let type = m["type"] as? String ?? ""
        if !c.hello {
            guard type == "hello" else { Log.write("bridge: client \(c.id) sent \(type) before hello, ignored"); return }
            let proto = (m["protocol"] as? NSNumber)?.intValue ?? 0
            guard proto == Self.protocolVersion else {
                Log.write("bridge: client \(c.id) speaks protocol \(proto), not \(Self.protocolVersion): closing")
                drop(c, reason: "protocol")
                return
            }
            let bundle = (m["bundleID"] as? String) ?? NSRunningApplication(processIdentifier: c.pid)?.bundleIdentifier ?? "unknown"
            let client = Client(id: c.id, app: (m["app"] as? String) ?? bundle, bundleID: bundle,
                                version: (m["version"] as? String) ?? "", proto: proto,
                                capabilities: (m["capabilities"] as? [String]) ?? [], pid: c.pid, connectedAt: Date())
            c.hello = true
            Log.write("bridge: client \(c.id) hello app=\(client.app) bundle=\(bundle) version=\(client.version) caps=\(client.capabilities)")
            DispatchQueue.main.async { self.clients.append(client) }
            return
        }
        let id = m["id"] as? String ?? ""
        switch type {
        case "notification":
            let body = m["body"] as? String ?? ""
            Log.write("bridge: client \(c.id) notification id=\(id.count) chars body=\(body.count) chars icon=\(m["icon"] is String) canReply=\(m["canReply"].map { "\($0)" } ?? "missing")")
            guard !id.isEmpty else { return }
            let iconData = (m["icon"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            DispatchQueue.main.async { self.notification(m, id: id, iconData: iconData, client: c.id, body: body) }
        case "retract":
            Log.write("bridge: client \(c.id) retract")
            guard !id.isEmpty else { return }
            DispatchQueue.main.async { self.onRetract?(BridgeRef(client: c.id, id: id)) }
        case "unread":
            let count = max(0, (m["count"] as? NSNumber)?.intValue ?? 0)
            Log.write("bridge: client \(c.id) unread=\(count)")
            DispatchQueue.main.async {
                guard let b = self.clients.first(where: { $0.id == c.id })?.bundleID else { return }
                self.unread[b] = count
            }
        case "call":
            let state = m["state"] as? String ?? ""
            Log.write("bridge: client \(c.id) call state=\(state)")
            guard !id.isEmpty else { return }
            let iconData = (m["icon"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            DispatchQueue.main.async { self.call(m, id: id, state: state, iconData: iconData, client: c.id) }
        case "result":
            let rid = m["requestId"] as? String ?? ""
            let ok = (m["ok"] as? Bool) ?? false
            let err = m["error"] as? String
            Log.write("bridge: client \(c.id) result \(rid) ok=\(ok)" + (err.map { " error=\($0.prefix(120))" } ?? ""))
            DispatchQueue.main.async { self.pending.removeValue(forKey: rid)?(ok, err) }
        default:
            Log.write("bridge: client \(c.id) sent unknown type \(type), ignored")
        }
    }

    // MARK: - Main thread

    private func client(_ id: Int) -> Client? { clients.first { $0.id == id } }

    private func notification(_ m: [String: Any], id: String, iconData: Data?, client cid: Int, body: String) {
        guard let client = client(cid) else { return }
        let (appName, appIcon) = AppInfo.lookup(client.bundleID)
        let icon = iconData.flatMap { NSImage(data: $0) }.map(Self.round) ?? appIcon
        nextItemID += 1
        var item = NotifItem(id: nextItemID, bundleID: client.bundleID,
                             appName: client.app.isEmpty ? appName : client.app, icon: icon,
                             title: m["title"] as? String ?? "", subtitle: m["subtitle"] as? String ?? "", body: body)
        item.date = Self.date(m["date"]) ?? Date()
        item.bridge = BridgeRef(client: cid, id: id)
        item.bridgeCanReply = (m["canReply"] as? Bool) ?? false
        onNotification?(item)
    }

    private func call(_ m: [String: Any], id: String, state: String, iconData: Data?, client cid: Int) {
        guard let client = client(cid) else { return }
        let ref = BridgeRef(client: cid, id: id)
        if state == "ended" {
            if calls.contains(where: { $0.ref == ref }) { lastCallEnded = Date() }
            calls.removeAll { $0.ref == ref }
        } else if state == "incoming" || state == "ongoing" {
            let old = calls.first { $0.ref == ref }
            let c = Call(ref: ref, bundleID: client.bundleID, state: state,
                         caller: m["caller"] as? String ?? old?.caller ?? "",
                         kind: m["kind"] as? String ?? old?.kind ?? "voice",
                         icon: iconData.flatMap { NSImage(data: $0) }.map(Self.round) ?? old?.icon,
                         since: Self.date(m["since"]) ?? old?.since ?? Date(),
                         muted: (m["muted"] as? Bool) ?? false,
                         canAnswer: (m["canAnswer"] as? Bool) ?? false, canDecline: (m["canDecline"] as? Bool) ?? false,
                         canHangUp: (m["canHangUp"] as? Bool) ?? false, canMute: (m["canMute"] as? Bool) ?? false)
            let wasRinging = old?.state == "incoming"
            if let i = calls.firstIndex(where: { $0.ref == ref }) { calls[i] = c } else { calls.append(c) }
            if state == "incoming" && !wasRinging { onIncomingCall?(cid) }
        } else {
            return
        }
        CallMonitor.shared.poll()
    }

    private func clientGone(_ id: Int) {
        let had = calls.contains { $0.ref.client == id }
        calls.removeAll { $0.ref.client == id }
        if had { lastCallEnded = Date(); CallMonitor.shared.poll() }
        if let c = client(id) { unread[c.bundleID] = nil }
        clients.removeAll { $0.id == id }
        for (rid, done) in pending where rid.hasPrefix("c\(id)-") {
            pending[rid] = nil
            done(false, "The app disconnected")
        }
    }

    func isConnected(_ ref: BridgeRef) -> Bool { clients.contains { $0.id == ref.client } }

    /// Send an action for a notification or call; `done` gets the app's result
    /// (or a failure after 10 s / when the app is gone). Main thread.
    func perform(_ action: String, _ ref: BridgeRef, text: String? = nil, done: ((Bool, String?) -> Void)? = nil) {
        guard isConnected(ref) else {
            Log.write("bridge: \(action) for a client that is gone")
            done?(false, "The app is not connected")
            return
        }
        let rid = "c\(ref.client)-r\(nextRequest)"
        nextRequest += 1
        var msg: [String: Any] = ["type": "action", "requestId": rid, "action": action, "id": ref.id]
        if let text { msg["text"] = text }
        let reply = done ?? { ok, err in if !ok { Log.write("bridge: \(action) failed: \(err ?? "?")") } }
        pending[rid] = reply
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.actionTimeout) { [weak self] in
            self?.pending.removeValue(forKey: rid)?(false, "The app did not answer")
        }
        Log.write("bridge: -> client \(ref.client) action=\(action) \(rid)" + (text.map { " text=\($0.count) chars" } ?? ""))
        io.async {
            if !self.write(msg, to: ref.client) {
                DispatchQueue.main.async { self.pending.removeValue(forKey: rid)?(false, "Could not reach the app") }
            }
        }
    }

    // MARK: - Helpers

    private static let isoFrac: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f
    }()
    private static let iso = ISO8601DateFormatter()

    private static func date(_ v: Any?) -> Date? {
        guard let s = v as? String else { return nil }
        return iso.date(from: s) ?? isoFrac.date(from: s)
    }

    /// Profile photos are square: show them round, like the chat app does.
    static func round(_ img: NSImage) -> NSImage {
        let size = NSSize(width: 128, height: 128)
        return NSImage(size: size, flipped: false) { r in
            NSBezierPath(ovalIn: r).addClip()
            img.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1)
            return true
        }
    }
}

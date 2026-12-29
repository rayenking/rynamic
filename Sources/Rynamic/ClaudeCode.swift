import AppKit
import Foundation
import SwiftUI

/// Which coding agent the Code tab drives ("codeAgent" setting).
enum CodeAgentKind: String {
    case opencode, claude, antigravity
    static var current: CodeAgentKind {
        CodeAgentKind(rawValue: UserDefaults.standard.string(forKey: "codeAgent") ?? "") ?? .opencode
    }
    var title: String {
        switch self {
        case .opencode: return "OpenCode"
        case .claude: return "Claude Code"
        case .antigravity: return "Antigravity"
        }
    }
}

/// Claude Code as the Code tab's agent: one `claude -p` child process per open session,
/// talking stream-json on stdin / stdout (the format the Agent SDK uses). It runs with the
/// user's own Claude Code login and setup, and writes everything into OpenCodeClient's
/// published state, so the Code tab views work unchanged.
///
/// Protocol notes (checked against real output of Claude Code 2.1.346):
/// - launch: -p --input-format stream-json --output-format stream-json --include-partial-messages
///   --verbose --permission-prompts host --permission-prompt-tool stdio
/// - first write a control_request {subtype: initialize}; without it permission asks never
///   reach us and are denied at once
/// - permission asks arrive as control_request {subtype: can_use_tool}; answer with a
///   control_response {behavior: allow, updatedInput} or {behavior: deny, message}
final class ClaudeCodeBackend {
    unowned let store: OpenCodeClient
    init(store: OpenCodeClient) { self.store = store }

    // MARK: - Install check

    static var binaryPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static let models: [OpenCodeClient.Model] = [
        .init(modelID: "default", providerID: "claude", name: "Default (from your settings)", contextLimit: 200_000),
        .init(modelID: "opus", providerID: "claude", name: "Opus", contextLimit: 200_000),
        .init(modelID: "sonnet", providerID: "claude", name: "Sonnet", contextLimit: 200_000),
        .init(modelID: "haiku", providerID: "claude", name: "Haiku", contextLimit: 200_000),
        .init(modelID: "opus[1m]", providerID: "claude", name: "Opus (1M context)", contextLimit: 1_000_000),
        .init(modelID: "sonnet[1m]", providerID: "claude", name: "Sonnet (1M context)", contextLimit: 1_000_000),
    ]

    // MARK: - Start

    func start() {
        guard Self.binaryPath != nil else {
            store.state = .offline("Claude Code not found (install it from claude.com/code)")
            return
        }
        store.state = .connected
        store.models = Self.models
        store.agents = Self.loadAgents(project: store.project)
        store.commands = []
        loadSessions()
        startReaper()
        refreshUsage()
        Log.write("claude: ready")
    }

    func stop() {
        unwatch()
        reaper?.invalidate(); reaper = nil
        for p in procs.values { p.terminate() }
        procs = [:]
        pending = [:]
    }

    // MARK: - Sessions (read from ~/.claude/projects)

    /// Claude Code's folder for a project: the path with every non-alphanumeric character as "-".
    static func projectDir(_ cwd: String) -> URL {
        let name = String(cwd.map { $0.isLetter || $0.isNumber ? $0 : "-" })
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".claude/projects").appendingPathComponent(name)
    }

    private var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "claudeHiddenSessions") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "claudeHiddenSessions") }
    }

    func loadSessions() {
        let dir = store.project
        let hiddenIDs = hidden
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let folder = Self.projectDir(dir)
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey]))
                ?? []
            var list: [OpenCodeClient.Session] = []
            for f in files where f.pathExtension == "jsonl" {
                let id = f.deletingPathExtension().lastPathComponent
                guard !hiddenIDs.contains(id) else { continue }
                let date = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                guard let title = Self.sessionTitle(f) else { continue }
                list.append(.init(id: id, title: title, directory: dir, updated: date.timeIntervalSince1970 * 1000, model: ""))
            }
            list.sort { $0.updated > $1.updated }
            DispatchQueue.main.async {
                guard let self, self.store.project == dir else { return }
                // Keep sessions started here that have no file yet.
                let local = self.store.sessions.filter { s in self.procs[s.id] != nil && !list.contains { $0.id == s.id } }
                self.store.sessions = local + Array(list.prefix(60))
                if let c = self.store.currentID, !self.store.sessions.contains(where: { $0.id == c }) { self.store.currentID = nil }
                if self.store.currentID == nil && !self.store.drafting {
                    if let first = self.store.sessions.first { self.store.currentID = first.id } else { self.store.drafting = true }
                }
            }
        }
    }

    /// Title: the first thing the user typed (skipping commands and tool results). nil: not a chat.
    private static func sessionTitle(_ f: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: f) else { return nil }
        defer { try? h.close() }
        // Sessions continued after a compaction (Claude Desktop does this) start with a few hundred KB
        // of carried-over context before the first prompt.
        let head = (try? h.read(upToCount: 1_500_000)) ?? Data()
        // A side chat (Claude Desktop) or a branch starts as a copy of another session's records, still
        // tagged with that session's id: skip those, or it shows up as a second copy of its parent.
        let own = f.deletingPathExtension().lastPathComponent
        var title: String?
        for line in String(decoding: head, as: UTF8.self).split(separator: "\n") {
            guard let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else { continue }
            if let sid = d["sessionId"] as? String, sid != own { continue }
            if d["type"] as? String == "summary", let s = d["summary"] as? String, !s.isEmpty { return String(s.prefix(80)) }
            // A name given in Claude Desktop (or with /rename).
            if d["type"] as? String == "custom-title", let s = d["customTitle"] as? String, !s.isEmpty {
                title = String(s.prefix(80)); continue
            }
            guard d["type"] as? String == "user", d["isMeta"] as? Bool != true, d["isCompactSummary"] as? Bool != true,
                  let text = Self.userText((d["message"] as? [String: Any])?["content"]) else { continue }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.hasPrefix("<") { continue }
            return title ?? String(t.split(separator: "\n").first.map(String.init)?.prefix(80) ?? "Session")
        }
        return nil
    }

    /// The text of a user message (a string, or the text blocks of a list); nil for tool results.
    private static func userText(_ content: Any?) -> String? {
        if let s = content as? String { return s }
        guard let blocks = content as? [[String: Any]] else { return nil }
        if blocks.contains(where: { $0["type"] as? String == "tool_result" }) { return nil }
        let texts = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
        return texts.isEmpty ? nil : texts.joined(separator: "\n")
    }

    // MARK: - History

    // MARK: - Watching the open session's file

    /// The open session may be running elsewhere (Claude Code in a terminal, another app):
    /// watch its file and reload when it grows, so the island follows along.
    private var watcher: DispatchSourceFileSystemObject?
    private var watchedID: String?
    private var watchReload: DispatchWorkItem?

    private func watch(_ sid: String, _ f: URL) {
        guard watchedID != sid || watcher == nil else { return }
        unwatch()
        let fd = open(f.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename],
                                                            queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) {
                // Replaced: watch the new file on the next load.
                self.unwatch()
            }
            self.watchReload?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.store.currentID == sid else { return }
                // Our own running turn already updates the screen live.
                if self.procs[sid]?.busy == true { return }
                self.loadMessages(sid)
            }
            self.watchReload = w
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
        }
        src.setCancelHandler { close(fd) }
        src.resume()
        watcher = src
        watchedID = sid
    }

    func unwatch() {
        if let old = watchedID, externalBusy.remove(old) != nil {
            store.busy.remove(old); store.activity[old] = nil; store.busySince[old] = nil
            ActivityCenter.shared.openCodeChanged()
        }
        watcher?.cancel(); watcher = nil; watchedID = nil
        watchReload?.cancel(); watchReload = nil
    }

    /// What's been read of the open session's file: where reading stopped and the parse so far,
    /// so a change only costs the new lines.
    struct Tail {
        var sid: String
        var offset: UInt64 = 0
        var parser = TranscriptParser()
        var usage: [String: Any]?
        /// From the last record: a turn is under way (Claude Code running elsewhere).
        var working = false
        /// Waiting on a tool (vs. on the model).
        var inTool = false
    }
    private var tail: Tail?
    private let tailQueue = DispatchQueue(label: "rynamic.claude.tail", qos: .userInitiated)
    /// Sessions shown as busy because their file says so (not our own process).
    private var externalBusy: Set<String> = []

    /// Load the session's transcript: the end of the file the first time (they can be very large),
    /// then only what was added since.
    func loadMessages(_ sid: String) {
        let f = Self.projectDir(store.project).appendingPathComponent(sid + ".jsonl")
        if FileManager.default.fileExists(atPath: f.path) { watch(sid, f) } else if watchedID != sid { unwatch() }
        let previous = tail?.sid == sid ? tail : nil
        tailQueue.async { [weak self] in
            let t = Self.read(f, sid: sid, from: previous)
            let modified = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            DispatchQueue.main.async {
                guard let self, self.store.currentID == sid else { return }
                // A newer read already landed (reads are serial, but replies can cross a session switch).
                if let cur = self.tail, cur.sid == sid, cur.offset > t.offset { return }
                self.tail = t
                self.setContext(t.usage)
                self.followExternal(sid, t, modified: modified)
                // Live items from our own running turn win over what's on disk.
                if self.procs[sid]?.busy == true { return }
                let items = Array(t.parser.items.suffix(200))
                if items != self.store.items { self.store.items = items }
                var subs = t.parser.runs
                for k in subs.keys { if let old = self.store.subagents[k], subs[k]?.items.isEmpty == true { subs[k]?.items = old.items } }
                if subs != self.store.subagents { self.store.subagents = subs }
                self.store.streaming = ""
            }
        }
    }

    /// Read new lines of a session file into `previous` (or the file's last 3 MB when starting over).
    private static func read(_ f: URL, sid: String, from previous: Tail?) -> Tail {
        guard let h = try? FileHandle(forReadingFrom: f) else { return Tail(sid: sid) }
        defer { try? h.close() }
        let size = (try? h.seekToEnd()) ?? 0
        var t: Tail
        var skipPartialFirst = false
        if let p = previous, p.offset <= size {
            t = p
        } else {
            t = Tail(sid: sid)
            let window: UInt64 = 3_000_000
            t.offset = size > window ? size - window : 0
            skipPartialFirst = size > window
        }
        guard size > t.offset else { return t }
        try? h.seek(toOffset: t.offset)
        let data = (try? h.readToEnd()) ?? Data()
        // Only whole lines: a line still being written is read next time.
        guard let lastNL = data.lastIndex(of: 0x0A) else { return t }
        var chunk = data[data.startIndex...lastNL]
        t.offset += UInt64(chunk.count)
        if skipPartialFirst, let nl = chunk.firstIndex(of: 0x0A) { chunk = chunk[chunk.index(after: nl)...] }
        for line in chunk.split(separator: 0x0A) {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            feed(&t, d)
        }
        return t
    }

    private static func feed(_ t: inout Tail, _ d: [String: Any]) {
        t.parser.record(d)
        guard d["isSidechain"] as? Bool != true else { return }
        let msg = d["message"] as? [String: Any] ?? [:]
        switch d["type"] as? String {
        case "assistant":
            if var u = msg["usage"] as? [String: Any] { u["_model"] = msg["model"]; t.usage = u }
            let stop = msg["stop_reason"] as? String
            if stop == "tool_use" { t.working = true; t.inTool = true }
            else if stop == nil { t.working = true; t.inTool = false }
            else { t.working = false; t.inTool = false }      // end_turn, max_tokens, refusal…
        case "user":
            // A compaction summary is written as a user message, but no turn follows it.
            guard d["isMeta"] as? Bool != true, d["isCompactSummary"] as? Bool != true else { return }
            if let blocks = msg["content"] as? [[String: Any]], blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
                t.working = true; t.inTool = false
                return
            }
            let text = (msg["content"] as? String)
                ?? ((msg["content"] as? [[String: Any]])?.compactMap { $0["text"] as? String }.joined()) ?? ""
            if text.hasPrefix("[Request interrupted") { t.working = false; t.inTool = false }
            else if !text.hasPrefix("<") && !text.isEmpty { t.working = true; t.inTool = false }
        case "system":
            switch d["subtype"] as? String {
            case "turn_duration", "compact_boundary": t.working = false; t.inTool = false
            default: break
            }
        default: break
        }
    }

    /// A turn running elsewhere (a terminal): show it as busy, and finish it like our own.
    private func followExternal(_ sid: String, _ t: Tail, modified: Date) {
        if procs[sid]?.busy == true { return }
        // An abandoned turn (Claude Code closed mid-way) leaves the file looking busy forever.
        let working = t.working && Date().timeIntervalSince(modified) < 600
        if working {
            if !store.busy.contains(sid) {
                store.busy.insert(sid); store.busySince[sid] = modified
                externalBusy.insert(sid)
            }
            guard externalBusy.contains(sid) else { return }
            if t.inTool, let a = t.parser.lastActivity {
                // A running subagent: say what it's doing.
                if let r = t.parser.runs.values.first(where: { $0.status == "running" }) {
                    store.activity[sid] = "agent \(r.agent): " + (r.activity ?? "working")
                } else {
                    store.activity[sid] = a
                }
            } else {
                store.activity[sid] = "thinking"
            }
            ActivityCenter.shared.openCodeChanged()
        } else if externalBusy.remove(sid) != nil {
            let stale = t.working   // gave up waiting: no sound or flash
            if stale {
                store.busy.remove(sid); store.activity[sid] = nil; store.busySince[sid] = nil
                ActivityCenter.shared.openCodeChanged()
            } else {
                finishTurn(sid, ok: true)
            }
        }
    }

    // MARK: - Process per session

    final class Proc {
        let process = Process()
        let stdin = Pipe()
        let stdout = Pipe()
        var buffer = Data()
        var busy = false
        var bypassAllowed = false
        var parser = TranscriptParser()
        /// Permission suggestions by request id, sent back with "Always allow".
        var suggestions: [String: Any] = [:]
        var inputs: [String: Any] = [:]
        /// Replies we're waiting for, by control request id.
        var waiters: [String: ([String: Any]?) -> Void] = [:]
        /// Last prompt, reply or event: idle processes are stopped after a while.
        var lastUsed = Date()
        func write(_ o: [String: Any]) {
            guard process.isRunning, let d = try? JSONSerialization.data(withJSONObject: o) else { return }
            lastUsed = Date()
            stdin.fileHandleForWriting.write(d + Data("\n".utf8))
        }
        /// Send a control request (get_usage, get_context_usage, …); `done` gets the reply, or nil.
        func ask(_ subtype: String, _ done: @escaping ([String: Any]?) -> Void) {
            let id = "q-\(UUID().uuidString)"
            waiters[id] = done
            write(["type": "control_request", "request_id": id, "request": ["subtype": subtype]])
            DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
                if let w = self?.waiters.removeValue(forKey: id) { w(nil) }
            }
        }
        func terminate() { if process.isRunning { process.terminate() } }
    }

    private var procs: [String: Proc] = [:]
    /// Short-lived process asking for plan usage when no session is running.
    private var probe: Proc?
    /// Sessions started from the island that Claude Code hasn't named yet.
    private var pending: [String: Bool] = [:]

    private static let baseArgs = ["-p", "--input-format", "stream-json", "--output-format", "stream-json",
                                   "--include-partial-messages", "--verbose",
                                   "--permission-prompts", "host", "--permission-prompt-tool", "stdio"]

    private func proc(for sid: String, resume: Bool) -> Proc? {
        if let p = procs[sid], p.process.isRunning { return p }
        var args = Self.baseArgs
        args += resume ? ["--resume", sid] : ["--session-id", sid]
        let d = UserDefaults.standard
        if let m = d.string(forKey: "claudeModel"), m != "default" { args += ["--model", m] }
        if let a = d.string(forKey: "claudeAgent"), !a.isEmpty { args += ["--agent", a] }
        let mode = d.string(forKey: "claudePermissionMode") ?? "default"
        if mode != "default", !mode.isEmpty { args += ["--permission-mode", mode] }
        // Bypass can only be switched on later if the process was started allowing it.
        if mode == "bypassPermissions" { args += ["--allow-dangerously-skip-permissions"] }
        guard let p = spawn(args, key: sid) else { return nil }
        p.bypassAllowed = mode == "bypassPermissions"
        procs[sid] = p
        Log.write("claude: started \(resume ? "resume" : "new") session \(sid.prefix(8))")
        return p
    }

    /// Start `claude` with these arguments; its output is handled as session `key`.
    private func spawn(_ args: [String], key sid: String) -> Proc? {
        guard let bin = Self.binaryPath else { return nil }
        let p = Proc()
        p.process.executableURL = URL(fileURLWithPath: bin)
        p.process.arguments = args
        p.process.currentDirectoryURL = URL(fileURLWithPath: store.project)
        var env = ProcessInfo.processInfo.environment
        // GUI apps get a short PATH; Claude Code's tools (git, node, …) need the usual one.
        env["PATH"] = ["\(FileManager.default.homeDirectoryForCurrentUser.path)/.local/bin", "/opt/homebrew/bin",
                       "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin", env["PATH"] ?? ""].joined(separator: ":")
        p.process.environment = env
        p.process.standardInput = p.stdin
        p.process.standardOutput = p.stdout
        p.process.standardError = FileHandle.nullDevice
        p.stdout.fileHandleForReading.readabilityHandler = { [weak self, weak p] h in
            let chunk = h.availableData
            DispatchQueue.main.async {
                guard let self, let p else { return }
                if chunk.isEmpty { return }
                p.buffer.append(chunk)
                while let nl = p.buffer.firstIndex(of: 0x0A) {
                    let line = p.buffer[p.buffer.startIndex..<nl]
                    p.buffer.removeSubrange(p.buffer.startIndex...nl)
                    if let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { self.handle(d, sid: sid, p: p) }
                }
            }
        }
        p.process.terminationHandler = { [weak self, weak p] proc in
            DispatchQueue.main.async {
                guard let self, let p else { return }
                p.stdout.fileHandleForReading.readabilityHandler = nil
                if self.procs[sid] === p { self.procs[sid] = nil }
                if p.busy { self.finishTurn(sid, ok: false, error: "Claude Code stopped (exit \(proc.terminationStatus))") }
                Log.write("claude: process for \(sid.prefix(8)) exited \(proc.terminationStatus)")
            }
        }
        do { try p.process.run() } catch {
            Log.write("claude: could not start (\(error.localizedDescription))")
            return nil
        }
        p.ask("initialize") { [weak self] r in self?.takeModels(r) }
        return p
    }

    // MARK: - Models, usage limits and context (control requests: no prompt, no tokens)

    /// The model list Claude Code offers this account (from its initialize reply).
    private func takeModels(_ r: [String: Any]?) {
        guard let list = r?["models"] as? [[String: Any]], !list.isEmpty else { return }
        let models: [OpenCodeClient.Model] = list.compactMap { m in
            guard let v = m["value"] as? String else { return nil }
            return .init(modelID: v, providerID: "claude", name: (m["displayName"] as? String) ?? v)
        }
        if store.models.map(\.id) != models.map(\.id) { store.models = models }
    }

    /// Plan usage (5-hour, weekly) from Claude Code, using a running session or a short-lived process.
    func refreshUsage() {
        if let p = procs.values.first(where: { $0.process.isRunning }) {
            p.ask("get_usage") { [weak self] r in self?.takeUsage(r) }
            return
        }
        guard probe == nil, let p = spawn(Self.baseArgs, key: "usage-probe") else { return }
        probe = p   // held until it answers (nothing else keeps it)
        p.ask("get_usage") { [weak self] r in
            self?.takeUsage(r)
            self?.probe?.terminate()
            self?.probe = nil
        }
    }

    private func takeUsage(_ r: [String: Any]?) {
        guard let limits = r?["rate_limits"] as? [String: Any] else { return }
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var list: [OpenCodeClient.UsageLimit] = []
        for k in ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"] {
            guard let w = limits[k] as? [String: Any] else { continue }
            let pct = (w["utilization_precise"] as? Double) ?? (w["utilization"] as? Double) ?? Double(w["utilization"] as? Int ?? 0)
            // "2026-12-13T15:09:59.828763+00:00": drop the microseconds, which the formatter can't read.
            let reset = (w["resets_at"] as? String).flatMap {
                plain.date(from: $0.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)) ?? iso.date(from: $0)
            }
            list.append(.init(id: k, utilization: pct / 100, resetsAt: reset?.timeIntervalSince1970 ?? 0,
                              status: (w["locked_reason"] as? String) ?? "allowed"))
        }
        if !list.isEmpty { store.usageLimits = list; store.usageUpdated = Date() }
    }

    /// Context windows seen per model (from turn results and /context), for sessions not queried yet.
    private var windows: [String: Int] {
        get { (UserDefaults.standard.dictionary(forKey: "claudeContextWindows") as? [String: Int]) ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "claudeContextWindows") }
    }
    private var lastModel: [String: String] = [:]

    /// What /context shows: categories, total and the real limit. Asks the session's own process,
    /// starting it (resumed, idle) if needed: no prompt is sent, so it costs nothing.
    func refreshContext(_ sid: String) {
        let exists = FileManager.default.fileExists(atPath: Self.projectDir(store.project).appendingPathComponent(sid + ".jsonl").path)
        guard procs[sid]?.process.isRunning == true || (exists && pending[sid] == nil),
              let p = proc(for: sid, resume: true) else { return }
        p.ask("get_context_usage") { [weak self] r in
            guard let self, let r, self.store.currentID == sid else { return }
            var u = self.store.context ?? OpenCodeClient.ContextUsage()
            u.used = (r["totalTokens"] as? Int) ?? u.used
            u.limit = (r["maxTokens"] as? Int) ?? u.limit
            u.total = u.used
            u.buckets = ((r["categories"] as? [[String: Any]]) ?? []).compactMap { c in
                guard c["kind"] as? String == "used", let t = c["tokens"] as? Int, t > 0 else { return nil }
                return .init(id: (c["name"] as? String) ?? (c["id"] as? String) ?? "Other", tokens: t, count: 0)
            }.sorted { $0.tokens > $1.tokens }
            self.store.context = u
            if let m = self.lastModel[sid], u.limit > 0 { var w = self.windows; w[m] = u.limit; self.windows = w }
        }
    }

    // MARK: - Idle processes

    private var reaper: Timer?
    /// Stop session processes nobody has used for 10 minutes; the next prompt resumes the session.
    private func startReaper() {
        reaper?.invalidate()
        reaper = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let sid = self.store.currentID, self.externalBusy.contains(sid), let t = self.tail, t.sid == sid {
                let f = Self.projectDir(self.store.project).appendingPathComponent(sid + ".jsonl")
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                self.followExternal(sid, t, modified: m)
            }
            for (sid, p) in self.procs where !p.busy && Date().timeIntervalSince(p.lastUsed) > 600
                && !self.store.permissions.contains(where: { $0.sessionID == sid }) {
                Log.write("claude: stopping idle session \(sid.prefix(8))")
                p.terminate()
            }
        }
    }

    // MARK: - Send / stop

    /// New session: its id is known up front (--session-id), the process starts with the first prompt.
    func newSession() -> String {
        let id = UUID().uuidString.lowercased()
        pending[id] = true
        let s = OpenCodeClient.Session(id: id, title: "New session", directory: store.project,
                                       updated: Date().timeIntervalSince1970 * 1000, model: "")
        store.sessions.insert(s, at: 0)
        store.drafting = false
        store.currentID = id
        setContext(nil)
        return id
    }

    func send(text: String, files: [OpenCodeClient.Attachment]) {
        let sid = store.currentID ?? newSession()
        let isNew = pending[sid] == true
        guard let p = proc(for: sid, resume: !isNew) else {
            store.items.append(.error(id: UUID().uuidString, text: "Could not start Claude Code"))
            return
        }
        pending[sid] = nil
        let localID = "local-\(UUID().uuidString)"
        if !files.isEmpty { store.sentFiles[localID] = files }
        store.items.append(.user(id: localID, text: text))
        if let i = store.sessions.firstIndex(where: { $0.id == sid }), store.sessions[i].title == "New session" {
            store.sessions[i].title = String(text.split(separator: "\n").first.map(String.init)?.prefix(80) ?? "Session")
        }
        // Images go in as image blocks; other files as paths Claude Code can read itself.
        var blocks: [[String: Any]] = []
        var paths: [String] = []
        for f in files {
            if f.uri.hasPrefix("data:"), let comma = f.uri.firstIndex(of: ",") {
                let mime = String(f.uri[f.uri.index(f.uri.startIndex, offsetBy: 5)..<comma]).replacingOccurrences(of: ";base64", with: "")
                blocks.append(["type": "image", "source": ["type": "base64", "media_type": mime,
                                                          "data": String(f.uri[f.uri.index(after: comma)...])]])
            } else if let u = URL(string: f.uri), u.isFileURL {
                paths.append(u.path)
            }
        }
        var prompt = text
        if !paths.isEmpty { prompt += (prompt.isEmpty ? "" : "\n\n") + "Attached files:\n" + paths.map { "- \($0)" }.joined(separator: "\n") }
        blocks.append(["type": "text", "text": prompt.isEmpty ? "(see the attached image)" : prompt])
        p.write(["type": "user", "message": ["role": "user", "content": blocks]])
        startTurn(sid, p: p)
    }

    func interrupt() {
        guard let sid = store.currentID, let p = procs[sid] else { return }
        p.write(["type": "control_request", "request_id": "int-\(UUID().uuidString)", "request": ["subtype": "interrupt"]])
    }

    func reply(_ perm: OpenCodeClient.Permission, _ decision: String) {
        store.permissions.removeAll { $0.id == perm.id }
        ActivityCenter.shared.openCodeChanged()
        guard let p = procs[perm.sessionID] else { return }
        var response: [String: Any]
        if decision == "reject" {
            response = ["behavior": "deny", "message": "The user denied this in Rynamic."]
        } else {
            response = ["behavior": "allow", "updatedInput": p.inputs[perm.id] ?? [String: Any]()]
            if decision == "always", let s = p.suggestions[perm.id] { response["updatedPermissions"] = s }
        }
        p.write(["type": "control_response",
                 "response": ["subtype": "success", "request_id": perm.id, "response": response]])
        p.inputs[perm.id] = nil; p.suggestions[perm.id] = nil
    }

    /// Permission modes, as Claude Code names them, with labels for the UI.
    static let permissionModes: [(id: String, title: String)] = [
        ("default", "Ask every time"), ("acceptEdits", "Accept edits"), ("plan", "Plan only"),
        ("auto", "Auto"), ("dontAsk", "Don't ask (deny)"), ("bypassPermissions", "Bypass permissions"),
    ]

    /// Apply a new permission mode to running sessions now. Bypass needs a process started
    /// with it allowed, so idle ones that weren't are restarted on their next prompt.
    func setPermissionMode(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: "claudePermissionMode")
        for (_, p) in procs {
            if mode == "bypassPermissions" && !p.bypassAllowed {
                if !p.busy { p.terminate() }
                continue
            }
            p.write(["type": "control_request", "request_id": "mode-\(UUID().uuidString)",
                     "request": ["subtype": "set_permission_mode", "mode": mode]])
        }
        Log.write("claude: permission mode \(mode)")
    }

    func setModel(_ m: OpenCodeClient.Model) {
        UserDefaults.standard.set(m.modelID, forKey: "claudeModel")
        UserDefaults.standard.set(m.id, forKey: "ocLastModel")
        store.objectWillChange.send()
        // A running session switches now; others pick it up when they start.
        if let sid = store.currentID, let p = procs[sid] {
            p.write(["type": "control_request", "request_id": "model-\(UUID().uuidString)",
                     "request": ["subtype": "set_model", "model": m.modelID == "default" ? NSNull() as Any : m.modelID as Any]])
        }
    }

    /// Agents are fixed when a session's process starts: restart an idle one so the next prompt uses it.
    func setAgent(_ a: OpenCodeClient.Agent) {
        UserDefaults.standard.set(a.id == "default" ? "" : a.id, forKey: "claudeAgent")
        UserDefaults.standard.set(a.id, forKey: "ocLastAgent")
        store.objectWillChange.send()
        if let sid = store.currentID, let p = procs[sid], !p.busy { p.terminate() }
    }

    func deleteSession(_ id: String) {
        // Claude Code's own files are never deleted: the session is only hidden here.
        procs[id]?.terminate()
        var h = hidden; h.insert(id); hidden = h
        store.sessions.removeAll { $0.id == id }
    }

    // MARK: - Agents (~/.claude/agents and the project's .claude/agents)

    static func loadAgents(project: String) -> [OpenCodeClient.Agent] {
        let dirs = [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/agents"),
                    URL(fileURLWithPath: project).appendingPathComponent(".claude/agents")]
        var out: [OpenCodeClient.Agent] = [.init(id: "default", name: "Claude", description: "Claude Code's main agent")]
        for d in dirs {
            let files = (try? FileManager.default.contentsOfDirectory(at: d, includingPropertiesForKeys: nil)) ?? []
            for f in files where f.pathExtension == "md" {
                let text = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
                func field(_ k: String) -> String? {
                    text.split(separator: "\n").first { $0.hasPrefix(k + ":") }
                        .map { String($0.dropFirst(k.count + 1)).trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\"'"))) }
                }
                let name = field("name") ?? f.deletingPathExtension().lastPathComponent
                guard !out.contains(where: { $0.id == name }) else { continue }
                out.append(.init(id: name, name: name, description: String((field("description") ?? "").prefix(120))))
            }
        }
        return out
    }

    // MARK: - Events

    private func startTurn(_ sid: String, p: Proc) {
        p.busy = true
        store.busy.insert(sid); store.busySince[sid] = Date(); store.activity[sid] = "thinking"
        store.streaming = ""
        ActivityCenter.shared.openCodeChanged()
    }

    private func finishTurn(_ sid: String, ok: Bool, error: String? = nil) {
        procs[sid]?.busy = false
        let wasBusy = store.busy.remove(sid) != nil
        store.activity[sid] = nil; store.busySince[sid] = nil
        if sid == store.currentID {
            if !store.streaming.isEmpty { store.items.append(.text(id: UUID().uuidString, text: store.streaming)) }
            store.streaming = ""
            if let error { store.items.append(.error(id: UUID().uuidString, text: error)) }
        }
        if wasBusy, UserDefaults.standard.bool(forKey: "laOpenCode") {
            OpenCodeClient.play(ok ? "done" : "failed")
            let title = store.sessions.first { $0.id == sid }?.title ?? "Claude Code"
            ActivityCenter.shared.show(ActivityCenter.Flash(
                symbol: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                color: ok ? Color(hex: "#30D158") : Color(hex: "#FF453A"),
                title: ok ? "Done" : "Failed", detail: String(title.prefix(28)), motion: ok ? .fill : .beat), seconds: 4)
        }
        ActivityCenter.shared.openCodeChanged()
    }

    private func handle(_ d: [String: Any], sid: String, p: Proc) {
        let isCurrent = sid == store.currentID
        if p.busy { p.lastUsed = Date() }
        switch d["type"] as? String {
        case "control_response":
            guard let r = d["response"] as? [String: Any], let id = r["request_id"] as? String,
                  let w = p.waiters.removeValue(forKey: id) else { return }
            w(r["subtype"] as? String == "success" ? r["response"] as? [String: Any] : nil)
        case "system":
            switch d["subtype"] as? String {
            case "init":
                if let cmds = d["slash_commands"] as? [String], store.commands.isEmpty {
                    store.commands = cmds.map { .init(name: $0, description: "Claude Code command", builtin: false) }
                }
            case "task_progress", "task_started":
                if let id = d["tool_use_id"] as? String {
                    p.parser.progress(id, d)
                    if let r = p.parser.runs[id] {
                        store.activity[sid] = "agent \(r.agent): " + (r.activity ?? "starting")
                        if isCurrent { syncSubagents(p) }
                    }
                }
            case "permission_denied":
                if let id = d["tool_use_id"] as? String {
                    p.parser.fail(id, message: d["message"] as? String)
                    if isCurrent { store.items = mergedItems(p) }
                }
            default: break
            }
        case "stream_event":
            guard let ev = d["event"] as? [String: Any], d["parent_tool_use_id"] is NSNull || d["parent_tool_use_id"] == nil
            else { return }
            switch ev["type"] as? String {
            case "content_block_start":
                let b = ev["content_block"] as? [String: Any]
                switch b?["type"] as? String {
                case "tool_use": store.activity[sid] = b?["name"] as? String ?? "tool"
                case "thinking": store.activity[sid] = "thinking"
                case "text": store.activity[sid] = "writing"
                default: break
                }
            case "content_block_delta":
                if isCurrent, let delta = ev["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                   let t = delta["text"] as? String {
                    store.streaming += t
                }
            default: break
            }
        case "assistant", "user":
            p.parser.record(d)
            if let parent = d["parent_tool_use_id"] as? String, !parent.isEmpty {
                // A subagent's step: show it on its row and in the pill.
                if let r = p.parser.runs[parent] {
                    store.activity[sid] = "agent \(r.agent): " + OCActivity.text(r.activity ?? "thinking")
                }
                if isCurrent { syncSubagents(p) }
                return
            }
            if d["type"] as? String == "assistant" { store.streaming = "" }
            if let s = p.parser.lastActivity { store.activity[sid] = s }
            if isCurrent { store.items = mergedItems(p); syncSubagents(p) }
        case "control_request":
            guard let id = d["request_id"] as? String, let r = d["request"] as? [String: Any],
                  r["subtype"] as? String == "can_use_tool" else { return }
            let tool = r["tool_name"] as? String ?? "tool"
            let input = r["input"] as? [String: Any] ?? [:]
            p.inputs[id] = input
            if let s = r["permission_suggestions"] { p.suggestions[id] = s }
            let detail = (input["command"] as? String) ?? (input["file_path"] as? String)
                ?? (input["url"] as? String) ?? (r["description"] as? String) ?? ""
            store.permissions.append(.init(id: id, sessionID: sid, action: Self.action(tool), resources: detail.isEmpty ? [] : [detail],
                                           message: r["description"] as? String ?? tool))
            OpenCodeClient.play("attention")
            if UserDefaults.standard.bool(forKey: "laOpenCode") { store.onAttention?() }
            ActivityCenter.shared.openCodeChanged()
        case "rate_limit_event":
            guard let info = d["rate_limit_info"] as? [String: Any] else { return }
            var list: [OpenCodeClient.UsageLimit] = []
            if let w = info["unifiedWindows"] as? [String: [String: Any]] {
                let order = ["five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet"]
                for (k, v) in w.sorted(by: { (order.firstIndex(of: $0.key) ?? 9) < (order.firstIndex(of: $1.key) ?? 9) }) {
                    list.append(.init(id: k, utilization: (v["utilization"] as? Double) ?? 0,
                                      resetsAt: (v["resetsAt"] as? Double) ?? 0, status: (v["status"] as? String) ?? ""))
                }
            } else if let k = info["rateLimitType"] as? String {
                list.append(.init(id: k, utilization: (info["utilization"] as? Double) ?? 0,
                                  resetsAt: (info["resetsAt"] as? Double) ?? 0, status: (info["status"] as? String) ?? ""))
            }
            if !list.isEmpty { store.usageLimits = list; store.usageUpdated = Date() }
        case "result":
            let ok = (d["is_error"] as? Bool) != true && (d["subtype"] as? String ?? "success") == "success"
            if let mu = d["modelUsage"] as? [String: [String: Any]] {
                var w = windows
                for (m, v) in mu { if let cw = v["contextWindow"] as? Int { w[m] = cw } }
                windows = w
                if let m = mu.max(by: { ($0.value["outputTokens"] as? Int ?? 0) < ($1.value["outputTokens"] as? Int ?? 0) })?.key {
                    lastModel[sid] = m
                }
            }
            if isCurrent { updateContext(d); refreshContext(sid) }
            var err: String?
            if !ok { err = (d["result"] as? String) ?? (d["errors"] as? [String])?.first ?? "Claude Code reported an error" }
            if isCurrent { store.items = mergedItems(p) }
            finishTurn(sid, ok: ok, error: err)
            if pending[sid] == nil { loadSessionsSoon() }
        default:
            break
        }
    }

    /// The screen's items with this process's live items folded in: an item already shown is
    /// replaced where it is (a tool row finishing), a new one goes at the end, so order holds.
    private func mergedItems(_ p: Proc) -> [OpenCodeClient.Item] {
        var out = store.items
        var index: [String: Int] = [:]
        for (i, it) in out.enumerated() { index[it.id] = i }
        for it in p.parser.items {
            if let i = index[it.id] { out[i] = it } else { index[it.id] = out.count; out.append(it) }
        }
        return out
    }

    /// Live subagents into the store; steps loaded from a transcript file are kept until live ones arrive.
    private func syncSubagents(_ p: Proc) {
        for (id, r) in p.parser.runs {
            var n = r
            if n.items.isEmpty, let old = store.subagents[id] { n.items = old.items }
            store.subagents[id] = n
        }
    }

    /// A finished subagent's steps, from its transcript (<session>/subagents/agent-<id>.jsonl).
    func loadSubagent(_ id: String) {
        guard let sid = store.currentID, let s = store.subagents[id] else { return }
        if let p = procs[sid], let live = p.parser.runs[id], !live.items.isEmpty { return }
        guard let agentID = s.agentID else { return }
        let f = Self.projectDir(store.project).appendingPathComponent(sid)
            .appendingPathComponent("subagents/agent-\(agentID).jsonl")
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let text = try? String(contentsOf: f, encoding: .utf8) else { return }
            var parser = TranscriptParser(nested: true)
            for line in text.split(separator: "\n") {
                if let d = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] { parser.record(d) }
            }
            let items = Array(parser.items.suffix(120))
            DispatchQueue.main.async {
                guard let self, self.store.currentID == sid else { return }
                self.store.subagents[id]?.items = items
            }
        }
    }

    private func updateContext(_ d: [String: Any]) {
        // The last model call's input is what the context holds now.
        let usage = d["usage"] as? [String: Any] ?? [:]
        setContext((usage["iterations"] as? [[String: Any]])?.last ?? usage)
        if let cost = d["total_cost_usd"] as? Double { Log.write(String(format: "claude: turn cost $%.4f", cost)) }
    }

    /// Context from one model call's usage (nil: nothing sent yet, so 0 used).
    func setContext(_ last: [String: Any]?) {
        let last = last ?? [:]
        let input = (last["input_tokens"] as? Int ?? 0) + (last["cache_read_input_tokens"] as? Int ?? 0)
            + (last["cache_creation_input_tokens"] as? Int ?? 0)
        let model = UserDefaults.standard.string(forKey: "claudeModel") ?? "default"
        var u = OpenCodeClient.ContextUsage()
        u.used = input + (last["output_tokens"] as? Int ?? 0)
        let resolved = (last["_model"] as? String) ?? store.currentID.flatMap { lastModel[$0] }
        if let r = resolved, let sid = store.currentID { lastModel[sid] = r }
        if let r = resolved, let w = windows[r] { u.limit = w }
        else { u.limit = model.hasSuffix("[1m]") || u.used > 200_000 ? 1_000_000 : 200_000 }
        u.total = u.used
        u.cacheRead = last["cache_read_input_tokens"] as? Int ?? 0
        u.lastInput = last["input_tokens"] as? Int ?? 0
        store.context = u
    }

    private var reloadWork: DispatchWorkItem?
    private func loadSessionsSoon() {
        reloadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.loadSessions() }
        reloadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    private static func action(_ tool: String) -> String {
        switch tool {
        case "Bash": return "bash"
        case "Edit", "MultiEdit", "Write", "NotebookEdit": return "edit"
        case "Read": return "read"
        case "WebFetch", "WebSearch": return "webfetch"
        default: return tool
        }
    }
}

/// Turns Claude Code's transcript records (from the stream or a session file) into Code tab items.
struct TranscriptParser {
    private(set) var items: [OpenCodeClient.Item] = []
    private var toolIndex: [String: Int] = [:]
    private(set) var lastActivity: String?
    /// Subagents started here, by the id of their Agent/Task tool call.
    private(set) var runs: [String: OpenCodeClient.Subagent] = [:]
    /// Each running subagent's own steps (stream records tagged with parent_tool_use_id).
    private var children: [String: TranscriptParser] = [:]
    /// Parsing a subagent's own transcript: its records are sidechain ones, and its first
    /// user message is the prompt (shown on the row already).
    var nested = false

    init(nested: Bool = false) { self.nested = nested }

    mutating func record(_ d: [String: Any]) {
        // A subagent's step: goes into its row, not the main transcript.
        if !nested, let parent = d["parent_tool_use_id"] as? String, !parent.isEmpty {
            var c = children[parent] ?? TranscriptParser(nested: true)
            c.record(d)
            children[parent] = c
            if runs[parent] != nil {
                runs[parent]?.items = c.items
                let prev = runs[parent]?.toolUses ?? 0
                runs[parent]?.toolUses = max(prev, c.toolCount)
                if let a = c.lastActivity { runs[parent]?.activity = a }
            }
            return
        }
        if !nested, d["isSidechain"] as? Bool == true { return }
        let msg = d["message"] as? [String: Any] ?? [:]
        switch d["type"] as? String {
        case "user":
            if d["isMeta"] as? Bool == true || d["isCompactSummary"] as? Bool == true { return }
            if let blocks = msg["content"] as? [[String: Any]], blocks.contains(where: { $0["type"] as? String == "tool_result" }) {
                for b in blocks where b["type"] as? String == "tool_result" {
                    guard let id = b["tool_use_id"] as? String else { continue }
                    let isError = b["is_error"] as? Bool == true
                    complete(id, error: isError, result: d["tool_use_result"] ?? d["toolUseResult"], content: b["content"])
                }
                return
            }
            if nested { return }
            let text: String
            if let s = msg["content"] as? String { text = s }
            else if let blocks = msg["content"] as? [[String: Any]] {
                text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            } else { return }
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty || t.hasPrefix("<") { return }
            let id = (d["uuid"] as? String) ?? UUID().uuidString
            if items.contains(where: { $0.id == id }) { return }
            items.append(.user(id: id, text: t))
        case "assistant":
            let mid = (msg["id"] as? String) ?? (d["uuid"] as? String) ?? UUID().uuidString
            for (i, b) in ((msg["content"] as? [[String: Any]]) ?? []).enumerated() {
                switch b["type"] as? String {
                case "text":
                    let t = (b["text"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let id = "\(mid)-t\(i)-\(t.count)"
                    if !t.isEmpty, !items.contains(where: { $0.id == id }) { items.append(.text(id: id, text: t)) }
                case "tool_use":
                    guard let id = b["id"] as? String, toolIndex[id] == nil else { continue }
                    let name = b["name"] as? String ?? "tool"
                    let input = b["input"] as? [String: Any] ?? [:]
                    let summary = Self.summary(name, input)
                    lastActivity = summary.isEmpty ? name.lowercased() : "\(name.lowercased()) \(summary)"
                    toolIndex[id] = items.count
                    if OpenCodeClient.isSubagentTool(name) {
                        runs[id] = .init(agent: (input["subagent_type"] as? String) ?? "general-purpose",
                                         description: (input["description"] as? String) ?? "",
                                         prompt: (input["prompt"] as? String) ?? "", status: "running")
                    }
                    let (a, r, diff) = Self.inputDiff(name, input)
                    items.append(.tool(id: id, name: name.lowercased(), summary: summary, status: "running",
                                       added: a, removed: r, diff: diff))
                default: break
                }
            }
        default: break
        }
    }

    var toolCount: Int { items.filter { if case .tool = $0 { return true }; return false }.count }

    mutating func fail(_ id: String, message: String?) { complete(id, error: true, result: nil, content: nil) }

    /// system/task_progress: what a subagent is doing now, and its running totals.
    mutating func progress(_ id: String, _ d: [String: Any]) {
        guard runs[id] != nil else { return }
        if let s = d["description"] as? String, !s.isEmpty { runs[id]?.activity = s }
        if let u = d["usage"] as? [String: Any] {
            let prev = runs[id]?.toolUses ?? 0
            runs[id]?.toolUses = max(prev, u["tool_uses"] as? Int ?? 0)
            runs[id]?.tokens = u["total_tokens"] as? Int ?? 0
            runs[id]?.durationMs = u["duration_ms"] as? Int ?? 0
        }
    }

    /// Replace a subagent's steps (read from its own transcript file).
    mutating func setRunItems(_ id: String, _ list: [OpenCodeClient.Item]) { runs[id]?.items = list }

    private mutating func complete(_ id: String, error: Bool, result: Any?, content: Any?) {
        guard let i = toolIndex[id], i < items.count, case .tool(_, let name, let summary, _, var a, var r, var diff) = items[i]
        else { return }
        if runs[id] != nil {
            runs[id]?.status = error ? "error" : "completed"
            runs[id]?.activity = nil
            var text = content as? String
            if text == nil, let blocks = content as? [[String: Any]] {
                text = blocks.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
            }
            if let res = result as? [String: Any] {
                runs[id]?.agentID = res["agentId"] as? String
                if let n = res["totalToolUseCount"] as? Int { runs[id]?.toolUses = n }
                if let n = res["totalTokens"] as? Int { runs[id]?.tokens = n }
                if let n = res["totalDurationMs"] as? Int { runs[id]?.durationMs = n }
                if let blocks = res["content"] as? [[String: Any]] {
                    let t = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
                    if !t.isEmpty { text = t }
                }
            }
            // The tool result ends with bookkeeping lines (agentId…, usage): keep the answer.
            if let t = text {
                runs[id]?.result = t.components(separatedBy: "\nagentId:").first?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        // Edits report the real patch; use it over the guess from the input.
        if let res = result as? [String: Any], let patch = res["structuredPatch"] as? [[String: Any]], !patch.isEmpty {
            let lines = patch.flatMap { ($0["lines"] as? [String]) ?? [] }.filter { !$0.hasPrefix("\\") }
            diff = Array(lines.prefix(40)).map { l in
                l.hasPrefix("+") ? "+ " + l.dropFirst() : l.hasPrefix("-") ? "- " + l.dropFirst() : "  " + l.dropFirst()
            }
            a = lines.filter { $0.hasPrefix("+") }.count
            r = lines.filter { $0.hasPrefix("-") }.count
        }
        items[i] = .tool(id: id, name: name, summary: summary, status: error ? "error" : "completed",
                         added: a, removed: r, diff: diff)
    }

    static func summary(_ name: String, _ input: [String: Any]) -> String {
        if let p = input["file_path"] as? String ?? input["notebook_path"] as? String { return (p as NSString).lastPathComponent }
        if let c = input["command"] as? String { return c.components(separatedBy: "\n").first ?? c }
        for k in ["pattern", "query", "url", "description", "prompt", "skill"] {
            if let s = input[k] as? String { return String(s.prefix(60)) }
        }
        return ""
    }

    private static func inputDiff(_ name: String, _ input: [String: Any]) -> (Int, Int, [String]) {
        if let old = input["old_string"] as? String, let new = input["new_string"] as? String {
            let o = old.components(separatedBy: "\n"), n = new.components(separatedBy: "\n")
            return (n.count, o.count, o.prefix(6).map { "- " + $0 } + n.prefix(8).map { "+ " + $0 })
        }
        if name == "Write", let c = input["content"] as? String {
            let n = c.components(separatedBy: "\n")
            return (n.count, 0, n.prefix(10).map { "+ " + $0 })
        }
        return (0, 0, [])
    }
}

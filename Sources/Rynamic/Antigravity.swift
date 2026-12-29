import AppKit
import Foundation
import SQLite3
import SwiftUI

/// Google Antigravity (`agy`) as the Code tab's agent: one `agy --input-format stream-json
/// --output-format stream-json` child process per open session, running with the user's own
/// Antigravity CLI login, settings, skills, and MCP servers. Writes everything into
/// OpenCodeClient's published state so the Code tab views work unchanged.
final class AntigravityBackend {
    unowned let store: OpenCodeClient
    init(store: OpenCodeClient) { self.store = store }

    // MARK: - Install check

    static var binaryPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/agy", "\(home)/.gemini/antigravity-cli/bin/agy",
                          "/opt/homebrew/bin/agy", "/usr/local/bin/agy"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static var dataDir: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".gemini/antigravity-cli")
    }

    static let fallbackModels: [OpenCodeClient.Model] = [
        .init(modelID: "default", providerID: "antigravity", name: "Default (from your settings)", contextLimit: 1_000_000),
        .init(modelID: "gemini-4-neon-high", providerID: "antigravity", name: "Gemini Neon (High)", contextLimit: 1_000_000),
        .init(modelID: "gemini-4-neon-medium", providerID: "antigravity", name: "Gemini Neon (Medium)", contextLimit: 1_000_000),
        .init(modelID: "gemini-helium-high", providerID: "antigravity", name: "Gemini Helium (High)", contextLimit: 1_000_000),
        .init(modelID: "gemini-helium-medium", providerID: "antigravity", name: "Gemini Helium (Medium)", contextLimit: 1_000_000),
        .init(modelID: "gemini-4-carbon-high", providerID: "antigravity", name: "Gemini Carbon (High)", contextLimit: 1_000_000),
        .init(modelID: "gemini-pro-orchestrator-neon", providerID: "antigravity", name: "Orchestrator (Neon)", contextLimit: 1_000_000),
    ]

    /// Execution / permission modes for Antigravity CLI, with labels for the UI.
    static let executionModes: [(id: String, title: String)] = [
        ("default", "Default (from settings)"),
        ("auto", "Auto (sandboxed)"),
        ("accept-edits", "Accept edits"),
        ("plan", "Plan only"),
        ("bypass", "Bypass permissions"),
    ]

    // MARK: - Start / stop

    func start() {
        guard Self.binaryPath != nil else {
            store.state = .offline("Antigravity CLI not found (install agy from antigravity.google)")
            return
        }
        store.state = .connected
        if store.models.isEmpty { store.models = Self.fallbackModels }
        if store.agents.isEmpty {
            store.agents = [.init(id: "default", name: "Antigravity", description: "Antigravity's main agent")]
        }
        store.commands = []
        loadProjects()
        loadSessions()
        loadModels()
        loadAgents()
        startReaper()
        refreshUsage()
        Log.write("antigravity: ready")
    }

    func stop() {
        unwatch()
        reaper?.invalidate(); reaper = nil
        for p in procs.values { p.terminate() }
        procs = [:]
        pending = [:]
    }

    // MARK: - CLI helper

    private static func cliEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = ["\(home)/.local/bin", "\(home)/.gemini/antigravity-cli/bin",
                       "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin",
                       env["PATH"] ?? ""].joined(separator: ":")
        return env
    }

    private static func runCLI(_ args: [String], cwd: String? = nil, done: @escaping (String?) -> Void) {
        guard let bin = Self.binaryPath else { done(nil); return }
        DispatchQueue.global(qos: .userInitiated).async {
            let p = Process()
            let out = Pipe()
            p.executableURL = URL(fileURLWithPath: bin)
            p.arguments = args
            if let cwd, FileManager.default.fileExists(atPath: cwd) {
                p.currentDirectoryURL = URL(fileURLWithPath: cwd)
            }
            p.environment = Self.cliEnvironment()
            p.standardOutput = out
            p.standardError = FileHandle.nullDevice
            do {
                try p.run()
                let data = out.fileHandleForReading.readDataToEndOfFile()
                p.waitUntilExit()
                guard p.terminationStatus == 0 else {
                    DispatchQueue.main.async { done(nil) }
                    return
                }
                let text = String(decoding: data, as: UTF8.self)
                DispatchQueue.main.async { done(text) }
            } catch {
                DispatchQueue.main.async { done(nil) }
            }
        }
    }

    // MARK: - Models, agents, usage

    func loadModels() {
        Self.runCLI(["models"]) { [weak self] text in
            guard let self, CodeAgentKind.current == .antigravity, let text else { return }
            var list: [OpenCodeClient.Model] = [
                .init(modelID: "default", providerID: "antigravity", name: "Default (from your settings)", contextLimit: 1_000_000),
            ]
            for rawLine in text.components(separatedBy: .newlines) {
                // Strip any carriage-return spinner prefix.
                let line = (rawLine.components(separatedBy: "\r").last ?? rawLine)
                    .trimmingCharacters(in: .whitespaces)
                guard !line.isEmpty, !line.hasPrefix("Fetching") else { continue }
                let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" })
                guard parts.count == 2 else { continue }
                let slug = String(parts[0]).trimmingCharacters(in: .whitespaces)
                let name = String(parts[1]).trimmingCharacters(in: .whitespaces)
                guard !slug.isEmpty, !name.isEmpty, !slug.contains(" ") else { continue }
                if !list.contains(where: { $0.modelID == slug }) {
                    list.append(.init(modelID: slug, providerID: "antigravity", name: name, contextLimit: 1_000_000))
                }
            }
            if list.count > 1 { self.store.models = list }
        }
    }

    func loadAgents() {
        Self.runCLI(["agents"], cwd: store.project) { [weak self] text in
            guard let self, CodeAgentKind.current == .antigravity else { return }
            var out: [OpenCodeClient.Agent] = [
                .init(id: "default", name: "Antigravity", description: "Antigravity's main agent"),
            ]
            if let text {
                for rawLine in text.components(separatedBy: .newlines) {
                    let line = rawLine.trimmingCharacters(in: .whitespaces)
                    if line.isEmpty || line.lowercased().hasPrefix("available agents") || line.lowercased().hasPrefix("no ") { continue }
                    let name = line.split(separator: " ").first.map(String.init) ?? line
                    if !name.isEmpty && !out.contains(where: { $0.id == name }) {
                        out.append(.init(id: name, name: name, description: "Antigravity custom agent"))
                    }
                }
            }
            self.store.agents = out
        }
    }

    func refreshUsage() {
        Self.runCLI(["usage", "--json"]) { [weak self] text in
            guard let self, CodeAgentKind.current == .antigravity, let text,
                  let data = text.data(using: .utf8),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let cmd = root["command"] as? [String: Any],
                  let cmdData = cmd["data"] as? [String: Any],
                  let groups = cmdData["groups"] as? [[String: Any]] else { return }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            let plain = ISO8601DateFormatter()
            var list: [OpenCodeClient.UsageLimit] = []
            for g in groups {
                for b in (g["buckets"] as? [[String: Any]]) ?? [] {
                    guard let id = b["id"] as? String else { continue }
                    let remaining = (b["remaining_fraction"] as? Double) ?? 1.0
                    let used = max(0, min(1, 1.0 - remaining))
                    let reset = (b["reset_time"] as? String).flatMap { s -> Date? in
                        guard !s.isEmpty else { return nil }
                        return plain.date(from: s.replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)) ?? iso.date(from: s)
                    }
                    list.append(.init(id: id, utilization: used, resetsAt: reset?.timeIntervalSince1970 ?? 0, status: "allowed"))
                }
            }
            if !list.isEmpty {
                self.store.usageLimits = list
                self.store.usageUpdated = Date()
            }
        }
    }

    // MARK: - Sessions & Projects (read from ~/.gemini/antigravity-cli/conversation_summaries.db)

    private var hidden: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "agyHiddenSessions") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "agyHiddenSessions") }
    }

    static func transcriptURL(for sid: String) -> URL {
        dataDir.appendingPathComponent("brain").appendingPathComponent(sid)
            .appendingPathComponent(".system_generated/logs/transcript.jsonl")
    }

    private static func parseWorkspacePaths(_ json: String) -> [String] {
        guard let data = json.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [String] else { return [] }
        return arr.compactMap { uri in
            if uri.hasPrefix("file://"), let u = URL(string: uri) { return u.path }
            return uri.isEmpty ? nil : uri
        }
    }

    private static func parseSQLiteDate(_ s: String) -> Date {
        let trimmed = s.replacingOccurrences(of: " ", with: "T")
            .replacingOccurrences(of: #"\.\d+"#, with: "", options: .regularExpression)
        let iso = ISO8601DateFormatter()
        return iso.date(from: trimmed) ?? .distantPast
    }

    func loadProjects() {
        let dbPath = Self.dataDir.appendingPathComponent("conversation_summaries.db").path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var found: [String] = []
            var seen = Set<String>()
            var db: OpaquePointer?
            if sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db {
                defer { sqlite3_close(db) }
                let sql = "SELECT workspace_uris FROM conversation_summaries WHERE non_top_level = 0 AND workspace_uris != '' ORDER BY last_modified_time DESC LIMIT 100"
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        if let c = sqlite3_column_text(stmt, 0) {
                            for path in Self.parseWorkspacePaths(String(cString: c)) {
                                if FileManager.default.fileExists(atPath: path), seen.insert(path).inserted {
                                    found.append(path)
                                }
                            }
                        }
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self, CodeAgentKind.current == .antigravity else { return }
                var list = found
                if !list.contains(self.store.project) { list.insert(self.store.project, at: 0) }
                self.store.projects = Array(list.prefix(30))
            }
        }
    }

    func loadSessions() {
        let dir = store.project
        let normDir = URL(fileURLWithPath: dir).standardizedFileURL.path
        let hiddenIDs = hidden
        let dbPath = Self.dataDir.appendingPathComponent("conversation_summaries.db").path
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var list: [OpenCodeClient.Session] = []
            var db: OpaquePointer?
            if sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db {
                defer { sqlite3_close(db) }
                let sql = """
                    SELECT conversation_id, title, preview, last_modified_time, workspace_uris, app_data_dir
                    FROM conversation_summaries
                    WHERE non_top_level = 0
                    ORDER BY last_modified_time DESC
                    LIMIT 200
                    """
                var stmt: OpaquePointer?
                if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt {
                    defer { sqlite3_finalize(stmt) }
                    while sqlite3_step(stmt) == SQLITE_ROW {
                        guard let idC = sqlite3_column_text(stmt, 0) else { continue }
                        let id = String(cString: idC)
                        if hiddenIDs.contains(id) { continue }
                        let appDir = sqlite3_column_text(stmt, 5).map { String(cString: $0) } ?? ""
                        if !appDir.isEmpty && appDir != "antigravity-cli" { continue }
                        let wsRaw = sqlite3_column_text(stmt, 4).map { String(cString: $0) } ?? ""
                        let paths = Self.parseWorkspacePaths(wsRaw).map { URL(fileURLWithPath: $0).standardizedFileURL.path }
                        guard paths.contains(normDir) else { continue }
                        let rawTitle = sqlite3_column_text(stmt, 1).map { String(cString: $0) } ?? ""
                        let rawPreview = sqlite3_column_text(stmt, 2).map { String(cString: $0) } ?? ""
                        let title = !rawTitle.isEmpty ? rawTitle : (!rawPreview.isEmpty ? rawPreview : "Session")
                        let modStr = sqlite3_column_text(stmt, 3).map { String(cString: $0) } ?? ""
                        let updated = Self.parseSQLiteDate(modStr).timeIntervalSince1970 * 1000
                        list.append(.init(id: id, title: String(title.prefix(80)), directory: dir, updated: updated, model: ""))
                    }
                }
            }
            DispatchQueue.main.async {
                guard let self, CodeAgentKind.current == .antigravity, self.store.project == dir else { return }
                let local = self.store.sessions.filter { s in self.procs[s.id] != nil && !list.contains { $0.id == s.id } }
                self.store.sessions = local + Array(list.prefix(60))
                if let c = self.store.currentID, !self.store.sessions.contains(where: { $0.id == c }) { self.store.currentID = nil }
                if self.store.currentID == nil && !self.store.drafting {
                    if let first = self.store.sessions.first { self.store.currentID = first.id } else { self.store.drafting = true }
                }
            }
        }
    }

    // MARK: - Watching & reading the open session's transcript

    private var watcher: DispatchSourceFileSystemObject?
    private var watchedID: String?
    private var watchReload: DispatchWorkItem?
    private var externalBusy: Set<String> = []

    struct Tail {
        var sid: String
        var offset: UInt64 = 0
        var parser = AgyTranscriptParser()
        var lastInput = 0
        var cacheRead = 0
        var lastOutput = 0
        var working = false
        var inTool = false
    }
    private var tail: Tail?
    private let tailQueue = DispatchQueue(label: "rynamic.agy.tail", qos: .userInitiated)

    private func watch(_ sid: String, _ f: URL) {
        guard watchedID != sid || watcher == nil else { return }
        unwatch()
        let fd = open(f.path, O_EVTONLY)
        guard fd >= 0 else { return }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: .main)
        src.setEventHandler { [weak self, weak src] in
            guard let self, let src else { return }
            if src.data.contains(.delete) || src.data.contains(.rename) { self.unwatch() }
            self.watchReload?.cancel()
            let w = DispatchWorkItem { [weak self] in
                guard let self, self.store.currentID == sid else { return }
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

    func loadMessages(_ sid: String) {
        let f = Self.transcriptURL(for: sid)
        if FileManager.default.fileExists(atPath: f.path) { watch(sid, f) } else if watchedID != sid { unwatch() }
        let previous = tail?.sid == sid ? tail : nil
        tailQueue.async { [weak self] in
            let t = Self.readTranscript(f, sid: sid, from: previous)
            let modified = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            DispatchQueue.main.async {
                guard let self, CodeAgentKind.current == .antigravity, self.store.currentID == sid else { return }
                if let cur = self.tail, cur.sid == sid, cur.offset > t.offset { return }
                self.tail = t
                self.setContext(input: t.lastInput, cacheRead: t.cacheRead, output: t.lastOutput)
                self.followExternal(sid, t, modified: modified)
                if self.procs[sid]?.busy == true { return }
                let items = Array(t.parser.items.suffix(200))
                if items != self.store.items { self.store.items = items }
                self.store.streaming = ""
            }
        }
    }

    private static func readTranscript(_ f: URL, sid: String, from previous: Tail?) -> Tail {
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
        guard let lastNL = data.lastIndex(of: 0x0A) else { return t }
        var chunk = data[data.startIndex...lastNL]
        t.offset += UInt64(chunk.count)
        if skipPartialFirst, let nl = chunk.firstIndex(of: 0x0A) { chunk = chunk[chunk.index(after: nl)...] }
        for line in chunk.split(separator: 0x0A) {
            guard let d = try? JSONSerialization.jsonObject(with: line) as? [String: Any] else { continue }
            t.parser.record(d)
            let type = d["type"] as? String ?? ""
            let status = d["status"] as? String ?? ""
            switch type {
            case "USER_INPUT":
                t.working = true; t.inTool = false
            case "PLANNER_RESPONSE":
                if let i = d["input_tokens"] as? Int, i > 0 { t.lastInput = i }
                if let c = d["cache_read_tokens"] as? Int { t.cacheRead = c }
                if let o = d["output_tokens"] as? Int { t.lastOutput = o }
                let hasTools = (d["tool_calls"] as? [[String: Any]])?.isEmpty == false
                if status != "DONE" { t.working = true; t.inTool = false }
                else if hasTools { t.working = true; t.inTool = true }
                else { t.working = false; t.inTool = false }
            case "GENERIC":
                t.working = true; t.inTool = status != "DONE"
            default:
                break
            }
        }
        return t
    }

    private func followExternal(_ sid: String, _ t: Tail, modified: Date) {
        if procs[sid]?.busy == true { return }
        let working = t.working && Date().timeIntervalSince(modified) < 600
        if working {
            if !store.busy.contains(sid) {
                store.busy.insert(sid); store.busySince[sid] = modified
                externalBusy.insert(sid)
            }
            guard externalBusy.contains(sid) else { return }
            store.activity[sid] = t.inTool ? (t.parser.lastActivity ?? "working") : "thinking"
            ActivityCenter.shared.openCodeChanged()
        } else if externalBusy.remove(sid) != nil {
            if t.working {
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
        var sessionKey: String
        var busy = false
        var lastUsed = Date()
        var liveItems: [OpenCodeClient.Item] = []
        var toolIndex: [String: Int] = [:]
        var streamingStep: Int?

        init(key: String) { self.sessionKey = key }

        func write(_ o: [String: Any]) {
            guard process.isRunning, let d = try? JSONSerialization.data(withJSONObject: o) else { return }
            lastUsed = Date()
            stdin.fileHandleForWriting.write(d + Data("\n".utf8))
        }

        func interrupt() {
            guard process.isRunning else { return }
            kill(process.processIdentifier, SIGINT)
        }

        func terminate() {
            if process.isRunning { process.terminate() }
        }
    }

    private var procs: [String: Proc] = [:]
    /// Temporary session IDs created in the UI before `agy` returns the real `conversation_id` in `init`.
    private var pending: [String: Bool] = [:]

    private func proc(for sid: String, resume: Bool) -> Proc? {
        if let p = procs[sid], p.process.isRunning { return p }
        guard let bin = Self.binaryPath else { return nil }
        var args = ["--input-format", "stream-json", "--output-format", "stream-json"]
        if resume { args += ["--conversation", sid] }
        let d = UserDefaults.standard
        if let m = d.string(forKey: "agyModel"), m != "default", !m.isEmpty { args += ["--model", m] }
        if let a = d.string(forKey: "agyAgent"), !a.isEmpty { args += ["--agent", a] }
        let mode = d.string(forKey: "agyMode") ?? "default"
        switch mode {
        case "auto", "accept-edits", "plan":
            args += ["--mode", mode]
        case "bypass":
            args += ["--dangerously-skip-permissions"]
        default:
            break
        }

        let p = Proc(key: sid)
        p.process.executableURL = URL(fileURLWithPath: bin)
        p.process.arguments = args
        p.process.currentDirectoryURL = URL(fileURLWithPath: store.project)
        p.process.environment = Self.cliEnvironment()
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
                    if let obj = try? JSONSerialization.jsonObject(with: line) as? [String: Any] {
                        self.handle(obj, p: p)
                    }
                }
            }
        }
        p.process.terminationHandler = { [weak self, weak p] proc in
            DispatchQueue.main.async {
                guard let self, let p else { return }
                p.stdout.fileHandleForReading.readabilityHandler = nil
                let key = p.sessionKey
                if self.procs[key] === p { self.procs[key] = nil }
                if p.busy {
                    let msg = proc.terminationStatus == 0 ? nil : "Antigravity stopped (exit \(proc.terminationStatus))"
                    self.finishTurn(key, ok: proc.terminationStatus == 0, error: msg)
                }
                Log.write("antigravity: process for \(key.prefix(8)) exited \(proc.terminationStatus)")
            }
        }
        do {
            try p.process.run()
        } catch {
            Log.write("antigravity: could not start (\(error.localizedDescription))")
            return nil
        }
        procs[sid] = p
        Log.write("antigravity: started \(resume ? "resume" : "new") session \(sid.prefix(8))")
        return p
    }

    // MARK: - Idle processes

    private var reaper: Timer?
    private func startReaper() {
        reaper?.invalidate()
        reaper = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self else { return }
            if let sid = self.store.currentID, self.externalBusy.contains(sid), let t = self.tail, t.sid == sid {
                let f = Self.transcriptURL(for: sid)
                let m = (try? f.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
                self.followExternal(sid, t, modified: m)
            }
            for (sid, p) in self.procs where !p.busy && Date().timeIntervalSince(p.lastUsed) > 600 {
                Log.write("antigravity: stopping idle session \(sid.prefix(8))")
                p.terminate()
            }
        }
    }

    // MARK: - Send / stop / settings

    func newSession() -> String {
        let id = "pending-\(UUID().uuidString.lowercased())"
        pending[id] = true
        let s = OpenCodeClient.Session(id: id, title: "New session", directory: store.project,
                                       updated: Date().timeIntervalSince1970 * 1000, model: "")
        store.sessions.insert(s, at: 0)
        store.drafting = false
        store.currentID = id
        setContext(input: 0, cacheRead: 0, output: 0)
        return id
    }

    func send(text: String, files: [OpenCodeClient.Attachment]) {
        let sid = store.currentID ?? newSession()
        let isNew = pending[sid] == true
        guard let p = proc(for: sid, resume: !isNew) else {
            store.items.append(.error(id: UUID().uuidString, text: "Could not start Antigravity CLI"))
            return
        }
        let localID = "local-\(UUID().uuidString)"
        if !files.isEmpty { store.sentFiles[localID] = files }
        store.items.append(.user(id: localID, text: text))
        if let i = store.sessions.firstIndex(where: { $0.id == sid }), store.sessions[i].title == "New session" {
            store.sessions[i].title = String(text.split(separator: "\n").first.map(String.init)?.prefix(80) ?? "Session")
        }
        // `agy --input-format stream-json` only accepts text blocks; pass file paths (and save pasted
        // data: images to a temp file so Antigravity can inspect them with read_file).
        var paths: [String] = []
        for f in files {
            if f.uri.hasPrefix("data:"), let comma = f.uri.firstIndex(of: ",") {
                let header = String(f.uri[f.uri.index(f.uri.startIndex, offsetBy: 5)..<comma])
                let ext = header.contains("jpeg") ? "jpg" : header.contains("webp") ? "webp" : "png"
                if let data = Data(base64Encoded: String(f.uri[f.uri.index(after: comma)...])) {
                    let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
                        .appendingPathComponent("rynamic-\(UUID().uuidString).\(ext)")
                    if (try? data.write(to: tmp)) != nil { paths.append(tmp.path) }
                }
            } else if let u = URL(string: f.uri), u.isFileURL {
                paths.append(u.path)
            }
        }
        var prompt = text
        if !paths.isEmpty {
            prompt += (prompt.isEmpty ? "" : "\n\n") + "Attached files:\n" + paths.map { "- \($0)" }.joined(separator: "\n")
        }
        p.write(["event": "user", "message": ["content": prompt.isEmpty ? "(see the attached file)" : prompt]])
        startTurn(p.sessionKey, p: p)
    }

    func interrupt() {
        guard let sid = store.currentID, let p = procs[sid] else { return }
        p.interrupt()
    }

    func setMode(_ mode: String) {
        UserDefaults.standard.set(mode, forKey: "agyMode")
        for (_, p) in procs where !p.busy { p.terminate() }
        Log.write("antigravity: mode \(mode)")
    }

    func setModel(_ m: OpenCodeClient.Model) {
        UserDefaults.standard.set(m.modelID, forKey: "agyModel")
        UserDefaults.standard.set(m.id, forKey: "ocLastModel")
        store.objectWillChange.send()
        if let sid = store.currentID, let p = procs[sid], !p.busy { p.terminate() }
    }

    func setAgent(_ a: OpenCodeClient.Agent) {
        UserDefaults.standard.set(a.id == "default" ? "" : a.id, forKey: "agyAgent")
        UserDefaults.standard.set(a.id, forKey: "ocLastAgent")
        store.objectWillChange.send()
        if let sid = store.currentID, let p = procs[sid], !p.busy { p.terminate() }
    }

    func deleteSession(_ id: String) {
        procs[id]?.terminate()
        procs[id] = nil
        pending[id] = nil
        var h = hidden; h.insert(id); hidden = h
        store.sessions.removeAll { $0.id == id }
    }

    // MARK: - Events

    private func startTurn(_ sid: String, p: Proc) {
        p.busy = true
        p.streamingStep = nil
        store.busy.insert(sid); store.busySince[sid] = Date(); store.activity[sid] = "thinking"
        store.streaming = ""
        ActivityCenter.shared.openCodeChanged()
    }

    private func finishTurn(_ sid: String, ok: Bool, error: String? = nil) {
        procs[sid]?.busy = false
        let wasBusy = store.busy.remove(sid) != nil
        store.activity[sid] = nil; store.busySince[sid] = nil
        if sid == store.currentID {
            if !store.streaming.isEmpty {
                store.items.append(.text(id: UUID().uuidString, text: store.streaming))
            }
            store.streaming = ""
            if let error { store.items.append(.error(id: UUID().uuidString, text: error)) }
        }
        if wasBusy, UserDefaults.standard.bool(forKey: "laOpenCode") {
            OpenCodeClient.play(ok ? "done" : "failed")
            let title = store.sessions.first { $0.id == sid }?.title ?? "Antigravity"
            ActivityCenter.shared.show(ActivityCenter.Flash(
                symbol: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                color: ok ? Color(hex: "#30D158") : Color(hex: "#FF453A"),
                title: ok ? "Done" : "Failed", detail: String(title.prefix(28)), motion: ok ? .fill : .beat), seconds: 4)
        }
        ActivityCenter.shared.openCodeChanged()
    }

    /// Rebind a newly created session from its temporary `pending-...` ID to the real `conversation_id`.
    private func rebindSession(from oldID: String, to realID: String, p: Proc) {
        guard oldID != realID, !realID.isEmpty else { return }
        pending[oldID] = nil
        procs.removeValue(forKey: oldID)
        p.sessionKey = realID
        procs[realID] = p
        if store.busy.remove(oldID) != nil { store.busy.insert(realID) }
        if let a = store.activity.removeValue(forKey: oldID) { store.activity[realID] = a }
        if let d = store.busySince.removeValue(forKey: oldID) { store.busySince[realID] = d }
        if let i = store.sessions.firstIndex(where: { $0.id == oldID }) {
            let old = store.sessions[i]
            store.sessions[i] = .init(id: realID, title: old.title, directory: old.directory,
                                      updated: old.updated, model: old.model, provider: old.provider,
                                      revert: old.revert, agent: old.agent)
        }
        if store.currentID == oldID {
            // Preserve live items across the ID swap (setting currentID normally clears items).
            let savedItems = store.items
            let savedStreaming = store.streaming
            let savedSubs = store.subagents
            let savedContext = store.context
            store.currentID = realID
            store.items = savedItems
            store.streaming = savedStreaming
            store.subagents = savedSubs
            store.context = savedContext
        }
    }

    private func handle(_ d: [String: Any], p: Proc) {
        let ev = d["event"] as? String ?? ""
        if p.busy { p.lastUsed = Date() }

        switch ev {
        case "init":
            if let realID = d["conversation_id"] as? String, !realID.isEmpty {
                rebindSession(from: p.sessionKey, to: realID, p: p)
            }

        case "step_update":
            guard let u = d["step_update"] as? [String: Any] else { return }
            if let realID = u["conversation_id"] as? String, !realID.isEmpty, pending[p.sessionKey] == true {
                rebindSession(from: p.sessionKey, to: realID, p: p)
            }
            let sid = p.sessionKey
            let isCurrent = sid == store.currentID
            let stepIndex = u["step_index"] as? Int ?? -1
            let state = u["state"] as? String ?? ""
            let stepType = u["step_type"] as? String ?? ""

            if let usage = u["usage"] as? [String: Any], isCurrent {
                let inp = usage["input_tokens"] as? Int ?? 0
                let cache = usage["cache_read_tokens"] as? Int ?? 0
                let out = usage["output_tokens"] as? Int ?? 0
                if inp > 0 || cache > 0 { setContext(input: inp, cacheRead: cache, output: out) }
            }

            switch stepType {
            case "agent_response":
                let delta = u["text_delta"] as? String ?? ""
                if !delta.isEmpty {
                    store.activity[sid] = "writing"
                    if isCurrent {
                        if p.streamingStep != stepIndex {
                            if !store.streaming.isEmpty {
                                store.items.append(.text(id: UUID().uuidString, text: store.streaming))
                                store.streaming = ""
                            }
                            p.streamingStep = stepIndex
                        }
                        store.streaming += delta
                    }
                } else if state == "ACTIVE" {
                    store.activity[sid] = "thinking"
                }
                if state == "DONE", isCurrent, !store.streaming.isEmpty {
                    let final = store.streaming.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !final.isEmpty {
                        store.items.append(.text(id: "agy-\(stepIndex)-\(final.count)", text: final))
                    }
                    store.streaming = ""
                    p.streamingStep = nil
                }

            case "tool":
                let rawName = (u["tool_name"] as? String)
                    ?? ((u["tool_info"] as? [String: Any])?["name"] as? String) ?? "tool"
                let normName = Self.normalizeToolName(rawName)
                let info = u["tool_info"] as? [String: Any] ?? [:]
                let params = info["parameters"] as? [String: Any] ?? [:]
                let summary = Self.toolSummary(rawName, params)
                let hasErr = info["error"] != nil
                let status = state == "DONE" ? (hasErr ? "error" : "completed") : "running"
                let (a, r, diff) = Self.toolDiff(rawName, params)
                let itemID = "agy-tool-\(stepIndex)"

                if status == "running" {
                    store.activity[sid] = summary.isEmpty ? normName : "\(normName) \(summary)"
                }

                // Flush any streamed text before inserting a tool row so chronology holds.
                if isCurrent, !store.streaming.isEmpty {
                    let text = store.streaming.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { store.items.append(.text(id: UUID().uuidString, text: text)) }
                    store.streaming = ""
                    p.streamingStep = nil
                }

                let item = OpenCodeClient.Item.tool(id: itemID, name: normName, summary: summary, status: status,
                                                    added: a, removed: r, diff: diff)
                if let idx = p.toolIndex[itemID], idx < p.liveItems.count {
                    p.liveItems[idx] = item
                } else {
                    p.toolIndex[itemID] = p.liveItems.count
                    p.liveItems.append(item)
                }

                if let subInfo = u["subagent_info"] as? [String: Any],
                   let subs = subInfo["subagents"] as? [[String: Any]], let first = subs.first {
                    let role = (first["role"] as? String) ?? (first["type_name"] as? String) ?? "subagent"
                    var sub = store.subagents[itemID] ?? OpenCodeClient.Subagent(
                        agent: role, description: summary, prompt: (params["Prompt"] as? String) ?? "", status: status)
                    sub.status = status
                    sub.agentID = first["conversation_id"] as? String
                    if isCurrent { store.subagents[itemID] = sub }
                    if status == "running" { store.activity[sid] = "agent \(role)" }
                }

                if isCurrent { mergeLiveItem(item) }

            default:
                break
            }

        case "result":
            let r = d["result"] as? [String: Any] ?? [:]
            let sid = p.sessionKey
            let isCurrent = sid == store.currentID
            let status = r["status"] as? String ?? "SUCCESS"
            let ok = status == "SUCCESS"
            if isCurrent, let usage = r["usage"] as? [String: Any] {
                let inp = usage["input_tokens"] as? Int ?? 0
                let cache = usage["cache_read_tokens"] as? Int ?? 0
                let out = usage["output_tokens"] as? Int ?? 0
                if inp > 0 || cache > 0 { setContext(input: inp, cacheRead: cache, output: out) }
            }
            // If no streaming text arrived (very short reply in a single result), show `response`.
            if isCurrent, ok, store.streaming.isEmpty, let resp = r["response"] as? String {
                let trimmed = resp.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty, !store.items.contains(where: { if case .text(_, let t) = $0 { return t == trimmed }; return false }) {
                    store.items.append(.text(id: UUID().uuidString, text: trimmed))
                }
            }
            let err: String? = ok ? nil : ((r["error"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Antigravity ended (\(status.lowercased()))")
            finishTurn(sid, ok: ok, error: err)
            loadSessionsSoon()

        default:
            break
        }
    }

    private func mergeLiveItem(_ item: OpenCodeClient.Item) {
        if let i = store.items.firstIndex(where: { $0.id == item.id }) {
            store.items[i] = item
        } else {
            store.items.append(item)
        }
    }

    func setContext(input: Int, cacheRead: Int, output: Int) {
        var u = OpenCodeClient.ContextUsage()
        u.used = input + cacheRead + output
        u.limit = 1_000_000
        u.total = u.used
        u.cacheRead = cacheRead
        u.lastInput = input
        store.context = u
    }

    private var reloadWork: DispatchWorkItem?
    private func loadSessionsSoon() {
        reloadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.loadSessions() }
        reloadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: w)
    }

    // MARK: - Tool normalization (maps Antigravity tool names -> OCActivity categories)

    static func normalizeToolName(_ raw: String) -> String {
        switch raw.lowercased() {
        case "run_command", "send_command_input", "command_status": return "bash"
        case "read_file", "view_file", "view_file_outline", "view_code_item": return "read"
        case "edit_file", "replace_file_content", "multi_replace_file_content", "sed_file", "notebook_edit": return "edit"
        case "write_file", "write_to_file": return "write"
        case "grep_search": return "grep"
        case "find_by_name": return "glob"
        case "list_dir": return "list"
        case "search_web": return "websearch"
        case "read_url_content", "open_browser_url", "read_browser_page": return "webfetch"
        case "invoke_subagent", "browser_subagent": return "agent"
        default: return raw.lowercased()
        }
    }

    static func toolSummary(_ name: String, _ params: [String: Any]) -> String {
        for k in ["Path", "TargetFile", "AbsolutePath", "file_path", "DirectoryPath", "SearchPath"] {
            if let p = params[k] as? String, !p.isEmpty { return (p as NSString).lastPathComponent }
        }
        if let c = (params["CommandLine"] as? String) ?? (params["command"] as? String), !c.isEmpty {
            return String((c.components(separatedBy: "\n").first ?? c).prefix(60))
        }
        for k in ["toolSummary", "Query", "query", "Pattern", "Role", "Url", "Description", "Prompt"] {
            if let s = params[k] as? String, !s.isEmpty { return String(s.prefix(60)) }
        }
        return ""
    }

    static func toolDiff(_ name: String, _ params: [String: Any]) -> (Int, Int, [String]) {
        let lower = name.lowercased()
        if lower == "edit_file" || lower == "replace_file_content" {
            let old = (params["Target"] as? String) ?? (params["TargetContent"] as? String)
            let new = (params["Replacement"] as? String) ?? (params["ReplacementContent"] as? String)
            if let old, let new {
                let o = old.components(separatedBy: "\n"), n = new.components(separatedBy: "\n")
                return (n.count, o.count, o.prefix(6).map { "- " + $0 } + n.prefix(8).map { "+ " + $0 })
            }
        }
        if (lower == "write_file" || lower == "write_to_file"),
           let c = (params["Content"] as? String) ?? (params["CodeContent"] as? String) {
            let n = c.components(separatedBy: "\n")
            return (n.count, 0, n.prefix(10).map { "+ " + $0 })
        }
        return (0, 0, [])
    }
}

/// Parses Antigravity's on-disk `transcript.jsonl` records into Code tab items.
struct AgyTranscriptParser {
    private(set) var items: [OpenCodeClient.Item] = []
    private(set) var lastActivity: String?
    private var pendingToolIndices: [Int] = []

    mutating func record(_ d: [String: Any]) {
        let type = d["type"] as? String ?? ""
        let step = d["step_index"] as? Int ?? items.count
        switch type {
        case "USER_INPUT":
            guard let raw = d["content"] as? String else { return }
            let text = Self.extractUserRequest(raw)
            guard !text.isEmpty else { return }
            let id = "agy-u-\(step)"
            if !items.contains(where: { $0.id == id }) {
                items.append(.user(id: id, text: text))
            }

        case "PLANNER_RESPONSE":
            if let content = d["content"] as? String {
                let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    let id = "agy-a-\(step)"
                    if !items.contains(where: { $0.id == id }) {
                        items.append(.text(id: id, text: trimmed))
                    }
                }
            }
            if let calls = d["tool_calls"] as? [[String: Any]] {
                for (i, c) in calls.enumerated() {
                    let rawName = c["name"] as? String ?? "tool"
                    let normName = AntigravityBackend.normalizeToolName(rawName)
                    let rawArgs = c["args"] as? [String: Any] ?? [:]
                    let cleanArgs = Self.unquoteArgs(rawArgs)
                    let summary = AntigravityBackend.toolSummary(rawName, cleanArgs)
                    let (a, r, diff) = AntigravityBackend.toolDiff(rawName, cleanArgs)
                    lastActivity = summary.isEmpty ? normName : "\(normName) \(summary)"
                    let id = "agy-t-\(step)-\(i)"
                    if !items.contains(where: { $0.id == id }) {
                        pendingToolIndices.append(items.count)
                        items.append(.tool(id: id, name: normName, summary: summary, status: "running",
                                           added: a, removed: r, diff: diff))
                    }
                }
            }

        case "GENERIC":
            let failed = (d["exit_code"] as? Int ?? 0) != 0 || (d["status"] as? String) == "ERROR"
            if !pendingToolIndices.isEmpty {
                let idx = pendingToolIndices.removeFirst()
                if idx < items.count, case .tool(let id, let name, let summary, _, let a, let r, let diff) = items[idx] {
                    items[idx] = .tool(id: id, name: name, summary: summary, status: failed ? "error" : "completed",
                                       added: a, removed: r, diff: diff)
                }
            }

        default:
            break
        }
    }

    private static func extractUserRequest(_ raw: String) -> String {
        if let start = raw.range(of: "<USER_REQUEST>"), let end = raw.range(of: "</USER_REQUEST>") {
            return String(raw[start.upperBound..<end.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return raw.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func unquoteArgs(_ args: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in args {
            if let s = v as? String, s.count >= 2, s.hasPrefix("\""), s.hasSuffix("\"") {
                out[k] = String(s.dropFirst().dropLast())
            } else {
                out[k] = v
            }
        }
        return out
    }
}

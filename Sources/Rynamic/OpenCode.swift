import AppKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

/// Client for the local OpenCode server (v2 HTTP API + SSE event stream).
/// Finds the background service with `opencode service status`, signs in with the password
/// from ~/.config/opencode/service.json (basic auth, user "opencode").
final class OpenCodeClient: ObservableObject {
    static let shared = OpenCodeClient()

    struct Session: Identifiable, Equatable {
        let id: String
        var title: String
        var directory: String
        var updated: Double
        var model: String
        var provider: String = ""
        /// Staged revert: this user message and everything after it are undone (until committed).
        var revert: String? = nil
        var agent: String = ""
    }

    struct Permission: Identifiable, Equatable {
        let id: String
        let sessionID: String
        let action: String
        let resources: [String]
        let message: String
    }

    /// A question / form the agent is waiting on (the "question" tool and MCP elicitations).
    struct Form: Identifiable, Equatable {
        struct Option: Equatable { let value: String, label: String, description: String }
        struct Field: Equatable, Identifiable {
            var id: String { key }
            let key: String, type: String, title: String, description: String
            let options: [Option]
            let custom: Bool, required: Bool, hidden: Bool
            let url: String
            let defaultValue: Any?
            static func == (a: Field, b: Field) -> Bool { a.key == b.key && a.type == b.type && a.title == b.title }
        }
        let id: String
        let sessionID: String
        let title: String
        let isQuestion: Bool
        let fields: [Field]
    }

    struct Model: Identifiable, Hashable {
        var id: String { providerID + "/" + modelID }
        let modelID: String
        let providerID: String
        let name: String
        var contextLimit = 0
    }

    /// How full the current session's context is (GET …/context/usage).
    struct ContextUsage: Equatable {
        struct Bucket: Equatable, Identifiable { let id: String; let tokens: Int; let count: Int }
        var used = 0
        var limit = 0
        var total = 0
        var compactions = 0
        var buckets: [Bucket] = []
        var cacheRead = 0
        var lastInput = 0
        var fraction: Double { limit > 0 ? min(1, Double(used) / Double(limit)) : 0 }
    }

    /// A subagent started by a tool call (OpenCode "subagent"/"task", Claude Code "Agent"/"Task"),
    /// keyed by that tool call's item id.
    struct Subagent: Equatable {
        var agent: String
        var description: String
        var prompt: String
        var status: String              // running / completed / error
        var activity: String?           // what it's doing right now
        var items: [Item] = []
        var result: String?
        var toolUses = 0
        var tokens = 0
        var durationMs = 0
        var childSession: String?       // OpenCode: the child session
        var agentID: String?            // Claude Code: its transcript (subagents/agent-<id>.jsonl)
    }

    static func isSubagentTool(_ name: String) -> Bool {
        ["subagent", "task", "agent"].contains(name.lowercased())
    }

    enum Item: Identifiable, Equatable {
        case user(id: String, text: String)
        case text(id: String, text: String)
        case tool(id: String, name: String, summary: String, status: String, added: Int, removed: Int, diff: [String])
        case error(id: String, text: String)

        var id: String {
            switch self {
            case .user(let id, _), .text(let id, _), .error(let id, _): return id
            case .tool(let id, _, _, _, _, _, _): return id
            }
        }
    }

    enum ConnState: Equatable { case connecting, connected, offline(String) }

    @Published var state: ConnState = .connecting
    @Published var sessions: [Session] = []
    @Published var currentID: String? {
        didSet {
            guard currentID != oldValue else { return }
            UserDefaults.standard.set(currentID, forKey: sessionDefaultsKey)
            items = []; streaming = ""; context = nil; subagents = [:]
            if currentID != nil { drafting = false; loadMessages(); loadContext() }
        }
    }
    @Published var items: [Item] = []
    /// Assistant text still streaming in for the current session.
    @Published var streaming = ""
    @Published var busy: Set<String> = []
    /// What the agent is doing right now, per session ("edit Notch.swift").
    @Published var activity: [String: String] = [:]
    @Published var busySince: [String: Date] = [:]
    @Published var permissions: [Permission] = []
    @Published var forms: [Form] = []
    @Published var models: [Model] = []
    @Published var project: String = UserDefaults.standard.string(forKey: "ocProject")
        ?? FileManager.default.homeDirectoryForCurrentUser.path {
        didSet {
            guard project != oldValue else { return }
            UserDefaults.standard.set(project, forKey: "ocProject")
            drafting = false
            currentID = nil
            sessions = []
            loadSessions()
            if !projects.contains(project) { projects.insert(project, at: 0) }
        }
    }
    @Published var draft = ""
    /// A compaction was asked for and hasn't finished yet.
    @Published var compactPending = false
    /// Files and images attached to the next prompt.
    @Published var attachments: [Attachment] = []
    /// Attachments sent with each user message, by item id, so they can be looked at again.
    @Published var sentFiles: [String: [Attachment]] = [:]

    struct Attachment: Identifiable, Equatable {
        let id = UUID()
        let name: String
        /// file:// for files on this Mac (the server runs here too), data: for pasted images.
        let uri: String
        let thumbnail: NSImage?
    }
    /// "New session": nothing selected yet; the session is created with the first message (like the web app).
    @Published var drafting = false
    @Published var context: ContextUsage?
    enum PickerKind { case model, agent, theme, project, session, context }
    /// The island shows a picker (model / agent) in place of the transcript.
    @Published var picker: PickerKind?

    struct Agent: Identifiable, Hashable { let id: String; let name: String; let description: String }
    struct Command: Identifiable, Hashable { var id: String { name }; let name: String; let description: String; let builtin: Bool }
    @Published var agents: [Agent] = []
    @Published var commands: [Command] = []
    /// Highlighted row in the "/" command list.
    @Published var slashIndex = 0

    static let builtinCommands: [Command] = [
        .init(name: "new", description: "Start a new session", builtin: true),
        .init(name: "sessions", description: "Switch session", builtin: true),
        .init(name: "context", description: "Show context usage", builtin: true),
        .init(name: "model", description: "Switch model", builtin: true),
        .init(name: "agent", description: "Switch agent", builtin: true),
        .init(name: "undo", description: "Revert the last message and its file changes", builtin: true),
        .init(name: "redo", description: "Bring back what was reverted", builtin: true),
        .init(name: "compact", description: "Summarize the session to free up context", builtin: true),
        .init(name: "stop", description: "Stop the agent", builtin: true),
        .init(name: "project", description: "Open another project folder", builtin: true),
        .init(name: "theme", description: "Code block color theme (Monokai, Dracula…)", builtin: true),
        .init(name: "web", description: "Open OpenCode web in the browser", builtin: true),
        .init(name: "delete", description: "Delete this session", builtin: true),
    ]

    /// "/" typed at the start of the prompt (before any space): matching commands.
    var slashMatches: [Command]? {
        guard draft.hasPrefix("/"), !draft.contains(" "), !draft.contains("\n") else { return nil }
        let q = draft.dropFirst().lowercased()
        let all = Self.builtinCommands + commands
        if q.isEmpty { return all }
        let starts = all.filter { $0.name.lowercased().hasPrefix(q) }
        let contains = all.filter { !$0.name.lowercased().hasPrefix(q) && ($0.name + " " + $0.description).lowercased().contains(q) }
        return starts + contains
    }

    var currentAgentName: String {
        if isClaude {
            let a = UserDefaults.standard.string(forKey: "claudeAgent") ?? ""
            return a.isEmpty ? "claude" : a
        }
        if isAntigravity {
            let a = UserDefaults.standard.string(forKey: "agyAgent") ?? ""
            return a.isEmpty ? "antigravity" : a
        }
        guard let a = current?.agent ?? UserDefaults.standard.string(forKey: "ocLastAgent"), !a.isEmpty else { return "agent" }
        return agents.first { $0.id == a }?.name ?? a
    }

    /// Display name of the current session's model ("model" when unknown).
    var currentModelName: String {
        if isClaude {
            let m = UserDefaults.standard.string(forKey: "claudeModel") ?? "default"
            return (models.first { $0.modelID == m } ?? ClaudeCodeBackend.models.first { $0.modelID == m })?.name ?? m
        }
        if isAntigravity {
            let m = UserDefaults.standard.string(forKey: "agyModel") ?? "default"
            return (models.first { $0.modelID == m } ?? AntigravityBackend.fallbackModels.first { $0.modelID == m })?.name ?? m
        }
        guard let c = current, !c.model.isEmpty else { return lastModel?.name ?? "model" }
        return models.first { $0.modelID == c.model && (c.provider.isEmpty || $0.providerID == c.provider) }?.name ?? c.model
    }

    /// Model picked most recently (used for new sessions).
    var lastModel: Model? {
        guard let id = UserDefaults.standard.string(forKey: "ocLastModel") else { return nil }
        return models.first { $0.id == id }
    }
    var currentModelID: String? {
        if isClaude { return "claude/" + (UserDefaults.standard.string(forKey: "claudeModel") ?? "default") }
        if isAntigravity { return "antigravity/" + (UserDefaults.standard.string(forKey: "agyModel") ?? "default") }
        if let c = current, !c.model.isEmpty {
            return models.first { $0.modelID == c.model && (c.provider.isEmpty || $0.providerID == c.provider) }?.id
        }
        return lastModel?.id
    }
    var currentAgentID: String? {
        if isClaude { let a = UserDefaults.standard.string(forKey: "claudeAgent") ?? ""; return a.isEmpty ? "default" : a }
        if isAntigravity { let a = UserDefaults.standard.string(forKey: "agyAgent") ?? ""; return a.isEmpty ? "default" : a }
        return current?.agent ?? UserDefaults.standard.string(forKey: "ocLastAgent") }
    /// The composer has focus (the island stays open and takes keyboard input).
    @Published var composerFocused = false
    /// Claude plan usage windows (5-hour, weekly), from Claude Code's rate_limit_event.
    struct UsageLimit: Codable, Identifiable, Equatable {
        var id: String              // five_hour, seven_day, …
        var utilization: Double     // 0…1
        var resetsAt: Double        // unix seconds
        var status: String
        var title: String {
            switch id {
            case "five_hour": return "5-hour limit"
            case "seven_day": return "Weekly limit"
            case "seven_day_opus": return "Weekly (Opus)"
            case "seven_day_sonnet": return "Weekly (Sonnet)"
            case "gemini-5h": return "Gemini 5-hour"
            case "gemini-weekly": return "Gemini Weekly"
            case "3p-5h": return "Claude/GPT 5-hour"
            case "3p-weekly": return "Claude/GPT Weekly"
            default: return id.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ").capitalized
            }
        }
    }
    @Published var usageLimits: [UsageLimit] = {
        guard let d = UserDefaults.standard.data(forKey: "claudeUsageLimits") else { return [] }
        return (try? JSONDecoder().decode([UsageLimit].self, from: d)) ?? []
    }() {
        didSet { if let d = try? JSONEncoder().encode(usageLimits) { UserDefaults.standard.set(d, forKey: "claudeUsageLimits") } }
    }
    @Published var usageUpdated: Date? = UserDefaults.standard.object(forKey: "claudeUsageUpdated") as? Date {
        didSet { UserDefaults.standard.set(usageUpdated, forKey: "claudeUsageUpdated") }
    }

    /// Subagents of the open session, by the item id of the tool call that started them.
    @Published var subagents: [String: Subagent] = [:]

    /// Called when the agent needs the user (permission request) so the island can open.
    var onAttention: (() -> Void)?

    private var base: URL?
    private var auth = ""
    /// Alternative backends for the Code tab ("codeAgent" setting).
    lazy var claude = ClaudeCodeBackend(store: self)
    lazy var antigravity = AntigravityBackend(store: self)
    var isClaude: Bool { CodeAgentKind.current == .claude }
    var isAntigravity: Bool { CodeAgentKind.current == .antigravity }
    var sessionDefaultsKey: String {
        switch CodeAgentKind.current {
        case .opencode: return "ocSession"
        case .claude: return "claudeSession"
        case .antigravity: return "agySession"
        }
    }
    private var startedKind: CodeAgentKind?
    private var stream: Task<Void, Never>?
    private var reloadWork: DispatchWorkItem?
    private var started = false

    /// The Code tab is opt-in (Settings → Code): with it off, Rynamic never talks to the coding agent.
    var enabled: Bool {
        guard UserDefaults.standard.bool(forKey: "tabCode") else { return false }
        switch CodeAgentKind.current {
        case .opencode: return OpenCodeSetup.binaryPath != nil
        case .claude: return ClaudeCodeBackend.binaryPath != nil
        case .antigravity: return AntigravityBackend.binaryPath != nil
        }
    }
    private var enableWatch: NSObjectProtocol?
    var current: Session? { sessions.first { $0.id == currentID } }

    /// Messages shown: everything before a staged revert.
    var visibleItems: [Item] {
        guard let r = current?.revert, let i = items.firstIndex(where: { $0.id == r }) else { return items }
        return Array(items[..<i])
    }
    /// How many user messages a staged revert hides.
    var revertedCount: Int {
        guard let r = current?.revert, let i = items.firstIndex(where: { $0.id == r }) else { return 0 }
        return items[i...].filter { if case .user = $0 { return true } else { return false } }.count
    }

    private func setRevert(_ sid: String, _ messageID: String?) {
        if let i = sessions.firstIndex(where: { $0.id == sid }) { sessions[i].revert = messageID }
    }
    /// The agent is waiting on the user (permission or question).
    var needsYou: Bool { !permissions.isEmpty || !forms.isEmpty }
    var currentBusy: Bool { currentID.map { busy.contains($0) } ?? false }
    /// Busy session shown in the idle pill (the current one first).
    var pillSession: String? {
        if let c = currentID, busy.contains(c) { return c }
        return busy.first
    }

    // MARK: - Start / connect

    func start() {
        if enableWatch == nil {
            // Turning the Code tab on / off in Settings connects or disconnects.
            enableWatch = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
                guard let self else { return }
                if self.started, let k = self.startedKind, k != CodeAgentKind.current {
                    // Switched between OpenCode and Claude Code: start over with the other one.
                    self.started = false
                    self.disconnect("Switching agent")
                    self.sessions = []; self.items = []; self.streaming = ""; self.context = nil
                    self.permissions = []; self.forms = []; self.models = []; self.agents = []; self.commands = []
                    self.usageLimits = []; self.usageUpdated = nil
                    self.currentID = nil; self.drafting = false
                }
                if self.enabled && !self.started { self.start() }
                else if !self.enabled && self.started { self.started = false; self.disconnect("Code tab is off") }
            }
        }
        guard !started, enabled else { return }
        started = true
        startedKind = CodeAgentKind.current
        currentID = UserDefaults.standard.string(forKey: sessionDefaultsKey)
        connect()
    }

    private func connect() {
        // Demo mode never talks to the real server: it shows sample sessions instead.
        if DemoMode.isOn { demoSample(); return }
        if isClaude { claude.start(); return }
        if isAntigravity { antigravity.start(); return }
        state = .connecting
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let self else { return }
            guard let pw = Self.readPassword() else {
                DispatchQueue.main.async { self.fail("OpenCode not found (no service.json)") }
                return
            }
            var url = Self.serviceURL()
            // Start the server unless the user stopped it in Settings.
            if url == nil && !UserDefaults.standard.bool(forKey: "ocServerOff") {
                _ = Self.run(["service", "start"])
                Thread.sleep(forTimeInterval: 1.5)
                url = Self.serviceURL()
            }
            DispatchQueue.main.async {
                guard let url else {
                    self.fail(UserDefaults.standard.bool(forKey: "ocServerOff")
                              ? "OpenCode server is stopped" : "OpenCode server is not running")
                    return
                }
                self.base = url
                self.auth = "Basic " + Data("opencode:\(pw)".utf8).base64EncodedString()
                self.state = .connected
                Log.write("opencode: connected \(url.absoluteString)")
                self.loadSessions()
                self.loadPermissions()
                self.loadForms()
                self.loadActive()
                self.loadModels()
                self.loadAgents()
                self.loadCommands()
                if self.currentID != nil { self.loadMessages(); self.loadContext() }
                self.openStream()
            }
        }
    }

    /// Close the connection without retrying (server stopped, or Code tab turned off).
    func disconnect(_ why: String) {
        claude.stop()
        antigravity.stop()
        stream?.cancel(); stream = nil
        base = nil
        busy = []; activity = [:]; busySince = [:]
        state = .offline(why)
        Log.write("opencode: disconnected (\(why))")
    }

    private func fail(_ why: String) {
        state = .offline(why)
        Log.write("opencode: \(why)")
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            guard let self, self.enabled, !UserDefaults.standard.bool(forKey: "ocServerOff"),
                  case .offline = self.state else { return }
            self.connect()
        }
    }

    func retry() {
        guard enabled else { return }
        started = true
        connect()
    }

    private static var binary: String { OpenCodeSetup.binaryPath ?? "/opt/homebrew/bin/opencode" }

    private static func run(_ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: binary)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    /// `opencode service status` prints the server URL, e.g. http://0.0.0.0:49374.
    private static func serviceURL() -> URL? {
        guard let out = run(["service", "status"]),
              let r = out.range(of: #"https?://[^\s]+"#, options: .regularExpression) else { return nil }
        var s = String(out[r])
        s = s.replacingOccurrences(of: "0.0.0.0", with: "127.0.0.1")
        return URL(string: s)
    }

    private static func readPassword() -> String? {
        let f = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/opencode/service.json")
        guard let d = try? Data(contentsOf: f),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return j["password"] as? String
    }

    // MARK: - HTTP

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: Any? = nil,
                         done: ((Any?) -> Void)? = nil) {
        guard let base else { done?(nil); return }
        var c = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { c.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var r = URLRequest(url: c.url!)
        r.httpMethod = method
        r.setValue(auth, forHTTPHeaderField: "Authorization")
        if let body {
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try? JSONSerialization.data(withJSONObject: body)
        }
        URLSession.shared.dataTask(with: r) { data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let json = data.flatMap { try? JSONSerialization.jsonObject(with: $0) }
            if err != nil || code >= 400 {
                Log.write("opencode: \(method) \(path) -> \(code) \(err?.localizedDescription ?? "")")
            }
            DispatchQueue.main.async { done?(code < 400 ? json : nil) }
        }.resume()
    }

    private static func dataArray(_ j: Any?) -> [[String: Any]] {
        if let a = j as? [[String: Any]] { return a }
        return (j as? [String: Any])?["data"] as? [[String: Any]] ?? []
    }

    // MARK: - Loading

    func loadSessions() {
        if isClaude { claude.loadSessions(); return }
        if isAntigravity { antigravity.loadSessions(); return }
        let dir = project
        request("GET", "api/session", query: ["limit": "50", "directory": dir, "parentID": "null", "archived": "false"]) { [weak self] j in
            guard let self, self.project == dir else { return }
            self.sessions = Self.dataArray(j).compactMap(Self.parseSession)
            if let c = self.currentID, !self.sessions.contains(where: { $0.id == c }) { self.currentID = nil }
            if UserDefaults.standard.string(forKey: "ocLastModel") == nil, let s = self.sessions.first(where: { !$0.model.isEmpty }) {
                self.rememberChoice(s)
            }
            if self.currentID == nil && !self.drafting {
                if let first = self.sessions.first { self.currentID = first.id } else { self.drafting = true }
            }
        }
    }

    private static func parseSession(_ s: [String: Any]) -> Session? {
        guard let id = s["id"] as? String, s["parentID"] == nil else { return nil }
        let loc = (s["location"] as? [String: Any])?["directory"] as? String ?? ""
        let t = s["time"] as? [String: Any]
        let model = s["model"] as? [String: Any]
        return Session(id: id, title: (s["title"] as? String) ?? "New session", directory: loc,
                       updated: (t?["updated"] as? Double) ?? 0, model: model?["id"] as? String ?? "",
                       provider: model?["providerID"] as? String ?? "",
                       revert: (s["revert"] as? [String: Any])?["messageID"] as? String,
                       agent: s["agent"] as? String ?? "")
    }

    /// Recent project folders: from OpenCode's project list plus the current one.
    @Published var projects: [String] = []

    func loadProjects() {
        if isClaude {
            // Projects Claude Code has worked in (its folder names can't be turned back into paths,
            // so offer the recent OpenCode / Rynamic ones plus the current folder).
            if !projects.contains(project) { projects.insert(project, at: 0) }
            return
        }
        if isAntigravity { antigravity.loadProjects(); return }
        request("GET", "api/project") { [weak self] j in
            guard let self else { return }
            var list = Self.dataArray(j)
                .sorted { (($0["time"] as? [String: Any])?["active"] as? Double ?? 0) > (($1["time"] as? [String: Any])?["active"] as? Double ?? 0) }
                .compactMap { $0["canonical"] as? String }
            var seen = Set<String>()
            list = list.filter { FileManager.default.fileExists(atPath: $0) && seen.insert($0).inserted }
            // First run: start in the most recently used OpenCode project instead of the home folder.
            if UserDefaults.standard.string(forKey: "ocProject") == nil, let first = list.first { self.project = first }
            if !list.contains(self.project) { list.insert(self.project, at: 0) }
            self.projects = Array(list.prefix(30))
        }
    }

    func loadModels() {
        if isClaude { models = ClaudeCodeBackend.models; return }
        if isAntigravity { antigravity.loadModels(); return }
        request("GET", "api/model") { [weak self] j in
            let list = Self.dataArray(j).compactMap { m -> Model? in
                guard let id = (m["modelID"] as? String) ?? (m["id"] as? String), let p = m["providerID"] as? String,
                      (m["type"] as? String ?? "chat") == "chat" else { return nil }
                let limit = ((m["limit"] as? [String: Any])?["context"] as? Int) ?? 0
                return Model(modelID: id, providerID: p, name: (m["name"] as? String) ?? id, contextLimit: limit)
            }
            var seen = Set<String>()
            let unique = list.filter { seen.insert($0.id).inserted }
            if !unique.isEmpty { self?.models = unique }
            if self?.context?.limit == 0 { self?.loadContext() }
        }
    }

    func loadAgents() {
        if isClaude { agents = ClaudeCodeBackend.loadAgents(project: project); return }
        if isAntigravity { antigravity.loadAgents(); return }
        request("GET", "api/agent") { [weak self] j in
            let list = Self.dataArray(j).compactMap { a -> Agent? in
                guard let id = a["id"] as? String, (a["hidden"] as? Bool) != true,
                      (a["mode"] as? String ?? "primary") != "subagent" else { return nil }
                return Agent(id: id, name: (a["name"] as? String) ?? id, description: (a["description"] as? String) ?? "")
            }
            if !list.isEmpty { self?.agents = list }
        }
    }

    func loadCommands() {
        request("GET", "api/command") { [weak self] j in
            self?.commands = Self.dataArray(j).compactMap { c in
                guard let n = c["name"] as? String else { return nil }
                return Command(name: n, description: (c["description"] as? String) ?? "", builtin: false)
            }
        }
    }

    func setAgent(_ a: Agent) {
        if isClaude { claude.setAgent(a); return }
        if isAntigravity { antigravity.setAgent(a); return }
        UserDefaults.standard.set(a.id, forKey: "ocLastAgent")
        objectWillChange.send()
        guard let sid = currentID else { return }
        if let i = sessions.firstIndex(where: { $0.id == sid }) { sessions[i].agent = a.id }
        request("POST", "api/session/\(sid)/agent", body: ["agent": a.id])
    }

    /// Compact now. The server queues it ahead of the next model call; the transcript shows
    /// a "compact" row (from the session.compaction.* events) until the summary is in.
    func compact() {
        if isClaude { claude.send(text: "/compact", files: []); return }
        if isAntigravity {
            items.append(.error(id: UUID().uuidString, text: "Use `agy conversations compact` in Terminal to compact Antigravity sessions"))
            return
        }
        guard let sid = currentID else { return }
        compactPending = true
        items.append(.tool(id: "local-compact-\(UUID().uuidString)", name: "compact", summary: "Summarizing older messages…",
                           status: "running", added: 0, removed: 0, diff: []))
        request("POST", "api/session/\(sid)/compact", body: [String: Any]()) { [weak self] j in
            guard let self else { return }
            if j == nil {
                self.compactPending = false
                self.items.append(.error(id: UUID().uuidString, text: "Could not compact the session"))
            }
            self.scheduleReload()
        }
    }

    /// /undo: revert the last user message still shown.
    func undoLast() {
        for item in visibleItems.reversed() {
            if case .user(let id, let t) = item, id.hasPrefix("msg_") { revert(to: id, text: t); return }
        }
    }

    /// Run a "/" command. `text` is the whole prompt ("/agent zoro", "/review branch").
    func runSlash(_ text: String) {
        let body = text.dropFirst()
        let name = body.split(separator: " ", maxSplits: 1).first.map(String.init) ?? ""
        let args = body.split(separator: " ", maxSplits: 1).dropFirst().first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        draft = ""
        slashIndex = 0
        switch name.lowercased() {
        case "new": startDraft()
        case "model":
            if !args.isEmpty, let m = models.first(where: { ($0.name + " " + $0.modelID).lowercased().contains(args.lowercased()) }) {
                setModel(m)
            } else { picker = .model }
        case "agent":
            if !args.isEmpty, let a = agents.first(where: { $0.id.lowercased() == args.lowercased() || $0.name.lowercased() == args.lowercased() }) {
                setAgent(a)
            } else { picker = .agent }
        case "undo" where isClaude || isAntigravity, "redo" where isClaude || isAntigravity,
             "web" where isClaude || isAntigravity, "window" where isClaude || isAntigravity:
            items.append(.error(id: UUID().uuidString, text: "/\(name) works with OpenCode only"))
        case "undo": undoLast()
        case "redo": redo()
        case "compact": compact()
        case "stop": interrupt()
        case "project": picker = .project
        case "sessions": picker = .session
        case "context": loadContext(); picker = .context
        case "theme":
            if !args.isEmpty, let t = CodeTheme.all.first(where: { $0.name.lowercased().contains(args.lowercased()) || $0.id == args.lowercased() }) {
                UserDefaults.standard.set(t.id, forKey: "codeTheme")
            } else { picker = .theme }
        case "web", "window": openWeb()
        case "delete": if let sid = currentID { deleteSession(sid) }
        default:
            // Claude Code and Antigravity run their own slash commands/skills from the prompt.
            if isClaude { claude.send(text: text, files: []); return }
            if isAntigravity { antigravity.send(text: text, files: []); return }
            guard commands.contains(where: { $0.name == name }) else {
                items.append(.error(id: UUID().uuidString, text: "Unknown command /\(name)")); return
            }
            let go: (String) -> Void = { [weak self] sid in
                self?.items.append(.user(id: "local-\(UUID().uuidString)", text: text))
                self?.request("POST", "api/session/\(sid)/command", body: ["name": name, "text": args])
            }
            if let sid = currentID { go(sid) } else { newSession { sid in if let sid { go(sid) } } }
        }
    }

    /// Enter while the "/" list is open: run the highlighted command (or fill it in if it takes arguments).
    func runHighlightedSlash() {
        guard let list = slashMatches, !list.isEmpty else { runSlash(draft); return }
        let c = list[min(slashIndex, list.count - 1)]
        if !c.builtin && draft.dropFirst() != c.name {
            // Custom commands may take arguments: complete the name first.
            draft = "/" + c.name + " "
            return
        }
        runSlash("/" + c.name)
    }

    /// Sessions already running when we (re)connect: events that started them were missed.
    func loadActive() {
        request("GET", "api/session/active") { [weak self] j in
            guard let self, let map = (j as? [String: Any])?["data"] as? [String: Any] else { return }
            let running = Set(map.keys)
            Log.write("opencode: active sessions \(running.count)")
            for sid in self.busy.subtracting(running) {
                self.busy.remove(sid); self.activity[sid] = nil; self.busySince[sid] = nil
            }
            for sid in running where !self.busy.contains(sid) {
                self.busy.insert(sid)
                self.activity[sid] = "thinking"
                self.busySince[sid] = Date()
                self.restoreActivity(sid)
            }
            ActivityCenter.shared.openCodeChanged()
        }
    }

    /// Guess start time and current step of a running session from its latest messages.
    private func restoreActivity(_ sid: String) {
        request("GET", "api/session/\(sid)/message", query: ["limit": "10"]) { [weak self] j in
            guard let self, self.busy.contains(sid) else { return }
            func created(_ m: [String: Any]) -> Double { ((m["time"] as? [String: Any])?["created"] as? Double) ?? 0 }
            let msgs = Self.dataArray(j).sorted { created($0) < created($1) }
            if let u = msgs.last(where: { $0["type"] as? String == "user" }), created(u) > 0 {
                self.busySince[sid] = Date(timeIntervalSince1970: created(u) / 1000)
            }
            guard let last = msgs.last, last["type"] as? String == "assistant",
                  let part = (last["content"] as? [[String: Any]])?.last else { return }
            switch part["type"] as? String {
            case "tool":
                let name = (part["name"] as? String) ?? "tool"
                let state = part["state"] as? [String: Any] ?? [:]
                if state["status"] as? String == "running" || state["status"] as? String == "pending" {
                    let sum = Self.summary(name: name, input: state["input"] as? [String: Any] ?? [:])
                    self.activity[sid] = sum.isEmpty ? name : "\(name) \(sum)"
                }
            case "text": self.activity[sid] = "writing"
            default: self.activity[sid] = "thinking"
            }
            ActivityCenter.shared.openCodeChanged()
        }
    }

    func loadForms() {
        request("GET", "api/form") { [weak self] j in
            guard let self, j != nil else { return }
            self.forms = Self.dataArray(j).compactMap(Self.parseForm)
            ActivityCenter.shared.openCodeChanged()
        }
    }

    private static func parseForm(_ f: [String: Any]) -> Form? {
        guard let id = f["id"] as? String, let sid = f["sessionID"] as? String,
              let raw = f["fields"] as? [[String: Any]] else { return nil }
        let fields: [Form.Field] = raw.compactMap { d in
            guard let key = d["key"] as? String, let type = d["type"] as? String else { return nil }
            let opts = (d["options"] as? [[String: Any]] ?? []).compactMap { o -> Form.Option? in
                guard let v = o["value"] as? String else { return nil }
                return .init(value: v, label: (o["label"] as? String) ?? v, description: (o["description"] as? String) ?? "")
            }
            return Form.Field(key: key, type: type, title: (d["title"] as? String) ?? "",
                              description: (d["description"] as? String) ?? "", options: opts,
                              custom: (d["custom"] as? Bool) ?? false, required: (d["required"] as? Bool) ?? false,
                              hidden: (d["hidden"] as? Bool) ?? false, url: (d["url"] as? String) ?? "",
                              defaultValue: d["default"])
        }
        guard !fields.isEmpty else { return nil }
        let kind = (f["metadata"] as? [String: Any])?["kind"] as? String
        return Form(id: id, sessionID: sid, title: (f["title"] as? String) ?? "Question",
                    isQuestion: kind == "question", fields: fields)
    }

    func answer(_ f: Form, _ answer: [String: Any]) {
        forms.removeAll { $0.id == f.id }
        ActivityCenter.shared.openCodeChanged()
        request("POST", "api/session/\(f.sessionID)/form/\(f.id)/reply", body: ["answer": answer]) { [weak self] j in
            if j == nil { self?.loadForms() }
        }
    }

    func dismiss(_ f: Form) {
        forms.removeAll { $0.id == f.id }
        ActivityCenter.shared.openCodeChanged()
        request("DELETE", "api/session/\(f.sessionID)/form/\(f.id)")
    }

    /// Sound cues ("ocSound" setting): finished, failed, needs you. Each one is picked in Settings.
    static func play(_ cue: String) {
        guard UserDefaults.standard.bool(forKey: "ocSound") else { return }
        OCSound.play(OCSound.choice(for: cue))
    }

    func loadPermissions() {
        request("GET", "api/permission/request") { [weak self] j in
            self?.permissions = Self.dataArray(j).compactMap(Self.parsePermission)
        }
    }

    private static func parsePermission(_ p: [String: Any]) -> Permission? {
        guard let id = p["id"] as? String, let sid = p["sessionID"] as? String else { return nil }
        return Permission(id: id, sessionID: sid, action: (p["action"] as? String) ?? "action",
                          resources: (p["resources"] as? [String]) ?? [], message: (p["message"] as? String) ?? "")
    }

    func loadMessages() {
        guard let sid = currentID else { return }
        if isClaude { claude.loadMessages(sid); return }
        if isAntigravity { antigravity.loadMessages(sid); return }
        request("GET", "api/session/\(sid)/message", query: ["limit": "80"]) { [weak self] j in
            guard let self, self.currentID == sid else { return }
            let msgs = Self.dataArray(j).sorted {
                (($0["time"] as? [String: Any])?["created"] as? Double ?? 0) < (($1["time"] as? [String: Any])?["created"] as? Double ?? 0)
            }
            self.items = msgs.flatMap(Self.parseMessage)
            var subs = Self.collectSubagents(msgs)
            for k in subs.keys { if let old = self.subagents[k] { subs[k]?.items = old.items } }
            self.subagents = subs
            var files: [String: [Attachment]] = [:]
            for m in msgs where m["type"] as? String == "user" {
                guard let id = m["id"] as? String else { continue }
                let list = ((m["files"] as? [[String: Any]]) ?? []).compactMap(Attachment.init(server:))
                if !list.isEmpty { files[id] = list }
            }
            self.sentFiles = files
            self.streaming = ""
        }
    }

    private static func parseMessage(_ m: [String: Any]) -> [Item] {
        let mid = (m["id"] as? String) ?? UUID().uuidString
        switch m["type"] as? String {
        case "user":
            let t = (m["text"] as? String) ?? ""
            let hasFiles = !((m["files"] as? [Any]) ?? []).isEmpty
            return t.isEmpty && !hasFiles ? [] : [.user(id: mid, text: t)]
        case "compaction":
            // A summary of older history: shown as a tool row ("compact"), with its summary as the detail.
            let st = (m["status"] as? String) ?? "completed"
            let status = st == "failed" ? "error" : st == "running" || st == "pending" ? "running" : "completed"
            let label = status == "running" ? "Summarizing older messages…"
                : status == "error" ? "Could not compact the session" : "Older messages summarized"
            let summary = ((m["summary"] as? String) ?? "").components(separatedBy: "\n").filter { !$0.isEmpty }
            return [.tool(id: mid, name: "compact", summary: label, status: status, added: 0, removed: 0,
                          diff: summary.prefix(12).map { "  " + $0 })]
        case "assistant":
            var out: [Item] = []
            for (i, c) in ((m["content"] as? [[String: Any]]) ?? []).enumerated() {
                let pid = mid + "-\(i)"
                switch c["type"] as? String {
                case "text":
                    let t = ((c["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !t.isEmpty { out.append(.text(id: pid, text: t)) }
                case "tool":
                    out.append(tool(id: pid, c))
                default: break
                }
            }
            if let e = m["error"] as? [String: Any], (e["type"] as? String) != "aborted" {
                out.append(.error(id: mid + "-err", text: (e["message"] as? String) ?? "Error"))
            }
            return out
        default:
            return []
        }
    }

    /// Subagent tool calls in OpenCode messages, with the child session each one runs in.
    private static func collectSubagents(_ msgs: [[String: Any]]) -> [String: Subagent] {
        var out: [String: Subagent] = [:]
        for m in msgs where m["type"] as? String == "assistant" {
            let mid = (m["id"] as? String) ?? ""
            for (i, c) in ((m["content"] as? [[String: Any]]) ?? []).enumerated() {
                guard c["type"] as? String == "tool", isSubagentTool((c["name"] as? String) ?? "") else { continue }
                let st = c["state"] as? [String: Any] ?? [:]
                let input = st["input"] as? [String: Any] ?? [:]
                let meta = st["metadata"] as? [String: Any] ?? [:]
                let raw = (st["status"] as? String) ?? "running"
                let status = raw == "completed" ? "completed" : raw == "error" ? "error" : "running"
                var result = st["output"] as? String
                if result == nil, let s = st["content"] as? String { result = s }
                if result == nil, let blocks = st["content"] as? [[String: Any]] {
                    let t = blocks.compactMap { $0["text"] as? String }.joined(separator: "\n")
                    if !t.isEmpty { result = t }
                }
                out[mid + "-\(i)"] = Subagent(
                    agent: (input["agent"] as? String) ?? (input["subagent_type"] as? String) ?? "subagent",
                    description: (input["description"] as? String) ?? "",
                    prompt: (input["prompt"] as? String) ?? "",
                    status: status, result: result,
                    childSession: (meta["sessionID"] as? String) ?? (meta["sessionId"] as? String))
            }
        }
        return out
    }

    /// Fill in a subagent's own steps (opening its row, and again while it runs).
    func loadSubagent(_ id: String) {
        guard let s = subagents[id] else { return }
        if isClaude { claude.loadSubagent(id); return }
        if isAntigravity { return }
        guard let child = s.childSession else { return }
        request("GET", "api/session/\(child)/message", query: ["limit": "80"]) { [weak self] j in
            guard let self, self.subagents[id] != nil else { return }
            let msgs = Self.dataArray(j).sorted {
                (($0["time"] as? [String: Any])?["created"] as? Double ?? 0) < (($1["time"] as? [String: Any])?["created"] as? Double ?? 0)
            }
            let items = msgs.flatMap(Self.parseMessage).filter { if case .user = $0 { return false }; return true }
            self.subagents[id]?.items = items
            self.subagents[id]?.toolUses = items.filter { if case .tool = $0 { return true }; return false }.count
        }
    }

    /// The live activity of a subagent: OpenCode tracks its child session like any other.
    func subagentActivity(_ id: String) -> String? {
        guard let s = subagents[id], s.status == "running" else { return nil }
        if let child = s.childSession { return activity[child] }
        return s.activity
    }

    private static func tool(id: String, _ c: [String: Any]) -> Item {
        let name = (c["name"] as? String) ?? "tool"
        let st = c["state"] as? [String: Any] ?? [:]
        let input = st["input"] as? [String: Any] ?? [:]
        var added = 0, removed = 0
        var diff: [String] = []
        if let old = input["oldString"] as? String, let new = input["newString"] as? String {
            let o = old.components(separatedBy: "\n"), n = new.components(separatedBy: "\n")
            removed = o.count; added = n.count
            diff = o.prefix(6).map { "- " + $0 } + n.prefix(8).map { "+ " + $0 }
        } else if let content = input["content"] as? String {
            let n = content.components(separatedBy: "\n")
            added = n.count
            diff = n.prefix(10).map { "+ " + $0 }
        }
        return .tool(id: id, name: name, summary: summary(name: name, input: input),
                     status: (st["status"] as? String) ?? "", added: added, removed: removed, diff: diff)
    }

    /// Short label for a tool call: "edit Notch.swift", "shell swift build".
    static func summary(name: String, input: [String: Any]) -> String {
        for k in ["filePath", "path", "file"] {
            if let p = input[k] as? String { return (p as NSString).lastPathComponent }
        }
        if let c = input["command"] as? String { return c.components(separatedBy: "\n").first ?? c }
        for k in ["pattern", "query", "url", "description", "prompt"] {
            if let s = input[k] as? String { return String(s.prefix(60)) }
        }
        return ""
    }

    private func scheduleReload() {
        reloadWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.loadMessages() }
        reloadWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
    }

    // MARK: - Actions

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        guard !text.isEmpty || !files.isEmpty else { return }
        if files.isEmpty, text.hasPrefix("/") && !text.hasPrefix("//") { runSlash(text); return }
        draft = ""
        attachments = []
        if isClaude { claude.send(text: text, files: files); return }
        if isAntigravity { antigravity.send(text: text, files: files); return }
        let post: (String) -> Void = { [weak self] sid in
            guard let self else { return }
            let localID = "local-\(UUID().uuidString)"
            if !files.isEmpty { self.sentFiles[localID] = files }
            self.items.append(.user(id: localID, text: text))
            var body: [String: Any] = ["text": text]
            if !files.isEmpty { body["files"] = files.map { ["uri": $0.uri, "name": $0.name] } }
            self.request("POST", "api/session/\(sid)/prompt", body: body) { j in
                if j == nil { self.items.append(.error(id: UUID().uuidString, text: "Could not send the message")) }
            }
        }
        if let sid = currentID {
            if current?.revert != nil {
                // A new prompt after a revert makes it permanent (like the TUI).
                request("POST", "api/session/\(sid)/revert/commit") { [weak self] _ in
                    self?.setRevert(sid, nil)
                    self?.loadMessages()
                    post(sid)
                }
            } else {
                post(sid)
            }
        } else {
            newSession { [weak self] sid in
                guard let sid else {
                    self?.items.append(.error(id: UUID().uuidString, text: "Could not create a session")); return
                }
                self?.drafting = false
                post(sid)
            }
        }
    }

    /// Start a new session: an empty chat; it's created on the server when the first message is sent.
    func startDraft() {
        if let c = current { rememberChoice(c) }
        picker = nil
        currentID = nil
        items = []; streaming = ""; context = nil
        drafting = true
    }

    func newSession(done: ((String?) -> Void)? = nil) {
        if isClaude { done?(claude.newSession()); return }
        if isAntigravity { done?(antigravity.newSession()); return }
        var body: [String: Any] = ["location": ["directory": project]]
        if let a = UserDefaults.standard.string(forKey: "ocLastAgent") { body["agent"] = a }
        if let m = lastModel { body["model"] = ["id": m.modelID, "providerID": m.providerID] }
        request("POST", "api/session", body: body) { [weak self] j in
            guard let self, let s = (j as? [String: Any])?["data"] as? [String: Any], let sess = Self.parseSession(s) else {
                done?(nil); return
            }
            self.sessions.removeAll { $0.id == sess.id }
            self.sessions.insert(sess, at: 0)
            self.currentID = sess.id
            done?(sess.id)
        }
    }

    /// New sessions start with the agent and model of the session the user was in.
    private func rememberChoice(_ s: Session) {
        if !s.agent.isEmpty { UserDefaults.standard.set(s.agent, forKey: "ocLastAgent") }
        if !s.model.isEmpty, let m = models.first(where: { $0.modelID == s.model && (s.provider.isEmpty || $0.providerID == s.provider) })
            ?? models.first(where: { $0.modelID == s.model }) {
            UserDefaults.standard.set(m.id, forKey: "ocLastModel")
        }
    }

    func deleteSession(_ id: String) {
        if isClaude {
            let wasCurrent = id == currentID
            claude.deleteSession(id)
            if wasCurrent { if let next = sessions.first { currentID = next.id } else { startDraft() } }
            return
        }
        if isAntigravity {
            let wasCurrent = id == currentID
            antigravity.deleteSession(id)
            if wasCurrent { if let next = sessions.first { currentID = next.id } else { startDraft() } }
            return
        }
        let wasCurrent = id == currentID
        sessions.removeAll { $0.id == id }
        request("DELETE", "api/session/\(id)") { [weak self] _ in self?.loadSessions() }
        if wasCurrent {
            if let next = sessions.first { currentID = next.id } else { startDraft() }
        }
    }

    func loadContext(detailed: Bool = false) {
        if isClaude {
            // From the session file's last model call, and from each turn after that.
            // Opening a session reads the file already; the panel asks Claude Code itself (/context).
            if let sid = currentID {
                if context == nil { claude.loadMessages(sid) }
                if detailed { claude.refreshContext(sid) }
            } else { claude.setContext(nil) }
            if detailed, (usageUpdated.map { Date().timeIntervalSince($0) > 60 } ?? true) { claude.refreshUsage() }
            return
        }
        if isAntigravity {
            if let sid = currentID {
                if context == nil { antigravity.loadMessages(sid) }
            } else {
                antigravity.setContext(input: 0, cacheRead: 0, output: 0)
            }
            if detailed, (usageUpdated.map { Date().timeIntervalSince($0) > 60 } ?? true) { antigravity.refreshUsage() }
            return
        }
        guard let sid = currentID else { return }
        request("GET", "api/experimental/session/\(sid)/context/usage") { [weak self] j in
            guard let self, self.currentID == sid, let d = (j as? [String: Any])?["data"] as? [String: Any] else { return }
            let w = d["window"] as? [String: Any] ?? [:]
            var u = ContextUsage()
            u.used = (w["measured"] as? Int) ?? 0
            u.limit = (w["limit"] as? Int) ?? 0
            if u.limit == 0, let m = w["model"] as? [String: Any], let mid = m["id"] as? String {
                u.limit = self.models.first { $0.modelID == mid }?.contextLimit ?? 0
            }
            u.total = (d["estimatedTotal"] as? Int) ?? 0
            u.compactions = (d["compactionCount"] as? Int) ?? 0
            u.buckets = (d["buckets"] as? [[String: Any]] ?? []).compactMap { b in
                guard let id = b["id"] as? String, let t = b["tokens"] as? Int, t > 0 else { return nil }
                return .init(id: id, tokens: t, count: (b["count"] as? Int) ?? 0)
            }.sorted { $0.tokens > $1.tokens }
            let last = (d["cache"] as? [String: Any])?["last"] as? [String: Any]
            u.cacheRead = (last?["cacheRead"] as? Int) ?? 0
            u.lastInput = (last?["input"] as? Int) ?? 0
            self.context = u
        }
    }

    /// Open the OpenCode web app already signed in, on the session open in the island.
    /// A one-time pairing code (what `opencode pair` prints) is traded for a token here, and the
    /// web app takes it as `?auth_token=` on any route; its session route is
    /// `/server/<base64url(server origin)>/session/<id>`.
    func openWeb() {
        if isClaude || isAntigravity { return }
        guard let base else { return }
        let sid = currentID
        request("POST", "api/pair", body: [String: Any]()) { [weak self] j in
            let d = j as? [String: Any]
            let code = (d?["code"] as? String) ?? ((d?["data"] as? [String: Any])?["code"] as? String)
            guard let self, let code, let enc = code.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
                Log.write("opencode: pair failed, opening the web app without a link")
                NSWorkspace.shared.open(base)
                return
            }
            let connect = base.appendingPathComponent("auth/connect").appendingPathComponent(enc)
            guard let sid else { NSWorkspace.shared.open(connect); return }
            URLSession.shared.dataTask(with: connect) { data, _, _ in
                let token = (data.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any])?["token"] as? String
                DispatchQueue.main.async {
                    guard let token, let url = Self.webSessionURL(base: base, session: sid, token: token) else {
                        Log.write("opencode: pairing token missing, opening the web app home")
                        NSWorkspace.shared.open(base)
                        return
                    }
                    NSWorkspace.shared.open(url)
                }
            }.resume()
        }
    }

    static func webSessionURL(base: URL, session: String, token: String) -> URL? {
        guard var c = URLComponents(url: base, resolvingAgainstBaseURL: false), let scheme = c.scheme, let host = c.host
        else { return nil }
        let origin = "\(scheme)://\(host)" + (c.port.map { ":\($0)" } ?? "")
        let key = Data(origin.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        c.path = "/server/\(key)/session/\(session)"
        c.queryItems = [URLQueryItem(name: "auth_token", value: token)]
        return c.url
    }

    /// Undo this user message and everything after it (also restores the files), like /undo in the TUI.
    /// Its text goes back into the prompt field so it can be edited and sent again.
    func revert(to messageID: String, text: String) {
        if isClaude || isAntigravity { return }
        guard let sid = currentID, messageID.hasPrefix("msg_") else { return }
        request("POST", "api/session/\(sid)/revert/stage", body: ["messageID": messageID, "files": true]) { [weak self] j in
            guard let self, j != nil else { return }
            self.setRevert(sid, messageID)
            if self.draft.isEmpty { self.draft = text }
        }
    }

    /// Bring the reverted messages and files back (/redo).
    func redo() {
        guard let sid = currentID else { return }
        request("DELETE", "api/session/\(sid)/revert") { [weak self] j in
            guard let self else { return }
            self.setRevert(sid, nil)
            self.loadMessages()
        }
    }

    func interrupt() {
        if isClaude { claude.interrupt(); return }
        if isAntigravity { antigravity.interrupt(); return }
        guard let sid = currentID else { return }
        request("POST", "api/session/\(sid)/interrupt")
    }

    func reply(_ p: Permission, _ decision: String) {
        if isClaude { claude.reply(p, decision); return }
        if isAntigravity { permissions.removeAll { $0.id == p.id }; return }
        permissions.removeAll { $0.id == p.id }
        request("POST", "api/session/\(p.sessionID)/permission/\(p.id)/reply", body: ["decision": decision])
    }

    func setModel(_ m: Model) {
        if isClaude { claude.setModel(m); return }
        if isAntigravity { antigravity.setModel(m); return }
        UserDefaults.standard.set(m.id, forKey: "ocLastModel")
        objectWillChange.send()
        guard let sid = currentID else { return }
        if let i = sessions.firstIndex(where: { $0.id == sid }) {
            sessions[i].model = m.modelID; sessions[i].provider = m.providerID
        }
        request("POST", "api/session/\(sid)/model", body: ["model": ["id": m.modelID, "providerID": m.providerID]])
    }

    func chooseProject() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.prompt = "Open"
        p.message = "Choose a project folder for OpenCode"
        p.directoryURL = URL(fileURLWithPath: project)
        picker = nil
        NotificationCenter.default.post(name: .rynamicModal, object: true)
        NSApp.activate(ignoringOtherApps: true)
        let ok = p.runModal() == .OK
        NotificationCenter.default.post(name: .rynamicModal, object: false)
        if ok, let u = p.url { project = u.path }
    }

    /// Demo mode: show a sample conversation with rich Markdown.
    func demoTranscript() {
        items = [
            .user(id: "msg_demo1", text: "bikin ringkasan perubahan tadi dong"),
            .tool(id: "t1", name: "read", summary: "Notch.swift", status: "completed", added: 0, removed: 0, diff: []),
            .text(id: "a1", text: """
            ## Ringkasan
            Island sekarang **bisa di-resize** dan balasan pakai `Markdown`.

            | File | Perubahan | Status |
            |---|---|---|
            | `Notch.swift` | resize grip + panel lebih besar | ✅ |
            | `OCMarkdown.swift` | renderer baru | ✅ |
            | `OpenCodeViews.swift` | pakai renderer | ✅ |

            1. Tarik pojok kanan bawah
            2. Klik dua kali untuk reset

            > Ukuran disimpan otomatis.

            ```swift
            // Resize the Code tab from the grip
            struct Grip: View {
                let label = "Resize"
                func width(_ dx: CGFloat) -> CGFloat {
                    return max(380, start + dx * 2)
                }
            }
            ```
            """),
        ]
    }

    /// Demo mode: a made-up project with sessions, a chat and context usage (no server).
    func demoSample() {
        stream?.cancel(); stream = nil
        base = nil
        state = .connected
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        projects = ["\(home)/Projects/weather-app", "\(home)/Projects/portfolio", "\(home)/Projects/notes-api"]
        project = projects[0]
        let now = Date().timeIntervalSince1970 * 1000
        models = [Model(modelID: "sonnet", providerID: "anthropic", name: "Claude Sonnet", contextLimit: 200_000),
                  Model(modelID: "gpt", providerID: "openai", name: "GPT", contextLimit: 200_000)]
        agents = [Agent(id: "build", name: "build", description: "Writes and edits code"),
                  Agent(id: "plan", name: "plan", description: "Plans without editing")]
        sessions = [
            Session(id: "ses_demo1", title: "Add a dark mode toggle", directory: project, updated: now - 60_000,
                    model: "sonnet", provider: "anthropic", agent: "build"),
            Session(id: "ses_demo2", title: "Fix the hourly forecast chart", directory: project, updated: now - 3_600_000,
                    model: "sonnet", provider: "anthropic", agent: "build"),
            Session(id: "ses_demo3", title: "Write tests for the API client", directory: project, updated: now - 86_400_000,
                    model: "sonnet", provider: "anthropic", agent: "build"),
        ]
        currentID = "ses_demo1"
        drafting = false
        items = [
            .user(id: "msg_demo0", text: "Where do we keep the theme colors?"),
            .tool(id: "t0", name: "grep", summary: "\"Color(\" src/", status: "completed", added: 0, removed: 0, diff: []),
            .text(id: "a0", text: "They're in `src/theme/Colors.swift`: one `Palette` with **light** and **dark** values."),
        ]
        var u = ContextUsage()
        u.used = 38_400; u.limit = 200_000; u.total = 38_400; u.compactions = 0
        u.buckets = [.init(id: "files", tokens: 14_200, count: 6), .init(id: "chat", tokens: 9_800, count: 8),
                     .init(id: "baseline", tokens: 6_100, count: 1), .init(id: "shell", tokens: 4_300, count: 3),
                     .init(id: "agents", tokens: 2_600, count: 2), .init(id: "mcp", tokens: 1_400, count: 1)]
        u.cacheRead = 31_000; u.lastInput = 2_300
        context = u
    }

    /// Demo mode: send the draft and play a short agent turn (think, read, edit, answer).
    func demoRun() {
        let text = draft.isEmpty ? "Add a dark mode toggle to the settings page" : draft
        draft = ""
        let sid = currentID ?? "ses_demo1"
        items.append(.user(id: "msg_demo\(items.count)", text: text))
        busy.insert(sid); activity[sid] = "thinking"; busySince[sid] = Date()
        ActivityCenter.shared.openCodeChanged()
        let answer = """
        Done: **Settings → Appearance** now has a *Dark mode* toggle.

        ```swift
        Toggle("Dark mode", isOn: $darkMode)
            .onChange(of: darkMode) { _, on in
                Theme.apply(on ? .dark : .light)
            }
        ```
        """
        let steps: [(Double, () -> Void)] = [
            (1.3, { self.activity[sid] = "read SettingsView.swift"
                    self.items.append(.tool(id: "d1", name: "read", summary: "src/SettingsView.swift", status: "completed",
                                            added: 0, removed: 0, diff: [])) }),
            (2.6, { self.activity[sid] = "edit SettingsView.swift"
                    self.items.append(.tool(id: "d2", name: "edit", summary: "src/SettingsView.swift", status: "completed",
                                            added: 4, removed: 1, diff: [
                                                "@@ -12,3 +12,6 @@",
                                                " Section(\"Appearance\") {",
                                                "-    Text(\"Theme\")",
                                                "+    Toggle(\"Dark mode\", isOn: $darkMode)",
                                                "+        .onChange(of: darkMode) { _, on in",
                                                "+            Theme.apply(on ? .dark : .light)",
                                                "+        }",
                                            ])) }),
            (4.0, { self.activity[sid] = "writing" }),
            (5.2, {
                self.items.append(.text(id: "d3", text: answer))
                self.busy.remove(sid); self.activity[sid] = nil; self.busySince[sid] = nil
                self.context?.used = 41_900
                ActivityCenter.shared.openCodeChanged()
                Self.play("done")
            }),
        ]
        for (t, f) in steps { DispatchQueue.main.asyncAfter(deadline: .now() + t, execute: f) }
    }

    /// Demo mode: pretend a session is working on `label` (nil = stop).
    func demoForm(_ off: Bool) {
        forms.removeAll { $0.id.hasPrefix("frm_demo") }
        if !off {
            typealias F = Form.Field
            forms.append(Form(id: "frm_demo_1", sessionID: currentID ?? "demo", title: "Questions", isQuestion: true, fields: [
                F(key: "q0", type: "string", title: "Storage", description: "Which database should the app use?",
                  options: [.init(value: "SQLite (Recommended)", label: "SQLite (Recommended)", description: "Single file, zero setup"),
                            .init(value: "Postgres", label: "Postgres", description: "Server, better for many users")],
                  custom: true, required: true, hidden: false, url: "", defaultValue: nil),
                F(key: "q1", type: "multiselect", title: "Extras", description: "Add any of these?",
                  options: [.init(value: "Tests", label: "Tests", description: ""),
                            .init(value: "CI", label: "CI", description: ""),
                            .init(value: "Docker", label: "Docker", description: "")],
                  custom: false, required: false, hidden: false, url: "", defaultValue: nil),
            ]))
        }
        ActivityCenter.shared.openCodeChanged()
    }

    func demoBusy(_ label: String?) {
        let sid = "demo"
        if let label {
            busy.insert(sid); activity[sid] = label
            if busySince[sid] == nil { busySince[sid] = Date().addingTimeInterval(-24) }
        } else {
            busy.remove(sid); activity[sid] = nil; busySince[sid] = nil
        }
        ActivityCenter.shared.openCodeChanged()
    }

    // MARK: - Event stream

    private func openStream() {
        stream?.cancel()
        guard let base else { return }
        var r = URLRequest(url: base.appendingPathComponent("api/event"))
        r.setValue(auth, forHTTPHeaderField: "Authorization")
        r.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        r.timeoutInterval = .infinity
        let onEvent: @MainActor (Data) -> Void = { [weak self] d in
            guard let ev = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return }
            self?.handle(ev)
        }
        let onClose: @MainActor () -> Void = { [weak self] in
            Log.write("opencode: event stream closed, reconnecting")
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { self?.connect() }
        }
        stream = Task {
            do {
                let (bytes, _) = try await URLSession.shared.bytes(for: r)
                for try await line in bytes.lines {
                    guard line.hasPrefix("data:") else { continue }
                    let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
                    guard let d = payload.data(using: .utf8) else { continue }
                    await onEvent(d)
                }
            } catch {
                if Task.isCancelled { return }
            }
            if Task.isCancelled { return }
            await onClose()
        }
    }

    private func handle(_ ev: [String: Any]) {
        guard let type = ev["type"] as? String else { return }
        let data = ev["data"] as? [String: Any] ?? [:]
        let sid = data["sessionID"] as? String
        let isCurrent = sid != nil && sid == currentID

        switch type {
        case "session.execution.started":
            guard let sid else { return }
            busy.insert(sid); busySince[sid] = Date(); activity[sid] = "thinking"
            ActivityCenter.shared.openCodeChanged()
        case "session.execution.succeeded", "session.execution.failed", "session.execution.interrupted":
            guard let sid else { return }
            let wasBusy = busy.remove(sid) != nil
            activity[sid] = nil; busySince[sid] = nil
            if isCurrent { scheduleReload(); loadContext() }
            if wasBusy, UserDefaults.standard.bool(forKey: "laOpenCode") {
                let title = sessions.first { $0.id == sid }?.title ?? "OpenCode"
                let ok = type.hasSuffix("succeeded")
                let interrupted = type.hasSuffix("interrupted")
                if !interrupted { Self.play(ok ? "done" : "failed") }
                ActivityCenter.shared.show(ActivityCenter.Flash(
                    symbol: ok ? "checkmark.circle.fill" : interrupted ? "stop.circle.fill" : "exclamationmark.triangle.fill",
                    color: ok ? Color(hex: "#30D158") : interrupted ? .primary : Color(hex: "#FF453A"),
                    title: ok ? "Done" : interrupted ? "Stopped" : "Failed",
                    detail: String(title.prefix(28)),
                    motion: ok ? .fill : interrupted ? .drain : .beat), seconds: 4)
            }
            ActivityCenter.shared.openCodeChanged()
        case "session.tool.input.started":
            if let sid, let name = data["name"] as? String { activity[sid] = name }
        case "session.tool.called":
            if let sid, let input = data["input"] as? [String: Any] {
                let name = activity[sid] ?? "tool"
                let s = Self.summary(name: name, input: input)
                activity[sid] = s.isEmpty ? name : "\(name) \(s)"
                // A subagent of the open session: show its step on the parent too.
                if let (_, sub) = subagents.first(where: { $0.value.childSession == sid && $0.value.status == "running" }),
                   let parent = currentID, let a = activity[sid] {
                    activity[parent] = "agent \(sub.agent): " + OCActivity.text(a)
                }
            }
            if isCurrent { scheduleReload() }
        case "session.compaction.started":
            if let sid { activity[sid] = "compacting" }
            if isCurrent { scheduleReload() }
        case "session.compaction.ended", "session.compaction.failed":
            if let sid, activity[sid] == "compacting" { activity[sid] = nil }
            compactPending = false
            if isCurrent { scheduleReload(); loadContext() }
        case "session.reasoning.started":
            if let sid { activity[sid] = "thinking"; OCThinking.shared.start(sid) }
        case "session.reasoning.delta":
            if let sid, let delta = (data["delta"] as? String) ?? (data["text"] as? String) { OCThinking.shared.append(sid, delta) }
        case "session.text.started":
            if let sid { activity[sid] = "writing" }
        case "session.text.delta":
            if isCurrent, let delta = data["delta"] as? String { streaming += delta }
        case "session.text.ended", "session.tool.success", "session.tool.failed", "session.step.ended":
            if isCurrent { scheduleReload() }
        case "session.created":
            if (data["location"] as? [String: Any])?["directory"] as? String == project { loadSessions() }
        case "session.renamed":
            if let sid, let t = data["title"] as? String, let i = sessions.firstIndex(where: { $0.id == sid }) {
                sessions[i].title = t
            }
        case "session.revert.staged":
            if let sid, let r = (data["revert"] as? [String: Any])?["messageID"] as? String { setRevert(sid, r) }
        case "session.revert.cleared":
            if let sid { setRevert(sid, nil) }
            if isCurrent { scheduleReload() }
        case "session.revert.committed":
            if let sid { setRevert(sid, nil) }
            if isCurrent { scheduleReload() }
        case "session.deleted":
            sessions.removeAll { $0.id == sid }
        case "permission.asked":
            if let p = Self.parsePermission(data), !permissions.contains(where: { $0.id == p.id }) {
                permissions.append(p)
                Self.play("attention")
                if UserDefaults.standard.bool(forKey: "laOpenCode") { onAttention?() }
            }
            ActivityCenter.shared.openCodeChanged()
        case "form.created":
            if let raw = data["form"] as? [String: Any], let f = Self.parseForm(raw), !forms.contains(where: { $0.id == f.id }) {
                forms.append(f)
                Self.play("attention")
                if UserDefaults.standard.bool(forKey: "laOpenCode") { onAttention?() }
            }
            ActivityCenter.shared.openCodeChanged()
        case "form.replied", "form.cancelled":
            if let id = data["id"] as? String { forms.removeAll { $0.id == id } }
            ActivityCenter.shared.openCodeChanged()
        case "permission.replied":
            if let rid = data["requestID"] as? String { permissions.removeAll { $0.id == rid } }
            ActivityCenter.shared.openCodeChanged()
        default:
            break
        }
    }
}

// MARK: - Attachments

extension OpenCodeClient {
    /// The server takes up to 20 MB per attachment.
    static let attachmentLimit = 20 * 1024 * 1024

    func attach(fileURLs urls: [URL]) {
        for u in urls where u.isFileURL {
            let size = (try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            guard size <= Self.attachmentLimit else {
                Log.write("opencode: \(u.lastPathComponent) is over 20 MB, not attached"); continue
            }
            guard !attachments.contains(where: { $0.uri == u.absoluteString }) else { continue }
            let thumb = NSImage(contentsOf: u).flatMap { $0.isValid ? $0 : nil }
            attachments.append(.init(name: u.lastPathComponent, uri: u.absoluteString, thumbnail: thumb))
        }
    }

    func attach(image: NSImage, name: String? = nil) {
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]), png.count <= Self.attachmentLimit else { return }
        let n = name ?? "pasted-image-\(attachments.count + 1).png"
        attachments.append(.init(name: n, uri: "data:image/png;base64," + png.base64EncodedString(), thumbnail: image))
    }

    func removeAttachment(_ a: Attachment) { attachments.removeAll { $0.id == a.id } }

    /// Attach whatever the pasteboard holds as files or an image. false: plain text, let the field paste it.
    func pasteAttachments(from pb: NSPasteboard = .general) -> Bool {
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !urls.isEmpty {
            attach(fileURLs: urls); return true
        }
        // Text wins when both are there (copying from a web page puts both).
        if pb.string(forType: .string) != nil { return false }
        if let img = NSImage(pasteboard: pb) { attach(image: img); return true }
        return false
    }

    func chooseAttachments() {
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = true
        p.prompt = "Attach"
        p.message = "Choose files or images to attach"
        p.directoryURL = URL(fileURLWithPath: project)
        NotificationCenter.default.post(name: .rynamicModal, object: true)
        NSApp.activate(ignoringOtherApps: true)
        let ok = p.runModal() == .OK
        NotificationCenter.default.post(name: .rynamicModal, object: false)
        if ok { attach(fileURLs: p.urls) }
    }
}

extension OpenCodeClient.Attachment {
    /// From a user message's `files` entry on the server: a file:, data: or media: URI and a name.
    init?(server f: [String: Any]) {
        guard let uri = (f["uri"] as? String) ?? (f["url"] as? String) else { return nil }
        let name = (f["name"] as? String) ?? (f["filename"] as? String)
            ?? URL(string: uri).map { $0.lastPathComponent } ?? "attachment"
        self.init(name: name.isEmpty ? "attachment" : name, uri: uri, thumbnail: Self.image(uri))
    }

    /// The picture behind a file: or data: URI, if it is one.
    static func image(_ uri: String) -> NSImage? {
        if uri.hasPrefix("data:"), let comma = uri.firstIndex(of: ","), uri[..<comma].contains("image/"),
           let d = Data(base64Encoded: String(uri[uri.index(after: comma)...])) {
            return NSImage(data: d)
        }
        if let u = URL(string: uri), u.isFileURL, let img = NSImage(contentsOf: u), img.isValid { return img }
        return nil
    }

    /// Open it in its default app (Preview for images); data: URIs go through a temporary file.
    func open() {
        if let u = URL(string: uri), u.isFileURL { NSWorkspace.shared.open(u); return }
        guard let img = thumbnail, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent(name.hasSuffix(".png") ? name : name + ".png")
        if (try? png.write(to: f)) != nil { NSWorkspace.shared.open(f) }
    }
}

/// The sound for each OpenCode cue: a macOS system sound, the user's own audio file, or none.
/// Stored per cue as a sound name, "file:<path>" or "none".
enum OCSound {
    static let cues: [(id: String, title: String, fallback: String)] = [
        ("done", "Finished", "Glass"), ("failed", "Failed", "Basso"), ("attention", "Needs you", "Ping"),
    ]
    static let system = ["Basso", "Blow", "Bottle", "Frog", "Funk", "Glass", "Hero", "Morse", "Ping", "Pop",
                         "Purr", "Sosumi", "Submarine", "Tink"]

    static func key(_ cue: String) -> String { "ocSound." + (cue == "done" || cue == "failed" ? cue : "attention") }

    static func choice(for cue: String) -> String {
        let id = cue == "done" || cue == "failed" ? cue : "attention"
        return UserDefaults.standard.string(forKey: key(id)) ?? cues.first { $0.id == id }!.fallback
    }

    private static var current: NSSound?

    static func play(_ choice: String) {
        current?.stop()
        if choice == "none" { return }
        if choice.hasPrefix("file:") {
            current = NSSound(contentsOf: URL(fileURLWithPath: String(choice.dropFirst(5))), byReference: true)
        } else {
            current = NSSound(named: NSSound.Name(choice))
        }
        current?.play()
    }

    static func label(_ choice: String) -> String {
        if choice == "none" { return "None" }
        if choice.hasPrefix("file:") { return (String(choice.dropFirst(5)) as NSString).lastPathComponent }
        return choice
    }

    /// Pick an audio file for a cue; returns the stored value, or nil if cancelled.
    static func chooseFile() -> String? {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.audio]
        p.prompt = "Use"
        p.message = "Choose a sound"
        NotificationCenter.default.post(name: .rynamicModal, object: true)
        NSApp.activate(ignoringOtherApps: true)
        let ok = p.runModal() == .OK
        NotificationCenter.default.post(name: .rynamicModal, object: false)
        guard ok, let u = p.url else { return nil }
        return "file:" + u.path
    }
}

/// One row per cue: a menu of sounds (system, your own file, none) and a play button.
struct OCSoundPicker: View {
    let cue: String
    let title: String
    var fg: Color = .primary
    var compact = false
    @AppStorage private var value: String

    init(cue: String, title: String, fg: Color = .primary, compact: Bool = false) {
        self.cue = cue; self.title = title; self.fg = fg; self.compact = compact
        _value = AppStorage(wrappedValue: OCSound.choice(for: cue), OCSound.key(cue))
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(compact ? .system(size: 11.5) : .body).foregroundStyle(fg.opacity(compact ? 0.8 : 1))
            Spacer()
            Menu {
                ForEach(OCSound.system, id: \.self) { s in
                    Button { value = s; OCSound.play(s) } label: {
                        if value == s { Label(s, systemImage: "checkmark") } else { Text(s) }
                    }
                }
                Divider()
                Button("Choose file…") { if let f = OCSound.chooseFile() { value = f; OCSound.play(f) } }
                if value.hasPrefix("file:") {
                    Button { } label: { Label(OCSound.label(value), systemImage: "checkmark") }.disabled(true)
                }
                Divider()
                Button { value = "none" } label: {
                    if value == "none" { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
            } label: {
                // Plain style so the label takes the island's text color (the system one is white in dark mode).
                HStack(spacing: 5) {
                    Text(OCSound.label(value)).font(.system(size: compact ? 11.5 : 12, weight: .medium)).lineLimit(1)
                        .frame(maxWidth: 140)
                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5)
                }
                .foregroundStyle(fg.opacity(0.85))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            Button { OCSound.play(value) } label: {
                Image(systemName: "play.fill").font(.system(size: compact ? 9 : 10)).foregroundStyle(fg.opacity(0.7))
            }
            .buttonStyle(.plain).help("Play").disabled(value == "none")
        }
    }
}

/// The agent's reasoning as it streams (OpenCode sends it; Claude Code doesn't), kept apart from
/// OpenCodeClient so each delta only redraws the pill that shows it on hover.
final class OCThinking: ObservableObject {
    static let shared = OCThinking()
    @Published private(set) var text: [String: String] = [:]

    /// Which sessions have reasoning to show. Separate so the island's size only reacts when
    /// that changes, not on every delta.
    final class Presence: ObservableObject {
        static let shared = Presence()
        @Published private(set) var sessions: Set<String> = []
        func set(_ sid: String, _ on: Bool) {
            if on != sessions.contains(sid) { if on { sessions.insert(sid) } else { sessions.remove(sid) } }
        }
    }

    func start(_ sid: String) { text[sid] = ""; Presence.shared.set(sid, false) }

    func append(_ sid: String, _ delta: String) {
        var t = (text[sid] ?? "") + delta
        // Only the end is ever shown.
        if t.count > 600 { t = String(t.suffix(450)) }
        text[sid] = t
        Presence.shared.set(sid, !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    /// Lines of reasoning shown in the hovered pill, and the height they add to it.
    static let lines = 3
    static let extraHeight: CGFloat = 46

    /// The latest bit of reasoning as one line ("" when there's none).
    func line(_ sid: String) -> String {
        let t = (text[sid] ?? "").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "**", with: "").trimmingCharacters(in: .whitespaces)
        return t
    }
}

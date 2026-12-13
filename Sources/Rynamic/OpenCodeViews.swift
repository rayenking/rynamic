import AppKit
import SwiftUI

/// Accent for OpenCode UI: the custom island color when one is set, otherwise Rynamic indigo.
enum OCStyle {
    static var accent: Color {
        let d = UserDefaults.standard
        if d.string(forKey: IslandColors.modeKey) == "custom", let c = d.string(forKey: IslandColors.customKey) {
            return Color(hex: c)
        }
        return Color(hex: IslandColors.defaultCustom)
    }
    static let green = Color(hex: "#30D158")
    static let red = Color(hex: "#FF453A")
    static let orange = Color(hex: "#FF9F0A")

    /// Chip / button surface: a light fill with a hairline border.
    static func surface(_ fg: Color, active: Bool = false) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(fg.opacity(active ? 0.1 : 0.045))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(fg.opacity(0.09), lineWidth: 1))
    }

    static func toolIcon(_ name: String) -> String {
        switch name {
        case "edit", "write", "patch", "multiedit": return "pencil"
        case "shell", "bash": return "terminal"
        case "read": return "doc.text"
        case "grep", "glob", "search", "find", "list": return "magnifyingglass"
        case "webfetch", "websearch", "fetch": return "globe"
        case "task", "agent": return "person.2"
        case "todowrite", "todo": return "checklist"
        default: return "wrench.and.screwdriver"
        }
    }

    static func permissionLabel(_ action: String) -> String {
        switch action {
        case "shell", "bash": return "Run a shell command"
        case "edit", "write", "patch": return "Edit a file"
        case "read": return "Read a file"
        case "webfetch", "fetch": return "Open a web page"
        case "external_directory": return "Work outside the project"
        default: return action.capitalized
        }
    }
}

/// Small spinning ring (agent working).
struct OCSpinner: View {
    var color: Color = OCStyle.accent
    var size: CGFloat = 12
    @State private var spin = false
    var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(color, style: StrokeStyle(lineWidth: size / 6, lineCap: .round))
            .frame(width: size, height: size)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(.linear(duration: 0.9).repeatForever(autoreverses: false), value: spin)
            .onAppear { spin = true }
    }
}

// MARK: - Shared pieces

struct OCPermissionCard: View {
    let p: OpenCodeClient.Permission
    let fg: Color
    var compact = false
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                Text("OpenCode needs permission").font(.system(size: 13, weight: .semibold))
                Spacer()
                if let s = oc.sessions.first(where: { $0.id == p.sessionID }) {
                    Text(s.title).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.5)).lineLimit(1)
                }
            }
            Text(OCStyle.permissionLabel(p.action) + ":").font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.6))
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array((p.resources.isEmpty ? [p.message] : p.resources).prefix(3).enumerated()), id: \.offset) { _, r in
                    Text(r).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(fg.opacity(0.9))
                        .lineLimit(compact ? 2 : 4).textSelection(.enabled)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 9).fill(fg.opacity(0.08)))
            HStack(spacing: 7) {
                button("Deny", fill: fg.opacity(0.1), text: fg) { oc.reply(p, "reject") }
                button("Allow once", fill: fg.opacity(0.1), text: fg) { oc.reply(p, "once") }
                button("Always allow", fill: fg, text: IslandColors.foreground(for: fg)) { oc.reply(p, "always") }
            }
        }
        .padding(11)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.06)))
    }

    private func button(_ t: String, fill: Color, text: Color, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(text)
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(fill))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct OCToolRow: View {
    let name: String, summary: String, status: String
    let added: Int, removed: Int, diff: [String]
    let fg: Color
    var bordered = false
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if !diff.isEmpty { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } } } label: { header }
                .buttonStyle(.plain)
            if open { diffView }
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(bordered ? 0 : 0.05)))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(bordered ? 0.1 : 0), lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: OCStyle.toolIcon(name)).font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(fg.opacity(0.6)).frame(width: 14)
            Text(name).font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.75))
            Text(summary).font(.system(size: 11, design: .monospaced)).foregroundStyle(fg.opacity(0.55))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            stats
            statusIcon
            if !diff.isEmpty {
                Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(fg.opacity(0.4))
            }
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    @ViewBuilder private var stats: some View {
        if added > 0 {
            Text("+\(added)").font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(OCStyle.green)
        }
        if removed > 0 {
            Text("−\(removed)").font(.system(size: 10.5, weight: .medium, design: .monospaced)).foregroundStyle(OCStyle.red)
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch status {
        case "completed": Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(OCStyle.green)
        case "error": Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(OCStyle.red)
        default: OCSpinner(color: fg.opacity(0.7), size: 10)
        }
    }

    private var diffView: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(diff.enumerated()), id: \.offset) { _, l in diffLine(l) }
        }
        .padding(.vertical, 4)
        .background(fg.opacity(0.06))
    }

    private func diffLine(_ l: String) -> some View {
        let tint: Color = l.hasPrefix("-") ? OCStyle.red.opacity(0.13) : l.hasPrefix("+") ? OCStyle.green.opacity(0.13) : .clear
        return Text(l).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(fg.opacity(0.85))
            .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 9).padding(.vertical, 1.5)
            .background(tint)
    }
}

/// Assistant markdown (inline styles only; keeps line breaks).
func ocMarkdown(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

struct OCTranscript: View {
    let fg: Color
    var big = false
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: big ? 12 : 7) {
                    ForEach(oc.visibleItems) { item in row(item).id(item.id) }
                    if oc.current?.revert != nil { revertBanner.id("revert") }
                    if !oc.streaming.isEmpty {
                        assistant(oc.streaming).id("streaming")
                    }
                    if oc.currentBusy {
                        HStack(spacing: 6) {
                            OCActivityIcon(kind: OCActivity.kind(rawActivity), color: fg.opacity(0.75), size: big ? 13 : 11)
                            Text(statusText).font(.system(size: big ? 12 : 11, weight: .medium)).foregroundStyle(fg.opacity(0.55))
                        }
                        .id("busy")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.vertical, 2)
            }
            .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: oc.items.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            .onChange(of: oc.streaming) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: oc.currentID) { _, _ in DispatchQueue.main.async { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
    }

    @State private var hovered: String?

    private var revertBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.uturn.backward.circle.fill").foregroundStyle(fg.opacity(0.7))
            VStack(alignment: .leading, spacing: 1) {
                Text("Reverted").font(.system(size: big ? 12.5 : 11.5, weight: .semibold))
                Text("\(oc.revertedCount) message\(oc.revertedCount == 1 ? "" : "s") undone, files restored. Send a prompt to keep it.")
                    .font(.system(size: big ? 11.5 : 10.5)).foregroundStyle(fg.opacity(0.6))
            }
            Spacer()
            Button { oc.redo() } label: {
                Label("Redo", systemImage: "arrow.uturn.forward").font(.system(size: big ? 12 : 11, weight: .semibold))
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().fill(fg.opacity(0.12)))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(fg.opacity(0.15), style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
    }

    private var rawActivity: String { oc.currentID.flatMap { oc.activity[$0] } ?? "thinking" }
    private var statusText: String { OCActivity.text(rawActivity) + "…" }

    @ViewBuilder private func row(_ item: OpenCodeClient.Item) -> some View {
        switch item {
        case .user(let id, let t):
            HStack(spacing: 6) {
                Spacer(minLength: big ? 80 : 40)
                if hovered == id && id.hasPrefix("msg_") && !oc.currentBusy {
                    Button { oc.revert(to: id, text: t) } label: {
                        Image(systemName: "arrow.uturn.backward").font(.system(size: big ? 11 : 10, weight: .bold))
                            .foregroundStyle(fg.opacity(0.75))
                            .frame(width: big ? 26 : 22, height: big ? 26 : 22)
                            .background(Circle().fill(fg.opacity(0.1)))
                    }
                    .buttonStyle(.plain)
                    .help("Revert to here (undo this message and the file changes after it)")
                    .transition(.opacity)
                }
                Text(t).font(.system(size: big ? 13.5 : 12.5, weight: big ? .regular : .medium))
                    .foregroundStyle(big ? Color.white : fg)
                    .padding(.horizontal, big ? 14 : 11).padding(.vertical, big ? 9 : 7)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(big ? OCStyle.accent : fg.opacity(0.07)))
                    .textSelection(.enabled)
            }
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside ? id : (hovered == id ? nil : hovered) } }
        case .text(_, let t):
            assistant(t)
        case .tool(_, let name, let summary, let status, let a, let r, let diff):
            OCToolRow(name: name, summary: summary, status: status, added: a, removed: r, diff: diff, fg: fg, bordered: big)
        case .error(_, let t):
            Label(t, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5))
                .foregroundStyle(OCStyle.red)
        }
    }

    private func assistant(_ t: String) -> some View {
        OCMarkdownView(text: t, fg: fg, big: big)
    }
}

struct OCComposer: View {
    let fg: Color
    var big = false
    var placeholder = "Ask OpenCode…"
    @ObservedObject private var oc = OpenCodeClient.shared
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: big ? 10 : 0) {
            HStack(alignment: big ? .bottom : .center, spacing: 8) {
                TextField("", text: $oc.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: big ? 14 : 12.5))
                    .lineLimit(1...(big ? 8 : 4))
                    .focused($focused)
                    .onSubmit { oc.slashMatches != nil ? oc.runHighlightedSlash() : oc.send() }
                    .onKeyPress(.upArrow) { moveSlash(-1) }
                    .onKeyPress(.downArrow) { moveSlash(1) }
                    .onKeyPress(.tab) {
                        guard oc.slashMatches != nil else { return .ignored }
                        oc.runHighlightedSlash(); return .handled
                    }
                    .onKeyPress(.escape) {
                        guard oc.slashMatches != nil else { return .ignored }
                        oc.draft = ""; return .handled
                    }
                    .onChange(of: oc.draft) { _, _ in oc.slashIndex = 0 }
                    // Our own placeholder: the system one is too faint on the island's colors.
                    .background(alignment: .leading) {
                        if oc.draft.isEmpty {
                            Text(placeholder).font(.system(size: big ? 14 : 12.5))
                                .foregroundStyle(fg.opacity(0.42)).lineLimit(1).allowsHitTesting(false)
                        }
                    }
                    .padding(.vertical, big ? 2 : 5)
                if !big {
                    agentButton
                    Rectangle().fill(fg.opacity(0.16)).frame(width: 1, height: 15)
                    modelMenu
                    sendButton
                }
            }
            if big {
                HStack(spacing: 6) {
                    Button { oc.newSession() } label: {
                        Image(systemName: "plus").font(.system(size: 12, weight: .semibold))
                            .frame(width: 28, height: 28)
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(0.14)))
                    }
                    .buttonStyle(.plain).help("New session")
                    Spacer()
                    agentButton
                    modelMenu
                    sendButton
                }
            }
        }
        .padding(.leading, big ? 14 : 13).padding(.trailing, big ? 10 : 5)
        .padding(.vertical, big ? 12 : 5)
        .overlay(RoundedRectangle(cornerRadius: big ? 18 : 15, style: .continuous)
            .stroke(fg.opacity(focused ? 0.3 : 0.17), lineWidth: 1.2))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onChange(of: focused) { _, f in oc.composerFocused = f }
        .onDisappear { oc.composerFocused = false }
    }

    @State private var pickerOpen = false
    @State private var agentOpen = false

    private func moveSlash(_ d: Int) -> KeyPress.Result {
        guard let list = oc.slashMatches, !list.isEmpty else { return .ignored }
        oc.slashIndex = (oc.slashIndex + d + list.count) % list.count
        return .handled
    }

    private var agentButton: some View {
        Button {
            if big { agentOpen.toggle() } else { withAnimation(NotchView.morph) { oc.picker = oc.picker == .agent ? nil : .agent } }
        } label: {
            HStack(spacing: 3) {
                AgentGlyph(color: fg.opacity(0.85)).frame(width: 13, height: 13)
                Text(oc.currentAgentName).font(.system(size: big ? 12 : 11.5, weight: .medium)).lineLimit(1)
            }
            .foregroundStyle(fg.opacity(0.85))
            .frame(maxWidth: big ? 160 : 90)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .help("Agent")
        .popover(isPresented: $agentOpen, arrowEdge: .top) {
            OCAgentPicker(fg: .primary) { agentOpen = false }.frame(width: 340, height: 380).padding(10)
        }
    }

    /// Model button: the window shows a popover; the island swaps the transcript for the picker
    /// (a popover window would count as a click outside the island).
    private var modelMenu: some View {
        Button {
            if big { pickerOpen.toggle() } else { withAnimation(NotchView.morph) { oc.picker = oc.picker == .model ? nil : .model } }
        } label: {
            HStack(spacing: 3) {
                Text(oc.currentModelName)
                    .font(.system(size: big ? 12 : 11.5, weight: .medium)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .bold)).padding(.leading, 2)
            }
            .foregroundStyle(fg.opacity(0.85))
            .frame(maxWidth: big ? 200 : 120)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .popover(isPresented: $pickerOpen, arrowEdge: .top) {
            OCModelPicker(fg: .primary) { pickerOpen = false }
                .frame(width: 320, height: 380).padding(10)
        }
        .onAppear { if oc.models.isEmpty { oc.loadModels() } }
    }

    private var sendButton: some View {
        Button { oc.currentBusy && oc.draft.isEmpty ? oc.interrupt() : oc.send() } label: {
            Image(systemName: oc.currentBusy && oc.draft.isEmpty ? "stop.fill" : "arrow.up")
                .font(.system(size: big ? 13 : 13, weight: .semibold))
                .foregroundStyle(big ? Color.white : IslandColors.foreground(for: fg))
                .frame(width: big ? 32 : 30, height: big ? 32 : 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(big ? OCStyle.accent : fg))
        }
        .buttonStyle(.plain)
        .help(oc.currentBusy && oc.draft.isEmpty ? "Stop" : "Send")
    }
}

// MARK: - Model picker

/// Searchable list (type to filter, Enter picks the first match, Esc closes).
struct OCSearchList: View {
    struct Row: Identifiable { let id: String; let title: String; let subtitle: String; let selected: Bool }
    struct Action: Identifiable { var id: String { title }; let icon: String; let title: String; let run: () -> Void }
    let fg: Color
    let placeholder: String
    let rows: [Row]
    let loading: Bool
    let pick: (String) -> Void
    let close: () -> Void
    /// Buttons above the list ("New session", "Choose folder…").
    var actions: [Action] = []
    /// Rows get a delete button (asks once more before deleting).
    var onDelete: ((String) -> Void)? = nil
    @State private var query = ""
    @FocusState private var focused: Bool

    private var matches: [Row] {
        let words = query.lowercased().split(separator: " ")
        guard !words.isEmpty else { return rows }
        return rows.filter { r in
            let hay = (r.title + " " + r.subtitle + " " + r.id).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.5))
                TextField(placeholder, text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12.5))
                    .focused($focused)
                    .onSubmit { if let r = matches.first { pick(r.id); close() } }
                    .onExitCommand { close() }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(fg.opacity(0.4))
                    }.buttonStyle(.plain)
                }
                Button(action: close) {
                    Text("Done").font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 9).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 9).fill(fg.opacity(0.08)))

            ForEach(actions) { a in
                Button { a.run() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: a.icon).font(.system(size: 11, weight: .semibold)).frame(width: 14)
                        Text(a.title).font(.system(size: 12.5, weight: .medium))
                        Spacer()
                    }
                    .foregroundStyle(fg)
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(fg.opacity(0.06)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if rows.isEmpty {
                Text(loading ? "Loading…" : "Nothing here").font(.system(size: 12)).foregroundStyle(fg.opacity(0.5))
                    .frame(maxHeight: .infinity)
            } else if matches.isEmpty {
                Text("No match for “\(query)”").font(.system(size: 12)).foregroundStyle(fg.opacity(0.5))
                    .frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 1) { ForEach(matches) { r in row(r) } }
                }
            }
        }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func row(_ r: Row) -> some View {
        OCSearchRow(row: r, fg: fg, pick: { pick(r.id); close() }, onDelete: onDelete.map { d in { d(r.id) } })
    }
}

private struct OCSearchRow: View {
    let row: OCSearchList.Row
    let fg: Color
    let pick: () -> Void
    let onDelete: (() -> Void)?
    @State private var hover = false
    @State private var confirm = false

    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 12.5, weight: row.selected ? .semibold : .regular)).lineLimit(1)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.45)).lineLimit(1)
                }
            }
            Spacer()
            if let onDelete, hover || confirm {
                Button {
                    if confirm { onDelete() } else { confirm = true }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "trash")
                        if confirm { Text("Delete") }
                    }
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(confirm ? Color.white : fg.opacity(0.6))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 6).fill(confirm ? OCStyle.red : fg.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .help(confirm ? "Click again to delete" : "Delete")
            } else if row.selected {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(fg)
            }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 9).padding(.vertical, 5)
        .background(RoundedRectangle(cornerRadius: 7).fill(fg.opacity(row.selected ? 0.1 : hover ? 0.05 : 0)))
        .contentShape(Rectangle())
        .onTapGesture(perform: pick)
        .onHover { h in hover = h; if !h { confirm = false } }
    }
}

struct OCSessionPicker: View {
    let fg: Color
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        OCSearchList(fg: fg, placeholder: "Search sessions…",
                     rows: oc.sessions.map { s in
                         .init(id: s.id, title: s.title, subtitle: Self.ago(s.updated), selected: s.id == oc.currentID)
                     },
                     loading: false,
                     pick: { oc.currentID = $0 },
                     close: close,
                     actions: [.init(icon: "plus", title: "New session") { oc.startDraft() }],
                     onDelete: { oc.deleteSession($0) })
    }

    static func ago(_ ms: Double) -> String {
        guard ms > 0 else { return "" }
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f.localizedString(for: Date(timeIntervalSince1970: ms / 1000), relativeTo: Date())
    }
}

struct OCProjectPicker: View {
    let fg: Color
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        OCSearchList(fg: fg, placeholder: "Search folders…",
                     rows: oc.projects.map { p in
                         .init(id: p, title: (p as NSString).lastPathComponent,
                               subtitle: (p as NSString).abbreviatingWithTildeInPath, selected: p == oc.project)
                     },
                     loading: true,
                     pick: { oc.project = $0 },
                     close: close,
                     actions: [.init(icon: "folder.badge.plus", title: "Choose folder…") { oc.chooseProject() }])
            .onAppear { oc.loadProjects() }
    }
}

/// Context window: how full it is and what fills it (like the web app's context panel).
struct OCContextView: View {
    let fg: Color
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Context").font(.system(size: 13, weight: .semibold))
                Spacer()
                Button(action: close) {
                    Text("Done").font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
                }.buttonStyle(.plain)
            }
            if let c = oc.context {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(OCContextRing.k(c.used)).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                    Text(c.limit > 0 ? "of \(OCContextRing.k(c.limit)) tokens · \(Int(c.fraction * 100))%" : "tokens")
                        .font(.system(size: 12)).foregroundStyle(fg.opacity(0.6))
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(fg.opacity(0.1))
                        Capsule().fill(c.fraction > 0.85 ? OCStyle.orange : fg.opacity(0.85))
                            .frame(width: max(4, g.size.width * c.fraction))
                    }
                }
                .frame(height: 6)
                HStack(spacing: 14) {
                    stat("Compactions", "\(c.compactions)")
                    stat("Cache read", OCContextRing.k(c.cacheRead))
                    stat("New input", OCContextRing.k(c.lastInput))
                }
                Text("WHAT'S IN THE SESSION").font(.system(size: 9.5, weight: .bold)).tracking(0.6).foregroundStyle(fg.opacity(0.45))
                ScrollView {
                    VStack(spacing: 4) {
                        let top = max(1, c.buckets.first?.tokens ?? 1)
                        ForEach(c.buckets) { b in
                            HStack(spacing: 8) {
                                Text(Self.label(b.id)).font(.system(size: 11.5)).frame(width: 110, alignment: .leading)
                                GeometryReader { g in
                                    Capsule().fill(fg.opacity(0.35))
                                        .frame(width: max(3, g.size.width * Double(b.tokens) / Double(top)))
                                        .frame(maxHeight: .infinity, alignment: .center)
                                }
                                .frame(height: 5)
                                Text(OCContextRing.k(b.tokens)).font(.system(size: 11)).monospacedDigit()
                                    .foregroundStyle(fg.opacity(0.6)).frame(width: 48, alignment: .trailing)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                Button { oc.compact(); close() } label: {
                    Label("Compact now", systemImage: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 7).fill(fg.opacity(0.08)))
                }
                .buttonStyle(.plain)
                .disabled(oc.currentID == nil)
            } else {
                Text(oc.currentID == nil ? "Send a message to start the session." : "Loading…")
                    .font(.system(size: 12)).foregroundStyle(fg.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(fg)
        .onAppear { oc.loadContext() }
    }

    private func stat(_ t: String, _ v: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
            Text(t).font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
        }
    }

    static func label(_ id: String) -> String {
        switch id {
        case "shell": return "Shell output"
        case "files": return "Files"
        case "chat": return "Chat"
        case "compaction": return "Summary"
        case "codemode": return "Code mode"
        case "cm_catalog": return "Tool catalog"
        case "mcp": return "MCP"
        case "agents", "agents_global", "agents_local": return "Instructions"
        case "skills": return "Skills"
        case "baseline": return "System"
        case "reasoning": return "Reasoning"
        case "media": return "Images"
        case "notices": return "Notices"
        default: return id.capitalized
        }
    }
}

/// Small ring showing how full the context is; tap for details.
struct OCContextRing: View {
    let fg: Color
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        let f = oc.context?.fraction ?? 0
        HStack(spacing: 5) {
            ZStack {
                Circle().stroke(fg.opacity(0.18), lineWidth: 2.2)
                Circle().trim(from: 0, to: f).stroke(f > 0.85 ? OCStyle.orange : fg.opacity(0.85),
                                                     style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 12, height: 12)
            if let c = oc.context, c.limit > 0 {
                Text("\(Int(c.fraction * 100))%").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(fg.opacity(0.7))
            }
        }
    }

    static func k(_ n: Int) -> String {
        n >= 1_000_000 ? String(format: "%.1fM", Double(n) / 1_000_000)
            : n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)"
    }
}

struct OCModelPicker: View {
    let fg: Color
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        let cur = oc.currentModelID
        OCSearchList(fg: fg, placeholder: "Search models…",
                     rows: oc.models.map { m in
                         .init(id: m.id, title: m.name, subtitle: m.providerID, selected: m.id == cur)
                     },
                     loading: true,
                     pick: { id in if let m = oc.models.first(where: { $0.id == id }) { oc.setModel(m) } },
                     close: close)
            .onAppear { if oc.models.isEmpty { oc.loadModels() } }
    }
}

struct OCAgentPicker: View {
    let fg: Color
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        OCSearchList(fg: fg, placeholder: "Search agents…",
                     rows: oc.agents.map { a in
                         .init(id: a.id, title: a.name, subtitle: a.description, selected: oc.currentAgentID == a.id)
                     },
                     loading: true,
                     pick: { id in if let a = oc.agents.first(where: { $0.id == id }) { oc.setAgent(a) } },
                     close: close)
            .onAppear { if oc.agents.isEmpty { oc.loadAgents() } }
    }
}

/// "/" commands matching what was typed (arrow keys move, Enter / Tab runs, click runs).
struct OCSlashPalette: View {
    let fg: Color
    var big = false
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        let list = oc.slashMatches ?? []
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 1) {
                    if list.isEmpty {
                        Text("No command matches").font(.system(size: 12)).foregroundStyle(fg.opacity(0.5)).padding(10)
                    }
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                        Button { oc.slashIndex = i; oc.runHighlightedSlash() } label: {
                            HStack(spacing: 8) {
                                Text("/" + c.name).font(.system(size: big ? 13 : 12, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(fg).lineLimit(1)
                                Text(c.description).font(.system(size: big ? 12 : 11)).foregroundStyle(fg.opacity(0.5)).lineLimit(1)
                                Spacer()
                                if !c.builtin {
                                    Text("custom").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(fg.opacity(0.4))
                                }
                            }
                            .padding(.horizontal, 9).padding(.vertical, big ? 7 : 5)
                            .background(RoundedRectangle(cornerRadius: 7).fill(fg.opacity(i == oc.slashIndex ? 0.12 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
            }
            .onChange(of: oc.slashIndex) { _, i in proxy.scrollTo(i) }
            .onAppear { DispatchQueue.main.async { proxy.scrollTo(0, anchor: .top) } }
        }
        .id("slash-palette")
    }
}

// MARK: - Island tab

struct CodeTabView: View {
    let fg: Color
    var bg: Color = .black
    /// The island shows the context panel as a card beside itself (room on the right).
    var contextBeside = false
    @ObservedObject private var oc = OpenCodeClient.shared
    /// Chat area height (the island's resize grip changes it).
    @AppStorage("codeHeight") private var codeHeight = NotchMetrics.codeHeight

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .offline(let why) = oc.state {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.horizontal.circle").foregroundStyle(fg.opacity(0.5))
                    Text(why).font(.system(size: 12)).foregroundStyle(fg.opacity(0.7))
                    Spacer()
                    if UserDefaults.standard.bool(forKey: "ocServerOff") {
                        Button("Start server") { OpenCodeSetup.shared.start() }
                            .buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold))
                    } else {
                        Button("Retry") { oc.retry() }.buttonStyle(.plain).font(.system(size: 11.5, weight: .semibold))
                    }
                }
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 12).fill(fg.opacity(0.06)))
            } else {
                ForEach(oc.permissions) { p in OCPermissionCard(p: p, fg: fg, compact: true) }
                pickers
                Rectangle().fill(fg.opacity(0.08)).frame(height: 1)
                content
                    .frame(height: codeHeight)
                    .overlay { popupLayer }
                OCComposer(fg: fg, placeholder: "Type a prompt or /command…")
            }
        }
        .onAppear { oc.start(); oc.loadProjects() }
        .onDisappear { Log.write("opencode: code tab disappeared"); oc.picker = nil }
    }

    @ViewBuilder private var content: some View {
        if let f = oc.forms.first {
            ScrollView { OCFormCard(form: f, fg: fg).id(f.id) }
                .scrollIndicators(.never)
        } else if oc.slashMatches != nil {
            OCSlashPalette(fg: fg)
        } else if oc.items.isEmpty && oc.streaming.isEmpty && !oc.currentBusy && oc.current?.revert == nil {
            VStack(spacing: 4) {
                Text(oc.state == .connecting ? "Connecting to OpenCode…" : "New session")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(fg.opacity(0.75))
                Text("in \((oc.project as NSString).abbreviatingWithTildeInPath) · \(oc.currentAgentName) · \(oc.currentModelName)")
                    .font(.system(size: 11)).foregroundStyle(fg.opacity(0.45)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            OCTranscript(fg: fg)
        }
    }

    // MARK: Popovers (float over the chat instead of replacing it)

    private func closePicker() { withAnimation(.easeOut(duration: 0.15)) { oc.picker = nil } }

    @ViewBuilder private var popupLayer: some View {
        if let p = oc.picker, !(p == .context && contextBeside) {
            ZStack(alignment: alignment(p)) {
                // Click outside the popover closes it.
                Color.black.opacity(0.001).onTapGesture(perform: closePicker)
                popover(p)
                    .padding(8)
                    .frame(width: popWidth(p), height: min(codeHeight - 6, popHeight(p)))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(bg))
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.04)))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(fg.opacity(0.12)))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .shadow(color: .black.opacity(0.22), radius: 12, y: 4)
                    .padding(.top, 2)
                    .transition(.asymmetric(insertion: .scale(scale: 0.96, anchor: anchor(p)).combined(with: .opacity),
                                            removal: .opacity))
            }
        }
    }

    @ViewBuilder private func popover(_ p: OpenCodeClient.PickerKind) -> some View {
        switch p {
        case .project: OCProjectPicker(fg: fg, close: closePicker)
        case .session: OCSessionPicker(fg: fg, close: closePicker)
        case .model: OCModelPicker(fg: fg, close: closePicker)
        case .agent: OCAgentPicker(fg: fg, close: closePicker)
        case .theme: OCThemePicker(fg: fg, close: closePicker)
        case .context: OCContextView(fg: fg, close: closePicker).padding(6)
        }
    }

    private func alignment(_ p: OpenCodeClient.PickerKind) -> Alignment {
        switch p {
        case .project, .session: return .topLeading
        case .context: return .topTrailing
        case .model, .agent, .theme: return .bottomTrailing
        }
    }

    private func anchor(_ p: OpenCodeClient.PickerKind) -> UnitPoint {
        switch alignment(p) {
        case .topLeading: return .topLeading
        case .topTrailing: return .topTrailing
        default: return .bottomTrailing
        }
    }

    private func popWidth(_ p: OpenCodeClient.PickerKind) -> CGFloat {
        switch p {
        case .agent: return 260
        case .context: return 300
        default: return 340
        }
    }

    private func popHeight(_ p: OpenCodeClient.PickerKind) -> CGFloat {
        switch p {
        case .agent: return 240
        case .context: return 420
        default: return 320
        }
    }

    private var pickers: some View {
        HStack(spacing: 6) {
            Button { toggle(.project) } label: {
                chip(icon: "folder", (oc.project as NSString).lastPathComponent, open: oc.picker == .project)
            }
            .buttonStyle(.plain).help(oc.project)
            Button { toggle(.session) } label: {
                chip(icon: nil, oc.drafting ? "New session" : (oc.current?.title ?? "Sessions"), open: oc.picker == .session)
            }
            .buttonStyle(.plain)
            Spacer()
            Button { oc.loadContext(); toggle(.context) } label: {
                OCContextRing(fg: fg)
                    .padding(.horizontal, 9).frame(height: 28)
                    .background(OCStyle.surface(fg, active: oc.picker == .context))
            }
            .buttonStyle(.plain).help("Context usage")
            iconButton("plus", help: "New session") { oc.startDraft() }
            iconButton("safari", help: "Open OpenCode web") { oc.openWeb() }
        }
    }

    private func toggle(_ k: OpenCodeClient.PickerKind) {
        withAnimation(NotchView.morph) { oc.picker = oc.picker == k ? nil : k }
    }

    private func chip(icon: String?, _ text: String, open: Bool = false) -> some View {
        HStack(spacing: 5) {
            if let icon { Image(systemName: icon).font(.system(size: 11, weight: .medium)).foregroundStyle(fg.opacity(0.85)) }
            Text(text).font(.system(size: 12, weight: .semibold)).kerning(-0.2).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: 170, alignment: .leading).fixedSize(horizontal: true, vertical: false)
            Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 8.5, weight: .bold)).foregroundStyle(fg.opacity(0.7))
                .padding(.leading, 2)
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 10).frame(height: 28)
        .background(OCStyle.surface(fg, active: open))
        .contentShape(Rectangle())
    }

    private func iconButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(fg)
                .frame(width: 28, height: 28)
                .background(OCStyle.surface(fg))
        }
        .buttonStyle(.plain).help(help)
    }
}

/// Idle pill content for OpenCode (agent working / waiting for permission).
struct OCPillContent: View {
    let fg: Color
    let k: CGFloat
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        if !oc.permissions.isEmpty {
            HStack(spacing: 7 * k) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                Text("OpenCode").lineLimit(1)
                Spacer(minLength: 6)
                Text("Needs permission").foregroundStyle(OCStyle.orange).lineLimit(1)
            }
        } else if !oc.forms.isEmpty {
            HStack(spacing: 7 * k) {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(fg)
                Text("OpenCode").lineLimit(1)
                Spacer(minLength: 6)
                Text("Has a question").foregroundStyle(fg.opacity(0.75)).lineLimit(1)
            }
        } else if let sid = oc.pillSession {
            HStack(spacing: 7 * k) {
                let label = oc.activity[sid] ?? "thinking"
                OCActivityIcon(kind: OCActivity.kind(label), color: fg, size: 11 * k)
                Text(OCActivity.text(label)).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(fg.opacity(0.8))
                Spacer(minLength: 6)
                if let since = oc.busySince[sid] {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(ActivityCenter.format(ctx.date.timeIntervalSince(since))).foregroundStyle(fg.opacity(0.55))
                    }
                }
            }
        }
    }
}


/// Header pill on the Code tab: the session's agent and what it's doing, with a stop button.
struct OCSessionPill: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        let busy = oc.currentBusy
        HStack(spacing: 9) {
            OpenCodeMark(color: bg).frame(width: 13, height: 16)
            VStack(alignment: .leading, spacing: 0) {
                Text("OpenCode · \(oc.currentAgentName)").font(.system(size: 11, weight: .semibold)).lineLimit(1)
                Text(status).font(.system(size: 10)).foregroundStyle(bg.opacity(0.6)).lineLimit(1)
            }
            .frame(maxWidth: 190, alignment: .leading)
            if busy {
                Rectangle().fill(bg.opacity(0.2)).frame(width: 1, height: 18)
                Button { oc.interrupt() } label: {
                    Image(systemName: "stop.fill").font(.system(size: 8))
                        .frame(width: 20, height: 20)
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(bg.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain).help("Stop")
            }
        }
        .foregroundStyle(bg)
        .padding(.leading, 12).padding(.trailing, busy ? 7 : 14).frame(height: 32)
        .background(Capsule().fill(fg))
        .fixedSize()
        .animation(.easeOut(duration: 0.15), value: busy)
    }

    private var status: String {
        if !oc.forms.isEmpty { return "Has a question" }
        if !oc.permissions.isEmpty { return "Needs permission" }
        if let sid = oc.currentID, let a = oc.activity[sid] { return OCActivity.text(a) }
        if oc.drafting { return "New session" }
        return oc.current == nil ? "Not connected" : "Idle"
    }
}

/// The OpenCode mark: a tall square frame with the lower half of its window filled in.
/// The agent, drawn as a small character: a rounded head with two eyes and an antenna.
struct AgentGlyph: View {
    var color: Color

    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let line = max(1.2, w * 0.1)
            // Antenna
            var stem = Path()
            stem.move(to: CGPoint(x: w / 2, y: h * 0.12))
            stem.addLine(to: CGPoint(x: w / 2, y: h * 0.3))
            ctx.stroke(stem, with: .color(color), style: StrokeStyle(lineWidth: line, lineCap: .round))
            ctx.fill(Path(ellipseIn: CGRect(x: w / 2 - w * 0.09, y: 0, width: w * 0.18, height: w * 0.18)), with: .color(color))
            // Head
            let head = CGRect(x: w * 0.08, y: h * 0.3, width: w * 0.84, height: h * 0.64)
            ctx.stroke(Path(roundedRect: head, cornerRadius: w * 0.24), with: .color(color), lineWidth: line)
            // Eyes
            let eye = w * 0.15
            for x in [w * 0.33, w * 0.67] {
                ctx.fill(Path(ellipseIn: CGRect(x: x - eye / 2, y: h * 0.56 - eye / 2, width: eye, height: eye)), with: .color(color))
            }
        }
    }
}

struct OpenCodeMark: View {
    var color: Color = .primary

    var body: some View {
        GeometryReader { g in
            // Measured on OpenCode's own icon: a 100×124 frame, 26 units thick.
            let s = min(g.size.width / 100, g.size.height / 124)
            let ox = (g.size.width - 100 * s) / 2, oy = (g.size.height - 124 * s) / 2
            let r = { (x: CGFloat, y: CGFloat, w: CGFloat, h: CGFloat) in
                CGRect(x: ox + x * s, y: oy + y * s, width: w * s, height: h * s)
            }
            ZStack {
                Path { p in p.addRect(r(0, 0, 100, 124)); p.addRect(r(26, 26, 48, 74)) }
                    .fill(color, style: FillStyle(eoFill: true))
                Path { p in p.addRect(r(26, 52, 48, 48)) }.fill(color.opacity(0.4))
            }
        }
    }
}

import AppKit
import UniformTypeIdentifiers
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
    static var green: Color { IslandColors.green }
    static let red = Color(hex: "#FF453A")
    static let orange = Color(hex: "#FF9F0A")

    static func toolIcon(_ name: String) -> String {
        switch name {
        case "edit", "write", "patch", "multiedit": return "pencil"
        case "shell", "bash": return "terminal"
        case "read": return "doc.text"
        case "grep", "glob", "search", "find", "list": return "magnifyingglass"
        case "webfetch", "websearch", "fetch": return "globe"
        case "task", "agent": return "person.2"
        case "todowrite", "todo": return "checklist"
        case "compact": return "arrow.down.right.and.arrow.up.left"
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

    /// The same as a question ("Run a shell command?"); actions without a label are named.
    static func permissionQuestion(_ action: String) -> String {
        let label = permissionLabel(action)
        return label == action.capitalized ? "Allow \(action)?" : label + "?"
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
    let bg: Color
    @ObservedObject private var oc = OpenCodeClient.shared

    /// Rough height, so the chat above can make room for it.
    static func height(_ p: OpenCodeClient.Permission) -> CGFloat {
        102 + 17 * CGFloat(min(3, max(1, p.resources.count)))
    }

    private var warning: Color { IslandColors.themed(OCStyle.orange, on: bg) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(warning)
                Text(OCStyle.permissionQuestion(p.action)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer()
                if let s = oc.sessions.first(where: { $0.id == p.sessionID }) {
                    Text(s.title).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.7)).lineLimit(1)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array((p.resources.isEmpty ? [p.message] : p.resources).prefix(3).enumerated()), id: \.offset) { _, r in
                    Text(r).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(fg.opacity(0.9))
                        .lineLimit(2).textSelection(.enabled)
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
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(warning.opacity(0.13)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(warning.opacity(0.38), lineWidth: 1))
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
    @AppStorage("codeTheme") private var codeTheme = "rynamic"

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

    /// Same look as code blocks: the code theme's colors, syntax by file extension, soft row tints.
    private var diffView: some View {
        OCCodeBlock(code: diff.joined(separator: "\n"), lang: "diff", theme: CodeTheme.named(codeTheme), fg: fg,
                    size: 10.5, syntax: (summary as NSString).pathExtension, numbered: false, embedded: true)
    }
}

/// Assistant markdown (inline styles only; keeps line breaks).
func ocMarkdown(_ s: String) -> AttributedString {
    (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
}

struct OCTranscript: View {
    let fg: Color
    var big = false
    /// Off where the layout already shows what the agent is doing.
    var showsActivity = true
    @ObservedObject private var oc = OpenCodeClient.shared

    /// The chat fades out under the controls above it instead of being cut off.
    private static let fade: CGFloat = 22

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: big ? 12 : 7) {
                    ForEach(oc.visibleItems) { item in row(item).id(item.id) }
                    if oc.current?.revert != nil { revertBanner.id("revert") }
                    if !oc.streaming.isEmpty {
                        assistant(oc.streaming).id("streaming")
                    }
                    if oc.currentBusy && showsActivity {
                        HStack(spacing: 6) {
                            OCActivityIcon(kind: OCActivity.kind(rawActivity), color: fg.opacity(0.75), size: big ? 13 : 11)
                            Text(statusText).font(.system(size: big ? 12 : 11, weight: .medium)).foregroundStyle(fg.opacity(0.55))
                        }
                        .id("busy")
                    }
                    Color.clear.frame(height: 1).id("bottom")
                }
                .padding(.top, big ? 2 : Self.fade - 4).padding(.bottom, 2)
            }
            .defaultScrollAnchor(.bottom)
            .mask {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(big ? 1 : 0), .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.fade)
                    Color.black
                }
            }
            .onAppear { settle(proxy) }
            .onChange(of: oc.items.count) { old, new in
                // A whole history arriving: jump (rows below aren't measured yet, so scroll again once they are).
                if old == 0 || new - old > 2 { settle(proxy) }
                else { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            .onChange(of: oc.items.last?.id) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: oc.streaming) { _, _ in proxy.scrollTo("bottom", anchor: .bottom) }
            .onChange(of: oc.currentID) { _, _ in settle(proxy) }
        }
    }

    /// Scroll to the end, then again after the lazy rows have been laid out (their real heights
    /// replace estimates, which otherwise leaves the view stuck in the middle of a long chat).
    private func settle(_ proxy: ScrollViewProxy) {
        proxy.scrollTo("bottom", anchor: .bottom)
        for delay in [0.05, 0.2, 0.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { proxy.scrollTo("bottom", anchor: .bottom) }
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
                VStack(alignment: .trailing, spacing: 5) {
                    if let files = oc.sentFiles[id], !files.isEmpty {
                        OCSentAttachments(files: files, fg: fg)
                    }
                    if !t.isEmpty {
                        Text(t).font(.system(size: big ? 13.5 : 12.5, weight: big ? .regular : .medium))
                            .foregroundStyle(big ? Color.white : fg)
                            .padding(.horizontal, big ? 14 : 11).padding(.vertical, big ? 9 : 7)
                            .background(bubble.fill(big ? OCStyle.accent : bubbleColor))
                            .textSelection(.enabled)
                    }
                }
            }
            // A little air before each question, so the turns read apart.
            .padding(.top, big || id == oc.visibleItems.first?.id ? 0 : 7)
            .contentShape(Rectangle())
            .onHover { inside in withAnimation(.easeOut(duration: 0.12)) { hovered = inside ? id : (hovered == id ? nil : hovered) } }
        case .text(_, let t):
            assistant(t)
        case .tool(let id, let name, let summary, let status, let a, let r, let diff):
            if OpenCodeClient.isSubagentTool(name), oc.subagents[id] != nil {
                OCSubagentRow(id: id, fg: fg, bordered: big)
            } else {
                OCToolRow(name: name, summary: summary, status: status, added: a, removed: r, diff: diff, fg: fg, bordered: big)
            }
        case .error(_, let t):
            Label(t, systemImage: "exclamationmark.triangle.fill").font(.system(size: 11.5))
                .foregroundStyle(OCStyle.red)
        }
    }

    private var bubble: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: 14, bottomLeadingRadius: 14, bottomTrailingRadius: big ? 14 : 5,
                               topTrailingRadius: 14, style: .continuous)
    }

    private var bubbleColor: Color {
        guard let accent = IslandColors.accent else { return fg.opacity(0.08) }
        return accent.opacity(0.17)
    }

    private func assistant(_ t: String) -> some View {
        OCMarkdownView(text: t, fg: fg, big: big)
    }
}

struct OCComposer: View {
    let fg: Color
    var bg: Color = .black
    var big = false
    /// Two rows, with the project, the session and the context in the lower one ("Prompt box" layout).
    var deck = false
    /// Deck only: too narrow for the agent's name.
    var narrow = false
    var toggle: (OpenCodeClient.PickerKind) -> Void = { _ in }
    var placeholder = "Ask OpenCode…"
    @ObservedObject private var oc = OpenCodeClient.shared
    @FocusState private var focused: Bool

    @State private var pasteMonitor: Any?
    @State private var dropping = false

    /// Height of the activity strip on top of the deck.
    static let stripHeight: CGFloat = 30
    /// The strip shows while the agent works (a permission or a question has its own card).
    static func showsStrip(_ oc: OpenCodeClient) -> Bool { oc.currentBusy && !oc.needsYou }

    private var radius: CGFloat { big ? 18 : deck ? 17 : 15 }

    var body: some View {
        Group {
            if deck { deckBody } else { lineBody }
        }
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .stroke(dropping ? (IslandColors.accent ?? fg) : fg.opacity(focused ? 0.3 : 0.17),
                    lineWidth: dropping ? 2 : 1.2))
        .contentShape(Rectangle())
        .onTapGesture { focused = true }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropping) { providers in drop(providers) }
        .onChange(of: focused) { _, f in
            oc.composerFocused = f
            f ? installPasteMonitor() : removePasteMonitor()
        }
        .onDisappear { oc.composerFocused = false; removePasteMonitor() }
    }

    private var promptField: some View {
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
    }

    private var lineBody: some View {
        VStack(alignment: .leading, spacing: big ? 10 : 0) {
            if !oc.attachments.isEmpty { attachmentChips.padding(.top, big ? 0 : 5).padding(.bottom, big ? 0 : 3) }
            HStack(alignment: big ? .bottom : .center, spacing: 8) {
                if !big { attachButton }
                promptField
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
                    attachButton
                        .frame(width: 28, height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(0.14)))
                    Spacer()
                    agentButton
                    modelMenu
                    sendButton
                }
            }
        }
        .padding(.leading, big ? 14 : 13).padding(.trailing, big ? 10 : 5)
        .padding(.vertical, big ? 12 : 5)
    }

    // MARK: Deck

    private var deckBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if Self.showsStrip(oc) { strip.transition(.opacity) }
            if !oc.attachments.isEmpty { attachmentChips.padding(.horizontal, 10).padding(.top, 9) }
            promptField
                .padding(.horizontal, 13).padding(.top, 11).padding(.bottom, 8)
            HStack(spacing: 5) {
                attachButton.frame(width: 24, height: 24)
                projectChip
                sessionChip
                Spacer(minLength: 2)
                contextButton
                separator
                if narrow { agentIcon } else { agentButton }
                separator
                modelMenu
                sendButton.padding(.leading, 2)
            }
            .padding(.leading, 7).padding(.trailing, 6).padding(.bottom, 6)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .animation(.easeOut(duration: 0.2), value: Self.showsStrip(oc))
    }

    /// What the agent is doing, on the prompt box's top edge, in the color of the agent's pill.
    private var strip: some View {
        let label = oc.currentID.flatMap { oc.activity[$0] } ?? "thinking"
        return HStack(spacing: 8) {
            OCActivityIcon(kind: OCActivity.kind(label), color: fg, size: 11)
            Text(OCActivity.text(label)).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 6)
            if let since = oc.currentID.flatMap({ oc.busySince[$0] }) {
                OCElapsed(since: since).foregroundStyle(fg.opacity(0.75))
            }
        }
        .font(.system(size: 11.5, weight: .semibold))
        .foregroundStyle(fg)
        .padding(.horizontal, 13)
        .frame(height: Self.stripHeight)
        .background { AgentWash(fg: fg, bg: bg) }
    }

    private var separator: some View {
        Rectangle().fill(fg.opacity(0.16)).frame(width: 1, height: 15)
    }

    private var projectChip: some View {
        deckChip((oc.project as NSString).lastPathComponent, open: oc.picker == .project, help: oc.project,
                 action: { toggle(.project) }) {
            Image(systemName: "folder").font(.system(size: 10, weight: .medium))
        }
    }

    private var sessionChip: some View {
        deckChip(oc.drafting ? "New session" : (oc.current?.title ?? "Sessions"), open: oc.picker == .session,
                 help: "Switch session", action: { toggle(.session) }) {
            if !oc.otherActive.isEmpty { OCOthersIcon(fg: fg, bg: bg, size: 9) }
        }
    }

    private func deckChip<Icon: View>(_ text: String, open: Bool, help: String, action: @escaping () -> Void,
                                      @ViewBuilder icon: () -> Icon) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                icon()
                Text(text).font(.system(size: 11, weight: .semibold)).kerning(-0.1).lineLimit(1)
                Image(systemName: open ? "chevron.up" : "chevron.down").font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(fg.opacity(0.7))
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 7).frame(height: 24)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fg.opacity(open ? 0.12 : 0.055)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }

    private var contextButton: some View {
        Button { oc.loadContext(); toggle(.context) } label: {
            OCContextRing(fg: fg).padding(.horizontal, 3).frame(height: 24).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize().help("Context usage")
    }

    private var agentIcon: some View {
        Button { toggle(.agent) } label: {
            AgentGlyph(color: fg.opacity(0.85)).frame(width: 13, height: 13)
                .padding(.vertical, 5).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Agent: \(oc.currentAgentName)")
    }

    private var attachButton: some View {
        Button { oc.chooseAttachments() } label: {
            Image(systemName: "paperclip").font(.system(size: big ? 12 : 11.5, weight: .semibold))
                .foregroundStyle(fg.opacity(0.7))
                .frame(width: big ? 28 : 20, height: big ? 28 : 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Attach files or images (or drop them here, or paste an image)")
    }

    private var attachmentChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(oc.attachments) { a in
                    OCAttachmentPreviewButton(attachment: a, fg: fg) {
                    HStack(spacing: 5) {
                        if let t = a.thumbnail {
                            Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                                .frame(width: 22, height: 22).clipShape(RoundedRectangle(cornerRadius: 4))
                        } else {
                            Image(systemName: "doc").font(.system(size: 11)).foregroundStyle(fg.opacity(0.7))
                                .frame(width: 22, height: 22)
                        }
                        Text(a.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 140, alignment: .leading)
                        Button { oc.removeAttachment(a) } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(fg.opacity(0.6))
                                .frame(width: 14, height: 14).background(Circle().fill(fg.opacity(0.1)))
                        }
                        .buttonStyle(.plain).help("Remove")
                    }
                    .foregroundStyle(fg)
                    .padding(.leading, 3).padding(.trailing, 5).padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 7).fill(fg.opacity(0.08)))
                    }
                }
            }
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                handled = true
                _ = p.loadObject(ofClass: URL.self) { u, _ in
                    if let u { DispatchQueue.main.async { oc.attach(fileURLs: [u]) } }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                handled = true
                _ = p.loadObject(ofClass: NSImage.self) { img, _ in
                    if let img = img as? NSImage { DispatchQueue.main.async { oc.attach(image: img) } }
                }
            }
        }
        return handled
    }

    /// ⌘V with an image or files on the pasteboard attaches them; plain text pastes as usual.
    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { e in
            guard e.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  e.charactersIgnoringModifiers?.lowercased() == "v", focused else { return e }
            return oc.pasteAttachments() ? nil : e
        }
    }

    private func removePasteMonitor() {
        if let m = pasteMonitor { NSEvent.removeMonitor(m) }
        pasteMonitor = nil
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
        Button { oc.currentBusy && oc.draft.isEmpty && oc.attachments.isEmpty ? oc.interrupt() : oc.send() } label: {
            Image(systemName: oc.currentBusy && oc.draft.isEmpty && oc.attachments.isEmpty ? "stop.fill" : "arrow.up")
                .font(.system(size: big ? 13 : 13, weight: .semibold))
                .foregroundStyle(big ? Color.white : IslandColors.accent != nil ? IslandColors.santoryuBase : IslandColors.foreground(for: fg))
                .frame(width: big ? 32 : 30, height: big ? 32 : 30)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(big ? OCStyle.accent : IslandColors.accent ?? fg))
        }
        .buttonStyle(.plain)
        .help(oc.currentBusy && oc.draft.isEmpty ? "Stop" : "Send")
    }
}

// MARK: - Model picker

/// Searchable list (type to filter, Enter picks the first match, Esc closes).
struct OCSearchList: View {
    struct Row: Identifiable {
        let id: String; let title: String; let subtitle: String; let selected: Bool
        /// Sessions: working, or waiting on the user (the subtitle says what).
        var working = false, waiting = false
    }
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
                TextField("", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12.5))
                    .islandPlaceholder(placeholder, show: query.isEmpty, fg: fg, size: 12.5)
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
            if row.waiting {
                Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(OCStyle.orange)
                    .frame(width: 13)
            } else if row.working {
                OCSpinner(color: fg.opacity(0.7), size: 10).frame(width: 13)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.system(size: 12.5, weight: row.selected ? .semibold : .regular)).lineLimit(1)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle).font(.system(size: 10.5, weight: row.waiting ? .semibold : .regular))
                        .foregroundStyle(fg.opacity(row.waiting || row.working ? 0.8 : 0.45)).lineLimit(1)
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
    /// The layout has no web button of its own.
    var web = false
    let close: () -> Void
    @ObservedObject private var oc = OpenCodeClient.shared
    var body: some View {
        OCSearchList(fg: fg, placeholder: "Search sessions…",
                     rows: oc.sessions.map { s in
                         .init(id: s.id, title: s.title, subtitle: subtitle(s), selected: s.id == oc.currentID,
                               working: oc.busy.contains(s.id), waiting: oc.waitsOnYou(s.id))
                     },
                     loading: false,
                     pick: { oc.currentID = $0 },
                     close: close,
                     actions: actions,
                     onDelete: { oc.deleteSession($0) })
    }

    private var actions: [OCSearchList.Action] {
        var all: [OCSearchList.Action] = [.init(icon: "plus", title: "New session") { oc.startDraft() }]
        if web && !oc.isClaude && !oc.isAntigravity {
            all.append(.init(icon: "safari", title: "Open in OpenCode web") { oc.openWeb(); close() })
        }
        return all
    }

    /// What a session at work is doing, otherwise when it was last used.
    private func subtitle(_ s: OpenCodeClient.Session) -> String {
        if oc.permissions.contains(where: { $0.sessionID == s.id }) { return "Needs permission" }
        if oc.forms.contains(where: { $0.sessionID == s.id }) { return "Has a question" }
        if oc.busy.contains(s.id) { return OCActivity.text(oc.activity[s.id] ?? "thinking") }
        return Self.ago(s.updated)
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
                OCContextBar(usage: c, fg: fg)
                HStack(spacing: 14) {
                    stat("Compactions", "\(c.compactions)")
                    stat("Cache read", OCContextRing.k(c.cacheRead))
                    stat("New input", OCContextRing.k(c.lastInput))
                }
                if (oc.isClaude || oc.isAntigravity) && !oc.usageLimits.isEmpty { OCUsageLimits(fg: fg) }
                Text("WHAT'S IN THE SESSION").font(.system(size: 9.5, weight: .bold)).tracking(0.6).foregroundStyle(fg.opacity(0.45))
                ScrollView {
                    VStack(spacing: 4) {
                        let colors = OCContextBar.colors(c, fg: fg)
                        ForEach(Array(c.buckets.enumerated()), id: \.element.id) { i, b in
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2.5).fill(colors[i]).frame(width: 10, height: 10)
                                Text(Self.label(b.id)).font(.system(size: 11.5)).lineLimit(1)
                                Spacer(minLength: 6)
                                Text(OCContextRing.k(b.tokens)).font(.system(size: 11)).monospacedDigit()
                                    .foregroundStyle(fg.opacity(0.6))
                                Text(c.limit > 0 ? String(format: "%.1f%%", Double(b.tokens) / Double(c.limit) * 100) : "")
                                    .font(.system(size: 11)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                        if c.limit > 0 {
                            let free = max(0, c.limit - c.used)
                            HStack(spacing: 8) {
                                RoundedRectangle(cornerRadius: 2.5).fill(fg.opacity(0.12)).frame(width: 10, height: 10)
                                Text("Free space").font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.6))
                                Spacer(minLength: 6)
                                Text(OCContextRing.k(free)).font(.system(size: 11)).monospacedDigit()
                                    .foregroundStyle(fg.opacity(0.6))
                                Text(String(format: "%.1f%%", Double(free) / Double(c.limit) * 100))
                                    .font(.system(size: 11)).monospacedDigit().foregroundStyle(fg.opacity(0.6))
                                    .frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                Text("Type /compact in the prompt to summarize older messages.")
                    .font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.5))
            } else {
                Text(oc.currentID == nil ? "Send a message to start the session." : "Loading…")
                    .font(.system(size: 12)).foregroundStyle(fg.opacity(0.5))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(fg)
        .onAppear { oc.loadContext(detailed: true) }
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
        default: return id.contains(" ") || id.first?.isUppercase == true ? id : id.capitalized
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
                // Rows are identified by command name (not position), so the list never shows
                // stale rows after the query changes.
                VStack(spacing: 1) {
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
                    }
                }
            }
            .onChange(of: oc.slashIndex) { _, i in
                let l = oc.slashMatches ?? []
                if l.indices.contains(i) { proxy.scrollTo(l[i].id) }
            }
            .onChange(of: oc.draft) { _, _ in
                if let first = oc.slashMatches?.first { proxy.scrollTo(first.id, anchor: .top) }
            }
            .onAppear { DispatchQueue.main.async { if let first = list.first { proxy.scrollTo(first.id, anchor: .top) } } }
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
    @AppStorage("codeWidth") private var codeWidth = Double(NotchMetrics.codeWidth)
    @AppStorage(CodeLook.key) private var lookID = CodeLook.standard.rawValue
    @Environment(\.islandLook) private var islandLook

    private var look: CodeLook { CodeLook(rawValue: lookID) ?? .standard }
    private var narrow: Bool { codeWidth < 560 }

    /// Height of the chat and the permission cards under it. The strip and the cards take their
    /// room from the chat, so the island doesn't jump while the agent works.
    private var room: CGFloat {
        var h = CGFloat(codeHeight) + look.spare(in: islandLook)
        if look == .prompt && OCComposer.showsStrip(oc) { h -= OCComposer.stripHeight }
        let cards = oc.permissions.reduce(CGFloat(0)) { $0 + OCPermissionCard.height($1) + 9 }
        return max(h, cards + 90)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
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
                if look == .bar {
                    OCSessionBar(fg: fg, bg: bg, narrow: narrow, toggle: toggle).padding(.bottom, 7)
                }
                VStack(spacing: 9) {
                    content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    ForEach(oc.permissions) { p in OCPermissionCard(p: p, fg: fg, bg: bg) }
                }
                .frame(height: room)
                .overlay { popupLayer }
                OCComposer(fg: fg, bg: bg, deck: look == .prompt, narrow: narrow, toggle: toggle,
                           placeholder: "Type a prompt or /command…")
                    .padding(.top, 10)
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
                OCAvatar(fg: fg, size: 38).padding(.bottom, 6)
                Text(oc.state == .connecting ? "Connecting to OpenCode…" : "New session")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(fg.opacity(0.75))
                Text("in \((oc.project as NSString).abbreviatingWithTildeInPath) · \(oc.currentAgentName) · \(oc.currentModelName)")
                    .font(.system(size: 11)).foregroundStyle(fg.opacity(0.45)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            OCTranscript(fg: fg, showsActivity: false)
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
                    .frame(width: popWidth(p), height: min(room - 6, popHeight(p)))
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
        case .session: OCSessionPicker(fg: fg, web: look == .prompt || narrow, close: closePicker)
        case .model: OCModelPicker(fg: fg, close: closePicker)
        case .agent: OCAgentPicker(fg: fg, close: closePicker)
        case .theme: OCThemePicker(fg: fg, close: closePicker)
        case .context: OCContextView(fg: fg, close: closePicker).padding(6)
        }
    }

    private func alignment(_ p: OpenCodeClient.PickerKind) -> Alignment {
        // Next to the button that opens them: the bar on top, or the prompt box.
        switch p {
        case .project, .session: return look == .bar ? .topLeading : .bottomLeading
        case .context: return look == .bar ? .topTrailing : .bottomTrailing
        case .model, .agent, .theme: return .bottomTrailing
        }
    }

    private func anchor(_ p: OpenCodeClient.PickerKind) -> UnitPoint {
        switch alignment(p) {
        case .topLeading: return .topLeading
        case .topTrailing: return .topTrailing
        case .bottomLeading: return .bottomLeading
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

    private func toggle(_ k: OpenCodeClient.PickerKind) {
        withAnimation(NotchView.morph) { oc.picker = oc.picker == k ? nil : k }
    }
}

/// Idle pill content for OpenCode (agent working / waiting for permission).
struct OCPillContent: View {
    let fg: Color
    let k: CGFloat
    var hovered = false
    @ObservedObject private var oc = OpenCodeClient.shared
    @ObservedObject private var thinking = OCThinking.shared

    private func pillButton(_ t: String, strong: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 10.5 * k, weight: .semibold))
                .foregroundStyle(strong ? IslandColors.foreground(for: fg) : fg)
                .padding(.horizontal, 8 * k).padding(.vertical, 3 * k)
                .background(Capsule().fill(strong ? fg : fg.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    var body: some View {
        if let p = oc.permissions.first, hovered {
            // Hovered: answer right from the pill.
            HStack(spacing: 6 * k) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                Text(OCStyle.permissionLabel(p.action) + " " + (p.resources.first ?? p.message))
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(fg.opacity(0.85))
                Spacer(minLength: 4)
                pillButton("Deny", strong: false) { oc.reply(p, "reject") }
                pillButton("Allow", strong: false) { oc.reply(p, "once") }
                pillButton("Always", strong: true) { oc.reply(p, "always") }
            }
            .transition(.opacity)
        } else if !oc.permissions.isEmpty {
            HStack(spacing: 7 * k) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                Text(CodeAgentKind.current.title).lineLimit(1)
                Spacer(minLength: 6)
                Text("Needs permission").foregroundStyle(OCStyle.orange).lineLimit(1)
            }
        } else if !oc.forms.isEmpty {
            HStack(spacing: 7 * k) {
                Image(systemName: "questionmark.bubble.fill").foregroundStyle(fg)
                Text(CodeAgentKind.current.title).lineLimit(1)
                Spacer(minLength: 6)
                Text("Has a question").foregroundStyle(fg.opacity(0.75)).lineLimit(1)
            }
        } else if let sid = oc.pillSession, hovered, (oc.activity[sid] ?? "thinking") == "thinking",
                  !thinking.line(sid).isEmpty {
            // Hovered while it thinks: the pill grows down and shows the end of its reasoning.
            VStack(alignment: .leading, spacing: 4 * k) {
                HStack(spacing: 7 * k) {
                    OCActivityIcon(kind: .thinking, color: fg, size: 11 * k)
                    Text("Thinking").foregroundStyle(fg.opacity(0.8))
                    Spacer(minLength: 6)
                    if let since = oc.busySince[sid] {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(ActivityCenter.format(ctx.date.timeIntervalSince(since))).foregroundStyle(fg.opacity(0.55))
                        }
                    }
                }
                Text(thinking.line(sid))
                    .font(.system(size: 10.5 * k, weight: .regular)).italic()
                    .foregroundStyle(fg.opacity(0.65))
                    .lineLimit(OCThinking.lines).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .bottomLeading)
                    .frame(maxHeight: .infinity, alignment: .bottomLeading)
                    .animation(nil, value: thinking.line(sid))
            }
            .padding(.vertical, 7 * k)
            .transition(.opacity)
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


/// The OpenCode mark: a tall square frame with the lower half of its window filled in.
/// The agent, drawn as a small character: a rounded head with two eyes and an antenna.
extension View {
    /// Placeholder drawn in the island's own color: the system one is too faint on the island.
    func islandPlaceholder(_ text: String, show: Bool, fg: Color, size: CGFloat) -> some View {
        background(alignment: .leading) {
            if show {
                Text(text).font(.system(size: size)).foregroundStyle(fg.opacity(0.42))
                    .lineLimit(1).allowsHitTesting(false)
            }
        }
    }
}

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

/// A picture the user picks to stand for the agent in the Santoryu pill.
/// Kept in Application Support, never in the app bundle or the repo.
final class AgentAvatar: ObservableObject {
    static let shared = AgentAvatar()
    @Published private(set) var image: NSImage?

    private var url: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rynamic", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("agent-avatar.png")
    }

    private init() { image = NSImage(contentsOf: url) }

    func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.image]
        p.prompt = "Use"
        p.message = "Choose a picture for the agent"
        NotificationCenter.default.post(name: .rynamicModal, object: true)
        NSApp.activate(ignoringOtherApps: true)
        let ok = p.runModal() == .OK
        NotificationCenter.default.post(name: .rynamicModal, object: false)
        guard ok, let src = p.url, let img = NSImage(contentsOf: src) else { return }
        // Store a small square copy: the pill draws it at 24 pt.
        let side: CGFloat = 128
        let out = NSImage(size: NSSize(width: side, height: side))
        out.lockFocus()
        let s = img.size, scale = max(side / s.width, side / s.height)
        let w = s.width * scale, h = s.height * scale
        img.draw(in: NSRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        out.unlockFocus()
        if let tiff = out.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
           let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: url)
            image = out
        }
    }

    func remove() {
        try? FileManager.default.removeItem(at: url)
        image = nil
    }
}

/// Santoryu's default agent avatar: three crossed swords on an ink-green disc.
/// Grips are moss, ivory and burgundy; guards are gold.
struct SantoryuEmblem: View {
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, c = CGPoint(x: w / 2, y: size.height / 2)
            ctx.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .color(Color(hex: "#1B2920")))
            let grips: [(Double, Color)] = [(-50, Color(hex: "#5F7955")), (50, Color(hex: "#EEE3C6")), (0, Color(hex: "#70383E"))]
            let blade = Color(hex: "#E7E2CE"), gold = Color(hex: "#C7A45B")
            for (deg, grip) in grips {
                var g = ctx
                g.translateBy(x: c.x, y: c.y)
                g.rotate(by: .degrees(deg))
                let len = w * 0.78, bw = max(1, w * 0.07)
                // Blade runs up from the guard; grip runs down.
                g.fill(Path(roundedRect: CGRect(x: -bw / 2, y: -len / 2, width: bw, height: len * 0.6),
                            cornerRadius: bw / 2), with: .color(blade))
                g.fill(Path(roundedRect: CGRect(x: -w * 0.11, y: len * 0.1 - bw * 0.6, width: w * 0.22, height: bw * 1.2),
                            cornerRadius: bw / 2), with: .color(gold))
                g.fill(Path(roundedRect: CGRect(x: -bw * 0.75, y: len * 0.1 + bw * 0.6, width: bw * 1.5, height: len * 0.32),
                            cornerRadius: bw / 2), with: .color(grip))
            }
        }
        .clipShape(Circle())
    }
}

/// Context usage as one bar of colored segments, one per bucket, on the free-space track.
/// Santoryu draws it as a katana: wrapped grip, gold guard, and the segments along the blade.
struct OCContextBar: View {
    let usage: OpenCodeClient.ContextUsage
    let fg: Color

    static func colors(_ u: OpenCodeClient.ContextUsage, fg: Color) -> [Color] {
        let hexes = IslandColors.accent != nil
            ? ["#80B96A", "#C7A45B", "#A8505A", "#97C7E0", "#BBA1D8", "#E5AD91", "#99A99A", "#5F7955"]
            : ["#4A8FE7", "#E07B3C", "#3FA58B", "#9B87F5", "#E5C14C", "#E06C9F", "#8E8E93", "#5AC8D8"]
        return u.buckets.indices.map { Color(hex: hexes[$0 % hexes.count]) }
    }

    /// Each bucket's share of the window (or of what is used, when the limit is unknown).
    private var shares: [Double] {
        let whole = Double(usage.limit > 0 ? usage.limit : max(1, usage.buckets.reduce(0) { $0 + $1.tokens }))
        let raw = usage.buckets.map { Double($0.tokens) / whole }
        let sum = raw.reduce(0, +)
        return sum > 1 ? raw.map { $0 / sum } : raw
    }

    var body: some View {
        if IslandColors.accent != nil { katana } else { plain }
    }

    private func segments(width: CGFloat, gap: CGFloat) -> some View {
        let colors = Self.colors(usage, fg: fg)
        return HStack(spacing: gap) {
            ForEach(Array(shares.enumerated()), id: \.offset) { i, s in
                colors[i].frame(width: max(2, width * s - gap))
            }
        }
    }

    private var plain: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(fg.opacity(0.1))
                segments(width: g.size.width, gap: 1.5).clipShape(Capsule())
            }
        }
        .frame(height: 6)
    }

    private var katana: some View {
        let gold = Color(hex: "#C7A45B")
        return HStack(spacing: 0) {
            // Grip: dark wrap with ivory diamonds, then a gold collar.
            ZStack {
                RoundedRectangle(cornerRadius: 2.5).fill(Color(hex: "#2B3A2E"))
                HStack(spacing: 3) {
                    ForEach(0..<5, id: \.self) { _ in
                        Rectangle().fill(Color(hex: "#E8DFBD")).frame(width: 3.5, height: 3.5).rotationEffect(.degrees(45))
                    }
                }
            }
            .frame(width: 40, height: 9)
            .overlay(alignment: .leading) { RoundedRectangle(cornerRadius: 1.5).fill(gold).frame(width: 3, height: 10) }
            // Guard (tsuba)
            RoundedRectangle(cornerRadius: 2).fill(gold).frame(width: 4, height: 17).padding(.horizontal, 1.5)
            RoundedRectangle(cornerRadius: 1).fill(gold.opacity(0.8)).frame(width: 4, height: 8)
            // Blade: the steel is free space, the colored segments are what's in context.
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    KatanaBlade().fill(Color(hex: "#E7E2CE").opacity(0.22))
                    segments(width: g.size.width, gap: 1).clipShape(KatanaBlade())
                    KatanaBlade().stroke(Color(hex: "#E7E2CE").opacity(0.45), lineWidth: 0.75)
                }
            }
            .frame(height: 7)
        }
        .frame(height: 17)
    }
}

/// A slightly curved blade with an angled tip, pointing right.
struct KatanaBlade: Shape {
    func path(in r: CGRect) -> Path {
        let tip = min(r.height * 2.2, r.width * 0.2), sag = r.height * 0.35
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tip, y: r.minY - sag * 0.4),
                       control: CGPoint(x: r.midX, y: r.minY + sag * 0.2))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.15))
        p.addQuadCurve(to: CGPoint(x: r.maxX - tip * 1.4, y: r.maxY),
                       control: CGPoint(x: r.maxX - tip * 0.4, y: r.maxY * 0.9))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY), control: CGPoint(x: r.midX, y: r.maxY + sag * 0.2))
        p.closeSubpath()
        return p
    }
}

/// Wraps an attachment's chip: click to see it large; the preview can open it in its app.
struct OCAttachmentPreviewButton<Label: View>: View {
    let attachment: OpenCodeClient.Attachment
    let fg: Color
    @ViewBuilder var label: () -> Label
    @State private var open = false

    var body: some View {
        label()
            .contentShape(Rectangle())
            .onTapGesture { open = true }
            .help("Click to preview")
            .popover(isPresented: $open, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: 8) {
                    if let img = attachment.thumbnail {
                        Image(nsImage: img).resizable().aspectRatio(contentMode: .fit)
                            .frame(maxWidth: 460, maxHeight: 340)
                            .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else {
                        HStack(spacing: 8) {
                            Image(systemName: "doc").font(.system(size: 22))
                            Text(URL(string: attachment.uri)?.path ?? attachment.uri)
                                .font(.system(size: 11, design: .monospaced)).lineLimit(3).textSelection(.enabled)
                        }
                        .frame(maxWidth: 360, alignment: .leading)
                    }
                    HStack {
                        Text(attachment.name).font(.system(size: 11.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 12)
                        Button("Open") { attachment.open(); open = false }
                    }
                }
                .padding(12)
            }
    }
}

/// Attachments on a sent message: thumbnails for images, chips for other files. Click to preview.
struct OCSentAttachments: View {
    let files: [OpenCodeClient.Attachment]
    let fg: Color

    var body: some View {
        HStack(spacing: 6) {
            ForEach(files) { a in
                OCAttachmentPreviewButton(attachment: a, fg: fg) {
                    if let t = a.thumbnail {
                        Image(nsImage: t).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(fg.opacity(0.15)))
                    } else {
                        HStack(spacing: 5) {
                            Image(systemName: "doc").font(.system(size: 11))
                            Text(a.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle).frame(maxWidth: 160)
                        }
                        .foregroundStyle(fg.opacity(0.85))
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(0.08)))
                    }
                }
            }
        }
    }
}

/// A subagent's tool call: its name and task, what it's doing now while it runs, and (opened)
/// its prompt, its own steps and its answer.
struct OCSubagentRow: View {
    let id: String
    let fg: Color
    var bordered = false
    @ObservedObject private var oc = OpenCodeClient.shared
    @State private var open = false
    @State private var showPrompt = false

    private var run: OpenCodeClient.Subagent? { oc.subagents[id] }

    var body: some View {
        if let s = run {
            VStack(alignment: .leading, spacing: 0) {
                Button { withAnimation(.easeOut(duration: 0.15)) { open.toggle() }; if open { oc.loadSubagent(id) } } label: {
                    header(s)
                }
                .buttonStyle(.plain)
                if s.status == "running", let a = oc.subagentActivity(id) ?? s.activity {
                    HStack(spacing: 6) {
                        OCActivityIcon(kind: OCActivity.kind(a), color: fg.opacity(0.6), size: 10)
                        Text(OCActivity.text(a)).font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(fg.opacity(0.6)).lineLimit(1).truncationMode(.middle)
                            .contentTransition(.opacity)
                    }
                    .padding(.leading, 30).padding(.trailing, 9).padding(.bottom, 6)
                    .animation(.easeOut(duration: 0.2), value: a)
                }
                if open { detail(s) }
            }
            .background(RoundedRectangle(cornerRadius: 8).fill(fg.opacity(bordered ? 0 : 0.05)))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(fg.opacity(bordered ? 0.1 : 0), lineWidth: 1))
            .overlay(alignment: .leading) {
                Rectangle().fill(OCStyle.accent.opacity(s.status == "running" ? 0.9 : 0.45)).frame(width: 2.5).padding(.vertical, 6)
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            // While it runs and is open, keep its steps fresh (OpenCode: its child session).
            .task(id: open && s.status == "running") {
                guard open && s.status == "running" else { return }
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 2_000_000_000)
                    oc.loadSubagent(id)
                }
            }
        }
    }

    private func header(_ s: OpenCodeClient.Subagent) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "person.2.fill").font(.system(size: 10, weight: .semibold))
                .foregroundStyle(OCStyle.accent).frame(width: 14)
            Text(s.agent).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(fg.opacity(0.85))
            Text(s.description).font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                .lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 4)
            if s.toolUses > 0 {
                Text("\(s.toolUses) tool\(s.toolUses == 1 ? "" : "s")").font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(fg.opacity(0.45))
            }
            if s.durationMs > 0 && s.status != "running" {
                Text(Self.duration(s.durationMs)).font(.system(size: 10, design: .monospaced)).foregroundStyle(fg.opacity(0.45))
            }
            switch s.status {
            case "completed": Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(OCStyle.green)
            case "error": Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(OCStyle.red)
            default: OCSpinner(color: fg.opacity(0.7), size: 10)
            }
            Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 9, weight: .semibold))
                .foregroundStyle(fg.opacity(0.4))
        }
        .padding(.leading, 9).padding(.trailing, 9).padding(.vertical, 6)
        .contentShape(Rectangle())
    }

    private func detail(_ s: OpenCodeClient.Subagent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if !s.prompt.isEmpty {
                Button { withAnimation(.easeOut(duration: 0.15)) { showPrompt.toggle() } } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Task").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(fg.opacity(0.45))
                        Text(s.prompt).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.65))
                            .lineLimit(showPrompt ? nil : 3).multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if s.items.isEmpty {
                Text(s.status == "running" ? "Starting…" : (s.agentID == nil && s.childSession == nil ? "No steps recorded" : "Loading steps…"))
                    .font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.45))
            } else {
                ForEach(s.items.suffix(40)) { it in step(it) }
            }
            if let r = s.result, !r.isEmpty {
                Text("Result").font(.system(size: 9.5, weight: .semibold)).foregroundStyle(fg.opacity(0.45)).padding(.top, 2)
                OCMarkdownView(text: r, fg: fg, big: false)
            }
        }
        .padding(.leading, 16).padding(.trailing, 9).padding(.bottom, 8).padding(.top, 2)
    }

    @ViewBuilder private func step(_ it: OpenCodeClient.Item) -> some View {
        switch it {
        case .tool(_, let name, let summary, let status, let a, let r, let diff):
            OCToolRow(name: name, summary: summary, status: status, added: a, removed: r, diff: diff, fg: fg, bordered: true)
        case .text(_, let t):
            OCMarkdownView(text: t, fg: fg.opacity(0.85), big: false)
        case .error(_, let t):
            Label(t, systemImage: "exclamationmark.triangle.fill").font(.system(size: 10.5)).foregroundStyle(OCStyle.red)
        case .user:
            EmptyView()
        }
    }

    static func duration(_ ms: Int) -> String {
        let s = ms / 1000
        return s < 60 ? "\(s)s" : "\(s / 60)m \(s % 60)s"
    }
}

/// Claude plan usage (5-hour and weekly windows), as Claude Code last reported it.
struct OCUsageLimits: View {
    let fg: Color
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("PLAN USAGE").font(.system(size: 9.5, weight: .bold)).tracking(0.6).foregroundStyle(fg.opacity(0.45))
                Spacer()
                if let u = oc.usageUpdated {
                    Text("as of " + u.formatted(.relative(presentation: .named)))
                        .font(.system(size: 9.5)).foregroundStyle(fg.opacity(0.4))
                }
            }
            ForEach(oc.usageLimits) { l in
                let expired = l.resetsAt > 0 && Date(timeIntervalSince1970: l.resetsAt) < Date()
                let used = expired ? 0 : l.utilization
                VStack(alignment: .leading, spacing: 3) {
                    HStack {
                        Text(l.title).font(.system(size: 11.5))
                        Spacer()
                        Text("\(Int((used * 100).rounded()))%").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    }
                    GeometryReader { g in
                        ZStack(alignment: .leading) {
                            Capsule().fill(fg.opacity(0.1))
                            Capsule().fill(Self.color(used, fg: fg)).frame(width: max(3, g.size.width * min(1, used)))
                        }
                    }
                    .frame(height: 5)
                    if l.resetsAt > 0 && !expired {
                        Text("Resets " + Self.reset(Date(timeIntervalSince1970: l.resetsAt)))
                            .font(.system(size: 9.5)).foregroundStyle(fg.opacity(0.45))
                    }
                }
            }
        }
        .padding(.vertical, 2)
    }

    static func color(_ u: Double, fg: Color) -> Color {
        u >= 0.9 ? OCStyle.red : u >= 0.7 ? OCStyle.orange : OCStyle.accent
    }

    static func reset(_ d: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "HH:mm" : "EEE HH:mm"
        return (Calendar.current.isDateInToday(d) ? "at " : "") + f.string(from: d) + " · in " + Self.left(d)
    }

    static func left(_ d: Date) -> String {
        let m = max(0, Int(d.timeIntervalSinceNow / 60))
        return m < 60 ? "\(m)m" : m < 1440 ? "\(m / 60)h \(m % 60)m" : "\(m / 1440)d \(m % 1440 / 60)h"
    }
}

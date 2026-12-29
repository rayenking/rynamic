import SwiftUI

/// How the Code tab is laid out (Settings -> Code). Same chat, same actions;
/// only the place of the controls differs.
enum CodeLook: String, CaseIterable {
    /// One bar on top: agent, session, project, status and context.
    case bar
    /// No bar: the chat starts right away and the controls live in the prompt box.
    case prompt

    static let key = "codeLook"
    static let standard = CodeLook.bar
    static var current: CodeLook { CodeLook(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? standard }

    var title: String {
        switch self {
        case .bar: return "One bar"
        case .prompt: return "Prompt box"
        }
    }

    var summary: String {
        switch self {
        case .bar: return "Session and status on top"
        case .prompt: return "Every control at the bottom"
        }
    }

    /// Height the chat wins back from the old rows of controls, so the island keeps the size
    /// the user gave it. (Classic had the agent pill in its header, so there is less to win.)
    func spare(in island: IslandLook) -> CGFloat {
        switch self {
        case .bar: return island == .classic ? 0 : 34
        case .prompt: return island == .classic ? 18 : 54
        }
    }
}

extension OpenCodeClient {
    /// This session has a permission or a question open.
    func waitsOnYou(_ sid: String) -> Bool {
        permissions.contains { $0.sessionID == sid } || forms.contains { $0.sessionID == sid }
    }

    /// The other sessions in the list that are working or waiting on the user.
    var otherActive: [Session] {
        sessions.filter { $0.id != currentID && (busy.contains($0.id) || waitsOnYou($0.id)) }
    }
}

// MARK: - Pieces

/// The agent as a small round picture: the user's own or the Santoryu emblem in Santoryu,
/// otherwise the agent's mark in the island's color.
struct OCAvatar: View {
    let fg: Color
    var size: CGFloat = 28
    var ring: Color? = nil
    @ObservedObject private var avatar = AgentAvatar.shared

    var body: some View {
        face
            .frame(width: size, height: size)
            .clipShape(Circle())
            .overlay(Circle().stroke(ring ?? fg.opacity(0.2), lineWidth: 1.5))
            .help("\(CodeAgentKind.current.title) · \(OpenCodeClient.shared.currentAgentName)")
    }

    @ViewBuilder private var face: some View {
        if IslandColors.accent == nil {
            ZStack {
                Circle().fill(fg.opacity(0.08))
                switch CodeAgentKind.current {
                case .claude:
                    AgentGlyph(color: fg).frame(width: size * 0.5, height: size * 0.5)
                case .antigravity:
                    Image(systemName: "sparkles").font(.system(size: size * 0.48, weight: .semibold)).foregroundStyle(fg)
                case .opencode:
                    OpenCodeMark(color: fg).frame(width: size * 0.4, height: size * 0.5)
                }
            }
        } else if let img = avatar.image {
            Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
        } else {
            SantoryuEmblem()
        }
    }
}

/// How long the session has been working ("0:24").
struct OCElapsed: View {
    let since: Date
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            Text(ActivityCenter.format(ctx.date.timeIntervalSince(since))).monospacedDigit()
        }
        .fixedSize()
    }
}

/// Other sessions at work: a spinner, or a warning when one of them waits on the user.
struct OCOthersIcon: View {
    let fg: Color
    let bg: Color
    var size: CGFloat = 9
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        if oc.otherActive.contains(where: { oc.waitsOnYou($0.id) }) {
            Image(systemName: "exclamationmark.triangle.fill").font(.system(size: size))
                .foregroundStyle(IslandColors.themed(OCStyle.orange, on: bg))
        } else {
            OCSpinner(color: fg.opacity(0.7), size: size)
        }
    }
}

// MARK: - One bar

/// The Code tab's only row of controls in the "One bar" layout. While the agent works it
/// fills with the same color as the agent's pill.
struct OCSessionBar: View {
    let fg: Color
    let bg: Color
    /// Too narrow for the web button (it moves to the session list).
    var narrow = false
    let toggle: (OpenCodeClient.PickerKind) -> Void
    @ObservedObject private var oc = OpenCodeClient.shared

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 15, style: .continuous) }
    private var warning: Color { IslandColors.themed(OCStyle.orange, on: bg) }
    private var activity: String { oc.currentID.flatMap { oc.activity[$0] } ?? "thinking" }

    private var ring: Color? {
        if oc.needsYou { return warning }
        return oc.currentBusy ? OCActivity.kind(activity).tint(fg: fg, bg: bg) : nil
    }

    var body: some View {
        HStack(spacing: 9) {
            OCAvatar(fg: fg, size: 28, ring: ring)
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    sessionButton
                    if !oc.otherActive.isEmpty { othersBadge }
                }
                HStack(spacing: 4) {
                    projectButton
                    Text("·").font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.6))
                    status.font(.system(size: 10.5))
                }
            }
            Spacer(minLength: 4)
            buttons
        }
        .foregroundStyle(fg)
        .padding(.leading, 8).padding(.trailing, 6)
        .frame(height: 44)
        .background {
            ZStack {
                IslandColors.accent != nil ? IslandColors.santoryuPanel : fg.opacity(0.06)
                wash
            }
            .clipShape(shape)
        }
        .overlay(shape.stroke(fg.opacity(0.1), lineWidth: 1))
        .animation(.easeOut(duration: 0.2), value: oc.currentBusy)
        .animation(.easeOut(duration: 0.2), value: oc.needsYou)
    }

    @ViewBuilder private var wash: some View {
        if oc.needsYou {
            RingWash(tint: warning, bg: bg, beats: 6).transition(.opacity)
        } else if oc.currentBusy {
            AgentWash(fg: fg, bg: bg).transition(.opacity)
        }
    }

    private var sessionButton: some View {
        Button { toggle(.session) } label: {
            HStack(spacing: 4) {
                Text(oc.drafting ? "New session" : (oc.current?.title ?? "Sessions"))
                    .font(.system(size: 12.5, weight: .semibold)).kerning(-0.2).lineLimit(1)
                Image(systemName: oc.picker == .session ? "chevron.up" : "chevron.down")
                    .font(.system(size: 8.5, weight: .bold)).foregroundStyle(fg.opacity(0.7))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Switch session")
    }

    private var projectButton: some View {
        Button { toggle(.project) } label: {
            HStack(spacing: 4) {
                Image(systemName: "folder").font(.system(size: 9.5, weight: .medium))
                Text((oc.project as NSString).lastPathComponent)
                    .font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                Image(systemName: oc.picker == .project ? "chevron.up" : "chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(fg.opacity(0.78))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(oc.project)
    }

    private var othersBadge: some View {
        Button { toggle(.session) } label: {
            HStack(spacing: 4) {
                OCOthersIcon(fg: fg, bg: bg, size: 8)
                Text("\(oc.otherActive.count) more").font(.system(size: 10, weight: .semibold))
            }
            .padding(.horizontal, 6).frame(height: 16)
            .background(Capsule().fill(fg.opacity(0.09)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).fixedSize()
        .help("Other sessions working or waiting on you")
    }

    @ViewBuilder private var status: some View {
        if !oc.forms.isEmpty {
            attention("questionmark.bubble.fill", "Has a question")
        } else if !oc.permissions.isEmpty {
            attention("exclamationmark.triangle.fill", "Needs permission")
        } else if oc.currentBusy {
            HStack(spacing: 4) {
                Text(OCActivity.text(activity)).lineLimit(1).truncationMode(.middle)
                if let since = oc.currentID.flatMap({ oc.busySince[$0] }) {
                    Text("·")
                    OCElapsed(since: since)
                }
            }
            .fontWeight(.medium).foregroundStyle(fg.opacity(0.88))
        } else {
            Text(oc.drafting ? "Ready" : oc.current == nil ? "Not connected" : "Idle")
                .foregroundStyle(fg.opacity(0.7)).lineLimit(1)
        }
    }

    private func attention(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 9.5))
            Text(text).fontWeight(.semibold).lineLimit(1)
        }
        .fixedSize()
    }

    private var buttons: some View {
        HStack(spacing: 2) {
            Button { oc.loadContext(); toggle(.context) } label: {
                OCContextRing(fg: fg).padding(.horizontal, 7).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fg.opacity(oc.picker == .context ? 0.1 : 0)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).help("Context usage")
            if oc.currentBusy {
                iconButton("stop.fill", size: 10, fill: 0.09, help: "Stop") { oc.interrupt() }
            }
            iconButton("plus", help: "New session") { oc.startDraft() }
            if !oc.isClaude && !oc.isAntigravity && !narrow {
                iconButton("safari", help: "Open this session in OpenCode web") { oc.openWeb() }
            }
        }
        .fixedSize()
    }

    private func iconButton(_ symbol: String, size: CGFloat = 12.5, fill: Double = 0, help: String,
                            _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fg.opacity(fill)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
    }
}

// MARK: - Picker in Settings

/// A small drawing of the Code tab in one of its layouts.
private struct CodeSample: View {
    let look: CodeLook
    let ink: IslandInk

    static let size = CGSize(width: 214, height: 128)
    private var fg: Color { ink.fg }
    private var accent: Color { IslandColors.accent ?? fg }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 7) {
                Capsule().fill(fg).frame(width: 34, height: 10)
                ForEach(0..<4, id: \.self) { _ in Circle().fill(fg.opacity(0.3)).frame(width: 6, height: 6) }
                Spacer(minLength: 0)
                bit(20, 0.3)
            }
            if look == .bar { bar }
            chat
            if look == .bar { line } else { deck }
        }
        .padding(10)
        .frame(width: Self.size.width, height: Self.size.height)
        .background(ink.bg)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityHidden(true)
    }

    private func bit(_ width: CGFloat, _ opacity: Double) -> some View {
        Capsule().fill(fg.opacity(opacity)).frame(width: width, height: 4)
    }

    private var bar: some View {
        HStack(spacing: 5) {
            Circle().fill(fg).frame(width: 11, height: 11)
            VStack(alignment: .leading, spacing: 3) { bit(36, 0.75); bit(58, 0.35) }
            Spacer(minLength: 0)
            Circle().stroke(fg.opacity(0.6), lineWidth: 1.5).frame(width: 6, height: 6)
            bit(8, 0.6)
        }
        .padding(.horizontal, 5).frame(height: 18)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fg.opacity(0.1)))
    }

    private var chat: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack { Spacer(minLength: 0); bubble(58) }
            bit(138, 0.4)
            bit(104, 0.4)
            HStack { Spacer(minLength: 0); bubble(36) }
            if look == .prompt { bit(84, 0.4) }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .clipped()
    }

    private func bubble(_ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(accent.opacity(0.28)).frame(width: width, height: 10)
    }

    private var send: some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(accent).frame(width: 10, height: 10)
    }

    private var line: some View {
        HStack(spacing: 5) {
            bit(50, 0.25)
            Spacer(minLength: 0)
            bit(30, 0.5)
            send
        }
        .padding(.leading, 7).padding(.trailing, 3).frame(height: 16)
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(fg.opacity(0.25), lineWidth: 1))
    }

    private var deck: some View {
        VStack(alignment: .leading, spacing: 6) {
            bit(50, 0.25)
            HStack(spacing: 4) {
                chip(40)
                chip(26)
                Spacer(minLength: 0)
                Circle().stroke(fg.opacity(0.6), lineWidth: 1.5).frame(width: 6, height: 6)
                bit(30, 0.5)
                send
            }
        }
        .padding(.leading, 6).padding(.trailing, 3).padding(.top, 6).padding(.bottom, 3)
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(fg.opacity(0.25), lineWidth: 1))
    }

    private func chip(_ width: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 3, style: .continuous).fill(fg.opacity(0.14))
            .frame(width: width, height: 10)
            .overlay(bit(width - 14, 0.6))
    }
}

/// Pick the Code tab's layout from small drawings of it.
struct CodeLookPicker: View {
    @AppStorage(CodeLook.key) private var lookID = CodeLook.standard.rawValue
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach(CodeLook.allCases, id: \.self) { look in
                let on = lookID == look.rawValue
                Button { lookID = look.rawValue } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        sample(look, on: on)
                        HStack(spacing: 5) {
                            Text(look.title).fontWeight(.semibold)
                            if on { Image(systemName: "checkmark.circle.fill").foregroundStyle(IslandColors.green) }
                        }
                        .padding(.top, 6)
                        Text(look.summary).font(.caption).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(look.title) layout. \(look.summary)")
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(.vertical, 4)
    }

    private func sample(_ look: CodeLook, on: Bool) -> some View {
        Color(hex: scheme == .dark ? "#2C3644" : "#B9C6D8")
            .frame(height: 150)
            .overlay { CodeSample(look: look, ink: IslandInk(mode: colorMode, custom: customColor, dark: scheme == .dark)) }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(on ? IslandColors.green : .primary.opacity(0.1), lineWidth: on ? 2.5 : 1))
    }
}

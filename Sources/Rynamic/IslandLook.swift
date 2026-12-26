import AppKit
import SwiftUI

/// How the island is laid out (Settings -> Look). They share the same data and actions;
/// only the arrangement and the pill differ.
enum IslandLook: String, CaseIterable {
    /// One row of tabs, and color that fills the whole island (song, verse, timer).
    case flow
    /// Home as tiles of different sizes, tabs in a dock at the bottom.
    case tiles
    /// The first layout: name and controls on top, tabs under it.
    case classic

    static let key = "islandLook"
    static let standard = IslandLook.flow
    static var current: IslandLook { IslandLook(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? standard }

    var title: String { rawValue.capitalized }

    var summary: String {
        switch self {
        case .flow: return "Color fills the island"
        case .tiles: return "Everything at a glance"
        case .classic: return "The original layout"
        }
    }

    /// Corner radius of the open island.
    var radius: CGFloat {
        switch self {
        case .classic: return 24
        case .flow: return 28
        case .tiles: return 30
        }
    }
}

extension EnvironmentValues {
    private struct LookKey: EnvironmentKey { static let defaultValue = IslandLook.classic }

    var islandLook: IslandLook {
        get { self[LookKey.self] }
        set { self[LookKey.self] = newValue }
    }
}

/// Colors taken from pictures: album art and app icons.
enum PictureTint {
    typealias HSB = (hue: Double, saturation: Double, brightness: Double)
    private static var icons: [String: HSB?] = [:]

    /// Behind the island's own text: deeper on light islands, brighter on dark ones.
    static func wash(_ c: HSB?, fg: Color, bg: Color) -> Color {
        guard let c else { return fg.opacity(0.7) }
        let light = IslandColors.foreground(for: bg) == .black
        return Color(hue: c.hue, saturation: max(0.45, c.saturation),
                     brightness: light ? min(0.65, c.brightness) : max(0.85, c.brightness))
    }

    /// A filled tile that carries white text.
    static func solid(_ c: HSB?) -> Color {
        guard let c else { return Color(hex: "#4A4F55") }
        // Yellows and greens look lighter than their brightness says.
        let bright = (0.1...0.5).contains(c.hue)
        return Color(hue: c.hue, saturation: min(0.75, max(0.45, c.saturation)), brightness: min(bright ? 0.42 : 0.5, c.brightness))
    }

    static func icon(_ n: NotifItem) -> HSB? {
        let key = n.bundleID == "unknown" ? n.appName : n.bundleID
        if let known = icons[key] { return known }
        let c = NowPlaying.mainColor(n.icon)
        icons[key] = c
        return c
    }
}

// MARK: - Tabs

struct TabInfo: Identifiable {
    let page: IslandPage
    let symbol: String
    let title: String
    var id: String { title }

    static let all: [TabInfo] = [
        .init(page: .home, symbol: "house", title: "Home"),
        .init(page: .notifs, symbol: "bell", title: "Alerts"),
        .init(page: .shelf, symbol: "tray", title: "Shelf"),
        .init(page: .calendar, symbol: "calendar", title: "Calendar"),
        .init(page: .mirror, symbol: "web.camera", title: "Mirror"),
        .init(page: .code, symbol: "chevron.left.forwardslash.chevron.right", title: "Code"),
        .init(page: .menu, symbol: "square.grid.2x2", title: "Tools"),
        .init(page: .settings, symbol: "gearshape", title: "Settings"),
    ]
}

/// Flow: one row; the open tab is a filled pill with its name.
struct FlowTabs: View {
    let tabs: [TabInfo]
    let selected: IslandPage
    let fg: Color
    let bg: Color
    var size: CGFloat = 13
    let pick: (IslandPage) -> Void

    /// Room for the tabs with the longest name open.
    static func width(count: Int, size: CGFloat) -> CGFloat { size * 2.1 * CGFloat(count - 1) + size * 1.4 + 80 }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                let on = t.page == selected
                Button { pick(t.page) } label: {
                    HStack(spacing: 5) {
                        Image(systemName: t.symbol).font(.system(size: size, weight: on ? .semibold : .medium))
                        if on { Text(t.title).font(.system(size: 12, weight: .semibold)).fixedSize().transition(.opacity) }
                    }
                    .foregroundStyle(on ? bg : fg.opacity(0.78))
                    .padding(.horizontal, on ? 10 : 0)
                    .frame(minWidth: size * 2.1).frame(height: size + 15)
                    .background(Capsule().fill(on ? fg : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.title).accessibilityLabel(t.title)
            }
        }
    }
}

/// Tiles: a dock along the bottom.
struct TileDock: View {
    let tabs: [TabInfo]
    let selected: IslandPage
    let fg: Color
    let bg: Color
    var size: CGFloat = 13
    let pick: (IslandPage) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { t in
                let on = t.page == selected
                let fill = IslandColors.accent ?? fg
                Button { pick(t.page) } label: {
                    Image(systemName: t.symbol).font(.system(size: size + 1, weight: on ? .semibold : .medium))
                        .foregroundStyle(on ? IslandColors.foreground(for: fill) : fg.opacity(0.7))
                        .frame(width: 42, height: 32)
                        .background(Capsule().fill(on ? fill : .clear))
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(t.title).accessibilityLabel(t.title)
            }
        }
        .padding(4)
        .background(Capsule().fill(fg.opacity(0.08)))
    }
}

// MARK: - Flow's color

/// Behind the open island in Flow: how far the song, the verse or the timer is.
/// Drag sideways on an empty spot to seek the song.
struct FlowBackdrop: View {
    @ObservedObject var model: NotchModel
    let fg: Color
    let bg: Color
    @ObservedObject private var np = NowPlaying.shared
    @ObservedObject private var center = ActivityCenter.shared
    @ObservedObject private var quran = QuranStore.shared
    @State private var drag: Double?
    @State private var inVerse = 0.0

    var body: some View {
        ZStack {
            switch model.tab {
            case .home:
                switch model.shownHomePage {
                case .timer: timer.transition(.opacity)
                case .music: if np.hasTrack { music.transition(.opacity) }
                case .quran:
                    LevelWash(value: quran.playing == quran.pick ? inVerse : 1, tint: IslandColors.quranAccent(fg: fg),
                              strength: quran.playing == quran.pick ? 1 : 0.5, rises: true)
                        .transition(.opacity)
                }
            case .notifs:
                if let n = model.history.first {
                    LevelWash(value: 1, tint: PictureTint.wash(PictureTint.icon(n), fg: fg, bg: bg), strength: 0.6, rises: true)
                        .transition(.opacity)
                }
            default: EmptyView()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.tab)
        .animation(.easeInOut(duration: 0.3), value: model.shownHomePage)
        .onChange(of: quran.playing) { inVerse = 0 }
        .onChange(of: quran.activeWord) { _, w in
            guard let w, let a = quran.ayah(quran.pick) else { return }
            inVerse = min(1, Double(w + 1) / Double(max(1, QuranStore.words(a.teksArab).count)))
        }
    }

    private var timer: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            LevelWash(value: center.timerTotal > 0 ? center.timerLeft(at: ctx.date) / center.timerTotal : 0,
                      tint: Color(hex: "#FF9F0A"), strength: 1.5, rises: true, creeps: true)
        }
    }

    private var music: some View {
        GeometryReader { geo in
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                LevelWash(value: drag ?? (np.duration > 0 ? np.elapsed(at: ctx.date) / np.duration : 1),
                          tint: PictureTint.wash(np.artworkColor, fg: fg, bg: bg), rises: true, creeps: true, pulse: np.title.hashValue)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 8)
                .onChanged { g in if np.duration > 0 { drag = min(max(0, g.location.x / geo.size.width), 1) } }
                .onEnded { _ in if let d = drag { np.seek(d * np.duration) }; drag = nil })
        }
    }
}

// MARK: - Second activity (Tiles)

extension ActivityCenter {
    enum Ongoing: Hashable { case recording, call, timer, agent, quran, music }

    /// What is running, in the order the pill shows it.
    var ongoing: [Ongoing] {
        var all: [Ongoing] = []
        if recordingStart != nil { all.append(.recording) }
        if call != nil { all.append(.call) }
        if timerActive { all.append(.timer) }
        if openCodeBusy || openCodeAttention { all.append(.agent) }
        if quranActive { all.append(.quran) }
        if musicActive { all.append(.music) }
        return all
    }

    /// The activity the pill has no room for: the next one, or the first while an alert is showing.
    var second: Ongoing? {
        if incomingCall != nil { return nil }
        if hud != nil || flash != nil { return ongoing.first }
        if openCodeAttention { return ongoing.first { $0 != .agent } }
        return ongoing.dropFirst().first
    }
}

/// Tiles: a small circle next to the pill for a second activity.
struct Satellite: View {
    let kind: ActivityCenter.Ongoing
    let size: CGFloat
    @ObservedObject private var center = ActivityCenter.shared

    var body: some View {
        ZStack {
            Circle().fill(fill)
            switch kind {
            case .timer:
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Ring(value: center.timerTotal > 0 ? center.timerLeft(at: ctx.date) / center.timerTotal : 0, color: .black, width: 2)
                        .padding(size * 0.24)
                }
            case .music: Artwork(size: size).clipShape(Circle())
            case .recording: Circle().fill(.white).padding(size * 0.34)
            case .call: icon("phone.fill")
            case .agent: icon("chevron.left.forwardslash.chevron.right")
            case .quran: icon("book.fill")
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }

    private func icon(_ s: String) -> some View {
        Image(systemName: s).font(.system(size: size * 0.4, weight: .bold)).foregroundStyle(.white)
    }

    private var fill: Color {
        switch kind {
        case .recording: return Color(hex: "#D7372B")
        case .call: return Color(hex: "#2E8B45")
        case .timer: return Color(hex: "#F0A046")
        case .agent: return Color(hex: "#5B56D6")
        case .quran: return Color(hex: "#446B38")
        case .music: return Color(hex: "#4A4F55")
        }
    }
}

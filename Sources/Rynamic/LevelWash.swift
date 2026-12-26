import SwiftUI

/// The same flowing color as the alerts (FlashMotion.swift), for something that has a level:
/// volume, brightness, the battery behind the idle pill, a timer. It only moves when the value
/// changes, then rests, so it costs nothing while the island is idle.
struct LevelWash: View {
    let value: Double
    let tint: Color
    var strength: Double = 1
    /// Fill up from empty when it appears, instead of starting at the value.
    var rises = false
    /// For values that creep along (a song, a timer): only a jump ripples.
    var creeps = false
    /// Ripple when this changes, too.
    var pulse = 0
    @State private var level: Double?
    @State private var kick = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = level ?? (rises ? 0 : value)
        ZStack {
            WaveEdge(level: shown, kick: kick, target: kick, back: true).fill(shade(0.03, 0.14))
            WaveEdge(level: shown, kick: kick, target: kick, back: false).fill(shade(0.08, 0.26))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { move(to: value) }
        .onChange(of: value) { _, v in move(to: v) }
        .onChange(of: pulse) { ripple() }
    }

    private func shade(_ from: Double, _ to: Double) -> LinearGradient {
        LinearGradient(colors: [tint.opacity(min(1, from * strength)), tint.opacity(min(1, to * strength))],
                       startPoint: .leading, endPoint: UnitPoint(x: max(0.05, value), y: 0.5))
    }

    private func move(to v: Double) {
        guard !reduceMotion else { level = v; return }
        if creeps, let l = level, abs(v - l) < 0.05 { level = v; return }
        // Rising from empty starts once the view has faded in.
        let wait = level == nil && rises ? 0.15 : 0
        if level == nil { level = rises ? 0 : v }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85).delay(wait)) { level = v }
        ripple()
    }

    private func ripple() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.9)) { kick += 1 }
    }
}

/// Everything left of a wavy edge. Each kick rolls the wave on; it is rough at first and calms
/// down as the animation catches up with `target`.
struct WaveEdge: Shape {
    var level: Double
    var kick: Double
    let target: Double
    let back: Bool

    var animatableData: AnimatablePair<Double, Double> {
        get { .init(level, kick) }
        set { level = newValue.first; kick = newValue.second }
    }

    func path(in r: CGRect) -> Path {
        guard level > 0.002 else { return Path() }
        let rough = min(1, max(0, target - kick))
        // Flatten the wave near the ends, so an empty or full level has a clean edge.
        let room = min(1, level * 12)
        let amp = r.height * 0.13 * (0.25 + 0.75 * rough) * room
        let phase = back ? 1.5 - kick * 4 : kick * 5
        let edge = r.width * level + (back ? r.height * 0.12 * room : 0) + (level > 0.97 ? amp * 2 : 0)
        return Path { p in
            p.move(to: r.origin)
            for i in 0...16 {
                let y = Double(i) / 16
                p.addLine(to: CGPoint(x: r.minX + max(0, edge + amp * sin(y * 2.4 * .pi + phase)), y: r.minY + r.height * y))
            }
            p.addLine(to: CGPoint(x: r.minX, y: r.maxY))
            p.closeSubpath()
        }
    }
}

/// Behind the idle pill: the battery level flows in while the cursor is over it, and stays as a
/// faint tint while charging.
struct IdleWash: View {
    let fg: Color
    let bg: Color
    let hovered: Bool
    @ObservedObject private var battery = BatteryMonitor.shared
    @AppStorage(ChargeColor.key) private var chargeColor = ChargeColor.standard.rawValue

    var body: some View {
        let level = Double(battery.percent ?? 100) / 100
        let on = hovered || battery.charging
        LevelWash(value: on ? level : 0, tint: tint, strength: hovered ? 1 : 0.55, rises: true)
            .animation(.easeOut(duration: 0.3), value: hovered)
    }

    private var tint: Color {
        if battery.charging { return (ChargeColor(rawValue: chargeColor) ?? .standard).color(fg: fg, bg: bg) }
        if let p = battery.percent, p <= 20 { return IslandColors.themed(Color(hex: "#FF453A"), on: bg) }
        return fg.opacity(0.7)
    }
}

/// Behind the music pill: how far the song is, in the color of its artwork.
struct MusicWash: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var np = NowPlaying.shared

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            // Streams have no length: fill the pill.
            LevelWash(value: np.duration > 0 ? np.elapsed(at: ctx.date) / np.duration : 1,
                      tint: tint, rises: true, creeps: true, pulse: np.title.hashValue)
        }
    }

    private var tint: Color {
        guard let c = np.artworkColor else { return fg.opacity(0.7) }
        // Deeper on light islands, brighter on dark ones, so it shows on both.
        let light = IslandColors.foreground(for: bg) == .black
        return Color(hue: c.hue, saturation: max(0.45, c.saturation), brightness: light ? min(0.65, c.brightness) : max(0.85, c.brightness))
    }
}

/// Behind the recitation pill: how far the surah is, with a ripple on every new verse.
struct QuranWash: View {
    let fg: Color
    @ObservedObject private var quran = QuranStore.shared
    /// How far into the verse; kept through the short gaps where no word is active.
    @State private var inVerse = 0.0

    var body: some View {
        LevelWash(value: level, tint: IslandColors.quranAccent(fg: fg), strength: quran.isPlaying ? 1 : 0.5,
                  rises: true, creeps: true, pulse: quran.playing?.ayah ?? 0)
            .onChange(of: quran.playing) { inVerse = 0 }
            .onChange(of: quran.activeWord) { _, w in
                guard let w, let ref = quran.playing, let a = quran.ayah(ref) else { return }
                inVerse = min(1, Double(w + 1) / Double(max(1, QuranStore.words(a.teksArab).count)))
            }
    }

    private var level: Double {
        guard let ref = quran.playing, let total = quran.surahs[ref.surah]?.jumlahAyat, total > 0 else { return 0 }
        return min(1, (Double(ref.ayah - 1) + inVerse) / Double(total))
    }
}

/// Behind an incoming call or a waiting agent: it beats, about once a second.
struct RingWash: View {
    let tint: Color
    let bg: Color
    /// Rest after this many beats; nil: as long as it shows.
    var beats: Int? = nil
    @State private var start = Date()
    @State private var rested = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || rested)) { ctx in
            FlashWash(scene: FlashScene(motion: .beat, percent: 0, t: reduceMotion || rested ? FlashScene.settled
                                        : ctx.date.timeIntervalSince(start).truncatingRemainder(dividingBy: 1)),
                      tint: tint, bg: bg)
        }
        .task {
            guard let beats else { return }
            try? await Task.sleep(for: .seconds(beats))
            if !Task.isCancelled { rested = true }
        }
    }
}

/// Behind the agent pill: each kind of work has its own color and movement.
struct AgentWash: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var oc = OpenCodeClient.shared

    var body: some View {
        let kind = OCActivity.kind(oc.pillSession.flatMap { oc.activity[$0] } ?? "thinking")
        ZStack {
            AgentFlow(kind: kind, tint: kind.tint(fg: fg, bg: bg)).id(kind).transition(.opacity)
        }
        .animation(.easeInOut(duration: 0.35), value: kind)
    }
}

struct AgentFlow: View {
    let kind: OCActivity.Kind
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { ctx in
            let t = reduceMotion ? 1.2 : ctx.date.timeIntervalSinceReferenceDate
            Canvas { g, size in draw(&g, size, t) }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func draw(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let full = CGRect(origin: .zero, size: size)
        g.fill(Path(full), with: .color(tint.opacity(0.07)))
        switch kind {
        case .thinking: tide(&g, full, t, level: 0.5 + 0.24 * sin(t * 1.3), alpha: 1)
        case .running: tide(&g, full, t * 1.8, level: 0.55 + 0.3 * sin(t * 2.6), alpha: 1)
        case .writing, .editing:
            // A line being written: runs to the end, fades, starts over.
            let x = (t / 2.4).truncatingRemainder(dividingBy: 1)
            tide(&g, full, t, level: min(1, x / 0.8), alpha: x < 0.8 ? 1 : (1 - x) / 0.2)
        case .reading, .web:
            // A light moving over the page.
            let x = (t / 2.2).truncatingRemainder(dividingBy: 1)
            let band = size.height * 3, left = -band + (size.width + band) * x
            g.fill(Path(CGRect(x: left, y: 0, width: band, height: size.height)),
                   with: .linearGradient(Gradient(colors: [tint.opacity(0), tint.opacity(0.32), tint.opacity(0)]),
                                         startPoint: CGPoint(x: left, y: 0), endPoint: CGPoint(x: left + band, y: 0)))
        case .agent, .other: tide(&g, full, t, level: 0.6 + 0.18 * sin(t * 1.8), alpha: 0.9)
        }
    }

    private func tide(_ g: inout GraphicsContext, _ r: CGRect, _ t: Double, level: Double, alpha: Double) {
        for back in [true, false] {
            // `target` ahead of `kick` keeps the edge lively.
            let edge = WaveEdge(level: level, kick: t * 0.6, target: t * 0.6 + 0.8, back: back)
            g.fill(edge.path(in: r), with: .linearGradient(
                Gradient(colors: [tint.opacity(0.04 * alpha), tint.opacity((back ? 0.12 : 0.24) * alpha)]),
                startPoint: .zero, endPoint: CGPoint(x: max(1, r.width * level), y: 0)))
        }
    }
}

extension OCActivity.Kind {
    /// Deeper on light islands so it shows.
    func tint(fg: Color, bg: Color) -> Color {
        let light = IslandColors.foreground(for: bg) == .black
        switch self {
        case .thinking: return Color(hex: light ? "#7A4FB5" : "#BF8CFF")
        case .reading: return Color(hex: light ? "#2F7FD0" : "#4DA3FF")
        case .web: return Color(hex: light ? "#1F8F93" : "#3FC8C4")
        case .editing: return Color(hex: light ? "#B07A1E" : "#E3B04B")
        case .writing: return IslandColors.green
        case .running: return Color(hex: light ? "#B4552D" : "#FF9466")
        case .agent: return Color(hex: light ? "#B03A6B" : "#FF7FB0")
        case .other: return fg.opacity(0.7)
        }
    }
}

extension ActivityCenter.HUD {
    var level: Double { muted ? 0 : value }

    func tint(bg: Color) -> Color { Self.tint(kind, bg: bg) }

    static func tint(_ kind: Kind, bg: Color) -> Color {
        IslandColors.themed(Color(hex: kind == .volume ? "#0A84FF" : "#FFD60A"), on: bg)
    }
}

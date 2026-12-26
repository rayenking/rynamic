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
    /// For values that creep (a timer): follow along without a ripple.
    var calm = false
    @State private var level: Double?
    @State private var kick = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shown = calm ? value : level ?? (rises ? 0 : value)
        ZStack {
            WaveEdge(level: shown, kick: kick, target: kick, back: true).fill(shade(0.03, 0.14))
            WaveEdge(level: shown, kick: kick, target: kick, back: false).fill(shade(0.08, 0.26))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { move(to: value) }
        .onChange(of: value) { _, v in move(to: v) }
    }

    private func shade(_ from: Double, _ to: Double) -> LinearGradient {
        LinearGradient(colors: [tint.opacity(min(1, from * strength)), tint.opacity(min(1, to * strength))],
                       startPoint: .leading, endPoint: UnitPoint(x: max(0.05, value), y: 0.5))
    }

    private func move(to v: Double) {
        guard !calm else { return }
        guard !reduceMotion else { level = v; return }
        // Rising from empty starts once the view has faded in.
        let wait = level == nil && rises ? 0.15 : 0
        if level == nil { level = rises ? 0 : v }
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85).delay(wait)) { level = v }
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

extension ActivityCenter.HUD {
    var level: Double { muted ? 0 : value }

    func tint(bg: Color) -> Color { Self.tint(kind, bg: bg) }

    static func tint(_ kind: Kind, bg: Color) -> Color {
        IslandColors.themed(Color(hex: kind == .volume ? "#0A84FF" : "#FFD60A"), on: bg)
    }
}

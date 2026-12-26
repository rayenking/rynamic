import SwiftUI

/// How a short alert moves; the wash behind the pill tells what happened.
enum FlashMotion: Equatable {
    /// The battery fills up to its level, runs empty, or beats at a low level.
    case charging, full, unplugged, low
    /// Something turned on or finished: the wash fills the pill.
    case fill
    /// Something turned off or went away: the wash runs out.
    case drain
    /// Needs a look: two slow beats.
    case beat

    var showsBattery: Bool {
        switch self {
        case .charging, .full, .unplugged, .low: return true
        case .fill, .drain, .beat: return false
        }
    }
}

extension ActivityCenter.Flash {
    /// Alert about the battery.
    static func battery(_ motion: FlashMotion, percent p: Int) -> Self {
        let red = Color(hex: "#FF453A")
        let (symbol, color, title): (String, Color, String) = switch motion {
        case .full: ("checkmark.circle.fill", IslandColors.green, "Fully charged")
        case .unplugged: ("powerplug.fill", p <= 20 ? red : .primary, "On battery")
        case .low: ("exclamationmark.triangle.fill", red, "Low battery")
        default: ("bolt.fill", IslandColors.green, "Charging")
        }
        return .init(symbol: symbol, color: color, title: title, detail: "\(p)%", motion: motion, percent: p)
    }

    static func lowPower(_ on: Bool) -> Self {
        .init(symbol: on ? "leaf.fill" : "leaf", color: on ? Color(hex: "#FFD60A") : .primary,
              title: "Low Power Mode", detail: on ? "On" : "Off", motion: on ? .fill : .drain)
    }

    func tint(fg: Color, bg: Color) -> Color {
        if motion == .charging || motion == .full { return ChargeColor.current.color(fg: fg, bg: bg) }
        return color == .primary ? fg : IslandColors.themed(color, on: bg)
    }
}

/// Color of everything that shows charging: alerts, idle pill, battery icon (Settings -> Live activities).
enum ChargeColor: String, CaseIterable {
    case theme, green, blue, teal, gold, neutral
    static let key = "chargeColor"
    static let standard = ChargeColor.blue
    static var current: ChargeColor { ChargeColor(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? standard }

    var title: String { self == .theme ? "Theme green" : self == .green ? "Bright green" : rawValue.capitalized }

    /// Deeper on light islands so it stays readable.
    func color(fg: Color, bg: Color) -> Color {
        let light = IslandColors.foreground(for: bg) == .black
        switch self {
        case .theme: return IslandColors.green
        case .green: return Color(hex: light ? "#249B4B" : "#30D158")
        case .blue: return Color(hex: light ? "#2F7FD0" : "#4DA3FF")
        case .teal: return Color(hex: light ? "#1F8F93" : "#3FC8C4")
        case .gold: return Color(hex: light ? "#B07A1E" : "#E3B04B")
        case .neutral: return fg
        }
    }
}

/// Where everything is `t` seconds into an alert. The wash behind the pill and the content
/// on top both read from here, so they stay in step.
struct FlashScene {
    let motion: FlashMotion
    let percent: Int
    let t: Double

    /// Everything has landed by now; with Reduce Motion the alert starts here.
    static let settled = 2.4

    private var level: Double { Double(min(100, max(0, percent))) / 100 }

    /// 0 -> 1 between two moments.
    private func ramp(_ from: Double, _ to: Double) -> Double { min(1, max(0, (t - from) / (to - from))) }
    private func easeOut(_ x: Double) -> Double { 1 - pow(1 - x, 3) }
    /// Ends with a small overshoot.
    private func pop(_ x: Double) -> Double { x <= 0 ? 0 : 1 + 2.7 * pow(x - 1, 3) + 1.7 * pow(x - 1, 2) }

    /// 0 -> 1 while the level climbs.
    private var climb: Double { easeOut(ramp(0.1, 1.0)) }

    /// How much of the pill the wash covers.
    var fill: Double {
        switch motion {
        case .charging, .full: return level * climb
        case .unplugged: return level * (1 - easeOut(ramp(0.2, 1.1)))
        case .low: return max(0.12, level)
        case .fill: return climb
        case .drain: return 1 - easeOut(ramp(0.1, 0.9))
        case .beat: return 1
        }
    }

    var strength: Double {
        switch motion {
        case .charging: return 1
        case .full: return 1 + 0.5 * sin(.pi * ramp(0.9, 1.6))
        case .unplugged: return 0.55
        case .low, .beat: return t < 2 ? 0.7 + 0.6 * sin(t * 2 * .pi - .pi / 2) : 0.4   // two slow beats
        case .fill: return 0.75
        case .drain: return 0.55
        }
    }

    /// How rough the leading edge is: lively while it moves, calm once it lands.
    var wave: Double { 0.25 + 0.75 * (1 - ramp(0.7, 1.5)) }

    /// Light passing over the wash once it lands.
    var sheen: Double? {
        guard motion == .charging || motion == .full || motion == .fill else { return nil }
        let x = ramp(0.85, 1.6)
        return x > 0 && x < 1 ? x : nil
    }

    var sparks: Double { motion == .charging ? ramp(0.2, 0.6) : 0 }

    var shownPercent: Int {
        motion == .charging || motion == .full ? Int((Double(percent) * climb).rounded()) : percent
    }

    /// The bolt on the battery: it lands while charging starts and drops out when unplugged.
    var bolt: Double {
        switch motion {
        case .charging, .full: return pop(ramp(0.65, 1.0))
        case .unplugged: return 1 - easeOut(ramp(0.15, 0.45))
        default: return 0
        }
    }

    // The icon on the left.
    var iconScale: Double {
        let entry = pop(ramp(0, 0.35))
        // One more beat when the wash lands.
        return motion == .charging || motion == .fill ? entry + 0.16 * sin(.pi * ramp(0.9, 1.25)) : entry
    }
    /// The plug is pulled out to the left.
    var iconShift: Double { motion == .unplugged ? -3 * sin(.pi * ramp(0.2, 0.7)) : 0 }
    var iconAngle: Double {
        switch motion {
        case .low, .beat: return 11 * sin(ramp(0.3, 0.9) * 6 * .pi) * (1 - ramp(0.3, 0.9))
        case .fill: return -24 * (1 - easeOut(ramp(0, 0.6)))
        default: return 0
        }
    }
    /// Fully charged: the bolt turns into a check mark.
    var check: Double { pop(ramp(0.9, 1.25)) }
    var text: Double { easeOut(ramp(0.05, 0.4)) }
}

/// Runs an alert's clock from the moment it appeared.
struct FlashClock<Content: View>: View {
    let flash: ActivityCenter.Flash
    @ViewBuilder let content: (FlashScene) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { ctx in
            content(FlashScene(motion: flash.motion, percent: flash.percent,
                               t: reduceMotion ? FlashScene.settled : ctx.date.timeIntervalSince(flash.start)))
        }
    }
}

/// The color flowing through the pill, behind the text (for the battery, up to its level).
struct FlashWash: View {
    let scene: FlashScene
    let tint: Color
    let bg: Color

    var body: some View {
        let gloss = IslandColors.foreground(for: bg) == .black ? 0.4 : 0.14
        return Canvas { ctx, size in
            guard scene.fill > 0.002 else { return }
            let h = size.height
            let amp = h * 0.13 * scene.wave
            // At 100% the edge moves out of sight.
            let edge = size.width * scene.fill + (scene.fill > 0.97 ? amp * 2 : 0)

            func body(phase: Double, shift: CGFloat) -> Path {
                Path { p in
                    p.move(to: .zero)
                    for i in 0...16 {
                        let y = h * CGFloat(i) / 16
                        let x = edge + shift + amp * CGFloat(sin(Double(i) / 16 * 2.4 * .pi + phase))
                        p.addLine(to: CGPoint(x: max(0, x), y: y))
                    }
                    p.addLine(to: CGPoint(x: 0, y: h))
                    p.closeSubpath()
                }
            }
            func shade(_ from: Double, _ to: Double) -> GraphicsContext.Shading {
                .linearGradient(Gradient(colors: [tint.opacity(from * scene.strength), tint.opacity(to * scene.strength)]),
                                startPoint: .zero, endPoint: CGPoint(x: max(1, edge), y: 0))
            }
            let front = body(phase: scene.t * 5, shift: 0)
            ctx.fill(body(phase: -scene.t * 4 + 1.5, shift: h * 0.12), with: shade(0.03, 0.14))
            ctx.fill(front, with: shade(0.08, 0.26))

            ctx.clip(to: front)
            if scene.sparks > 0 {
                for i in 0..<9 {
                    // Fixed but uneven spots and speeds.
                    let a = (Double(i) * 0.618 + 0.1).truncatingRemainder(dividingBy: 1)
                    let b = (Double(i) * 0.29 + 0.2).truncatingRemainder(dividingBy: 1)
                    let run = (scene.t * (0.45 + 0.3 * b) + a).truncatingRemainder(dividingBy: 1)
                    let r = h * (0.022 + 0.022 * a)
                    let y = h * (0.14 + 0.72 * b) + h * 0.05 * sin(scene.t * 3 + Double(i))
                    ctx.fill(Path(ellipseIn: CGRect(x: edge * run - r, y: y - r, width: r * 2, height: r * 2)),
                             with: .color(tint.opacity(0.6 * sin(.pi * run) * scene.sparks)))
                }
            }
            if let s = scene.sheen {
                let band = h * 1.6
                let x = -band + (edge + band) * s
                ctx.fill(Path(CGRect(x: x, y: 0, width: band, height: h)),
                         with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(gloss), .white.opacity(0)]),
                                               startPoint: CGPoint(x: x, y: 0), endPoint: CGPoint(x: x + band, y: h * 0.5)))
            }
        }
        .allowsHitTesting(false)
    }
}

/// Icon and title, then the state on the right: a word, a symbol, or the battery and its percentage.
struct FlashRow: View {
    let flash: ActivityCenter.Flash
    let scene: FlashScene
    let fg: Color
    let bg: Color
    let k: CGFloat

    private var tint: Color { flash.tint(fg: fg, bg: bg) }

    var body: some View {
        HStack(spacing: 7 * k) {
            icon
                .foregroundStyle(tint)
                .scaleEffect(scene.iconScale)
                .rotationEffect(.degrees(scene.iconAngle))
                .offset(x: scene.iconShift * k)
            Text(flash.title).lineLimit(1)
                .opacity(scene.text)
                .offset(x: -8 * k * (1 - scene.text))
            Spacer(minLength: 6)
            HStack(spacing: 6 * k) {
                if scene.motion.showsBattery {
                    // The final text holds the width while the number counts up.
                    Text(flash.detail).hidden().overlay(alignment: .trailing) {
                        Text("\(scene.shownPercent)%").fixedSize()
                    }
                    .foregroundStyle(scene.motion == .low ? tint : fg)
                    BatteryGlyph(percent: scene.shownPercent, charging: scene.bolt > 0.01, fg: fg, bg: bg,
                                 scale: k, tint: tint, boltScale: scene.bolt)
                } else {
                    if !flash.detail.isEmpty { Text(flash.detail).lineLimit(1).foregroundStyle(tint) }
                    if let s = detailSymbol {
                        Image(systemName: s).foregroundStyle(tint)
                            .contentTransition(.symbolEffect(.replace))
                            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: s)
                    }
                }
            }
            .fixedSize(horizontal: scene.motion.showsBattery, vertical: true)
            .opacity(scene.text)
            .offset(x: 8 * k * (1 - scene.text))
        }
    }

    /// The padlock starts in the old state and snaps to the new one.
    private var detailSymbol: String? {
        scene.t < 0.3 ? flash.detailFrom ?? flash.detailSymbol : flash.detailSymbol
    }

    @ViewBuilder private var icon: some View {
        if scene.motion == .full {
            ZStack {
                Image(systemName: "bolt.fill").scaleEffect(max(0, 1 - scene.check)).opacity(1 - scene.check)
                Image(systemName: flash.symbol).scaleEffect(scene.check).opacity(min(1, scene.check))
            }
        } else {
            Image(systemName: flash.symbol)
        }
    }
}

import SwiftUI

/// What the OpenCode agent is doing, parsed from the activity label ("thinking", "read Notch.swift", ...).
enum OCActivity {
    enum Kind { case thinking, reading, editing, running, writing, web, agent, other }

    static func kind(_ label: String) -> Kind {
        let tool = label.split(separator: " ").first.map(String.init)?.lowercased() ?? ""
        switch tool {
        case "thinking": return .thinking
        case "writing": return .writing
        case "read", "grep", "glob", "list", "find", "search", "ls", "codesearch": return .reading
        case "edit", "write", "patch", "multiedit": return .editing
        case "shell", "bash": return .running
        case "webfetch", "websearch", "fetch": return .web
        case "task", "agent", "subagent": return .agent
        default: return .other
        }
    }

    /// Human label: "read Notch.swift" -> "Reading Notch.swift".
    static func text(_ label: String) -> String {
        let parts = label.split(separator: " ", maxSplits: 1).map(String.init)
        let rest = parts.count > 1 ? " " + parts[1] : ""
        switch parts.first?.lowercased() ?? "" {
        case "thinking": return "Thinking"
        case "compacting": return "Compacting context"
        case "writing": return "Writing"
        case "read": return "Reading" + rest
        case "grep", "glob", "find", "search", "codesearch": return "Searching" + rest
        case "list", "ls": return "Looking at" + rest
        case "edit", "patch", "multiedit": return "Editing" + rest
        case "write": return "Writing" + rest
        case "shell", "bash": return "Running" + rest
        case "webfetch", "fetch": return "Opening" + rest
        case "websearch": return "Searching the web" + rest
        case "task", "agent", "subagent": return "Delegating" + rest
        case "todowrite", "todo": return "Planning"
        default: return label.prefix(1).uppercased() + label.dropFirst()
        }
    }
}

/// Small animated icon for the current activity (brain, eyes, pencil, terminal, ...).
struct OCActivityIcon: View {
    let kind: OCActivity.Kind
    let color: Color
    var size: CGFloat = 13

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            icon(t).frame(width: size * 1.35, height: size)
        }
    }

    @ViewBuilder private func icon(_ t: Double) -> some View {
        switch kind {
        case .thinking: brain(t)
        case .reading: eyes(t)
        case .editing: pencil(t)
        case .running: terminal(t)
        case .writing: dots(t)
        case .web: symbol("globe", t, pulse: true)
        case .agent: symbol("person.2.fill", t, pulse: true)
        case .other: wrench(t)
        }
    }

    /// Brain breathing, with a spark popping off now and then.
    private func brain(_ t: Double) -> some View {
        let breath = 1 + 0.08 * sin(t * 3.2)
        let spark = (t.truncatingRemainder(dividingBy: 1.6)) / 1.6
        return ZStack {
            Image(systemName: "brain").font(.system(size: size * 0.95, weight: .semibold))
                .foregroundStyle(color)
                .scaleEffect(breath)
            Image(systemName: "sparkle").font(.system(size: size * 0.42, weight: .bold))
                .foregroundStyle(color)
                .offset(x: size * 0.55 + spark * size * 0.15, y: -size * 0.45 - spark * size * 0.25)
                .opacity(spark < 0.7 ? sin(spark / 0.7 * .pi) : 0)
        }
    }

    /// Two eyes looking left and right, blinking every few seconds.
    private func eyes(_ t: Double) -> some View {
        let look = sin(t * 1.8)                       // -1 ... 1
        let cycle = t.truncatingRemainder(dividingBy: 3.4)
        let blink = cycle < 0.14 ? max(0.1, abs(cycle - 0.07) / 0.07) : 1
        let w = size * 0.6, h = size * 0.82
        return HStack(spacing: size * 0.1) {
            ForEach(0..<2, id: \.self) { _ in
                ZStack {
                    Ellipse().fill(color)
                    Circle().fill(Color.black.opacity(0.85))
                        .frame(width: w * 0.48, height: w * 0.48)
                        .offset(x: look * w * 0.2, y: h * 0.06)
                }
                .frame(width: w, height: h)
                .scaleEffect(x: 1, y: blink, anchor: .center)
            }
        }
    }

    /// Pencil scribbling.
    private func pencil(_ t: Double) -> some View {
        Image(systemName: "pencil").font(.system(size: size, weight: .bold))
            .foregroundStyle(color)
            .rotationEffect(.degrees(12 * sin(t * 11)), anchor: .bottomLeading)
            .offset(x: size * 0.12 * sin(t * 2.5), y: size * 0.05 * cos(t * 11))
    }

    /// ">_" with a blinking cursor.
    private func terminal(_ t: Double) -> some View {
        let on = t.truncatingRemainder(dividingBy: 0.9) < 0.5
        return HStack(spacing: 0) {
            Text(">").font(.system(size: size, weight: .heavy, design: .monospaced))
            Text("_").font(.system(size: size, weight: .heavy, design: .monospaced)).opacity(on ? 1 : 0)
        }
        .foregroundStyle(color)
    }

    /// Three dots in a wave (typing).
    private func dots(_ t: Double) -> some View {
        HStack(spacing: size * 0.14) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(color)
                    .frame(width: size * 0.26, height: size * 0.26)
                    .offset(y: -size * 0.22 * max(0, sin(t * 7 - Double(i) * 0.9)))
            }
        }
    }

    private func wrench(_ t: Double) -> some View {
        Image(systemName: "wrench.adjustable.fill").font(.system(size: size * 0.9, weight: .semibold))
            .foregroundStyle(color)
            .rotationEffect(.degrees(18 * sin(t * 6)))
    }

    private func symbol(_ name: String, _ t: Double, pulse: Bool) -> some View {
        Image(systemName: name).font(.system(size: size * 0.9, weight: .semibold))
            .foregroundStyle(color)
            .opacity(pulse ? 0.65 + 0.35 * sin(t * 4) : 1)
    }
}

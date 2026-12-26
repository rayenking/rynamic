import AppKit
import SwiftUI

/// "Menu" tab in the island: quick actions (screenshots, screen recording, etc).
struct IslandMenuView: View {
    let fg: Color
    /// Collapse the island first so it doesn't end up in the capture.
    let collapse: () -> Void

    private struct Item: Identifiable {
        let id = UUID()
        let title: String
        let symbol: String
        let run: () -> Void
    }

    @ObservedObject private var center = ActivityCenter.shared
    @State private var pickingTimer = false
    @Environment(\.islandLook) private var look

    private var items: [Item] {
        [
            Item(title: "Capture area", symbol: "rectangle.dashed") { IslandActions.screenshot(interactive: true) },
            Item(title: look == .classic ? "Capture screen" : "Full screen", symbol: "camera.viewfinder") { IslandActions.screenshot(interactive: false) },
            center.recordingStart == nil
                ? Item(title: look == .classic ? "Record screen" : "Record", symbol: "record.circle") { ActivityCenter.shared.startRecording() }
                : Item(title: "Stop recording", symbol: "stop.circle.fill") { ActivityCenter.shared.stopRecording() },
            Item(title: "Screenshot tool", symbol: "camera.metering.matrix") { IslandActions.openScreenshotToolbar() },
            Item(title: "Pick color", symbol: "eyedropper") { IslandActions.pickColor() },
            Item(title: look == .classic ? "Sleep display" : "Sleep", symbol: "moon.fill") { IslandActions.sleepDisplay() },
            Item(title: "Notif Center", symbol: "list.bullet.rectangle") { IslandActions.openNotificationCenter() },
        ]
    }

    var body: some View {
        VStack(spacing: 8) {
            switch look {
            case .classic: classic
            case .flow: circles
            case .tiles: bento
            }
            if pickingTimer {
                TimerPicker(fg: fg,
                            onCancel: { withAnimation(NotchView.morph) { pickingTimer = false } },
                            onStart: { secs in
                                ActivityCenter.shared.startTimer(secs)
                                pickingTimer = false
                                collapse()
                            })
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.05)))
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .foregroundStyle(fg)
    }

    private var classic: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(items) { item in
                tile(item.title, item.symbol) {
                    collapse()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { item.run() }
                }
            }
            tile(center.timerActive ? "Timer on" : "Timer", "timer", highlighted: pickingTimer) {
                withAnimation(NotchView.morph) { pickingTimer.toggle() }
            }
        }
    }

    private func run(_ item: Item) {
        collapse()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { item.run() }
    }

    private func toggleTimer() { withAnimation(NotchView.morph) { pickingTimer.toggle() } }
    private var timerTitle: String { center.timerActive ? "Timer on" : "Timer" }

    // Flow: round buttons on the island itself.

    private var circles: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, item in circle(item.title, item.symbol, red: i == 2) { run(item) } }
            circle(timerTitle, "timer", on: pickingTimer, action: toggleTimer)
        }
        .padding(.vertical, 2)
    }

    private func circle(_ title: String, _ symbol: String, red: Bool = false, on: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 17, weight: .medium))
                    .foregroundStyle(red ? .white : on ? IslandColors.foreground(for: fg) : fg)
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(red ? Color(hex: "#D7372B") : fg.opacity(on ? 1 : 0.09)))
                Text(title).font(.system(size: 11.5, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // Tiles: the three most used are large.

    private var bento: some View {
        let all = items
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                big(all[0].title, all[0].symbol) { run(all[0]) }
                big(all[2].title, all[2].symbol, fill: Color(hex: "#C93C30"), ink: .white) { run(all[2]) }
                big(timerTitle, "timer", fill: Color(hex: "#F0A046"), ink: Color(hex: "#1C1206"), action: toggleTimer)
            }
            HStack(spacing: 8) {
                ForEach([1, 3, 4, 5], id: \.self) { i in
                    Button { run(all[i]) } label: {
                        Tile(fill: fg.opacity(0.08), ink: fg, height: 76, padding: 0) {
                            Image(systemName: all[i].symbol).font(.system(size: 17, weight: .medium))
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                    }
                    .buttonStyle(.plain)
                    .help(all[i].title).accessibilityLabel(all[i].title)
                }
                big(all[6].title, all[6].symbol) { run(all[6]) }.frame(width: 133)
            }
        }
    }

    private func big(_ title: String, _ symbol: String, fill: Color? = nil, ink: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Tile(fill: fill ?? fg.opacity(0.08), ink: ink ?? fg, height: 76) {
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(height: 20)
                    Spacer(minLength: 0)
                    Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func tile(_ title: String, _ symbol: String, highlighted: Bool = false,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 16, weight: .medium)).frame(height: 20)
                Text(title).font(.system(size: 10, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fg.opacity(highlighted ? 0.16 : 0.07)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

/// Volume and brightness icons next to the battery in the open island.
/// Click an icon and the whole island becomes its slider; scroll over an icon to adjust.
struct SystemControls: View {
    let fg: Color
    let bg: Color
    /// True while a slider is out: the island shows only this row.
    @Binding var active: Bool
    /// The cursor is over the island: an open slider stays until it leaves.
    var hovering = false
    /// From this row to the island's edges, so the slider covers all of it.
    var bleed = EdgeInsets()
    private typealias Which = ActivityCenter.HUD.Kind
    @State private var open: Which? { didSet { active = open != nil } }
    @State private var volume: Double = 0
    @State private var muted = false
    @State private var brightness: Double?
    @State private var dragging = false
    /// Last touch of a slider (click, drag, scroll).
    @State private var lastTouch: Date?
    private let hud = HUDMonitor.shared
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var volumeBinding: Binding<Double> {
        Binding(get: { muted ? 0 : volume },
                set: { v in volume = v; muted = false; hud.userSetVolume(Float(v)) })
    }
    private var brightnessBinding: Binding<Double> {
        Binding(get: { brightness ?? 0 },
                set: { v in brightness = v; hud.userSetBrightness(Float(v)) })
    }

    var body: some View {
        HStack(spacing: 4) {
            // The open one comes first; the other stays on the right to switch to.
            ForEach(shown, id: \.self) { control($0) }
        }
        .background {
            if let open {
                slider(open)
                    .padding(EdgeInsets(top: -bleed.top, leading: -bleed.leading, bottom: -bleed.bottom, trailing: -bleed.trailing))
                    .id(open)
                    // Wait for the island to shrink around the row.
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)),
                                            removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .onAppear(perform: load)
        .onDisappear { open = nil }
        .task(id: "\(lastTouch?.timeIntervalSince1970 ?? 0)-\(hovering)") {
            // Close 1.5 s after the cursor leaves the island (or after the last touch, once it has left).
            guard lastTouch != nil, !hovering else { return }
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled, !dragging, !hovering, open != nil else { return }
            withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { open = nil }
        }
        .onReceive(refresh) { _ in if !dragging { load() } }
    }

    private func load() {
        volume = Double(hud.currentVolume() ?? 0)
        muted = hud.isMuted()
        brightness = hud.brightness().map(Double.init)
    }

    private var shown: [Which] {
        guard brightness != nil else { return [.volume] }
        return open == .brightness ? [.brightness, .volume] : [.volume, .brightness]
    }

    private func value(_ which: Which) -> Binding<Double> { which == .volume ? volumeBinding : brightnessBinding }

    private func symbol(_ which: Which) -> String {
        if which == .brightness { return (brightness ?? 0) < 0.5 ? "sun.min.fill" : "sun.max.fill" }
        return muted || volume == 0 ? "speaker.slash.fill"
            : volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
    }

    private func control(_ which: Which) -> some View {
        let value = value(which)
        return HStack(spacing: 6) {
            Image(systemName: symbol(which))
                .font(.system(size: 11.5, weight: .semibold))
                .frame(width: 22, height: 22)
                // Over the slider a near miss would change the level, so the icons reach further.
                .contentShape(Rectangle().inset(by: open == nil ? 0 : -13))
                .onTapGesture {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { open = open == which ? nil : which }
                    scheduleClose()
                }
                .help(which == .volume ? "Volume" : "Brightness")
            if open == which {
                HStack {
                    Text(which == .brightness ? "Brightness" : muted ? "Muted" : "Volume")
                    Spacer(minLength: 8)
                    Text("\(Int((value.wrappedValue * 100).rounded()))%").monospacedDigit()
                }
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .padding(.trailing, 6)
                .allowsHitTesting(false)   // drags go to the slider behind
                .transition(.opacity)
            }
        }
        .foregroundStyle(fg.opacity(open == which ? 1 : 0.75))
        .background { if open != which { scroller(value) } }
        .contextMenu {
            if which == .volume {
                Button(muted ? "Unmute" : "Mute") { hud.userToggleMute(); muted = hud.isMuted() }
            }
        }
    }

    private func scroller(_ value: Binding<Double>) -> some View {
        ScrollCatcher { dy in
            value.wrappedValue = min(max(0, value.wrappedValue + dy * 0.01), 1)
            if open != nil { scheduleClose() }
        }
    }

    /// Color up to the level, over the whole island; drag anywhere to change it.
    private func slider(_ which: Which) -> some View {
        let value = value(which)
        return GeometryReader { geo in
            LevelWash(value: value.wrappedValue, tint: ActivityCenter.HUD.tint(which, bg: bg), strength: 1.4, rises: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(scroller(value))
                .overlay {
                    Color.clear.contentShape(Rectangle())
                        .gesture(DragGesture(minimumDistance: 0)
                            .onChanged { g in
                                dragging = true
                                value.wrappedValue = min(max(0, g.location.x / geo.size.width), 1)
                            }
                            .onEnded { _ in dragging = false; scheduleClose() })
                }
        }
    }

    /// Close the open slider 1.5 s after the last touch (restarts the .task above).
    private func scheduleClose() { lastTouch = Date() }
}

/// Reports scroll-wheel movement over its area (scroll up = more).
private struct ScrollCatcher: NSViewRepresentable {
    let onScroll: (Double) -> Void
    final class V: NSView {
        var onScroll: ((Double) -> Void)?
        override func scrollWheel(with e: NSEvent) {
            let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY * 0.25 : e.scrollingDeltaY * 2
            if d != 0 { onScroll?(Double(d)) }
        }
    }
    func makeNSView(context: Context) -> V { let v = V(); v.onScroll = onScroll; return v }
    func updateNSView(_ v: V, context: Context) { v.onScroll = onScroll }
}

enum IslandActions {
    /// Screenshot destination (Settings): "file" = save to the macOS screenshot folder (Desktop by default),
    /// "clipboard" = copy only, "both" = save and copy.
    /// The first time, macOS asks for Screen Recording permission.
    static func screenshot(interactive: Bool) {
        let mode = UserDefaults.standard.string(forKey: "screenshotMode") ?? "file"
        var args = interactive ? ["-i"] : []
        if mode == "clipboard" {
            run("/usr/sbin/screencapture", args + ["-c"])
            return
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let dir = (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
            .map { ($0 as NSString).expandingTildeInPath } ?? (NSHomeDirectory() + "/Desktop")
        let path = "\(dir)/Screenshot \(fmt.string(from: Date())).png"
        args.append(path)
        run("/usr/sbin/screencapture", args) {
            guard mode == "both", let img = NSImage(contentsOfFile: path) else { return }
            DispatchQueue.main.async {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects([img])
            }
        }
    }

    /// The built-in macOS Screenshot toolbar (with screen / area recording).
    static func openScreenshotToolbar() {
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: "/System/Applications/Utilities/Screenshot.app"),
                                           configuration: .init())
    }

    /// Color picker: the hex value is copied to the clipboard.
    static func pickColor() {
        NSColorSampler().show { color in
            guard let c = color?.usingColorSpace(.sRGB) else { return }
            let hex = String(format: "#%02X%02X%02X", Int(round(c.redComponent * 255)),
                             Int(round(c.greenComponent * 255)), Int(round(c.blueComponent * 255)))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(hex, forType: .string)
            Log.write("ambil warna: \(hex) disalin")
        }
    }

    static func sleepDisplay() { run("/usr/bin/pmset", ["displaysleepnow"]) }

    static func openNotificationCenter() { BannerActions.toggleNotificationCenterPublic() }

    private static func run(_ path: String, _ args: [String], done: (() -> Void)? = nil) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        if let done { p.terminationHandler = { _ in done() } }
        do { try p.run() } catch { Log.write("action failed \(path): \(error)") }
    }
}

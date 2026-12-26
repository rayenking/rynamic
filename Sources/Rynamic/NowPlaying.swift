import AppKit
import SwiftUI

/// What's playing (Music, Spotify, browsers, etc) through MediaRemoteAdapter.
final class NowPlaying: ObservableObject {
    static let shared = NowPlaying()

    @Published private(set) var title = ""
    @Published private(set) var artist = ""
    @Published private(set) var artwork: NSImage? { didSet { artworkColor = artwork.flatMap(Self.mainColor) } }
    /// The artwork's most colorful tone; nil when it is mostly gray.
    private(set) var artworkColor: (hue: Double, saturation: Double, brightness: Double)?
    @Published private(set) var isPlaying = false
    @Published private(set) var duration: Double = 0
    @Published private(set) var bundleID = ""
    /// Position when the last info arrived + when that was.
    private var elapsedAt: Double = 0
    private var stamp = Date()
    private var rate: Double = 1

    private let controller = MediaController()
    private var started = false

    var hasTrack: Bool { !title.isEmpty }

    func start() {
        guard !started, UserDefaults.standard.bool(forKey: "nowPlaying") else { return }
        started = true
        controller.onTrackInfoReceived = { [weak self] info in self?.apply(info) }
        controller.onListenerTerminated = { [weak self] in
            Log.write("now playing: listener stopped, restarting")
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { self?.controller.startListening() }
        }
        controller.startListening()
        Log.write("now playing: started")
    }

    func stop() {
        guard started else { return }
        started = false
        controller.onListenerTerminated = nil
        controller.stopListening()
        apply(nil)
    }

    private func apply(_ info: TrackInfo?) {
        // Notification sounds from web apps (a WhatsApp Web wrapper plays a 2 s clip titled
        // "(67) WhatsApp") register as Now Playing: a clip under 5 s isn't music, skip it.
        let micros = info?.payload.durationMicros ?? 0
        let isBlip = micros > 0 && micros < 5_000_000
        if isBlip, info?.payload.title != title {
            Log.write("now playing: skipped a \(String(format: "%.1f", micros / 1_000_000)) s clip from \(info?.payload.bundleIdentifier ?? "?")")
        }
        // Rynamic's own Quran recitation isn't "music playing" either.
        let isOwn = info?.payload.bundleIdentifier == Bundle.main.bundleIdentifier
        guard !isBlip, !isOwn, let p = info?.payload, let t = p.title, !t.isEmpty else {
            withAnimation(NotchView.morph) { title = ""; isPlaying = false }
            return
        }
        let changed = t != title
        withAnimation(NotchView.morph) {
            title = t
            artist = p.artist ?? p.album ?? ""
            isPlaying = p.isPlaying ?? false
        }
        if let a = p.artwork { artwork = a } else if changed { artwork = nil }
        duration = (p.durationMicros ?? 0) / 1_000_000
        elapsedAt = (p.elapsedTimeMicros ?? 0) / 1_000_000
        stamp = p.timestampEpochMicros.map { Date(timeIntervalSince1970: $0 / 1_000_000) } ?? Date()
        rate = p.playbackRate ?? 1
        bundleID = p.bundleIdentifier ?? ""
    }

    /// Demo mode: a made-up song.
    private(set) var isSample = false

    func demoSong(_ on: Bool) {
        isSample = on
        withAnimation(NotchView.morph) {
            title = on ? "Night Drive" : ""; artist = on ? "Lena Hart" : ""; isPlaying = on
            artwork = on ? SampleArt.image : nil
        }
        duration = on ? 222 : 0; elapsedAt = 102; stamp = Date(); rate = 0; bundleID = ""
    }

    func elapsed(at now: Date) -> Double {
        let e = elapsedAt + (isPlaying ? now.timeIntervalSince(stamp) * max(rate, 0) : 0)
        return duration > 0 ? min(max(0, e), duration) : max(0, e)
    }

    func toggle() { controller.togglePlayPause() }
    func next() { controller.nextTrack() }
    func previous() { controller.previousTrack() }
    func seek(_ seconds: Double) {
        controller.setTime(seconds: seconds)
        elapsedAt = seconds
        stamp = Date()
    }

    func openApp() {
        guard !bundleID.isEmpty, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: .init())
    }

    /// Averages a tiny copy of the image, counting vivid pixels more.
    static func mainColor(_ image: NSImage) -> (hue: Double, saturation: Double, brightness: Double)? {
        let n = 16
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: n))
        guard let px = ctx.data?.bindMemory(to: UInt8.self, capacity: n * n * 4) else { return nil }
        // Hue is an angle: add up directions, so reds on both ends of the scale don't cancel out.
        var x = 0.0, y = 0.0, sat = 0.0, bri = 0.0, total = 0.0
        for i in 0..<(n * n) {
            let c = NSColor(srgbRed: CGFloat(px[i * 4]) / 255, green: CGFloat(px[i * 4 + 1]) / 255,
                            blue: CGFloat(px[i * 4 + 2]) / 255, alpha: 1)
            let s = Double(c.saturationComponent), b = Double(c.brightnessComponent), h = Double(c.hueComponent) * 2 * .pi
            let weight = s * s * b
            x += cos(h) * weight; y += sin(h) * weight
            sat += s * weight; bri += b * weight; total += weight
        }
        guard total > Double(n * n) * 0.01 else { return nil }
        let hue = atan2(y, x) / (2 * .pi)
        return (hue < 0 ? hue + 1 : hue, sat / total, bri / total)
    }

    static func time(_ t: Double) -> String {
        let s = Int(t)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Album artwork (or the player app's icon if there is none).
struct Artwork: View {
    @ObservedObject var np = NowPlaying.shared
    let size: CGFloat
    var body: some View {
        Group {
            if let a = np.artwork {
                Image(nsImage: a).resizable().aspectRatio(contentMode: .fill)
            } else if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: np.bundleID) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable()
            } else {
                Image(systemName: "music.note").resizable().scaledToFit().padding(size * 0.25)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

/// Small equalizer bars (moving while music plays).
struct Equalizer: View {
    let color: Color
    let playing: Bool
    var body: some View {
        TimelineView(.animation(minimumInterval: 0.12, paused: !playing)) { ctx in
            let t = ctx.date.timeIntervalSinceReferenceDate
            HStack(alignment: .center, spacing: 1.5) {
                ForEach(0..<4, id: \.self) { i in
                    let h = playing ? 0.35 + 0.65 * abs(sin(t * (2.2 + Double(i) * 0.9) + Double(i))) : 0.3
                    Capsule().fill(color).frame(width: 2, height: 12 * h)
                }
            }
            .frame(height: 12)
        }
    }
}

/// Full player on the Home tab.
struct NowPlayingCard: View {
    let fg: Color
    @ObservedObject var np = NowPlaying.shared

    var body: some View {
        HStack(spacing: 12) {
            Artwork(size: 76)
                .onTapGesture { np.openApp() }
                .help("Open player app")
            VStack(alignment: .leading, spacing: 4) {
                Text(np.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(np.artist).font(.system(size: 12)).foregroundStyle(fg.opacity(0.6)).lineLimit(1)
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let e = np.elapsed(at: ctx.date)
                    VStack(spacing: 2) {
                        SeekBar(fg: fg, value: np.duration > 0 ? e / np.duration : 0) { f in np.seek(f * np.duration) }
                        HStack {
                            Text(NowPlaying.time(e))
                            Spacer()
                            Text(np.duration > 0 ? NowPlaying.time(np.duration) : "")
                        }
                        .font(.system(size: 10, weight: .medium)).monospacedDigit().foregroundStyle(fg.opacity(0.55))
                    }
                }
                HStack(spacing: 22) {
                    control("backward.fill", 13) { np.previous() }
                    control(np.isPlaying ? "pause.fill" : "play.fill", 18) { np.toggle() }
                    control("forward.fill", 13) { np.next() }
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func control(_ symbol: String, _ size: CGFloat, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .frame(width: 26, height: 22).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Progress bar that can be clicked / dragged to seek.
struct SeekBar: View {
    let fg: Color
    let value: Double
    let onSeek: (Double) -> Void
    @State private var drag: Double?

    var body: some View {
        GeometryReader { g in
            let v = drag ?? value
            ZStack(alignment: .leading) {
                Capsule().fill(fg.opacity(0.18))
                Capsule().fill(fg).frame(width: max(3, g.size.width * v))
            }
            .frame(height: drag == nil ? 4 : 6)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag = min(max(0, $0.location.x / g.size.width), 1) }
                .onEnded { _ in if let d = drag { onSeek(d) }; drag = nil })
        }
        .frame(height: 10)
        .animation(.easeOut(duration: 0.12), value: drag == nil)
    }
}

/// Cover for the made-up song in demo mode and in Settings' preview: a road at sunset.
enum SampleArt {
    static let image = NSImage(size: NSSize(width: 160, height: 160), flipped: true) { _ in
        func fill(_ hex: String, _ p: NSBezierPath) { NSColor(Color(hex: hex)).setFill(); p.fill() }
        func shape(_ pts: [(CGFloat, CGFloat)]) -> NSBezierPath {
            let p = NSBezierPath()
            for (i, q) in pts.enumerated() { i == 0 ? p.move(to: NSPoint(x: q.0, y: q.1)) : p.line(to: NSPoint(x: q.0, y: q.1)) }
            p.close()
            return p
        }
        fill("#3B2064", NSBezierPath(rect: NSRect(x: 0, y: 0, width: 160, height: 160)))
        fill("#F2A65A", NSBezierPath(ovalIn: NSRect(x: 74, y: 26, width: 68, height: 68)))
        fill("#251243", shape([(0, 108), (36, 82), (64, 108)]))
        fill("#251243", shape([(100, 108), (132, 88), (160, 108)]))
        fill("#8C3A78", NSBezierPath(rect: NSRect(x: 0, y: 108, width: 160, height: 52)))
        fill("#F6D9B8", shape([(68, 160), (78, 108), (84, 108), (94, 160)]))
        return true
    }
}

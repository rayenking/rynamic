import SwiftUI

/// What Home shows in the looks with one thing at a time.
enum HomePage: Hashable { case timer, music, quran }

/// The few facts about a song that Home draws; a sample stands in for it in Settings.
struct Song {
    var title: String
    var artist: String
    var playing: Bool
    var elapsed: Double
    var duration: Double

    var time: String { duration > 0 ? "\(NowPlaying.time(elapsed)) / \(NowPlaying.time(duration))" : NowPlaying.time(elapsed) }
}

struct SongButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 14
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 30, height: 30).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
    }
}

/// A round button filled with the text color.
struct SolidButton: View {
    let symbol: String
    let label: String
    let fill: Color
    let ink: Color
    var size: CGFloat = 38
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: size * 0.4, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(label).accessibilityLabel(label)
    }
}

// MARK: - Flow

struct FlowSong<Art: View>: View {
    let song: Song
    let fg: Color
    let bg: Color
    @ViewBuilder let art: Art
    var previous: () -> Void = {}
    var toggle: () -> Void = {}
    var next: () -> Void = {}

    var body: some View {
        HStack(spacing: 16) {
            art
            VStack(alignment: .leading, spacing: 2) {
                Text(song.title).font(.system(size: 20, weight: .bold)).kerning(-0.4).lineLimit(1)
                Text(song.artist).font(.system(size: 13)).foregroundStyle(fg.opacity(0.8)).lineLimit(1)
                HStack(spacing: 10) {
                    SongButton(symbol: "backward.fill", label: "Previous", size: 15, action: previous).padding(.leading, -6)
                    SolidButton(symbol: song.playing ? "pause.fill" : "play.fill", label: song.playing ? "Pause" : "Play",
                                fill: fg, ink: bg, action: toggle)
                    SongButton(symbol: "forward.fill", label: "Next", size: 15, action: next)
                    Spacer(minLength: 4)
                    Text(song.time).font(.system(size: 12, weight: .semibold)).monospacedDigit().fixedSize()
                }
                .padding(.top, 10)
            }
        }
    }
}

private struct FlowTimer: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var center = ActivityCenter.shared

    var body: some View {
        HStack(spacing: 10) {
            TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                Text(ActivityCenter.format(center.timerLeft(at: ctx.date)))
                    .font(.system(size: 60, weight: .semibold)).kerning(-2).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .contentTransition(.numericText(countsDown: true))
            }
            Spacer(minLength: 0)
            TimerButtons(fg: fg, bg: bg, size: 44)
        }
        .frame(height: 78)
    }
}

private struct TimerButtons: View {
    let fg: Color
    let bg: Color
    var size: CGFloat = 38
    @ObservedObject private var center = ActivityCenter.shared

    var body: some View {
        SolidButton(symbol: center.timerPaused ? "play.fill" : "pause.fill", label: center.timerPaused ? "Resume" : "Pause",
                    fill: fg, ink: bg, size: size) { center.timerPaused ? center.resumeTimer() : center.pauseTimer() }
        SolidButton(symbol: "xmark", label: "Stop timer", fill: fg.opacity(0.16), ink: fg, size: size) { center.stopTimer() }
    }
}

/// The verse of the day, without the card around it.
private struct FlowVerse: View {
    let fg: Color
    let bg: Color
    let read: (QuranRef) -> Void
    @ObservedObject private var store = QuranStore.shared
    @AppStorage("quranLatin") private var showLatin = true
    @AppStorage("quranHighlight") private var highlight = "word"

    var body: some View {
        let r = store.pick
        let on = store.playing == r && store.isPlaying
        VStack(alignment: .leading, spacing: 8) {
            if let a = store.ayah(r) {
                ArabicText(text: a.teksArab, size: 25, lines: 2, fg: fg,
                           active: on ? store.activeWord : nil, progress: highlight == "letter" ? store.activeProgress : nil)
                if showLatin {
                    Text(a.teksLatin).font(.system(size: 11.5).italic()).foregroundStyle(fg.opacity(0.7)).lineLimit(1)
                }
                Text(a.teksIndonesia).font(.system(size: 13)).foregroundStyle(fg.opacity(0.9)).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            } else if store.failed.contains(r.surah) {
                HStack {
                    Text("Couldn't load the verse. Check your connection.").foregroundStyle(fg.opacity(0.7))
                    Button("Retry") { store.retry(r.surah) }.buttonStyle(.plain).fontWeight(.semibold)
                }
                .font(.system(size: 12)).frame(maxWidth: .infinity, minHeight: 60)
            } else {
                QuranLoading(fg: fg, rows: 1, label: "Loading \(QuranStore.name(r.surah))…")
            }
            bar(r, on)
        }
        .contentShape(Rectangle())
        .onTapGesture { read(r) }
    }

    private func bar(_ r: QuranRef, _ on: Bool) -> some View {
        HStack(spacing: 4) {
            SolidButton(symbol: on ? "pause.fill" : "play.fill", label: on ? "Pause" : "Recite",
                        fill: fg, ink: bg, size: 34) {
                store.toggle(r, continuing: false)
            }
            Text("\(QuranStore.name(r.surah)) \(r.ayah)").font(.system(size: 13, weight: .semibold)).padding(.leading, 6)
            Spacer()
            if let last = store.lastRead {
                Button { read(last) } label: {
                    Label("Continue \(QuranStore.name(last.surah)) \(last.ayah)", systemImage: "bookmark.fill")
                        .font(.system(size: 11.5, weight: .medium)).lineLimit(1)
                }
                .buttonStyle(.plain).foregroundStyle(fg.opacity(0.8))
            }
            SongButton(symbol: "arrow.clockwise", label: "Another verse", size: 12) { store.nextPick() }
            SongButton(symbol: "book", label: "Read", size: 12) { read(r) }.padding(.trailing, -6)
        }
    }
}

// MARK: - Tiles

struct Tile<Content: View>: View {
    let fill: Color
    let ink: Color
    var width: CGFloat? = nil
    var height: CGFloat = 100
    var padding: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        content
            .foregroundStyle(ink)
            .padding(padding)
            .frame(width: width, height: height, alignment: .topLeading)
            .frame(maxWidth: width == nil ? .infinity : nil, alignment: .topLeading)
            .background(fill)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct SongTile<Art: View>: View {
    let song: Song
    let fill: Color
    @ViewBuilder let art: Art
    var width: CGFloat? = nil
    var toggle: () -> Void = {}
    var next: () -> Void = {}

    var body: some View {
        Tile(fill: fill, ink: .white, width: width) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    art
                    Spacer()
                    SongButton(symbol: song.playing ? "pause.fill" : "play.fill", label: song.playing ? "Pause" : "Play", size: 17, action: toggle)
                    SongButton(symbol: "forward.fill", label: "Next", size: 13, action: next)
                }
                Spacer(minLength: 0)
                Text(song.title).font(.system(size: 14, weight: .bold)).lineLimit(1)
                Text(song.artist).font(.system(size: 11.5)).opacity(0.85).lineLimit(1)
            }
        }
    }
}

/// A tile that fills from the bottom: volume, brightness, battery.
struct LevelTile: View {
    let value: Double
    let symbol: String
    let label: String
    let tint: Color
    let fg: Color
    var width: CGFloat? = nil
    var set: ((Double) -> Void)? = nil
    var tapIcon: (() -> Void)? = nil

    var body: some View {
        Tile(fill: fg.opacity(0.08), ink: fg, width: width, padding: 0) {
            GeometryReader { geo in
                ZStack(alignment: .bottomLeading) {
                    Rectangle().fill(tint.opacity(0.5)).frame(height: geo.size.height * min(1, max(0, value)))
                    VStack(alignment: .leading, spacing: 3) {
                        Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                            .frame(height: 18)
                            .contentShape(Rectangle().inset(by: -6))
                            .onTapGesture { tapIcon?() }
                            .allowsHitTesting(tapIcon != nil)
                        Text("\(Int((value * 100).rounded()))%").font(.system(size: 14, weight: .bold)).monospacedDigit()
                            .contentTransition(.numericText(value: value))
                            .allowsHitTesting(false)
                    }
                    .padding(12)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 2)
                    .onChanged { g in set?(min(1, max(0, 1 - g.location.y / geo.size.height))) }, including: set == nil ? .none : .all)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue("\(Int((value * 100).rounded())) percent")
        .accessibilityAdjustableAction { d in set?(min(1, max(0, value + (d == .increment ? 0.1 : -0.1)))) }
        .help(label)
    }
}

private struct TilesHome: View {
    @ObservedObject var model: NotchModel
    let fg: Color
    let bg: Color
    let read: (QuranRef) -> Void
    @ObservedObject private var np = NowPlaying.shared
    @ObservedObject private var center = ActivityCenter.shared
    @ObservedObject private var store = QuranStore.shared
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var calendar = CalendarStore.shared
    @AppStorage("headerControls") private var showControls = true
    @AppStorage("homeCalendar") private var showCalendar = true
    @AppStorage(QuranStore.enabledKey) private var quranOn = false
    @AppStorage(ChargeColor.key) private var chargeColor = ChargeColor.standard.rawValue
    @State private var volume = 0.0
    @State private var muted = false
    @State private var brightness: Double?
    /// Leave the level alone right after a drag, while the system catches up.
    @State private var touched = Date.distantPast
    private let hud = HUDMonitor.shared
    private let refresh = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private let gap: CGFloat = 8
    /// A quarter of the row.
    private let one: CGFloat = 98
    private var two: CGFloat { one * 2 + gap }

    var body: some View {
        VStack(spacing: gap) {
            HStack(spacing: gap) {
                song
                if center.timerActive { timer } else if let p = battery.percent { power(p) } else { clock }
                event
            }
            // Without the verse the levels share the whole row.
            let level: CGFloat? = quranOn ? one : nil
            if quranOn || showControls {
                HStack(spacing: gap) {
                    if quranOn { verse }
                    if showControls {
                        LevelTile(value: muted ? 0 : volume, symbol: muted || volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill", label: "Volume",
                                  tint: ActivityCenter.HUD.tint(.volume, bg: bg), fg: fg, width: level,
                                  set: { v in volume = v; muted = false; touched = Date(); hud.userSetVolume(Float(v)) },
                                  tapIcon: { hud.userToggleMute(); muted = hud.isMuted() })
                        if let b = brightness {
                            LevelTile(value: b, symbol: "sun.max.fill", label: "Brightness", tint: ActivityCenter.HUD.tint(.brightness, bg: bg), fg: fg, width: level,
                                      set: { v in brightness = v; touched = Date(); hud.userSetBrightness(Float(v)) })
                        }
                    }
                }
            }
        }
        .onAppear { load(); store.refreshPick(); if showCalendar { calendar.refreshNext() } }
        .onReceive(refresh) { _ in if Date().timeIntervalSince(touched) > 1.5 { load() } }
    }

    private func load() {
        volume = Double(hud.currentVolume() ?? 0)
        muted = hud.isMuted()
        brightness = hud.brightness().map(Double.init)
    }

    @ViewBuilder private var song: some View {
        if np.hasTrack {
            SongTile(song: Song(title: np.title, artist: np.artist, playing: np.isPlaying, elapsed: 0, duration: 0),
                     fill: PictureTint.solid(np.artworkColor), art: { Artwork(size: 42).onTapGesture { np.openApp() } },
                     width: two, toggle: { np.toggle() }, next: { np.next() })
        } else {
            Tile(fill: fg.opacity(0.08), ink: fg, width: two) {
                VStack(alignment: .leading, spacing: 1) {
                    Image(systemName: "music.note").font(.system(size: 18, weight: .semibold)).foregroundStyle(fg.opacity(0.5))
                    Spacer(minLength: 0)
                    Text("Nothing playing").font(.system(size: 14, weight: .bold))
                    Text("Music, Spotify or a browser").font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.7)).lineLimit(1)
                }
            }
        }
    }

    private var timer: some View {
        Tile(fill: Color(hex: "#F0A046"), ink: Color(hex: "#1C1206"), width: one) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    SongButton(symbol: center.timerPaused ? "play.fill" : "pause.fill", label: center.timerPaused ? "Resume" : "Pause") {
                        center.timerPaused ? center.resumeTimer() : center.pauseTimer()
                    }
                    .padding(.leading, -8)
                    Spacer()
                    SongButton(symbol: "xmark", label: "Stop timer", size: 12) { center.stopTimer() }.padding(.trailing, -8)
                }
                .padding(.top, -6)
                Spacer(minLength: 0)
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    Text(ActivityCenter.format(center.timerLeft(at: ctx.date)))
                        .font(.system(size: 21, weight: .bold)).kerning(-0.6).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .contentTransition(.numericText(countsDown: true))
                }
                Text("Timer").font(.system(size: 11.5))
            }
        }
    }

    private func power(_ p: Int) -> some View {
        LevelTile(value: Double(p) / 100, symbol: battery.charging ? "bolt.fill" : "battery.75percent", label: "Battery",
                  tint: battery.charging ? (ChargeColor(rawValue: chargeColor) ?? .standard).color(fg: fg, bg: bg)
                      : p <= 20 ? IslandColors.themed(Color(hex: "#FF453A"), on: bg) : fg.opacity(0.35), fg: fg, width: one)
    }

    private var clock: some View {
        Tile(fill: fg.opacity(0.08), ink: fg, width: one) {
            TimelineView(.everyMinute) { ctx in
                VStack(alignment: .leading, spacing: 0) {
                    Image(systemName: "clock").font(.system(size: 14, weight: .semibold))
                    Spacer(minLength: 0)
                    Text(ctx.date, format: .dateTime.hour().minute()).font(.system(size: 17, weight: .bold)).monospacedDigit().minimumScaleFactor(0.7).lineLimit(1)
                }
            }
        }
    }

    /// The next event today, or the date.
    private var event: some View {
        Button { if showCalendar { model.tab = .calendar } } label: {
            Tile(fill: fg.opacity(0.08), ink: fg, width: one) {
                TimelineView(.everyMinute) { ctx in
                    let next = showCalendar ? calendar.next.flatMap { $0.end > ctx.date ? $0 : nil } : nil
                    VStack(alignment: .leading, spacing: 0) {
                        if let next {
                            Image(systemName: "calendar").font(.system(size: 14, weight: .semibold)).foregroundStyle(next.color)
                            Spacer(minLength: 0)
                            Text(next.title).font(.system(size: 13, weight: .bold)).lineLimit(2)
                            Text(next.start > ctx.date ? next.start.formatted(date: .omitted, time: .shortened) : "Now")
                                .font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.7))
                        } else {
                            Text(ctx.date, format: .dateTime.weekday(.wide)).font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.7)).lineLimit(1)
                            Spacer(minLength: 0)
                            Text(ctx.date, format: .dateTime.day()).font(.system(size: 32, weight: .bold)).kerning(-1).frame(height: 34)
                            Text(ctx.date, format: .dateTime.month(.wide)).font(.system(size: 11.5)).lineLimit(1)
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
    }

    private var verse: some View {
        let r = store.pick
        let on = store.playing == r && store.isPlaying
        let fill = IslandColors.accent.map { IslandColors.foreground(for: $0) == .white ? $0 : Color(hex: "#4F7A42") } ?? Color(hex: "#446B38")
        return Tile(fill: fill, ink: .white) {
            VStack(alignment: .leading, spacing: 0) {
                if let a = store.ayah(r) {
                    ArabicText(text: a.teksArab, size: 17, lines: 1, fg: .white)
                } else {
                    Text(store.failed.contains(r.surah) ? "Couldn't load the verse" : "Loading the verse…").font(.system(size: 12)).opacity(0.85)
                }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Text("\(QuranStore.name(r.surah)) \(r.ayah)").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 4)
                    SongButton(symbol: "arrow.clockwise", label: "Another verse", size: 11) { store.nextPick() }
                    SongButton(symbol: on ? "pause.fill" : "play.fill", label: on ? "Pause" : "Recite") { store.toggle(r, continuing: false) }
                        .padding(.trailing, -8)
                }
                .padding(.bottom, -8)
            }
        }
        .onTapGesture { read(r) }
    }
}

// MARK: - Home

/// Home tab in the current look.
struct HomeView: View {
    @ObservedObject var model: NotchModel
    let fg: Color
    let bg: Color
    @Environment(\.islandLook) private var look
    @ObservedObject private var np = NowPlaying.shared
    @ObservedObject private var center = ActivityCenter.shared
    @AppStorage(QuranStore.enabledKey) private var quranOn = false
    @State private var reading: QuranRef?

    var body: some View {
        Group {
            if look == .classic {
                paged
            } else if quranOn, let r = reading {
                QuranReader(fg: fg, start: r) { withAnimation(NotchView.morph) { reading = nil } }
                    .transition(NotchView.tabTransition)
            } else if look == .tiles {
                TilesHome(model: model, fg: fg, bg: bg, read: read).transition(NotchView.tabTransition)
            } else {
                paged.transition(NotchView.tabTransition)
            }
        }
        .foregroundStyle(fg)
        .onAppear { if look != .classic { QuranStore.shared.refreshPick() } }
    }

    private func read(_ r: QuranRef) { withAnimation(NotchView.morph) { reading = r } }

    /// One thing at a time, with dots to switch.
    private var paged: some View {
        let page = model.shownHomePage
        return VStack(spacing: 8) {
            Group {
                switch page {
                case .timer: FlowTimer(fg: fg, bg: bg).transition(NotchView.tabTransition)
                case .music: music.transition(NotchView.tabTransition)
                case .quran:
                    Group {
                        if look == .classic { QuranCard(fg: fg) } else { FlowVerse(fg: fg, bg: bg, read: read) }
                    }
                    .transition(NotchView.tabTransition)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            let timer = look == .flow && center.timerActive
            if timer || quranOn {
                HStack(spacing: 6) {
                    if timer { dot(.timer, on: page, help: "Timer") }
                    dot(.music, on: page, help: "Now Playing")
                    if quranOn { dot(.quran, on: page, help: "Quran") }
                }
            }
        }
        .padding(.vertical, look == .classic ? 4 : 0)
        .animation(NotchView.morph, value: page)
    }

    private func dot(_ p: HomePage, on page: HomePage, help: String) -> some View {
        Button { model.homePage = p } label: {
            Capsule().fill(fg.opacity(page == p ? 0.7 : 0.25))
                .frame(width: page == p ? 14 : 6, height: 6)
                .padding(4).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help).accessibilityLabel(help)
    }

    @ViewBuilder private var music: some View {
        if np.hasTrack {
            if look == .classic {
                NowPlayingCard(fg: fg)
            } else {
                TimelineView(.periodic(from: .now, by: 0.5)) { ctx in
                    let song = Song(title: np.title, artist: np.artist, playing: np.isPlaying, elapsed: np.elapsed(at: ctx.date), duration: np.duration)
                    FlowSong(song: song, fg: fg, bg: bg, art: { Artwork(size: 98).onTapGesture { np.openApp() }.help("Open player app") },
                             previous: { np.previous() }, toggle: { np.toggle() }, next: { np.next() })
                }
            }
        } else {
            HStack(spacing: 12) {
                let size: CGFloat = 76
                RoundedRectangle(cornerRadius: size * 0.22, style: .continuous).fill(fg.opacity(0.08))
                    .frame(width: size, height: size)
                    .overlay(Image(systemName: "music.note").font(.system(size: size * 0.32)).foregroundStyle(fg.opacity(0.4)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Nothing playing").font(.system(size: look == .flow ? 17 : 13, weight: .semibold))
                    Text(UserDefaults.standard.bool(forKey: "nowPlaying") ? "Play something in Music, Spotify, or a browser"
                         : "Turn on Now Playing in Settings")
                        .font(.system(size: look == .classic ? 11 : 12)).foregroundStyle(fg.opacity(look == .classic ? 0.55 : 0.7))
                }
            }
        }
    }
}

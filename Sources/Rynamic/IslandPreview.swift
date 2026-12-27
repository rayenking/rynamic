import SwiftUI

/// The island's current colors, for drawing samples of it outside the island.
struct IslandInk {
    let bg: Color
    let fg: Color

    init(mode: String, custom: String, dark: Bool) {
        bg = IslandColors.background(mode: mode, custom: custom, dark: dark)
        fg = IslandColors.isSantoryu(mode) ? IslandColors.santoryuText : IslandColors.foreground(for: bg)
    }
}

private struct SampleCover: View {
    let size: CGFloat
    var body: some View {
        Image(nsImage: SampleArt.image).resizable().frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
    }
}

private let sampleTint = NowPlaying.mainColor(SampleArt.image)
private let sampleSong = Song(title: "Night Drive", artist: "Lena Hart", playing: true, elapsed: 102, duration: 222)

/// The open island with a made-up song, drawn from the same pieces as the real one. Does nothing when clicked.
struct OpenSample: View {
    let look: IslandLook
    let ink: IslandInk

    static let width: CGFloat = 440
    static func height(_ look: IslandLook) -> CGFloat { look == .tiles ? 282 : look == .flow ? 170 : 180 }

    private var fg: Color { ink.fg }
    private var bg: Color { ink.bg }
    private let tabs = TabInfo.all
    @AppStorage(QuranStore.enabledKey) private var quranOn = false

    var body: some View {
        Group {
            switch look {
            case .flow: flow
            case .tiles: tiles
            case .classic: classic
            }
        }
        .foregroundStyle(fg)
        .frame(width: Self.width, height: Self.height(look))
        .background(bg)
        .clipShape(RoundedRectangle(cornerRadius: look.radius, style: .continuous))
        .environment(\.islandLook, look)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var controls: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.wave.2.fill")
            Image(systemName: "sun.max.fill")
            HStack(spacing: 5) {
                Text("82%").font(.system(size: 13, weight: .semibold))
                BatteryGlyph(percent: 82, charging: false, fg: fg, bg: bg)
            }
        }
        .font(.system(size: 13, weight: .medium))
    }

    private var flow: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 0) {
                FlowTabs(tabs: tabs, selected: .home, fg: fg, bg: bg) { _ in }
                Spacer(minLength: 2)
                controls
            }
            FlowSong(song: sampleSong, fg: fg, bg: bg, art: { SampleCover(size: 98) }).padding(.horizontal, 4)
        }
        .padding(14)
        .frame(maxHeight: .infinity)
        .background { LevelWash(value: 0.46, tint: PictureTint.wash(sampleTint, fg: fg, bg: bg)) }
    }

    private var tiles: some View {
        let one: CGFloat = 98
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                SongTile(song: sampleSong, fill: PictureTint.solid(sampleTint), art: { SampleCover(size: 42) }, width: one * 2 + 8)
                Tile(fill: Color(hex: "#F0A046"), ink: Color(hex: "#1C1206"), width: one) {
                    VStack(alignment: .leading, spacing: 0) {
                        Image(systemName: "timer").font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 0)
                        Text("12:40").font(.system(size: 21, weight: .bold)).monospacedDigit()
                        Text("Timer").font(.system(size: 11.5))
                    }
                }
                Tile(fill: fg.opacity(0.08), ink: fg, width: one) {
                    VStack(alignment: .leading, spacing: 0) {
                        Image(systemName: "calendar").font(.system(size: 14, weight: .semibold))
                        Spacer(minLength: 0)
                        Text("Design review").font(.system(size: 13, weight: .bold)).lineLimit(2)
                        Text("10:30").font(.system(size: 11.5)).opacity(0.7)
                    }
                }
            }
            HStack(spacing: 8) {
                let level: CGFloat? = quranOn ? one : nil
                if quranOn {
                    Tile(fill: Color(hex: "#4F7A42"), ink: .white) {
                        VStack(alignment: .leading, spacing: 0) {
                            Image(systemName: "book").font(.system(size: 14, weight: .semibold))
                            Spacer(minLength: 0)
                            Text("Ar-Rahman 13").font(.system(size: 13, weight: .semibold))
                        }
                    }
                }
                LevelTile(value: 0.6, symbol: "speaker.wave.2.fill", label: "Volume", tint: ActivityCenter.HUD.tint(.volume, bg: bg), fg: fg, width: level)
                LevelTile(value: 0.75, symbol: "sun.max.fill", label: "Brightness", tint: ActivityCenter.HUD.tint(.brightness, bg: bg), fg: fg, width: level)
            }
            TileDock(tabs: tabs, selected: .home, fg: fg, bg: bg) { _ in }.padding(.top, 2)
        }
        .padding(12)
    }

    private var classic: some View {
        VStack(spacing: 10) {
            HStack {
                HStack(spacing: 5) {
                    RynamicMark().fill(fg).frame(width: 13, height: 13)
                    Text("Rynamic").font(.system(size: 14, weight: .bold))
                }
                Spacer()
                controls
            }
            HStack(spacing: 6) {
                ForEach(tabs) { t in
                    let on = t.page == .home, fill = IslandColors.accent ?? fg.opacity(0.14)
                    Image(systemName: t.symbol).font(.system(size: 13, weight: .medium))
                        .foregroundStyle(on ? (IslandColors.accent.map { IslandColors.foreground(for: $0) } ?? fg) : fg.opacity(0.7))
                        .frame(width: 31, height: 29)
                        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(on ? fill : .clear))
                }
                Spacer()
            }
            HStack(spacing: 12) {
                SampleCover(size: 76)
                VStack(alignment: .leading, spacing: 4) {
                    Text(sampleSong.title).font(.system(size: 14, weight: .semibold))
                    Text(sampleSong.artist).font(.system(size: 12)).opacity(0.6)
                    SeekBar(fg: fg, value: 0.46) { _ in }
                    HStack(spacing: 28) {
                        Image(systemName: "backward.fill"); Image(systemName: "pause.fill").font(.system(size: 18)); Image(systemName: "forward.fill")
                    }
                    .font(.system(size: 14)).frame(maxWidth: .infinity)
                }
            }
        }
        .padding(14)
    }
}

/// What the preview at the top of Settings can show.
enum PreviewState: String, CaseIterable {
    case idle, music, charging, volume, open
    var title: String { rawValue.capitalized }
}

/// A piece of desktop with the island on it, in the colors, shape, size and layout picked below it.
struct IslandPreview: View {
    @Binding var state: PreviewState
    @AppStorage(IslandLook.key) private var lookID = IslandLook.standard.rawValue
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    @AppStorage("islandStyle") private var islandStyle = "notch"
    @AppStorage("idleWidth") private var idleWidth = 130.0
    @AppStorage("idleHeight") private var idleHeight = Double(NSStatusBar.system.thickness)
    @AppStorage("logoSize") private var logoSize = 10.0
    @AppStorage(ChargeColor.key) private var chargeColor = ChargeColor.standard.rawValue
    @Environment(\.colorScheme) private var scheme
    @State private var flash: ActivityCenter.Flash?

    static let height: CGFloat = 212
    private let zoom: CGFloat = 1.7

    private var look: IslandLook { IslandLook(rawValue: lookID) ?? .standard }
    private var ink: IslandInk { IslandInk(mode: colorMode, custom: customColor, dark: scheme == .dark) }
    private var floating: Bool { islandStyle == "island" }
    private var pillHeight: CGFloat { floating ? max(12, idleHeight - 4) : idleHeight }

    var body: some View {
        ZStack(alignment: .top) {
            Color(hex: scheme == .dark ? "#2C3644" : "#B9C6D8")
            Color(hex: scheme == .dark ? "#3A4657" : "#D8DFE9").frame(height: 30)
            Group {
                if state == .open {
                    let fit: CGFloat = look == .tiles ? 0.54 : 0.82
                    OpenSample(look: look, ink: ink)
                        .scaleEffect(fit, anchor: .top)
                        .frame(width: OpenSample.width * fit, height: OpenSample.height(look) * fit, alignment: .top)
                        .padding(.top, 8)
                        .transition(.scale(scale: 0.4, anchor: .top).combined(with: .opacity))
                } else {
                    pill.scaleEffect(zoom, anchor: .top).padding(.top, floating ? 50 : 0)
                        .transition(.scale(scale: 0.6, anchor: .top).combined(with: .opacity))
                }
            }
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottom) { picker.padding(.bottom, 12) }
        .frame(height: Self.height)
        .clipped()
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: state)
        .animation(.spring(response: 0.4, dampingFraction: 0.82), value: lookID)
        .onChange(of: state, initial: true) { play() }
        .onChange(of: chargeColor) { state = .charging; play() }
    }

    private func play() {
        guard state == .charging else { flash = nil; return }
        flash = .battery(.charging, percent: 82)
    }

    private var picker: some View {
        HStack(spacing: 2) {
            ForEach(PreviewState.allCases, id: \.self) { s in
                Button { if s == state { play() } else { state = s } } label: {
                    Text(s.title).font(.system(size: 12, weight: s == state ? .semibold : .medium))
                        .padding(.horizontal, 13).frame(height: 24)
                        .background(Capsule().fill(s == state ? AnyShapeStyle(.background) : AnyShapeStyle(.clear)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(s == state ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule().fill(.regularMaterial))
    }

    private var pill: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: floating ? pillHeight / 2 : 0, bottomLeadingRadius: floating ? pillHeight / 2 : 10,
                                           bottomTrailingRadius: floating ? pillHeight / 2 : 10, topTrailingRadius: floating ? pillHeight / 2 : 0, style: .continuous)
        let fg = ink.fg, bg = ink.bg
        return Group {
            switch state {
            case .music:
                HStack(spacing: 7) {
                    SampleCover(size: 15)
                    Text(sampleSong.title).foregroundStyle(fg.opacity(0.75)).frame(maxWidth: .infinity)
                    Equalizer(color: fg, playing: true)
                }
                .padding(.horizontal, floating ? pillHeight / 2 : 11).frame(height: pillHeight)
                .background { if look != .tiles { LevelWash(value: 0.46, tint: PictureTint.wash(sampleTint, fg: fg, bg: bg)) } }
            case .charging:
                if let f = flash {
                    FlashClock(flash: f) { scene in
                        FlashRow(flash: f, scene: scene, fg: fg, bg: bg, k: 1)
                            .padding(.horizontal, floating ? pillHeight / 2 : 11).frame(height: pillHeight)
                            .background { FlashWash(scene: scene, tint: f.tint(fg: fg, bg: bg), bg: bg) }
                    }
                    .id(f.id)
                } else {
                    Color.clear.frame(height: pillHeight)
                }
            case .volume:
                HUDBar(fg: fg, hud: .init(kind: .volume, value: 0.6, muted: false))
                    .padding(.horizontal, floating ? pillHeight / 2 : 11).frame(height: pillHeight)
                    .background { LevelWash(value: 0.6, tint: ActivityCenter.HUD.tint(.volume, bg: bg)) }
            default:
                HStack {
                    if logoSize > 0 {
                        if let accent = IslandColors.accent {
                            SantoryuLogo(body_: fg, slashes: accent).frame(width: logoSize * SantoryuLogo.aspect, height: logoSize)
                        } else {
                            RynamicMark().fill(fg.opacity(0.85)).frame(width: logoSize, height: logoSize)
                        }
                    }
                    Spacer(minLength: 4)
                    IdleInfo(fg: fg, bg: bg, historyCount: 2, hovered: false)
                }
                .padding(.horizontal, floating ? pillHeight / 2 : 11).frame(height: pillHeight)
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(fg)
        .frame(width: state == .idle ? idleWidth : max(idleWidth, 200))
        .background(bg)
        .clipShape(shape)
        .environment(\.islandLook, look)
        .allowsHitTesting(false)
    }
}

/// Pick the layout from small drawings of it.
struct LookPicker: View {
    @Binding var preview: PreviewState
    @AppStorage(IslandLook.key) private var lookID = IslandLook.standard.rawValue
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    @Environment(\.colorScheme) private var scheme

    private let fit: CGFloat = 0.34

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ForEach(IslandLook.allCases, id: \.self) { look in
                let on = lookID == look.rawValue
                Button { lookID = look.rawValue; preview = .open } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Color(hex: scheme == .dark ? "#2C3644" : "#B9C6D8")
                            .frame(height: 112)
                            .overlay {
                                OpenSample(look: look, ink: IslandInk(mode: colorMode, custom: customColor, dark: scheme == .dark))
                                    .scaleEffect(fit)
                                    .frame(width: OpenSample.width * fit, height: OpenSample.height(look) * fit)
                            }
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(on ? IslandColors.green : .primary.opacity(0.1), lineWidth: on ? 2.5 : 1))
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
}

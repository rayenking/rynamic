import SwiftUI

/// Compact settings right inside the island. All controls are drawn by hand so they
/// match any island color. The full settings stay in a separate window.
struct IslandSettingsView: View {
    let fg: Color
    let bg: Color
    let openFull: () -> Void

    @Environment(\.colorScheme) private var scheme
    private var dark: Bool { scheme == .dark }
    @AppStorage("islandStyle") private var islandStyle = "notch"
    @AppStorage(IslandLook.key) private var lookID = IslandLook.standard.rawValue
    @Environment(\.islandLook) private var look
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    @AppStorage(IslandColors.savedKey) private var savedColors = ""
    @AppStorage("idleWidth") private var idleWidth = 130.0
    @AppStorage("idleHeight") private var idleHeight = Double(NSStatusBar.system.thickness)
    @AppStorage("logoSize") private var logoSize = 10.0
    @AppStorage("tabIconSize") private var tabIconSize = 13.0
    @AppStorage("idleShowBattery") private var idleShowBattery = false
    @AppStorage("idleShowBatteryPercent") private var idleShowBatteryPercent = true
    @AppStorage("idleShowClock") private var idleShowClock = false
    @AppStorage("idleShowDate") private var idleShowDate = false
    @AppStorage("idleShowCount") private var idleShowCount = false
    @AppStorage("idleHoverGrow") private var idleHoverGrow = 3.0
    @AppStorage("idleHoverPercent") private var idleHoverPercent = true
    @AppStorage("swipeVolume") private var swipeVolume = true
    @AppStorage("swipeVolumeReverse") private var swipeVolumeReverse = false
    @AppStorage("screenshotMode") private var screenshotMode = "file"
    @AppStorage("laCharging") private var laCharging = true
    @AppStorage(ChargeColor.key) private var chargeColor = ChargeColor.standard.rawValue
    @AppStorage("laDevice") private var laDevice = true
    @AppStorage("laUnlock") private var laUnlock = true
    @AppStorage("laUnplug") private var laUnplug = true
    @AppStorage("laFullCharge") private var laFullCharge = true
    @AppStorage("laLowBattery") private var laLowBattery = true
    @AppStorage("laLowPower") private var laLowPower = true
    @AppStorage("laMute") private var laMute = true
    @AppStorage("laCapsLock") private var laCapsLock = true
    @AppStorage("laCall") private var laCall = true
    @AppStorage("laGame") private var laGame = true
    @AppStorage("laOpenCode") private var laOpenCode = true
    @AppStorage("ocSound") private var ocSound = true
    @AppStorage("codeAgent") private var codeAgent = "opencode"
    @AppStorage("claudePermissionMode") private var claudePermissionMode = "default"
    @AppStorage("agyMode") private var agyMode = "default"
    @AppStorage("codeTheme") private var codeTheme = "rynamic"
    @AppStorage(CodeLook.key) private var codeLook = CodeLook.standard.rawValue
    @AppStorage("tabCode") private var tabCode = false
    @AppStorage("readBanners") private var readBanners = false
    @AppStorage("hideNativeBanner") private var hideNativeBanner = false
    @AppStorage("hideInFullscreen") private var hideInFullscreen = false
    @AppStorage("displaySeconds") private var displaySeconds = 5.0
    @AppStorage("historyMinutes") private var historyMinutes = 1
    @AppStorage("nowPlaying") private var nowPlaying = true
    @AppStorage("nowPlayingPill") private var nowPlayingPill = true
    @AppStorage("homeCard") private var homeCard = "auto"
    @AppStorage(QuranStore.enabledKey) private var quranOn = false
    @AppStorage("hudEnabled") private var hudEnabled = true
    @AppStorage("hudReplaceSystem") private var hudReplaceSystem = false
    @AppStorage("hoverExpand") private var hoverExpand = false
    @AppStorage("hapticFeedback") private var hapticFeedback = true
    @AppStorage("homeCalendar") private var homeCalendar = true
    @AppStorage("homeMirror") private var homeMirror = true
    @AppStorage("tabHome") private var tabHome = true
    @AppStorage("tabNotifs") private var tabNotifs = true
    @AppStorage("tabShelf") private var tabShelf = true
    @AppStorage("tabMenu") private var tabMenu = true
    @AppStorage("headerControls") private var headerControls = true
    @ObservedObject private var ocSetup = OpenCodeSetup.shared
    @ObservedObject private var updater = Updater.shared
    @ObservedObject private var profiles = Profiles.shared
    @AppStorage(Updater.autoKey) private var updateCheck = true

    private static let presets = ["#1C1C1E", "#F5F5F7", "#5E5CE6", "#0A84FF", "#30D158", "#FF9F0A", "#FF375F"]

    /// Settings pages, picked from the bar at the top (no long scrolling).
    private static let pages: [(String, String)] = [("Style", "style"), ("Size", "size"), ("Idle", "idle"), ("Icons", "icons"), ("Alerts", "notifs"), ("Live", "live"), ("Code", "code"), ("More", "more")]
    @AppStorage("islandSettingsPage") private var page = "style"

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Segments(fg: fg, selection: $page, options: Self.pages)
                .frame(maxWidth: .infinity, alignment: .leading)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 10) {
                    pageContent
                }
                .padding(.bottom, 2)
            }
            .frame(maxHeight: 250)
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                chipButton("All settings", "slider.horizontal.3", action: openFull)
                Spacer()
                chipButton("Quit", "power") { NSApp.terminate(nil) }
            }
        }
        .foregroundStyle(fg)
        .animation(.easeOut(duration: 0.15), value: page)
    }

    @ViewBuilder private var pageContent: some View {
        switch page {
            case "style":
                    card("Profile") { profileRow }
                    card("Appearance") {
                        line("Layout") {
                            Segments(fg: fg, selection: $lookID, options: IslandLook.allCases.map { ($0.title, $0.rawValue) })
                        }
                        line(look == .classic ? "Style" : "Shape") {
                            Segments(fg: fg, selection: $islandStyle,
                                     options: [("Notch", "notch"), ("Island", "island")])
                        }
                        line("Color") {
                            // Santoryu themes live under Custom.
                            Segments(fg: fg, selection: Binding(
                                get: { IslandColors.isSantoryu(colorMode) ? "custom" : colorMode },
                                set: { colorMode = $0 }),
                                     options: [("Reverse", "reverse"), ("System", "system"), ("Custom", "custom")])
                        }
                        swatches
                        if colorMode == "custom" || IslandColors.isSantoryu(colorMode) {
                            themeChips
                        }
                    }
            case "size":
                    card("Size") {
                        line("Width") { ValueSlider(fg: fg, value: $idleWidth, range: 80...260, step: 2, unit: "pt") }
                        line("Height") { ValueSlider(fg: fg, value: $idleHeight, range: 14...40, step: 1, unit: "pt") }
                        line("Logo") { ValueSlider(fg: fg, value: $logoSize, range: 0...18, step: 1, unit: "pt", zeroLabel: "off") }
                        line("Tab icons") { ValueSlider(fg: fg, value: $tabIconSize, range: 10...20, step: 1, unit: "pt") }
                    }
            case "idle":
                    card("When idle, show") {
                        line("Battery") { Switch(fg: fg, bg: bg, isOn: $idleShowBattery) }
                        line("Battery percentage") { Switch(fg: fg, bg: bg, isOn: $idleShowBatteryPercent) }
                            .disabled(!idleShowBattery).opacity(idleShowBattery ? 1 : 0.4)
                        line("Clock") { Switch(fg: fg, bg: bg, isOn: $idleShowClock) }
                        line("Date") { Switch(fg: fg, bg: bg, isOn: $idleShowDate) }
                        line("Notification count") { Switch(fg: fg, bg: bg, isOn: $idleShowCount) }
                    }
                    card("On hover") {
                        line("Grow") { ValueSlider(fg: fg, value: $idleHoverGrow, range: 0...10, step: 1, unit: "pt", zeroLabel: "off") }
                        line("Battery percentage") { Switch(fg: fg, bg: bg, isOn: $idleHoverPercent) }
                        line("Two-finger swipe sets volume") { Switch(fg: fg, bg: bg, isOn: $swipeVolume) }
                        line("Reverse swipe direction") { Switch(fg: fg, bg: bg, isOn: $swipeVolumeReverse) }
                            .disabled(!swipeVolume).opacity(swipeVolume ? 1 : 0.4)
                        Text("If it doesn't fit, make the island wider under Size.")
                            .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                    }
                    card("Home") {
                        line("Quran") { Switch(fg: fg, bg: bg, isOn: $quranOn) }
                            .onChange(of: quranOn) { _, _ in QuranStore.shared.enabledChanged() }
                        if quranOn {
                            line("Shows") {
                                Segments(fg: fg, selection: $homeCard, options: [("Auto", "auto"), ("Music", "music"), ("Quran", "quran")])
                            }
                        }
                        line("Now Playing") { Switch(fg: fg, bg: bg, isOn: $nowPlaying) }
                        line("Music in idle island") { Switch(fg: fg, bg: bg, isOn: $nowPlayingPill) }
                            .disabled(!nowPlaying).opacity(nowPlaying ? 1 : 0.4)
                    }
            case "icons":
                    card("Island icons") {
                        line("Home") { Switch(fg: fg, bg: bg, isOn: $tabHome) }
                        line("Notifications") { Switch(fg: fg, bg: bg, isOn: $tabNotifs) }
                        line("Shelf (files)") { Switch(fg: fg, bg: bg, isOn: $tabShelf) }
                        line("Calendar") { Switch(fg: fg, bg: bg, isOn: $homeCalendar) }
                        line("Camera mirror") { Switch(fg: fg, bg: bg, isOn: $homeMirror) }
                        line("Tools") { Switch(fg: fg, bg: bg, isOn: $tabMenu) }
                        line("Volume & brightness icons") { Switch(fg: fg, bg: bg, isOn: $headerControls) }
                    }
            case "code":
                    card("Agent") {
                        line("Agent") {
                            Segments(fg: fg, selection: $codeAgent,
                                     options: [("OpenCode", "opencode"), ("Claude Code", "claude"), ("Antigravity", "antigravity")])
                        }
                        if codeAgent == "claude" {
                            line("Permissions") {
                                Menu {
                                    ForEach(ClaudeCodeBackend.permissionModes, id: \.id) { m in
                                        Button { OpenCodeClient.shared.claude.setPermissionMode(m.id); claudePermissionMode = m.id } label: {
                                            if m.id == claudePermissionMode { Label(m.title, systemImage: "checkmark") } else { Text(m.title) }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if claudePermissionMode == "bypassPermissions" {
                                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                                        }
                                        Text(ClaudeCodeBackend.permissionModes.first { $0.id == claudePermissionMode }?.title ?? "Ask every time")
                                            .font(.system(size: 11.5, weight: .medium))
                                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5)
                                    }
                                    .foregroundStyle(fg.opacity(0.85))
                                }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            }
                        } else if codeAgent == "antigravity" {
                            line("Mode") {
                                Menu {
                                    ForEach(AntigravityBackend.executionModes, id: \.id) { m in
                                        Button { OpenCodeClient.shared.antigravity.setMode(m.id); agyMode = m.id } label: {
                                            if m.id == agyMode { Label(m.title, systemImage: "checkmark") } else { Text(m.title) }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        if agyMode == "bypass" {
                                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(OCStyle.orange)
                                        }
                                        Text(AntigravityBackend.executionModes.first { $0.id == agyMode }?.title ?? "Default (from settings)")
                                            .font(.system(size: 11.5, weight: .medium))
                                        Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5)
                                    }
                                    .foregroundStyle(fg.opacity(0.85))
                                }
                                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            }
                        }
                    }
                    if codeAgent == "opencode" { card("OpenCode") { OpenCodeSetupCard(fg: fg) } }
                    card("Code tab") {
                        let canShow = codeAgent == "claude"
                            ? ClaudeCodeBackend.binaryPath != nil
                            : (codeAgent == "antigravity" ? AntigravityBackend.binaryPath != nil : ocSetup.installed)
                        line("Show Code tab") { Switch(fg: fg, bg: bg, isOn: $tabCode) }
                            .disabled(!canShow).opacity(canShow ? 1 : 0.4)
                        Group {
                            line("Layout") {
                                Segments(fg: fg, selection: $codeLook, options: CodeLook.allCases.map { ($0.title, $0.rawValue) })
                            }
                            line("Activity in idle island") { Switch(fg: fg, bg: bg, isOn: $laOpenCode) }
                            line("Sounds") { Switch(fg: fg, bg: bg, isOn: $ocSound) }
                            if ocSound {
                                ForEach(OCSound.cues, id: \.id) { c in
                                    OCSoundPicker(cue: c.id, title: c.title, fg: fg, compact: true).padding(.leading, 8)
                                }
                            }
                            line("Code theme") {
                            Menu {
                                ForEach(CodeTheme.all) { t in
                                    Button { codeTheme = t.id } label: {
                                        if t.id == codeTheme { Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                                    }
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    CodeThemeSwatch(theme: CodeTheme.named(codeTheme), fg: fg)
                                    Text(CodeTheme.named(codeTheme).name).font(.system(size: 11.5, weight: .medium))
                                    Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).opacity(0.5)
                                }
                                .foregroundStyle(fg.opacity(0.85))
                            }
                            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                            }
                        }
                        .disabled(!tabCode).opacity(tabCode ? 1 : 0.4)
                        if codeAgent == "opencode" && !ocSetup.installed {
                            Text("Install OpenCode above to use the Code tab. Without it, Rynamic is just the island.")
                                .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                        } else if codeAgent == "antigravity" && AntigravityBackend.binaryPath == nil {
                            Text("Install Antigravity CLI (agy) from antigravity.google and sign in once in Terminal.")
                                .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                        }
                    }
            case "notifs":
                    card("Notifications") {
                        line("Read banners instantly") { Switch(fg: fg, bg: bg, isOn: $readBanners) }
                        line("Hide system banners") { Switch(fg: fg, bg: bg, isOn: $hideNativeBanner) }
                            .disabled(!readBanners).opacity(readBanners ? 1 : 0.4)
                        line("Hide in fullscreen") { Switch(fg: fg, bg: bg, isOn: $hideInFullscreen) }
                        line("Display time") {
                            HStack(spacing: 6) {
                                roundButton("minus") { displaySeconds = max(2, displaySeconds - 1) }
                                Text("\(Int(displaySeconds)) s").font(.system(size: 11, weight: .semibold))
                                    .monospacedDigit().frame(width: 40)
                                roundButton("plus") { displaySeconds = min(15, displaySeconds + 1) }
                            }
                        }
                        line("Clear history after") {
                            Segments(fg: fg, selection: $historyMinutes,
                                     options: [("1m", 1), ("5m", 5), ("15m", 15), ("1h", 60), ("∞", 0)])
                        }
                    }
            case "live":
                    card("Live activities") {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible())], spacing: 8) {
                            line("Charging") { Switch(fg: fg, bg: bg, isOn: $laCharging) }
                            line("Unplugged") { Switch(fg: fg, bg: bg, isOn: $laUnplug) }
                            line("Fully charged") { Switch(fg: fg, bg: bg, isOn: $laFullCharge) }
                            line("Low battery") { Switch(fg: fg, bg: bg, isOn: $laLowBattery) }
                            line("Low Power") { Switch(fg: fg, bg: bg, isOn: $laLowPower) }
                            line("Audio device") { Switch(fg: fg, bg: bg, isOn: $laDevice) }
                            line("Mute / unmute") { Switch(fg: fg, bg: bg, isOn: $laMute) }
                            line("Caps Lock") { Switch(fg: fg, bg: bg, isOn: $laCapsLock) }
                            line("Calls") { Switch(fg: fg, bg: bg, isOn: $laCall) }
                            line("Game Mode") { Switch(fg: fg, bg: bg, isOn: $laGame) }
                            line("Unlocked") { Switch(fg: fg, bg: bg, isOn: $laUnlock) }
                        }
                        line("Charging color") { chargeSwatches }
                            .disabled(!laCharging && !laFullCharge).opacity(laCharging || laFullCharge ? 1 : 0.4)
                    }
            case "more":
                    card("Volume & brightness") {
                        line("Volume & brightness HUD") { Switch(fg: fg, bg: bg, isOn: $hudEnabled) }
                        line("Replace system HUD") { Switch(fg: fg, bg: bg, isOn: $hudReplaceSystem) }
                            .disabled(!hudEnabled).opacity(hudEnabled ? 1 : 0.4)
                        if hudReplaceSystem {
                            Text("Needs Accessibility. Rynamic handles the volume and brightness keys so the macOS HUD stays hidden.")
                                .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                        }
                    }
                    card("Behavior") {
                        line("Open on hover") { Switch(fg: fg, bg: bg, isOn: $hoverExpand) }
                        line("Haptic feedback") { Switch(fg: fg, bg: bg, isOn: $hapticFeedback) }
                    }
                    card("Updates") {
                        line("Check once a day") { Switch(fg: fg, bg: bg, isOn: $updateCheck) }
                            .disabled(!Updater.isRelease).opacity(Updater.isRelease ? 1 : 0.4)
                        HStack(spacing: 8) {
                            Text(updater.status).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.7))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            UpdatePill(title: updater.buttonTitle, fg: fg, filled: updater.available != nil) { updater.press() }
                                .disabled(!updater.pressable).opacity(updater.pressable ? 1 : 0.4)
                        }
                    }
                    card("Tools") {
                        line("Screenshot") {
                            Segments(fg: fg, selection: $screenshotMode,
                                     options: [("Save", "file"), ("Clipboard", "clipboard"), ("Both", "both")])
                        }
                    }
            default:
                EmptyView()
        }
    }

    // MARK: - Profiles

    /// Switch between saved profiles; the plus saves the current setup (rename it in All settings).
    private var profileRow: some View {
        HStack(spacing: 6) {
            if profiles.list.isEmpty {
                Text("Save this setup to switch back to it later").font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                Spacer(minLength: 0)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(profiles.list) { p in
                            let on = p.id == profiles.activeID
                            Button { profiles.use(p.id) } label: {
                                HStack(spacing: 5) {
                                    Circle().fill(ProfileSample(values: p.values, dark: dark).bg).frame(width: 12, height: 12)
                                        .overlay(Circle().strokeBorder(fg.opacity(0.35), lineWidth: 1))
                                    Text(on && profiles.edited ? "\(p.name) (edited)" : p.name)
                                        .font(.system(size: 11, weight: on ? .semibold : .regular))
                                        .foregroundStyle(fg.opacity(on ? 1 : 0.7))
                                }
                                .padding(.leading, 6).padding(.trailing, 9).padding(.vertical, 4)
                                .background(Capsule().fill(fg.opacity(on ? 0.18 : 0.07)))
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                }
            }
            if profiles.before != nil {
                roundButton("arrow.uturn.backward") { profiles.undo() }.help("Back to the setup before").accessibilityLabel("Undo")
            }
            if profiles.edited, let id = profiles.activeID {
                roundButton("checkmark") { profiles.update(id) }.help("Save the changes to this profile").accessibilityLabel("Save changes")
            }
            roundButton("plus") { profiles.save(name: "") }.help("Save this setup as a new profile").accessibilityLabel("New profile")
        }
        .frame(minHeight: 24)
    }

    // MARK: - Colors

    private var chargeSwatches: some View {
        HStack(spacing: 8) {
            ForEach(ChargeColor.allCases, id: \.rawValue) { c in
                Button { chargeColor = c.rawValue } label: {
                    Circle().fill(c.color(fg: fg, bg: bg)).frame(width: 14, height: 14)
                        .padding(3)
                        .overlay(Circle().stroke(fg.opacity(chargeColor == c.rawValue ? 0.8 : 0), lineWidth: 1.5))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help(c.title)
                .accessibilityLabel(c.title)
            }
        }
    }

    private var swatches: some View {
        let saved = IslandColors.saved(savedColors)
        let all = Self.presets + saved.filter { !Self.presets.contains($0) }
        return HStack(spacing: 7) {
            ForEach(all, id: \.self) { hex in
                Circle()
                    .fill(Color(hex: hex))
                    .frame(width: 18, height: 18)
                    .overlay(Circle().strokeBorder(fg.opacity(0.35), lineWidth: 1))
                    .overlay(Circle().strokeBorder(fg, lineWidth: 2).padding(-3)
                        .opacity(colorMode == "custom" && customColor == hex ? 1 : 0))
                    .contentShape(Circle())
                    .onTapGesture { customColor = hex; colorMode = "custom" }
                    .contextMenu {
                        if saved.contains(hex) {
                            Button("Remove color") { savedColors = saved.filter { $0 != hex }.joined(separator: ",") }
                        }
                    }
            }
            Spacer(minLength: 0)
            ColorPicker("", selection: Binding(
                get: { Color(hex: customColor) },
                set: { customColor = $0.hex; colorMode = "custom" }
            ), supportsOpacity: false)
            .labelsHidden()
            .frame(width: 26)
            .help("Pick another color")
            if colorMode == "custom" && !all.contains(customColor) {
                roundButton("plus") { savedColors = (saved + [customColor]).joined(separator: ",") }
                    .help("Save this color")
            }
        }
        .padding(.top, 2)
    }

    /// Theme presets under Custom: tap one to use it, tap it again to go back to the custom color.
    private var themeChips: some View {
        HStack(spacing: 6) {
            Text("Theme").font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
            Spacer(minLength: 0)
            themeChip("Santoryu Dark", mode: "santoryu", base: "#101812", accent: "#80B96A")
            themeChip("Santoryu Light", mode: "santoryu-light", base: "#EEEAE1", accent: "#4F7A42")
        }
    }

    private func themeChip(_ name: String, mode: String, base: String, accent: String) -> some View {
        let on = colorMode == mode
        return HStack(spacing: 6) {
            Circle().fill(Color(hex: base)).frame(width: 13, height: 13)
                .overlay(Circle().fill(Color(hex: accent)).frame(width: 5, height: 5))
                .overlay(Circle().strokeBorder(fg.opacity(0.3), lineWidth: 1))
            Text(name).font(.system(size: 11, weight: on ? .semibold : .regular))
                .foregroundStyle(fg.opacity(on ? 1 : 0.7))
        }
        .padding(.leading, 5).padding(.trailing, 9).padding(.vertical, 4)
        .background(Capsule().fill(fg.opacity(on ? 0.18 : 0.07)))
        .contentShape(Capsule())
        .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { colorMode = on ? "custom" : mode } }
    }

    // MARK: - Layout

    private func card<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if look == .classic {
                Text(title.uppercased())
                    .font(.system(size: 9.5, weight: .semibold)).kerning(0.6)
                    .foregroundStyle(fg.opacity(0.5))
            } else {
                Text(title).font(.system(size: 14, weight: .bold))
            }
            content()
        }
        .padding(look == .flow ? 2 : look == .tiles ? 14 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: look == .tiles ? 18 : 12, style: .continuous).fill(fg.opacity(look == .flow ? 0 : look == .tiles ? 0.08 : 0.06)))
    }

    private func line<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).lineLimit(1)
            Spacer(minLength: 8)
            content()
        }
        .frame(minHeight: 22)
    }

    private func roundButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9, weight: .bold))
                .frame(width: 20, height: 20)
                .background(Circle().fill(fg.opacity(0.12)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }

    private func chipButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(fg.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Custom controls

/// Capsule-shaped segmented picker.
struct Segments<T: Hashable>: View {
    let fg: Color
    @Binding var selection: T
    let options: [(String, T)]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options.indices, id: \.self) { i in
                let (label, tag) = options[i]
                let on = selection == tag
                Text(label)
                    .font(.system(size: 11, weight: on ? .semibold : .regular))
                    .foregroundStyle(fg.opacity(on ? 1 : 0.6))
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(fg.opacity(on ? 0.18 : 0)))
                    .contentShape(Capsule())
                    .onTapGesture { withAnimation(.easeOut(duration: 0.15)) { selection = tag } }
            }
        }
        .padding(2)
        .background(Capsule().fill(fg.opacity(0.07)))
    }
}

/// Small switch: on = island text color, knob = island background color.
struct Switch: View {
    let fg: Color
    let bg: Color
    @Binding var isOn: Bool
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            Capsule().fill(isOn ? fg : fg.opacity(0.18)).frame(width: 32, height: 18)
            Circle().fill(isOn ? bg : fg.opacity(0.85)).frame(width: 14, height: 14).padding(2)
        }
        .contentShape(Capsule())
        .onTapGesture { if enabled { withAnimation(.spring(response: 0.25, dampingFraction: 0.8)) { isOn.toggle() } } }
    }
}

/// Thin slider with the value on the right.
struct ValueSlider: View {
    let fg: Color
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let unit: String
    var zeroLabel: String? = nil

    private let width: CGFloat = 130

    var body: some View {
        HStack(spacing: 8) {
            let frac = CGFloat((value - range.lowerBound) / (range.upperBound - range.lowerBound))
            ZStack(alignment: .leading) {
                Capsule().fill(fg.opacity(0.15)).frame(height: 4)
                Capsule().fill(fg).frame(width: max(4, frac * width), height: 4)
                Circle().fill(fg).frame(width: 12, height: 12)
                    .offset(x: frac * (width - 12))
            }
            .frame(width: width, height: 16)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let f = min(max(0, g.location.x / width), 1)
                let raw = range.lowerBound + Double(f) * (range.upperBound - range.lowerBound)
                value = (raw / step).rounded() * step
            })
            Text(value == 0 && zeroLabel != nil ? zeroLabel! : "\(Int(value)) \(unit)")
                .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                .frame(width: 40, alignment: .trailing)
        }
    }
}

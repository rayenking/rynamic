import AppKit
import ServiceManagement
import SwiftUI

enum SettingsPage: String, CaseIterable, Identifiable {
    case general, look, profiles, alerts, media, quran, sharing, notifications, code, apps, about
    var id: String { rawValue }

    var title: String { self == .media ? "Music and calls" : self == .sharing ? "File sharing" : rawValue.capitalized }

    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .look: return "paintpalette"
        case .profiles: return "square.on.square"
        case .alerts: return "bolt"
        case .media: return "music.note"
        case .quran: return "book"
        case .sharing: return "arrow.up.arrow.down"
        case .notifications: return "bell"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .apps: return "square.grid.2x2"
        case .about: return "info.circle"
        }
    }

    /// Pages whose settings change how the island looks show it on top.
    var hasPreview: Bool { self == .look || self == .profiles || self == .alerts || self == .media }
}

struct SettingsView: View {
    var onAccessGranted: () -> Void = {}
    var onTest: () -> Void = {}
    @State var page = SettingsPage.look
    @State var preview = PreviewState.open
    static let size = NSSize(width: 780, height: 660)
    /// Posted with a SettingsPage to open that page.
    static let goTo = Notification.Name("dev.rynamic.settingsPage")

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            VStack(spacing: 0) {
                if page.hasPreview {
                    IslandPreview(state: $preview)
                } else {
                    Text(page.title).font(.system(size: 20, weight: .bold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.leading, 28).padding(.top, 20)
                }
                content.scrollContentBackground(.hidden).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .ignoresSafeArea()
        .onReceive(NotificationCenter.default.publisher(for: Self.goTo)) { n in if let p = n.object as? SettingsPage { page = p } }
        .onChange(of: page) { _, p in
            switch p {
            case .look: preview = .open
            case .profiles: preview = .idle
            case .alerts: preview = .charging
            case .media: preview = .music
            default: break
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsPage.allCases) { p in
                let on = p == page
                let fill = IslandColors.accent ?? .accentColor
                Button { page = p } label: {
                    HStack(spacing: 9) {
                        Image(systemName: p.symbol).font(.system(size: 13, weight: .medium)).frame(width: 20)
                        Text(p.title).font(.system(size: 13, weight: on ? .semibold : .regular))
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(on ? (IslandColors.accent.map { IslandColors.foreground(for: $0) } ?? .white) : .primary)
                    .padding(.horizontal, 8).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(on ? fill : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            Spacer()
        }
        .padding(.horizontal, 10).padding(.top, 50)
        .frame(width: 190)
        .background(Color.primary.opacity(0.05))
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .notifications: NotificationsTab(onTest: onTest)
        case .apps: AppsTab()
        case .profiles: ProfilesTab()
        case .sharing: RynlinkTab()
        case .about: AboutTab()
        default: IslandTab(page: page, preview: $preview, onAccessGranted: onAccessGranted).id(page)
        }
    }
}

private extension View {
    /// The small print under a group of settings.
    func footnote() -> some View {
        font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - General

/// Permission and login rows, inside the General page's form.
private struct AccessSections: View {
    var onAccessGranted: () -> Void
    @State private var hasAccess = NotificationWatcher.hasAccess()
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    @ViewBuilder var body: some View {
        Section("Permissions") {
            HStack {
                StatusIcon(ok: hasAccess)
                Text(hasAccess ? "Full Disk Access granted" : "Full Disk Access is needed to read notifications")
                Spacer()
                if !hasAccess {
                    Button("Open Settings") {
                        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!)
                    }
                    Button("Check again") {
                        hasAccess = NotificationWatcher.hasAccess()
                        if hasAccess { onAccessGranted() }
                    }
                }
            }
        }
        Section {
            Toggle("Open at login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do {
                        if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
                    } catch {
                        launchAtLogin = SMAppService.mainApp.status == .enabled
                    }
                }
        }
    }
}

// MARK: - Notifications

private struct NotificationsTab: View {
    var onTest: () -> Void
    @AppStorage("displaySeconds") private var displaySeconds = 5.0
    @AppStorage("historyMinutes") private var historyMinutes = 1
    @AppStorage("readBanners") private var readBanners = false
    @AppStorage("hideNativeBanner") private var hideNativeBanner = false
    @AppStorage("hiddenBannerMinutes") private var hiddenBannerMinutes = 15
    @AppStorage("restartNCOnLaunch") private var restartNCOnLaunch = false
    @State private var axTrusted = BannerReader.isTrusted()
    @State private var summarize = NCPrefs.summarizeEnabled
    @State private var restarted = false

    var body: some View {
        Form {
            Section("In the island") {
                HStack {
                    Text("Display time")
                    Slider(value: $displaySeconds, in: 2...15, step: 1)
                    Text("\(Int(displaySeconds)) s").monospacedDigit().frame(width: 50)
                }
                Picker("Clear history after", selection: $historyMinutes) {
                    Text("1 minute").tag(1)
                    Text("5 minutes").tag(5)
                    Text("15 minutes").tag(15)
                    Text("1 hour").tag(60)
                    Text("Never").tag(0)
                }
                Button("Send test notification", action: onTest)
            }
            Section {
                Toggle("Read system banners (instant)", isOn: $readBanners)
                    .onChange(of: readBanners) { _, on in
                        if on && !BannerReader.isTrusted() { _ = BannerReader.isTrusted(prompt: true) }
                        axTrusted = BannerReader.isTrusted()
                    }
                if readBanners {
                    HStack {
                        StatusIcon(ok: axTrusted)
                        Text(axTrusted ? "Accessibility access granted" : "Accessibility access is needed")
                        Spacer()
                        if !axTrusted {
                            Button("Open Settings") {
                                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
                            }
                            Button("Check again") { axTrusted = BannerReader.isTrusted() }
                        }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Toggle("Hide system banners", isOn: $hideNativeBanner)
                        Text("macOS banners are moved off screen instead of closed, so Open and Reply in the island keep working without opening Notification Center. For chat apps, set Alert Style to Persistent so the banner stays around until you reply.")
                            .font(.caption).foregroundStyle(.secondary)
                        if hideNativeBanner {
                            Picker("Close hidden banners after", selection: $hiddenBannerMinutes) {
                                Text("5 minutes").tag(5)
                                Text("15 minutes").tag(15)
                                Text("1 hour").tag(60)
                                Text("Never").tag(0)
                            }
                            .padding(.top, 4)
                            Text("System banners are closed when their notification finishes in the island (which also removes it from Notification Center). This limit is a fallback for banners the island never showed.")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.leading, 16)
                }
            } header: {
                Text("Speed")
            } footer: {
                Text("Reads text straight from macOS banners as they appear, so the island does not wait for the database (about 5 s). Keep system banners on for apps you want read instantly.")
                    .footnote()
            }

            Section {
                Toggle("Apple Intelligence notification summaries", isOn: $summarize)
                    .onChange(of: summarize) { _, on in
                        if on != NCPrefs.summarizeEnabled { NCPrefs.setSummarize(on) }
                    }
                Button("Open Notifications in System Settings") { NCPrefs.openSettings(for: nil) }
            } header: {
                Text("Apple Intelligence")
            } footer: {
                Text("When on, macOS waits about 1.8 s to summarize a notification before showing it. If this toggle has no effect, turn off \"Summarize Notifications\" with the button above.")
                    .footnote()
            }

            Section("Notification Center") {
                Toggle("Restart Notification Center when Rynamic opens", isOn: $restartNCOnLaunch)
                HStack {
                    Button("Restart Notification Center now") {
                        NCPrefs.restartNotificationCenter()
                        restarted = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { restarted = false }
                    }
                    if restarted { Text("Done ✓").foregroundStyle(.secondary) }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            axTrusted = BannerReader.isTrusted()
            summarize = NCPrefs.summarizeEnabled
        }
    }
}

// MARK: - Apps

private struct AppsTab: View {
    @State private var apps: [NotifApp] = []
    @State private var query = ""

    private var filtered: [NotifApp] {
        query.isEmpty ? apps : apps.filter {
            $0.name.localizedCaseInsensitiveContains(query) || $0.bundleID.localizedCaseInsensitiveContains(query)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ConnectedApps()
            SetupGuide()
            HStack {
                TextField("Search apps", text: $query)
                    .textFieldStyle(.roundedBorder)
                Button {
                    apps = NCPrefs.apps()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload")
            }
            List(filtered) { app in
                HStack(spacing: 10) {
                    Image(nsImage: app.icon)
                        .resizable()
                        .frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.name)
                        Text(app.bundleID).font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(app.styleName)
                        .font(.caption)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Capsule().fill(app.style == 0 ? IslandColors.green.opacity(0.2) : Color.secondary.opacity(0.15)))
                        .help("Style from the macOS settings file (may be inaccurate on macOS 26)")
                    Button("Configure") { NCPrefs.openSettings(for: app.bundleID) }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
        .padding(16)
        .onAppear { apps = NCPrefs.apps() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            apps = NCPrefs.apps()
        }
    }
}

/// Apps sending notifications over the app bridge (see README, "App bridge").
private struct ConnectedApps: View {
    @ObservedObject private var bridge = AppBridge.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Connected apps").font(.headline)
            if bridge.clients.isEmpty {
                Text("No app is connected to the app bridge. Apps that support it send their notifications and calls straight to Rynamic.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ForEach(bridge.clients) { c in
                HStack(spacing: 10) {
                    Image(nsImage: AppInfo.lookup(c.bundleID).1).resizable().frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(c.app)
                        Text("\(c.bundleID) · version \(c.version.isEmpty ? "?" : c.version) · protocol \(c.proto)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let n = bridge.unread[c.bundleID] {
                        Text("\(n) unread").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack(spacing: 4) {
                        Circle().fill(IslandColors.green).frame(width: 7, height: 7)
                        Text("Connected").font(.caption)
                    }
                    .help("Since \(c.connectedAt.formatted(date: .omitted, time: .shortened)) · \(c.capabilities.joined(separator: ", "))")
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }
}

// MARK: - Island

/// The pages made of plain settings.
private struct IslandTab: View {
    let page: SettingsPage
    @Binding var preview: PreviewState
    var onAccessGranted: () -> Void
    @AppStorage("islandStyle") private var islandStyle = "notch"
    @AppStorage("screenshotMode") private var screenshotMode = "file"
    @AppStorage("idleShowBattery") private var idleShowBattery = false
    @AppStorage("idleShowBatteryPercent") private var idleShowBatteryPercent = true
    @AppStorage("idleShowClock") private var idleShowClock = false
    @AppStorage("idleShowDate") private var idleShowDate = false
    @AppStorage("idleShowCount") private var idleShowCount = false
    @AppStorage("idleWidth") private var idleWidth = 130.0
    @AppStorage("idleHeight") private var idleHeight = Double(NSStatusBar.system.thickness)
    @AppStorage("logoSize") private var logoSize = 10.0
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    @AppStorage(IslandColors.savedKey) private var savedColors = ""
    @AppStorage("showIdleIsland") private var showIdleIsland = true
    @AppStorage("hideInFullscreen") private var hideInFullscreen = false
    @AppStorage("notifInFullscreen") private var notifInFullscreen = true
    @AppStorage("nowPlaying") private var nowPlaying = true
    @AppStorage("nowPlayingPill") private var nowPlayingPill = true
    @AppStorage("homeCard") private var homeCard = "auto"
    @AppStorage(QuranStore.enabledKey) private var quranOn = false
    @AppStorage("quranMode") private var quranMode = "daily"
    @AppStorage("quranReciter") private var quranReciter = "qc7"
    @AppStorage("quranHighlight") private var quranHighlight = "word"
    @AppStorage("quranFont") private var quranFont = "system"
    @AppStorage("quranLatin") private var quranLatin = true
    @AppStorage("homeCalendar") private var homeCalendar = true
    @AppStorage("homeMirror") private var homeMirror = true
    @AppStorage("tabHome") private var tabHome = true
    @AppStorage("tabNotifs") private var tabNotifs = true
    @AppStorage("tabShelf") private var tabShelf = true
    @AppStorage("tabMenu") private var tabMenu = true
    @AppStorage("headerControls") private var headerControls = true
    @AppStorage("hoverExpand") private var hoverExpand = false
    @AppStorage("hapticFeedback") private var hapticFeedback = true
    @AppStorage("hudEnabled") private var hudEnabled = true
    @AppStorage("swipeVolume") private var swipeVolume = true
    @AppStorage("swipeVolumeReverse") private var swipeVolumeReverse = false
    @AppStorage("hudReplaceSystem") private var hudReplaceSystem = false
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
    @AppStorage("tabCode") private var tabCode = false
    @ObservedObject private var ocSetup = OpenCodeSetup.shared

    var body: some View {
        Form {
            switch page {
            case .general: general
            case .look: look
            case .alerts: alerts
            case .media: media
            case .quran: quran
            case .code: code
            default: EmptyView()
            }
        }
        .formStyle(.grouped)
    }

    @ViewBuilder private var general: some View {
        AccessSections(onAccessGranted: onAccessGranted)
        UpdatesSection()
        Section("Behavior") {
            Toggle("Open on hover", isOn: $hoverExpand)
            Toggle("Haptic feedback", isOn: $hapticFeedback)
        }
        Section("Visibility") {
            Toggle("Show the island when idle", isOn: $showIdleIsland)
            Toggle("Hide the island in fullscreen apps", isOn: $hideInFullscreen)
            Toggle("Still show notifications in fullscreen", isOn: $notifInFullscreen)
                .disabled(!hideInFullscreen)
                .padding(.leading, 16)
        }
        Section("Tools") {
            Picker("Screenshot", selection: $screenshotMode) {
                Text("Save to file").tag("file")
                Text("Copy to clipboard").tag("clipboard")
                Text("Save and copy").tag("both")
            }
        }
    }

    @ViewBuilder private var look: some View {
        Section("Layout") {
            LookPicker(preview: $preview)
        }
        Section("Color") {
            Picker("Island color", selection: Binding(
                get: { IslandColors.isSantoryu(colorMode) ? "custom" : colorMode },
                set: { colorMode = $0 })) {
                Text("Reverse of system").tag("reverse")
                Text("Match system").tag("system")
                Text("Custom").tag("custom")
            }
            if colorMode == "custom" || IslandColors.isSantoryu(colorMode) {
                Picker("Theme", selection: $colorMode) {
                    Text("Custom color").tag("custom")
                    Text("Santoryu Dark").tag("santoryu")
                    Text("Santoryu Light").tag("santoryu-light")
                }
            }
            if IslandColors.isSantoryu(colorMode) {
                AgentAvatarRow()
            }
            if colorMode == "custom" {
                HStack {
                    ColorPicker("Custom color", selection: Binding(
                        get: { Color(hex: customColor) },
                        set: { customColor = $0.hex }
                    ), supportsOpacity: false)
                    Button("Save") {
                        var list = IslandColors.saved(savedColors)
                        if !list.contains(customColor) { list.append(customColor) }
                        savedColors = list.joined(separator: ",")
                    }
                }
                let list = IslandColors.saved(savedColors)
                if !list.isEmpty {
                    HStack(spacing: 8) {
                        Text("Saved")
                        Spacer()
                        ForEach(list, id: \.self) { hex in
                            Circle()
                                .fill(Color(hex: hex))
                                .frame(width: 20, height: 20)
                                .overlay(Circle().stroke(Color.primary.opacity(hex == customColor ? 0.9 : 0.15),
                                                         lineWidth: hex == customColor ? 2 : 1))
                                .help("\(hex) — click to use, right-click to remove")
                                .onTapGesture { customColor = hex }
                                .contextMenu {
                                    Button("Remove \(hex)") {
                                        savedColors = list.filter { $0 != hex }.joined(separator: ",")
                                    }
                                }
                        }
                    }
                }
            }
        }
        Section("Shape and size") {
            Picker("Shape", selection: $islandStyle) {
                Text("Notch (attached to the top)").tag("notch")
                Text("Dynamic Island (floating)").tag("island")
            }
            HStack {
                Text("Idle width")
                Slider(value: $idleWidth, in: 80...260, step: 2)
                Text("\(Int(idleWidth)) pt").monospacedDigit().frame(width: 50)
            }
            HStack {
                Text("Idle height")
                Slider(value: $idleHeight, in: 14...40, step: 1)
                Text("\(Int(idleHeight)) pt").monospacedDigit().frame(width: 50)
                Button("Reset") { idleHeight = Double(NSStatusBar.system.thickness); idleWidth = 130 }
                    .help("Reset to 130 pt wide and menu bar height")
            }
            HStack {
                Text("Logo size")
                Slider(value: $logoSize, in: 0...18, step: 1)
                Text(logoSize == 0 ? "off" : "\(Int(logoSize)) pt").monospacedDigit().frame(width: 50)
            }
        }
        Section("When idle, show") {
            Toggle("Battery", isOn: $idleShowBattery)
            Toggle("Battery percentage", isOn: $idleShowBatteryPercent)
                .disabled(!idleShowBattery).padding(.leading, 16)
            Toggle("Clock", isOn: $idleShowClock)
            Toggle("Date", isOn: $idleShowDate)
            Toggle("Notification count", isOn: $idleShowCount)
        }
        Section {
            Toggle("Home", isOn: $tabHome)
            Toggle("Notifications", isOn: $tabNotifs)
            Toggle("Shelf (files)", isOn: $tabShelf)
            Toggle("Calendar", isOn: $homeCalendar)
            Toggle("Camera mirror", isOn: $homeMirror)
            Toggle("Tools", isOn: $tabMenu)
            Toggle("Volume & brightness icons", isOn: $headerControls)
        } header: {
            Text("Tabs and icons")
        } footer: {
            Text("Settings is always shown. Hiding Shelf also turns off dropping files on the island.")
                .footnote()
        }
    }

    @ViewBuilder private var alerts: some View {
        Section("Power") {
            Toggle("Charging", isOn: $laCharging)
            Toggle("Charger unplugged", isOn: $laUnplug)
            Toggle("Fully charged", isOn: $laFullCharge)
            Picker("Charging color", selection: $chargeColor) {
                ForEach(ChargeColor.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
            }
            .disabled(!laCharging && !laFullCharge)
            Toggle("Low battery (20%, 10%, 5%)", isOn: $laLowBattery)
            Toggle("Low Power Mode on / off", isOn: $laLowPower)
        }
        Section("Devices") {
            Toggle("Audio device connected / disconnected", isOn: $laDevice)
            Toggle("Mute / unmute", isOn: $laMute)
            Toggle("Caps Lock", isOn: $laCapsLock)
        }
        Section("Mac") {
            Toggle("Game opened (Game Mode)", isOn: $laGame)
            Toggle("Screen unlocked", isOn: $laUnlock)
        }
        Section("Volume and brightness") {
            Toggle("Volume & brightness HUD", isOn: $hudEnabled)
            Toggle("Replace the macOS HUD (needs Accessibility)", isOn: $hudReplaceSystem)
                .disabled(!hudEnabled).padding(.leading, 16)
            Toggle("Two-finger swipe over the idle island sets the volume (up / right = louder)", isOn: $swipeVolume)
            Toggle("Reverse swipe direction", isOn: $swipeVolumeReverse)
                .disabled(!swipeVolume).padding(.leading, 16)
        }
    }

    @ViewBuilder private var media: some View {
        if quranOn {
            Section {
                Picker("Home shows", selection: $homeCard) {
                    Text("Automatic").tag("auto")
                    Text("Now Playing").tag("music")
                    Text("Quran").tag("quran")
                }
            } header: {
                Text("Home")
            } footer: {
                Text("Automatic shows music while something plays, otherwise a Quran verse. Tiles shows both; the other layouts switch with the dots under it.")
                    .footnote()
            }
        }
        Section("Music") {
            Toggle("Now Playing", isOn: $nowPlaying)
            Toggle("Show music in the idle island", isOn: $nowPlayingPill)
                .disabled(!nowPlaying).padding(.leading, 16)
        }
        Section("Calls") {
            Toggle("Calls (FaceTime, WhatsApp, Zoom, Meet… using the microphone)", isOn: $laCall)
        }
    }

    @ViewBuilder private var quran: some View {
        Section {
            Toggle("Show the Quran", isOn: $quranOn)
                .onChange(of: quranOn) { _, _ in QuranStore.shared.enabledChanged() }
        } footer: {
            Text("A verse on Home, a reader and recitations. While this is off nothing is downloaded; bookmarks and your reading position are kept.")
                .footnote()
        }
        if quranOn { quranOptions }
    }

    @ViewBuilder private var quranOptions: some View {
        Section {
            Picker("New verse", selection: $quranMode) {
                Text("Every day").tag("daily")
                Text("Random each day").tag("random")
                Text("In order").tag("order")
            }
            .onChange(of: quranMode) { _, _ in QuranStore.shared.modeChanged() }
            Picker("Reciter", selection: $quranReciter) {
                ForEach(QuranStore.reciters, id: \.id) { r in
                    Text(r.qc == nil ? "\(r.name) (no highlight)" : r.name).tag(r.id)
                }
            }
            .onChange(of: quranReciter) { _, _ in QuranStore.shared.recitationChanged() }
            Picker("Highlight while reciting", selection: $quranHighlight) {
                Text("Off").tag("off")
                Text("Word by word").tag("word")
                Text("Letter by letter").tag("letter")
            }
            .onChange(of: quranHighlight) { _, _ in QuranStore.shared.recitationChanged() }
            Picker("Arabic font", selection: Binding(get: { quranFont }, set: { QuranFonts.shared.select($0) })) {
                ForEach(QuranFonts.choices.filter { $0.id != "lpmq" || QuranFonts.installedLPMQ != nil }, id: \.id) { c in
                    Text(c.name).tag(c.id)
                }
            }
            Toggle("Show transliteration", isOn: $quranLatin)
        } header: {
            Text("Verse and recitation")
        } footer: {
            Text("Text and Indonesian translation come from equran.id, recitations and word timings from Quran.com (equran.id for the reciters without highlight); Arabic fonts other than System are SIL OFL fonts downloaded from Google Fonts when picked; each surah is downloaded once and kept for offline use.")
                .footnote()
        }
    }

    @ViewBuilder private var code: some View {
        Section("Layout") {
            CodeLookPicker()
        }
        Section {
            Picker("Agent", selection: $codeAgent) {
                Text("OpenCode").tag("opencode")
                Text("Claude Code").tag("claude")
                Text("Antigravity").tag("antigravity")
            }
            if codeAgent == "claude" {
                ClaudeCodeSetupRow()
            } else if codeAgent == "antigravity" {
                AntigravitySetupRow()
            } else {
                OpenCodeSetupCard(fg: .primary)
            }
            Toggle("Show the Code tab", isOn: $tabCode)
                .disabled(codeAgent == "claude"
                          ? ClaudeCodeBackend.binaryPath == nil
                          : (codeAgent == "antigravity" ? AntigravityBackend.binaryPath == nil : !ocSetup.installed))
            Group {
                if codeAgent == "claude" {
                    Picker("Permissions", selection: Binding(
                        get: { claudePermissionMode },
                        set: { OpenCodeClient.shared.claude.setPermissionMode($0); claudePermissionMode = $0 })) {
                        ForEach(ClaudeCodeBackend.permissionModes, id: \.id) { m in Text(m.title).tag(m.id) }
                    }
                    if claudePermissionMode == "bypassPermissions" {
                        Label("Claude Code can edit files and run commands without asking. Use it only in folders you trust.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else if codeAgent == "antigravity" {
                    Picker("Mode", selection: Binding(
                        get: { agyMode },
                        set: { OpenCodeClient.shared.antigravity.setMode($0); agyMode = $0 })) {
                        ForEach(AntigravityBackend.executionModes, id: \.id) { m in Text(m.title).tag(m.id) }
                    }
                    if agyMode == "bypass" {
                        Label("Antigravity can edit files and run commands without asking. Use it only in folders you trust.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                Toggle("Show coding agent activity in the idle island", isOn: $laOpenCode)
                Toggle("Play a sound when the coding agent finishes or needs you", isOn: $ocSound)
                if ocSound {
                    ForEach(OCSound.cues, id: \.id) { c in OCSoundPicker(cue: c.id, title: "\(c.title) sound") }
                }
                Picker("Code theme", selection: $codeTheme) {
                    ForEach(CodeTheme.all) { t in Text(t.name).tag(t.id) }
                }
            }
            .disabled(!tabCode)
        } header: {
            Text("Coding agent")
        } footer: {
            Text(codeAgent == "claude"
                 ? "Optional. The Code tab runs Claude Code on this Mac with your own login, settings, skills and CLAUDE.md. Permission asks show in the island. Sessions are Claude Code's own; removing one here only hides it."
                 : (codeAgent == "antigravity"
                    ? "Optional. The Code tab runs Google Antigravity CLI (agy) on this Mac with your own login, settings, skills and MCP servers. Sessions are Antigravity's own; removing one here only hides it."
                    : "Optional. The Code tab chats with the OpenCode coding agent running on this Mac. While it's off, Rynamic never starts or talks to OpenCode."))
                .footnote()
        }
    }
}

private struct StatusIcon: View {
    let ok: Bool
    var body: some View {
        Image(systemName: ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .foregroundStyle(ok ? IslandColors.green : .orange)
    }
}

/// Per-app notification setup guide for System Settings (macOS 26).
private struct SetupGuide: View {
    @State private var expanded = true

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("Setting").bold()
                    Text("🧹 Clean").bold()
                    Text("⚡ Instant").bold()
                }
                Divider().gridCellUnsizedAxes(.horizontal)
                row("Desktop", "☐ off", "☑ on")
                row("Notification Center", "☑ required", "☑ required")
                row("Lock Screen", "any", "any")
                row("Alert Style", "any", "Persistent (chat)")
                row("Show previews", "Default / Always", "Default / Always")
                row("Notification grouping", "any", "any")
                row("Summarize notifications", "☐ off", "☐ off")
            }
            .font(.callout)
            .padding(.vertical, 4)
            Text("**Clean**: macOS banners never appear, only Rynamic (about 5 s delay while it waits for the database). **Instant**: turn on \"Read system banners\" in Notifications; Rynamic reads banners as they appear and can hide them. **Notification Center must be checked**, Rynamic reads from it. Don't set Show previews to **Never**, or message text can't be read. Click **Configure** to open the app's page in System Settings.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } label: {
            Text("How to set up notifications per app").font(.headline)
        }
    }

    private func row(_ a: String, _ b: String, _ c: String) -> some View {
        GridRow {
            Text(a)
            Text(b).foregroundStyle(.secondary)
            Text(c).foregroundStyle(.secondary)
        }
    }
}

/// Settings row: pick or clear the picture shown in the Santoryu agent pill.
private struct AgentAvatarRow: View {
    @ObservedObject private var avatar = AgentAvatar.shared

    var body: some View {
        HStack {
            Text("Agent avatar")
            Spacer()
            if let img = avatar.image {
                Image(nsImage: img).resizable().aspectRatio(contentMode: .fill)
                    .frame(width: 22, height: 22).clipShape(Circle())
                Button("Remove") { avatar.remove() }
            }
            Button(avatar.image == nil ? "Choose…" : "Change…") { avatar.choose() }
        }
    }
}

// MARK: - About

private struct AboutTab: View {
    @ObservedObject private var updater = Updater.shared
    private static let repo = URL(string: "https://github.com/rayenking/rynamic")!
    private var version: String {
        let i = Bundle.main.infoDictionary
        let v = i?["CFBundleShortVersionString"] as? String ?? "dev"
        let b = i?["CFBundleVersion"] as? String
        return b.map { "Version \(v) (\($0))" } ?? "Version \(v)"
    }

    var body: some View {
        VStack(spacing: 14) {
            Spacer(minLength: 8)
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            VStack(spacing: 4) {
                Text("Rynamic").font(.system(size: 26, weight: .bold))
                Text(version).font(.system(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
            }
            VStack(spacing: 6) {
                Button(updater.available == nil ? "Check for updates" : updater.buttonTitle) { updater.press() }
                    .disabled(!updater.pressable)
                if updater.busy || updater.problem != nil || updater.lastCheck != nil {
                    Text(updater.status).font(.system(size: 11)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).frame(maxWidth: 380)
                }
            }
            Text("A Dynamic Island for your Mac: notifications, live activities, media, quick tools and a coding agent (OpenCode or Claude Code) in one small island at the top of the screen.")
                .font(.system(size: 12.5)).multilineTextAlignment(.center).foregroundStyle(.secondary)
                .frame(maxWidth: 400)
            HStack(spacing: 10) {
                Link(destination: Self.repo) { Label("GitHub", systemImage: "chevron.left.forwardslash.chevron.right") }
                Link(destination: Self.repo.appendingPathComponent("issues/new")) {
                    Label("Report an issue", systemImage: "exclamationmark.bubble")
                }
                Link(destination: Self.repo.appendingPathComponent("releases")) { Label("Releases", systemImage: "shippingbox") }
            }
            .buttonStyle(.bordered)
            .controlSize(.regular)
            Divider().frame(maxWidth: 420).padding(.top, 4)
            VStack(spacing: 6) {
                Text("Built with").font(.system(size: 12, weight: .semibold))
                credit("OpenCode", "a coding agent for the Code tab", "https://opencode.ai")
                credit("Claude Code", "a coding agent for the Code tab, by Anthropic", "https://claude.com/product/claude-code")
                credit("Antigravity", "a coding agent for the Code tab, by Google", "https://antigravity.google")
                credit("mediaremote-adapter", "by Jonas van den Berg and contributors, BSD-3-Clause",
                       "https://github.com/ungive/mediaremote-adapter")
            }
            Spacer(minLength: 8)
            Text("Free and open source under the MIT License.\nCopyright \u{00A9} 2026 Rynamic contributors.")
                .font(.system(size: 10.5)).multilineTextAlignment(.center).foregroundStyle(.tertiary)
            Link("View license", destination: Self.repo.appendingPathComponent("blob/main/LICENSE")).font(.system(size: 10.5))
                .padding(.bottom, 8)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func credit(_ name: String, _ what: String, _ url: String) -> some View {
        HStack(spacing: 4) {
            Link(name, destination: URL(string: url)!).font(.system(size: 11.5, weight: .medium))
            Text("\u{00B7} " + what).font(.system(size: 11.5)).foregroundStyle(.secondary)
        }
    }
}

/// Settings row for Claude Code: found or not, and its version.
private struct ClaudeCodeSetupRow: View {
    @State private var version: String?

    var body: some View {
        HStack {
            Image(systemName: ClaudeCodeBackend.binaryPath != nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(ClaudeCodeBackend.binaryPath != nil ? IslandColors.green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(ClaudeCodeBackend.binaryPath != nil ? "Claude Code found" : "Claude Code is not installed")
                Text(ClaudeCodeBackend.binaryPath.map { (version.map { "\($0) · " } ?? "") + $0 } ?? "Install it, sign in once in Terminal, then come back.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            if ClaudeCodeBackend.binaryPath == nil {
                Link("Get Claude Code", destination: URL(string: "https://claude.com/product/claude-code")!)
            }
        }
        .task {
            guard let bin = ClaudeCodeBackend.binaryPath else { return }
            let p = Process(); let out = Pipe()
            p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["--version"]; p.standardOutput = out
            try? p.run(); p.waitUntilExit()
            version = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

/// Settings row for Google Antigravity CLI (`agy`): found or not, and its version.
private struct AntigravitySetupRow: View {
    @State private var version: String?

    var body: some View {
        HStack {
            Image(systemName: AntigravityBackend.binaryPath != nil ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(AntigravityBackend.binaryPath != nil ? IslandColors.green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(AntigravityBackend.binaryPath != nil ? "Antigravity CLI found" : "Antigravity CLI is not installed")
                Text(AntigravityBackend.binaryPath.map { (version.map { "agy \($0) · " } ?? "") + $0 } ?? "Install agy, sign in once in Terminal, then come back.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
            if AntigravityBackend.binaryPath == nil {
                Link("Get Antigravity", destination: URL(string: "https://antigravity.google")!)
            }
        }
        .task {
            guard let bin = AntigravityBackend.binaryPath else { return }
            let p = Process(); let out = Pipe()
            p.executableURL = URL(fileURLWithPath: bin); p.arguments = ["--version"]; p.standardOutput = out
            try? p.run(); p.waitUntilExit()
            version = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}

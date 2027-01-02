import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var notch: NotchController!
    private let watcher = NotificationWatcher()
    private var settingsWindow: NSWindow?
    private let bannerReader = BannerReader()
    private var recentKeys: [String: Date] = [:]
    private var readerRetry: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        installEditMenu()
        UserDefaults.standard.register(defaults: [
            "showIdleIsland": true,
            "notifInFullscreen": true,
            BannerReader.cleanupKey: 15,
            "historyMinutes": 1,
            "laCharging": true,
            ChargeColor.key: ChargeColor.standard.rawValue,
            "laDevice": true,
            "laUnlock": true,
            "laUnplug": true,
            "laFullCharge": true,
            "laLowBattery": true,
            "laLowPower": true,
            "laMute": true,
            "laCapsLock": true,
            "laCall": true,
            "callProbe": false,
            "laGame": true,
            "laOpenCode": true,
            "ocSound": true,
            "tabCode": false,
            "nowPlaying": true,
            "nowPlayingPill": true,
            "homeCard": "auto",
            QuranStore.enabledKey: false,
            "quranMode": "daily",
            "quranReciter": "qc7",
            "quranHighlight": "word",
            "quranLatin": true,
            "hudEnabled": true,
            "swipeVolume": true,
            "hudReplaceSystem": false,
            "hoverExpand": false,
            "hapticFeedback": true,
            "homeCalendar": true,
            "homeMirror": true,
            "tabHome": true,
            "tabNotifs": true,
            "tabShelf": true,
            "tabMenu": true,
            "headerControls": true,
            "idleWidth": 130.0,
            "idleHeight": Double(NSStatusBar.system.thickness),
            "logoSize": 10.0,
            IslandLook.key: IslandLook.standard.rawValue,
            CodeLook.key: CodeLook.standard.rawValue,
            Updater.autoKey: true,
        ])
        notch = NotchController()
        notch.model.onOpenSettings = { [weak self] in self?.openSettings() }
        Updater.shared.announce = { [weak self] in self?.notch.model.say($0, $1, isUpdate: $2) }
        if !DemoMode.isOn { Updater.shared.start() }
        DemoMode.start(model: notch.model)
        ActivityCenter.shared.start()
        OpenCodeClient.shared.onAttention = { [weak self] in self?.notch.model.showCode() }
        OpenCodeClient.shared.start()

        AppBridge.shared.onNotification = { [weak self] item in
            guard !DemoMode.isOn else { return }
            self?.notch.model.upsertBridge(item)
        }
        AppBridge.shared.onRetract = { [weak self] ref in self?.notch.model.retractBridge(ref) }
        AppBridge.shared.onIncomingCall = { [weak self] client in self?.notch.model.makeRoomForCall(client: client) }
        AppBridge.shared.start()

        let link = Rynlink.shared
        link.onChange = { ActivityCenter.shared.transferChanged() }
        link.onAsk = { [weak self] in self?.notch.model.showTransferAsk() }
        link.onReceived = { urls in if IslandPage.shelf.isShown { ShelfStore.shared.add(urls) } }
        RynlinkPages.open = { [weak self] in
            self?.notch.model.collapse()
            self?.openSettings()
            DispatchQueue.main.async { NotificationCenter.default.post(name: SettingsView.goTo, object: SettingsPage.sharing) }
        }

        watcher.onNew = { [weak self] items in self?.deliver(items) }
        bannerReader.onBanner = { [weak self] item in self?.deliver([item]) }
        bannerReader.onIcon = { [weak self] name, img in self?.notch.model.updateIcon(appName: name, img) }
        bannerReader.islandShowsNotifs = { [weak self] in !(self?.notch.model.blockNotifs ?? false) }

        let defaults = UserDefaults.standard
        // The old "style None for all apps" feature has no effect on macOS 26: restore the original styles.
        defaults.removeObject(forKey: "hideSystemBanners")
        // "Close native banners" was replaced by "Hide native banners" (moved off-screen).
        if defaults.bool(forKey: "closeSystemBanner") { defaults.set(true, forKey: BannerReader.hideKey) }
        defaults.removeObject(forKey: "closeSystemBanner")
        NCPrefs.restoreLegacyBackupIfNeeded()
        if defaults.bool(forKey: "restartNCOnLaunch") {
            NCPrefs.restartNotificationCenter()
        }

        applyBannerReaderSetting()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil,
                                               queue: .main) { [weak self] _ in
            self?.applyBannerReaderSetting()
            self?.applyFeatureSettings()
        }
        applyFeatureSettings()

        notch.menuProvider = { [weak self] in self?.makeMenu() ?? NSMenu() }

        if !watcher.start() {
            openSettings()
        }
    }

    /// Single entry point for notifications from banners (instant) and the database (slow):
    /// the same notification is shown only once.
    private func deliver(_ items: [NotifItem]) {
        guard !DemoMode.isOn else { return }   // demo mode shows sample notifications only
        // An app sending over the bridge already delivered these itself: skip its copies from
        // the database and the banners.
        let bridged = AppBridge.shared.connectedBundleIDs
        let items = items.filter { !bridged.contains($0.bundleID) }
        guard !items.isEmpty else { return }
        let now = Date()
        recentKeys = recentKeys.filter { now.timeIntervalSince($0.value) < 120 }
        let fresh = items.filter { item in
            let key = BannerReader.key(title: item.title, body: item.body)
            if recentKeys[key] != nil { return false }
            recentKeys[key] = now
            return true
        }
        if !fresh.isEmpty { notch.model.enqueue(fresh) }
    }

    /// Turn the banner reader on / off per settings; keep retrying until permission is granted.
    /// Now Playing & HUD are turned on / off per settings.
    private func applyFeatureSettings() {
        if !DemoMode.isOn { Rynlink.shared.setOn(UserDefaults.standard.bool(forKey: Rynlink.onKey)) }
        if UserDefaults.standard.bool(forKey: "nowPlaying") { NowPlaying.shared.start() } else { NowPlaying.shared.stop() }
        HUDMonitor.shared.apply()
    }

    private func applyBannerReaderSetting() {
        let want = UserDefaults.standard.bool(forKey: "readBanners")
        if want && !bannerReader.running {
            if !bannerReader.start(), readerRetry == nil {
                readerRetry = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
                    guard let self else { return }
                    if !UserDefaults.standard.bool(forKey: "readBanners") || self.bannerReader.start() {
                        self.readerRetry?.invalidate()
                        self.readerRetry = nil
                    }
                }
            }
        } else if !want && bannerReader.running {
            bannerReader.stop()
        }
    }

    /// Opening Rynamic.app again while it runs -> open Settings
    /// (a way back in when the island is hidden).
    func applicationWillTerminate(_ notification: Notification) {
        bannerReader.stop()   // restore hidden banner windows
        // A normal quit right after an update is not a crash (see UpdateInstaller.finish).
        if UserDefaults.standard.string(forKey: UpdateInstaller.pendingKey) == Updater.current { Updater.shared.clearPending() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        openSettings()
        return true
    }

    /// Right-click menu on the island.
    private func makeMenu() -> NSMenu {
        let menu = NSMenu()
        menu.addItem(withTitle: "Settings…", action: #selector(openSettings), keyEquivalent: "").target = self
        if let new = Updater.shared.available {
            menu.addItem(withTitle: "Update to \(new.version)", action: #selector(update), keyEquivalent: "").target = self
        } else {
            menu.addItem(withTitle: "Check for updates", action: #selector(checkForUpdates), keyEquivalent: "").target = self
        }
        menu.addItem(withTitle: "Send test notification", action: #selector(sendTest), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Restart Notification Center", action: #selector(restartNC), keyEquivalent: "").target = self

        let d = UserDefaults.standard
        let mode = d.string(forKey: IslandColors.modeKey) ?? "reverse"
        let custom = d.string(forKey: IslandColors.customKey) ?? IslandColors.defaultCustom
        let colorMenu = NSMenu()
        for (title, value) in [("Reverse of system", "reverse"), ("Match system", "system"), ("Custom", "custom")] {
            let item = colorMenu.addItem(withTitle: title, action: #selector(setColorMode(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = mode == value ? .on : .off
        }
        let saved = IslandColors.saved(d.string(forKey: IslandColors.savedKey) ?? "")
        if !saved.isEmpty {
            colorMenu.addItem(.separator())
            for hex in saved {
                let item = colorMenu.addItem(withTitle: hex, action: #selector(applySavedColor(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = hex
                item.image = swatch(hex)
                item.state = mode == "custom" && custom == hex ? .on : .off
            }
        }
        let colorItem = menu.addItem(withTitle: "Color", action: nil, keyEquivalent: "")
        menu.setSubmenu(colorMenu, for: colorItem)

        let profiles = Profiles.shared, profileMenu = NSMenu()
        for p in profiles.list {
            let on = p.id == profiles.activeID
            let item = profileMenu.addItem(withTitle: on && profiles.edited ? "\(p.name) (edited)" : p.name,
                                           action: #selector(useProfile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = p.id
            item.state = on ? .on : .off
        }
        if !profiles.list.isEmpty { profileMenu.addItem(.separator()) }
        profileMenu.addItem(withTitle: "Save as new profile", action: #selector(saveProfile), keyEquivalent: "").target = self
        let profileItem = menu.addItem(withTitle: "Profile", action: nil, keyEquivalent: "")
        menu.setSubmenu(profileMenu, for: profileItem)

        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Rynamic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        return menu
    }

    private func swatch(_ hex: String) -> NSImage {
        NSImage(size: NSSize(width: 14, height: 14), flipped: false) { r in
            NSColor(Color(hex: hex)).setFill()
            NSBezierPath(ovalIn: r.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
    }

    @objc private func useProfile(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? String { Profiles.shared.use(id) }
    }

    @objc private func saveProfile() { Profiles.shared.save(name: "") }

    @objc private func setColorMode(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.representedObject as? String, forKey: IslandColors.modeKey)
    }

    @objc private func applySavedColor(_ sender: NSMenuItem) {
        UserDefaults.standard.set(sender.representedObject as? String, forKey: IslandColors.customKey)
        UserDefaults.standard.set("custom", forKey: IslandColors.modeKey)
    }

    @objc func openSettings() {
        if settingsWindow == nil {
            let view = SettingsView(
                onAccessGranted: { [weak self] in self?.watcher.start() },
                onTest: { [weak self] in self?.sendTest() }
            )
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: SettingsView.size), styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.title = "Rynamic Settings"
            w.titleVisibility = .hidden
            w.titlebarAppearsTransparent = true
            w.isMovableByWindowBackground = true
            let host = NSHostingView(rootView: view)
            host.sizingOptions = []
            w.contentView = host
            w.isReleasedWhenClosed = false
            w.center()
            settingsWindow = w
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func checkForUpdates() { Updater.shared.check(asked: true, tell: true) }

    @objc private func update() {
        Updater.shared.install()
        notch.model.showUpdate()
    }

    @objc func sendTest() {
        let (name, icon) = AppInfo.lookup("com.apple.MobileSMS")
        notch.model.enqueue([NotifItem(id: Int64(Date().timeIntervalSince1970 * 1000),
                                       bundleID: "com.apple.MobileSMS", appName: name, icon: icon,
                                       title: "Rynamic", subtitle: "",
                                       body: "Hey there! This is a test notification from your island 👋")])
    }

    @objc func restartNC() {
        NCPrefs.restartNotificationCenter()
    }

    /// Accessory apps have no menu bar, so ⌘C / ⌘V / ⌘A / ⌘Z had nowhere to go.
    /// A main menu with an Edit menu (never shown) gives those shortcuts their usual targets.
    private func installEditMenu() {
        let main = NSMenu()
        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Rynamic", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = edit
        main.addItem(editItem)
        NSApp.mainMenu = main
    }
}

import AppKit
import ApplicationServices

/// Reads native macOS notification banners through the Accessibility API as they appear
/// (instantly, without waiting for the database). Needs Accessibility permission.
final class BannerReader {
    var onBanner: ((NotifItem) -> Void)?
    /// An icon was captured for an app that isn't on this Mac (app name, icon).
    var onIcon: ((String, NSImage) -> Void)?
    /// true while the island is showing a notification (not blocked by fullscreen) -> the native banner may be hidden.
    var islandShowsNotifs: (() -> Bool)?
    /// The active reader (for BannerActions).
    static weak var current: BannerReader?

    /// Notification Center banner windows moved off-screen, with their original positions.
    private var hidden: [(window: AXUIElement, origin: CGPoint)] = []
    private var holdUntil = Date.distantPast
    /// When each banner (AXIdentifier) was first seen, to clean up old Persistent banners.
    private var bannerSince: [String: Date] = [:]
    static let cleanupKey = "hiddenBannerMinutes"
    static let hideKey = "hideNativeBanner"

    private static let ncBundle = "com.apple.notificationcenterui"
    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var scanPending = false
    private var seen: [String: Date] = [:]
    private var primed = false
    private var lastTreeDump = Date.distantPast
    private var pid: pid_t = 0
    private var pollTimer: DispatchSourceTimer?
    private var lastPidCheck = Date.distantPast
    private var bannerWindowVisible = false
    private(set) var running = false
    /// Attaching again after Notification Center restarted failed: keep trying.
    private var reattachWork: DispatchWorkItem?

    static func isTrusted(prompt: Bool = false) -> Bool {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        return AXIsProcessTrustedWithOptions([key: prompt] as CFDictionary)
    }

    init() {
        // NotificationCenter can be restarted (killall) -> re-attach the observer.
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, self.running,
                  (n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier == Self.ncBundle
            else { return }
            self.reattach(after: 1)
        }
    }

    /// Attach to a restarted Notification Center, trying every 3 s until it works.
    private func reattach(after delay: TimeInterval) {
        reattachWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, UserDefaults.standard.bool(forKey: "readBanners") else { return }
            if !self.start() { self.reattach(after: 3) }
        }
        reattachWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }

    @discardableResult
    func start() -> Bool {
        stop()
        guard Self.isTrusted(),
              let nc = NSRunningApplication.runningApplications(withBundleIdentifier: Self.ncBundle).first
        else { Log.write("banner reader: could not start (trusted=\(Self.isTrusted()))"); return false }

        let pid = nc.processIdentifier
        var obs: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            Unmanaged<BannerReader>.fromOpaque(refcon).takeUnretainedValue().scheduleScan()
        }
        guard AXObserverCreate(pid, callback, &obs) == .success, let obs else { return false }
        let app = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for n in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification] {
            AXObserverAddNotification(obs, app, n as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(obs), .defaultMode)
        observer = obs
        appElement = app
        self.pid = pid
        running = true
        Self.current = self
        startPolling()
        primed = false
        scan()          // mark existing banners as "seen"
        primed = true
        Log.write("banner reader started pid=\(pid)")
        return true
    }

    func stop() {
        reattachWork?.cancel()
        reattachWork = nil
        restoreAll()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        appElement = nil
        pollTimer?.cancel()
        pollTimer = nil
        running = false
    }

    /// AX notifications from Notification Center aren't always sent, so check the window list
    /// 5x per second (cheap, no AX). When a banner window (layer >= 20) shows -> AX scan.
    private func startPolling() {
        let t = DispatchSource.makeTimerSource(queue: .main)
        t.schedule(deadline: .now() + 0.2, repeating: 0.2, leeway: .milliseconds(40))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        pollTimer = t
    }

    private func poll() {
        // Notification Center restarted? Attach to the new process.
        if Date().timeIntervalSince(lastPidCheck) > 2 {
            lastPidCheck = Date()
            let current = NSRunningApplication.runningApplications(withBundleIdentifier: Self.ncBundle).first?.processIdentifier
            if let current, current != pid {
                Log.write("banner reader: NotificationCenter moved pid \(pid) -> \(current)")
                reattach(after: 0)
                return
            }
        }
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        let visible = list.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && (($0[kCGWindowLayer as String] as? Int) ?? 0) >= 20
        }
        if visible { scan() }
        bannerWindowVisible = visible
        if !hidden.isEmpty && !UserDefaults.standard.bool(forKey: Self.hideKey) { restoreAll() }
    }

    // MARK: - Scan

    private func scheduleScan() {
        guard !scanPending else { return }
        scanPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in
            self?.scanPending = false
            self?.scan()
        }
    }

    private func scan() {
        guard let app = appElement else { return }
        let windows: [AXUIElement] = Self.attr(app, kAXWindowsAttribute) ?? []
        var banners: [AXUIElement] = []
        var bannerWindows: [AXUIElement] = []
        var panelOpen = false
        for w in windows {
            if Self.isPanel(w) { panelOpen = true }
            let before = banners.count
            Self.collectBanners(w, depth: 0, into: &banners)
            if banners.count > before { bannerWindows.append(w) }
        }

        let now = Date()
        seen = seen.filter { now.timeIntervalSince($0.value) < 120 }

        // The Notification Center panel is open -> those are old notifications, don't show them.
        let silent = !primed || panelOpen

        for b in banners {
            guard var item = Self.parse(b) else { continue }
            item.banner = b
            if item.bundleID == "unknown", PhoneAppIcons.icon(for: item.appName) == nil, let r = item.iconRect,
               let win = Self.window(of: b), let wf = Self.frame(win) {
                PhoneAppIcons.capture(name: item.appName, window: win, windowFrame: wf, iconRect: r) { [weak self] img in
                    self?.onIcon?(item.appName, img)
                }
            }
            var acts: CFArray?
            AXUIElementCopyActionNames(b, &acts)
            item.bannerCanReply = ((acts as? [String]) ?? []).contains { $0.lowercased().contains("reply") }
            let key = Self.key(title: item.title, body: item.body)
            // While the banner still exists (e.g. a hidden Persistent one), keep refreshing
            // its "seen" mark so it isn't treated as new after 120 seconds.
            if seen[key] != nil { seen[key] = now; continue }
            seen[key] = now
            if silent { continue }
            Log.write("banner: app=\(item.bundleID) title=\(item.title.count) chars body=\(item.body.count) chars")
            if UserDefaults.standard.bool(forKey: "callProbe") {
                Log.write("call-probe: banner app=\(item.bundleID) actions=\(((acts as? [String]) ?? []).map { $0.components(separatedBy: "\n").first ?? $0 })\n"
                          + CallMonitor.dump(b, depth: 0))
            }
            onBanner?(item)
        }
        updateHiding(bannerWindows: bannerWindows, panelOpen: panelOpen)
        cleanupHidden(banners)
    }

    /// Persistent banners never go away by themselves. Ones hidden for a long time are closed
    /// so they don't pile up (closing = the notification also leaves Notification Center).
    private func cleanupHidden(_ banners: [AXUIElement]) {
        let now = Date()
        var alive: [String: Date] = [:]
        for b in banners {
            guard let id: String = Self.attr(b, "AXIdentifier"), !id.isEmpty else { continue }
            alive[id] = bannerSince[id] ?? now
        }
        bannerSince = alive
        let minutes = UserDefaults.standard.integer(forKey: Self.cleanupKey)
        guard minutes > 0, !hidden.isEmpty else { return }
        for b in banners where isHidden(b) {
            guard let id: String = Self.attr(b, "AXIdentifier"), let since = alive[id],
                  now.timeIntervalSince(since) > Double(minutes) * 60 else { continue }
            Log.write("banner: closing stale hidden banner (\(minutes) min) id=\(id)")
            Self.close(b)
            bannerSince[id] = nil
        }
    }

    // MARK: - Hide native banners (move off-screen)

    /// Native banners aren't closed, only their windows are moved off-screen: the banner stays alive
    /// (can be opened / replied to through Rynamic) and still goes to Notification Center when it expires.
    private func updateHiding(bannerWindows: [AXUIElement], panelOpen: Bool) {
        hidden.removeAll { !BannerActions.isAlive($0.window) }
        let want = UserDefaults.standard.bool(forKey: Self.hideKey) && !panelOpen
            && Date() > holdUntil && (islandShowsNotifs?() ?? true)
        guard want else { restoreAll(); return }
        for w in bannerWindows where !hidden.contains(where: { CFEqual($0.window, w) }) {
            guard let f = Self.frame(w), f.minX > -5000 else { continue }
            var away = CGPoint(x: -20000, y: -20000)
            if AXUIElementSetAttributeValue(w, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &away)!) == .success {
                hidden.append((w, f.origin))
            }
        }
    }

    private func restoreAll() {
        for h in hidden {
            var o = h.origin
            AXUIElementSetAttributeValue(h.window, kAXPositionAttribute as CFString, AXValueCreate(.cgPoint, &o)!)
        }
        hidden.removeAll()
    }

    /// Bring the banner back on screen for a moment (clicking an off-screen banner sometimes doesn't open the chat).
    func reveal(for seconds: TimeInterval) {
        holdUntil = Date().addingTimeInterval(seconds)
        restoreAll()
    }

    func isHidden(_ banner: AXUIElement) -> Bool {
        guard let w: AXUIElement = Self.attr(banner, kAXWindowAttribute) else { return !hidden.isEmpty }
        return hidden.contains { CFEqual($0.window, w) }
    }

    /// The window that holds a banner element (AXWindow attribute, else walk up the parents).
    private static func window(of el: AXUIElement) -> AXUIElement? {
        if let w: AXUIElement = attr(el, kAXWindowAttribute) { return w }
        var cur = el
        for _ in 0..<12 {
            guard let p: AXUIElement = attr(cur, kAXParentAttribute) else { return nil }
            if (attr(p, kAXRoleAttribute) as String?) == kAXWindowRole as String { return p }
            cur = p
        }
        return nil
    }

    private static func frame(_ w: AXUIElement) -> CGRect? {
        guard let p: AXValue = attr(w, kAXPositionAttribute), let s: AXValue = attr(w, kAXSizeAttribute) else { return nil }
        var pt = CGPoint.zero, sz = CGSize.zero
        AXValueGetValue(p, .cgPoint, &pt)
        AXValueGetValue(s, .cgSize, &sz)
        return CGRect(origin: pt, size: sz)
    }

    /// The Notification Center panel window (notification list) has groups with the identifier AXNotificationListItems.
    private static func isPanel(_ el: AXUIElement, depth: Int = 0) -> Bool {
        if (attr(el, "AXIdentifier") as String?) == "AXNotificationListItems" { return true }
        guard depth < 5 else { return false }
        for c in (attr(el, kAXChildrenAttribute) as [AXUIElement]?) ?? [] where isPanel(c, depth: depth + 1) { return true }
        return false
    }

    static func key(title: String, body: String) -> String {
        let b = body.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return b.isEmpty ? title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() : b
    }

    private static func collectBanners(_ el: AXUIElement, depth: Int, into out: inout [AXUIElement]) {
        guard depth < 14 else { return }
        let subrole: String = attr(el, kAXSubroleAttribute) ?? ""
        if subrole.contains("NotificationCenterBanner") || subrole.contains("NotificationCenterAlert") {
            out.append(el)
            return
        }
        for c in (attr(el, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            collectBanners(c, depth: depth + 1, into: &out)
        }
    }

    private static func parse(_ banner: AXUIElement) -> NotifItem? {
        var texts: [String] = []
        var imageDescs: [String] = []
        var imageFrames: [CGRect] = []
        var byID: [String: String] = [:]
        gather(banner, depth: 0, texts: &texts, images: &imageDescs, frames: &imageFrames, byID: &byID)
        let skip: Set<String> = ["now", "sekarang", "baru saja"]
        texts = texts.filter { !$0.isEmpty && !skip.contains($0.lowercased()) && !Self.looksLikeTime($0) }
        guard !texts.isEmpty else { return nil }

        // macOS 26: text elements have the AXIdentifier title / subtitle / body.
        let title = byID["title"] ?? texts[0]
        let body = byID["body"] ?? (texts.count > 1 ? texts[texts.count - 1] : "")
        let subtitle = byID["subtitle"] ?? (texts.count > 2 ? texts[1..<(texts.count - 1)].joined(separator: " · ") : "")

        // Find the app: from the banner / image description, matched against app names.
        let desc: String = attr(banner, kAXDescriptionAttribute) ?? ""
        let candidates = imageDescs + [desc]
        let bundleID = resolveBundle(candidates) ?? "unknown"
        let name: String, icon: NSImage
        var iconRect: CGRect?
        if bundleID == "unknown" {
            // e.g. an iPhone app (iPhone Mirroring): use an icon cut out of an earlier banner.
            let raw = candidates.first(where: { !$0.isEmpty }) ?? "Notification"
            name = raw.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) } ?? raw
            icon = PhoneAppIcons.icon(for: name)
                ?? NSImage(systemSymbolName: "bell.badge", accessibilityDescription: nil) ?? NSImage()
            // The app icon is the biggest image in the banner.
            iconRect = imageFrames.filter { $0.width >= 16 && $0.height >= 16 }
                .max { $0.width * $0.height < $1.width * $1.height }
            if iconRect == nil { Log.once("noimage-\(name)", "icon: no image in banner for \(name) (images=\(imageFrames.count))") }
        } else {
            (name, icon) = AppInfo.lookup(bundleID)
        }

        var item = NotifItem(id: -Int64(Date().timeIntervalSince1970 * 1000), bundleID: bundleID,
                             appName: name, icon: icon, title: title, subtitle: subtitle, body: body)
        item.iconRect = iconRect
        return item
    }

    private static func gather(_ el: AXUIElement, depth: Int, texts: inout [String], images: inout [String],
                               frames: inout [CGRect], byID: inout [String: String]) {
        guard depth < 10 else { return }
        let role: String = attr(el, kAXRoleAttribute) ?? ""
        if role == kAXStaticTextRole as String, let v: String = attr(el, kAXValueAttribute) {
            let clean = v.trimmingCharacters(in: .whitespacesAndNewlines)
            texts.append(clean)
            if let id: String = attr(el, "AXIdentifier"), !id.isEmpty { byID[id] = clean }
        } else if role == kAXImageRole as String {
            if let d: String = attr(el, kAXDescriptionAttribute), !d.isEmpty { images.append(d) }
            if let f = frame(el) { frames.append(f) }
        }
        for c in (attr(el, kAXChildrenAttribute) as [AXUIElement]?) ?? [] {
            gather(c, depth: depth + 1, texts: &texts, images: &images, frames: &frames, byID: &byID)
        }
    }

    private static var nameIndex: [String: String] = [:]
    private static var nameIndexBuilt = Date.distantPast

    private static func resolveBundle(_ candidates: [String]) -> String? {
        if Date().timeIntervalSince(nameIndexBuilt) > 300 {
            nameIndex = [:]
            for a in NCPrefs.apps() { nameIndex[a.name.lowercased()] = a.bundleID }
            for r in NSWorkspace.shared.runningApplications {
                if let n = r.localizedName, let b = r.bundleIdentifier { nameIndex[n.lowercased()] = b }
            }
            nameIndexBuilt = Date()
        }
        for c in candidates {
            // The banner description looks like "AppName, Title, Subtitle, Body".
            let names = [c, c.split(separator: ",").first.map(String.init) ?? c]
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            for n in names {
                if let b = nameIndex[n.lowercased()] { return b }
                if let b = bundleByAppName(n) {
                    nameIndex[n.lowercased()] = b
                    return b
                }
            }
        }
        return nil
    }

    /// Find AppName.app in the standard application folders.
    private static func bundleByAppName(_ name: String) -> String? {
        let dirs = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                    NSHomeDirectory() + "/Applications", "/System/Library/CoreServices"]
        for d in dirs {
            let url = URL(fileURLWithPath: d).appendingPathComponent(name + ".app")
            if let id = Bundle(url: url)?.bundleIdentifier { return id }
        }
        return nil
    }

    private static func looksLikeTime(_ s: String) -> Bool {
        s.range(of: #"^\d{1,2}[.:]\d{2}$"#, options: .regularExpression) != nil
            || s.range(of: #"^\d+\s?(m|min|mnt|h|j|jam|d) ago$"#, options: .regularExpression) != nil
    }

    /// Close the native banner (the "Close" action, if there is one; localized names included).
    static func close(_ banner: AXUIElement) {
        var names: CFArray?
        guard AXUIElementCopyActionNames(banner, &names) == .success, let list = names as? [String] else { return }
        if let a = list.first(where: { $0.localizedCaseInsensitiveContains("close") || $0.localizedCaseInsensitiveContains("tutup") }) {
            AXUIElementPerformAction(banner, a as CFString)
        } else {
            Log.write("banner: close action not found, actions=\(list)")
        }
    }

    // MARK: - AX helpers

    private static func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &v) == .success else { return nil }
        return v as? T
    }

    private static func dump(_ el: AXUIElement, depth: Int) -> String {
        guard depth < 8 else { return "" }
        let role: String = attr(el, kAXRoleAttribute) ?? "?"
        let sub: String = attr(el, kAXSubroleAttribute) ?? ""
        let val: String = (attr(el, kAXValueAttribute) as String?) ?? ""
        let desc: String = attr(el, kAXDescriptionAttribute) ?? ""
        var s = String(repeating: "  ", count: depth) + "\(role) [\(sub)] v=\(val.prefix(40)) d=\(desc.prefix(40))\n"
        for c in (attr(el, kAXChildrenAttribute) as [AXUIElement]?) ?? [] { s += dump(c, depth: depth + 1) }
        return s
    }
}

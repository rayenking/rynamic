import AppKit
import ApplicationServices

/// Actions on native macOS notifications through Accessibility: open (like clicking the banner), reply, close.
///
/// The target is looked up in order:
/// 1. the native banner, if it is still showing,
/// 2. the same item in the Notification Center panel (opened briefly through the menu bar clock,
///    then closed again). Temporary banners vanish after ~5 s, but the notification stays in the panel.
enum BannerActions {
    private static let queue = DispatchQueue(label: "rynamic.banner-actions")

    static func isAlive(_ el: AXUIElement?) -> Bool {
        guard let el else { return false }
        var v: CFTypeRef?
        return AXUIElementCopyAttributeValue(el, kAXRoleAttribute as CFString, &v) == .success
    }

    /// Open the conversation: same as clicking the banner / item in Notification Center.
    static func open(_ item: NotifItem) {
        queue.async {
            if let b = item.banner, isAlive(b) { revealIfHidden(b) }
            if let t = target(for: item), AXUIElementPerformAction(t.element, kAXPressAction as CFString) == .success {
                Log.write("open: AXPress ok (panel=\(t.openedPanel))")
                // Clicking the item usually closes the panel; if not, close it.
                if t.openedPanel { usleep(400_000); if panelIsOpen() { toggleNotificationCenter() } }
                return
            }
            Log.write("open: item not found, opening app \(item.bundleID)")
            DispatchQueue.main.async {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: item.bundleID) {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        }
    }

    static func close(_ item: NotifItem) {
        if let b = item.banner, isAlive(b) { BannerReader.close(b) }
    }

    /// Reply: run the Reply action, fill in the text field, press Send.
    static func reply(_ item: NotifItem, text: String, completion: @escaping (Bool, String) -> Void) {
        let done: (Bool, String) -> Void = { ok, msg in
            Log.write("reply: \(ok ? "ok" : "failed") - \(msg)")
            DispatchQueue.main.async { completion(ok, msg) }
        }
        queue.async {
            guard let t = target(for: item) else {
                done(false, "Notification not found in Notification Center"); return
            }
            defer { if t.openedPanel { usleep(500_000); if panelIsOpen() { toggleNotificationCenter() } } }

            var field = findRole(t.element, roles: [kAXTextAreaRole, kAXTextFieldRole])
            if field == nil {
                guard perform(t.element, matching: ["reply", "balas"]) else {
                    done(false, "This app does not support replying from notifications"); return
                }
                // The item may be recreated after expanding: look it up again by identifier.
                field = waitForField(t)
                // Off-screen banner won't expand? Bring it back on screen and try again.
                if field == nil, revealIfHidden(t.element) {
                    perform(refind(t) ?? t.element, matching: ["reply", "balas"])
                    field = waitForField(t)
                }
            }
            guard let field else {
                Log.write("reply: field did not appear:\n" + AXDebug.dump(refind(t) ?? t.element, 0, redact: true))
                done(false, "Reply field did not appear, check the log"); return
            }
            AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            let set = AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString)
            guard set == .success else { done(false, "Could not fill in the text (\(set.rawValue))"); return }
            usleep(200_000)

            let el = refind(t) ?? t.element
            if let send = findButton(el, titles: ["send", "kirim"]),
               AXUIElementPerformAction(send, kAXPressAction as CFString) == .success {
                done(true, "Sent")
            } else if perform(el, matching: ["send", "kirim"]) {
                done(true, "Sent")
            } else if AXUIElementPerformAction(field, kAXConfirmAction as CFString) == .success {
                done(true, "Sent")
            } else {
                Log.write("reply: send button missing:\n" + AXDebug.dump(el, 0, redact: true))
                done(false, "Could not send, check the log")
            }
        }
    }

    private static func waitForField(_ t: Target) -> AXUIElement? {
        for _ in 0..<10 {
            usleep(150_000)
            if let f = findRole(refind(t) ?? t.element, roles: [kAXTextAreaRole, kAXTextFieldRole]) { return f }
        }
        return nil
    }

    /// If the banner is hidden off-screen, bring it back for a moment. true = it was hidden.
    @discardableResult
    private static func revealIfHidden(_ banner: AXUIElement) -> Bool {
        var was = false
        DispatchQueue.main.sync {
            if let r = BannerReader.current, r.isHidden(banner) { r.reveal(for: 2); was = true }
        }
        if was { usleep(250_000); Log.write("banner moved back on screen for action") }
        return was
    }

    // MARK: - Finding the target

    private struct Target {
        let element: AXUIElement
        let identifier: String
        let openedPanel: Bool
    }

    private static func ncApp() -> AXUIElement? {
        guard let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return nil }
        return AXUIElementCreateApplication(nc.processIdentifier)
    }

    private static func target(for item: NotifItem) -> Target? {
        if let b = item.banner, isAlive(b) {
            return Target(element: b, identifier: string(b, "AXIdentifier"), openedPanel: false)
        }
        if let el = findInNC(item) {
            return Target(element: el, identifier: string(el, "AXIdentifier"), openedPanel: false)
        }
        guard toggleNotificationCenter() else { return nil }
        for _ in 0..<10 {
            usleep(150_000)
            if let el = findInNC(item) {
                return Target(element: el, identifier: string(el, "AXIdentifier"), openedPanel: true)
            }
        }
        Log.write("target: notification from \(item.bundleID) not in panel")
        toggleNotificationCenter()
        return nil
    }

    private static func refind(_ t: Target) -> AXUIElement? {
        guard !t.identifier.isEmpty, let app = ncApp() else { return nil }
        for w in windows(app) {
            if let el = walk(w, { string($0, "AXIdentifier") == t.identifier }) { return el }
        }
        return nil
    }

    /// Find the notification item in a Notification Center window (banner or panel): same title,
    /// same body if there is one; otherwise the first (newest) item with the same title.
    private static func findInNC(_ item: NotifItem) -> AXUIElement? {
        guard let app = ncApp() else { return nil }
        var all: [AXUIElement] = []
        for w in windows(app) { collect(w, depth: 0, into: &all) }
        let entries = all.map { el -> (AXUIElement, String, String) in
            var title = "", body = ""
            for c in children(el) {
                switch string(c, "AXIdentifier") {
                case "title": title = string(c, kAXValueAttribute)
                case "body": body = string(c, kAXValueAttribute)
                default: break
                }
            }
            return (el, title, body)
        }
        let sameTitle = entries.filter { $0.1 == item.title }
        return (sameTitle.first { $0.2 == item.body } ?? sameTitle.first)?.0
    }

    private static func collect(_ el: AXUIElement, depth: Int, into out: inout [AXUIElement]) {
        if string(el, kAXSubroleAttribute).hasPrefix("AXNotificationCenter") { out.append(el); return }
        guard depth < 10 else { return }
        for c in children(el) { collect(c, depth: depth + 1, into: &out) }
    }

    private static func panelIsOpen() -> Bool {
        guard let app = ncApp() else { return false }
        return windows(app).contains { w in walk(w, { string($0, "AXIdentifier") == "AXNotificationListItems" }) != nil }
    }

    static func toggleNotificationCenterPublic() { queue.async { toggleNotificationCenter() } }

    /// Clicking the menu bar clock opens / closes the Notification Center panel.
    @discardableResult
    private static func toggleNotificationCenter() -> Bool {
        guard let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first
        else { return false }
        var bar: CFTypeRef?
        AXUIElementCopyAttributeValue(AXUIElementCreateApplication(cc.processIdentifier), "AXExtrasMenuBar" as CFString, &bar)
        guard let bar, let clock = children(bar as! AXUIElement).first(where: { string($0, "AXIdentifier").contains("clock") })
        else { Log.write("toggleNC: menu bar clock not found"); return false }
        return AXUIElementPerformAction(clock, kAXPressAction as CFString) == .success
    }

    // MARK: - Helpers

    @discardableResult
    private static func perform(_ el: AXUIElement, matching names: [String]) -> Bool {
        var list: CFArray?
        guard AXUIElementCopyActionNames(el, &list) == .success, let actions = list as? [String] else { return false }
        for n in names {
            if let a = actions.first(where: { $0.lowercased().contains(n) }) {
                // Some SwiftUI actions return an error even when they work; treat it as success if the action exists.
                let r = AXUIElementPerformAction(el, a as CFString)
                Log.write("perform \(n): \(r.rawValue)")
                return true
            }
        }
        return false
    }

    private static func windows(_ app: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    private static func children(_ el: AXUIElement) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    private static func string(_ el: AXUIElement, _ a: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success else { return "" }
        return (v as? String) ?? ""
    }

    private static func walk(_ el: AXUIElement, depth: Int = 0, _ visit: (AXUIElement) -> Bool) -> AXUIElement? {
        if visit(el) { return el }
        guard depth < 14 else { return nil }
        for k in children(el) { if let hit = walk(k, depth: depth + 1, visit) { return hit } }
        return nil
    }

    private static func findRole(_ root: AXUIElement, roles: [String]) -> AXUIElement? {
        walk(root) { roles.contains(string($0, kAXRoleAttribute)) }
    }

    private static func findButton(_ root: AXUIElement, titles: [String]) -> AXUIElement? {
        walk(root) { el in
            guard string(el, kAXRoleAttribute) == kAXButtonRole as String else { return false }
            let label = (string(el, kAXTitleAttribute) + " " + string(el, kAXDescriptionAttribute)).lowercased()
            return titles.contains { label.contains($0) }
        }
    }
}

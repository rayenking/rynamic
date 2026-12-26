import AppKit
import ApplicationServices

/// Diagnostic mode: `open -n /Applications/Rynamic.app --args --ax-dump`
/// Logs the Notification Center process's Accessibility tree for 6 seconds.
enum AXDebug {
    /// `--nc-dump`: open the Notification Center panel (click the clock), then dump its tree.
    static func runPanel() {
        guard let cc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.controlcenter").first else {
            Log.write("ncdump: ControlCenter not found"); return
        }
        let ccApp = AXUIElementCreateApplication(cc.processIdentifier)
        var bar: CFTypeRef?
        AXUIElementCopyAttributeValue(ccApp, "AXExtrasMenuBar" as CFString, &bar)
        var items: [AXUIElement] = []
        if let bar { items = children(bar as! AXUIElement, kAXChildrenAttribute) }
        Log.write("ncdump: extras=" + items.map { str($0, "AXIdentifier") + "/" + str($0, kAXDescriptionAttribute) }.joined(separator: ", "))
        if let clock = items.first(where: { str($0, "AXIdentifier").contains("clock") }) {
            Log.write("ncdump: press clock=\(AXUIElementPerformAction(clock, kAXPressAction as CFString).rawValue)")
        }
        usleep(1_200_000)
        run()
    }

    static func run() {
        guard let nc = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first else {
            Log.write("axdump: NotificationCenter not found"); return
        }
        Log.write("axdump: start pid=\(nc.processIdentifier) trusted=\(AXIsProcessTrusted())")
        let app = AXUIElementCreateApplication(nc.processIdentifier)
        var last = ""
        let end = Date().addingTimeInterval(3)
        while Date() < end {
            var out = ""
            for w in children(app, kAXWindowsAttribute) { out += dump(w, 0) }
            out += "-- app children --\n"
            for c in children(app, kAXChildrenAttribute) { out += dump(c, 0) }
            if out != last {
                Log.write("axdump snapshot:\n" + out)
                last = out
            }
            usleep(250_000)
        }
        Log.write("axdump: done")
    }

    private static func str(_ el: AXUIElement, _ a: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success, let v else { return "" }
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }

    private static func children(_ el: AXUIElement, _ a: String) -> [AXUIElement] {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success else { return [] }
        return (v as? [AXUIElement]) ?? []
    }

    /// `redact`: only the length of texts that aren't button labels (message contents stay out of the log).
    static func dump(_ el: AXUIElement, _ depth: Int, redact: Bool = false) -> String {
        guard depth < 14 else { return "" }
        var names: CFArray?
        AXUIElementCopyActionNames(el, &names)
        let actions = ((names as? [String]) ?? []).map { $0.components(separatedBy: "\n").first ?? $0 }
        var s = String(repeating: "  ", count: depth)
        s += "\(str(el, kAXRoleAttribute)) [\(str(el, kAXSubroleAttribute))]"
        for (k, a) in [("id", "AXIdentifier"), ("t", kAXTitleAttribute), ("v", kAXValueAttribute), ("d", kAXDescriptionAttribute)] {
            let x = str(el, a)
            if x.isEmpty { continue }
            let label = k == "id" || (k != "v" && str(el, kAXRoleAttribute) == kAXButtonRole as String)
            s += redact && !label ? " \(k)=(\(x.count) chars)" : " \(k)=\(x.prefix(60))"
        }
        if !actions.isEmpty { s += " act=\(actions)" }
        s += "\n"
        for c in children(el, kAXChildrenAttribute) { s += dump(c, depth + 1, redact: redact) }
        return s
    }
}

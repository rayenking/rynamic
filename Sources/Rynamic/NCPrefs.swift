import AppKit

struct NotifApp: Identifiable, Hashable {
    let bundleID: String
    let name: String
    let path: String
    /// Style according to com.apple.ncprefs: 0 None, 1 Banner, 2 Alert (may be inaccurate on macOS 26).
    let style: Int
    var id: String { bundleID }
    var icon: NSImage { NSWorkspace.shared.icon(forFile: path) }
    var styleName: String { ["None", "Banner", "Alert"].indices.contains(style) ? ["None", "Banner", "Alert"][style] : "?" }
}

/// Access to the native macOS notification settings (com.apple.ncprefs).
/// Note: on macOS 26, usernoted ignores per-app style changes made through this file,
/// so Rynamic opens the app's page in System Settings to change it by hand.
enum NCPrefs {
    private static let domain = "com.apple.ncprefs" as CFString
    private static let styleMask = 0b111 << 3

    private static func value(_ key: String) -> Any? {
        CFPreferencesAppSynchronize(domain)
        return CFPreferencesCopyAppValue(key as CFString, domain)
    }

    private static func set(_ key: String, _ v: Any) {
        CFPreferencesSetAppValue(key as CFString, v as CFPropertyList, domain)
        CFPreferencesAppSynchronize(domain)
    }

    // MARK: - App list

    static func apps() -> [NotifApp] {
        guard let raw = value("apps") as? [[String: Any]] else { return [] }
        var seen = Set<String>()
        return raw.compactMap { a -> NotifApp? in
            guard let id = a["bundle-id"] as? String, !id.hasPrefix("_SYSTEM_CENTER_"),
                  let path = a["path"] as? String, path.hasSuffix(".app"),
                  FileManager.default.fileExists(atPath: path),
                  seen.insert(id).inserted else { return nil }
            let flags = (a["flags"] as? NSNumber)?.intValue ?? 0
            let name = FileManager.default.displayName(atPath: path).replacingOccurrences(of: ".app", with: "")
            return NotifApp(bundleID: id, name: name, path: path, style: (flags & styleMask) >> 3)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Open a specific app's notification page in System Settings.
    static func openSettings(for bundleID: String?) {
        var s = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        if let bundleID { s += "?id=\(bundleID)" }
        if let url = URL(string: s) { NSWorkspace.shared.open(url) }
    }

    // MARK: - Apple Intelligence summaries

    static var summarizeEnabled: Bool {
        (value("summarize_previews") as? Bool) ?? true
    }

    static func setSummarize(_ on: Bool) {
        set("summarize_previews", on)
        restartNotificationCenter()
    }

    // MARK: - Migration from the old "style None for all apps" feature

    private static var backupURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Rynamic/ncprefs-backup.json")
    }

    /// Restore the original styles from the old feature's backup (if any), then delete the backup.
    static func restoreLegacyBackupIfNeeded() {
        guard let d = try? Data(contentsOf: backupURL),
              let backup = try? JSONDecoder().decode([String: Int].self, from: d),
              var apps = value("apps") as? [[String: Any]] else { return }
        for i in apps.indices {
            guard let id = apps[i]["bundle-id"] as? String, let style = backup[id],
                  let flags = (apps[i]["flags"] as? NSNumber)?.intValue else { continue }
            apps[i]["flags"] = NSNumber(value: (flags & ~styleMask) | style)
        }
        set("apps", apps)
        try? FileManager.default.removeItem(at: backupURL)
        Log.write("legacy ncprefs backup restored (\(backup.count) apps)")
        restartNotificationCenter()
    }

    static func restartNotificationCenter() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        p.arguments = ["usernoted", "NotificationCenter"]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        try? p.run()
    }
}

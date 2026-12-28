import AppKit
import SQLite3

struct NotifItem: Identifiable {
    let id: Int64
    let bundleID: String
    let appName: String
    var icon: NSImage
    let title: String
    let subtitle: String
    let body: String
    /// The native banner element (if this notification was read from a banner) for open / reply / close.
    var banner: AXUIElement? = nil
    /// true if the native banner has a Reply action (set by BannerReader).
    var bannerCanReply = false
    /// Where the app icon sits in the native banner (screen coordinates), for apps not on this Mac.
    var iconRect: CGRect? = nil
    var date = Date()
    /// Sent over the app bridge: actions go back to the app, not to the native banner.
    var bridge: BridgeRef? = nil
    /// The app said this one can be answered from the island (bridge only).
    var bridgeCanReply = false
    /// From Rynamic itself (updates): no banner or app behind it, and not kept in the history.
    var own: Own? = nil
    enum Own { case update, info }

    /// Chat apps known to support replying from notifications (for notifications from the database).
    static let replyApps: Set<String> = [
        "net.whatsapp.WhatsApp", "com.apple.MobileSMS", "ru.keepcoder.Telegram",
        "org.telegram.desktop", "com.tdesktop.Telegram", "com.hnc.Discord", "com.tinyspeck.slackmacgap",
        "org.whispersystems.signal-desktop", "com.facebook.archon", "com.microsoft.teams2",
    ]
    var canReply: Bool { own != nil ? false : bridge != nil ? bridgeCanReply : bannerCanReply || Self.replyApps.contains(bundleID) }
}

/// Reads the Notification Center database (read-only) and calls `onNew`
/// for every new record. Needs Full Disk Access.
final class NotificationWatcher {
    var onNew: (([NotifItem]) -> Void)?

    private var db: OpaquePointer?
    private var lastID: Int64 = 0
    private var lastWalStamp: TimeInterval = 0
    private var timer: DispatchSourceTimer?
    private var fileSources: [DispatchSourceFileSystemObject] = []
    private var hasDeliveredDate = false
    /// The starting point has been read; until then nothing counts as new.
    private var ready = false
    private var saidNotReady = false
    private let queue = DispatchQueue(label: "rynamic.watcher", qos: .utility)
    private(set) var path: String?

    static func candidatePaths() -> [String] {
        var paths = [NSHomeDirectory() + "/Library/Group Containers/group.com.apple.usernoted/db2/db"]
        var buf = [CChar](repeating: 0, count: Int(PATH_MAX))
        if confstr(_CS_DARWIN_USER_DIR, &buf, buf.count) > 0 {
            paths.append(String(cString: buf) + "com.apple.notificationcenter/db2/db")
        }
        return paths
    }

    /// true if the database can be opened (meaning Full Disk Access was granted).
    static func hasAccess() -> Bool {
        candidatePaths().contains { FileManager.default.isReadableFile(atPath: $0) }
    }

    @discardableResult
    func start() -> Bool {
        stop()
        guard let p = Self.candidatePaths().first(where: { FileManager.default.isReadableFile(atPath: $0) }) else {
            Log.write("watcher start FAILED: db unreadable (Full Disk Access?) candidates=\(Self.candidatePaths())")
            return false
        }
        path = p
        queue.async { [weak self] in
            self?.prepare()
            self?.watchFiles()
        }

        let t = DispatchSource.makeTimerSource(queue: queue)
        t.schedule(deadline: .now() + 1, repeating: 1.0, leeway: .milliseconds(300))
        t.setEventHandler { [weak self] in self?.poll() }
        t.resume()
        timer = t
        return true
    }

    func stop() {
        timer?.cancel()
        timer = nil
        queue.sync {
            fileSources.forEach { $0.cancel() }
            fileSources = []
            close()
        }
    }

    // MARK: - Internal

    /// Opens the database and reads where to start. Rynamic restarts usernoted when it launches,
    /// so this can fail for a moment; `poll` tries again until it works. Going on without a
    /// starting point would show old notifications as new. Called on `queue`.
    private func prepare() {
        guard let path else { return }
        close()
        var handle: OpaquePointer?
        let opened = sqlite3_open_v2("file:\(path)?mode=ro", &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        db = handle
        sqlite3_busy_timeout(db, 250)
        let columns = opened == SQLITE_OK ? columns("record") : []
        guard !columns.isEmpty, let newest = queryMaxID() else {
            if !saidNotReady { Log.write("watcher: database not ready (\(String(cString: sqlite3_errmsg(db)))), trying again") }
            saidNotReady = true
            close()
            return
        }
        lastID = newest
        hasDeliveredDate = columns.contains("delivered_date")
        ready = true
        saidNotReady = false
        Log.write("watcher start ok path=\(path) lastID=\(lastID) record.columns=\(columns)")
    }

    private func close() {
        ready = false
        sqlite3_close(db)
        db = nil
    }

    private func walStamp() -> TimeInterval {
        guard let path else { return 0 }
        var total: TimeInterval = 0
        for suffix in ["", "-wal"] {
            if let attrs = try? FileManager.default.attributesOfItem(atPath: path + suffix),
               let d = attrs[.modificationDate] as? Date {
                total += d.timeIntervalSince1970
            }
        }
        return total
    }

    /// Events straight from the kernel when db / db-wal is written -> poll right away.
    /// Called on `queue`. If the file is replaced (checkpoint), re-attach.
    private func watchFiles() {
        fileSources.forEach { $0.cancel() }
        fileSources = []
        guard let path else { return }
        for suffix in ["", "-wal"] {
            let fd = open(path + suffix, O_EVTONLY)
            guard fd >= 0 else { continue }
            let src = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename], queue: queue)
            src.setEventHandler { [weak self, weak src] in
                guard let self, let src else { return }
                if !src.data.intersection([.delete, .rename]).isEmpty {
                    self.queue.asyncAfter(deadline: .now() + 0.2) { self.watchFiles() }
                }
                self.poll()
            }
            src.setCancelHandler { Darwin.close(fd) }
            src.resume()
            fileSources.append(src)
        }
    }

    private func columns(_ table: String) -> [String] {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "PRAGMA table_info(\(table))", -1, &stmt, nil) == SQLITE_OK else { return [] }
        var out: [String] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let c = sqlite3_column_text(stmt, 1) { out.append(String(cString: c)) }
        }
        return out
    }

    private func poll() {
        guard ready else { return prepare() }
        // Cheap: check the file mtime first, query only if it changed.
        let stamp = walStamp()
        guard stamp != lastWalStamp else { return }
        lastWalStamp = stamp

        let items = fetchNew()
        guard !items.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.onNew?(items) }
    }

    private func queryMaxID() -> Int64? {
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT IFNULL(MAX(rec_id),0) FROM record", -1, &stmt, nil) == SQLITE_OK,
              sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return sqlite3_column_int64(stmt, 0)
    }

    private func fetchNew() -> [NotifItem] {
        let sql = """
        SELECT r.rec_id, IFNULL(a.identifier,''), r.data, \(hasDeliveredDate ? "r.delivered_date" : "0")
        FROM record r LEFT JOIN app a ON a.app_id = r.app_id
        WHERE r.rec_id > ? ORDER BY r.rec_id LIMIT 20
        """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else {
            lastWalStamp = 0   // busy: look again on the next poll
            return []
        }
        sqlite3_bind_int64(stmt, 1, lastID)

        var out: [NotifItem] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let recID = sqlite3_column_int64(stmt, 0)
            lastID = max(lastID, recID)
            let bundle = String(cString: sqlite3_column_text(stmt, 1))
            guard let blob = sqlite3_column_blob(stmt, 2) else { continue }
            let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(stmt, 2)))
            let delivered = sqlite3_column_double(stmt, 3)
            let item = Self.parse(id: recID, bundle: bundle, data: data)
            // delivered_date = seconds since 2001-01-01 (Mac absolute time).
            let latency = delivered > 0 ? Date().timeIntervalSinceReferenceDate - delivered : -1
            // Old records come back now and then (macOS rewrites them without a delivery date):
            // only show ones delivered in the last few minutes, and each record only once.
            let stale = hasDeliveredDate && (delivered <= 0 || latency > 300)
            let seen = Self.wasShown(recID)
            Log.write("rec \(recID) app=\(bundle) parsed=\(item != nil) latency=\(String(format: "%.2f", latency))s"
                      + (stale ? " skip=stale" : seen ? " skip=seen" : ""))
            if let item, !stale, !seen {
                Self.markShown(recID)
                out.append(item)
            }
        }
        return out
    }

    /// Record IDs already shown (kept across launches).
    private static let shownKey = "shownNotifRecords"
    private static func wasShown(_ id: Int64) -> Bool {
        (UserDefaults.standard.array(forKey: shownKey) as? [Int64] ?? []).contains(id)
    }
    private static func markShown(_ id: Int64) {
        var list = UserDefaults.standard.array(forKey: shownKey) as? [Int64] ?? []
        list.append(id)
        UserDefaults.standard.set(Array(list.suffix(300)), forKey: shownKey)
    }

    private static func parse(id: Int64, bundle: String, data: Data) -> NotifItem? {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        let req = plist["req"] as? [String: Any] ?? [:]
        let bundleID = (plist["app"] as? String) ?? bundle
        let title = req["titl"] as? String ?? ""
        let subtitle = req["subt"] as? String ?? ""
        let body = req["body"] as? String ?? ""
        if title.isEmpty && body.isEmpty { return nil }

        let (name, icon) = AppInfo.lookup(bundleID)
        return NotifItem(id: id, bundleID: bundleID, appName: name, icon: icon,
                         title: title, subtitle: subtitle, body: body)
    }
}

enum AppInfo {
    private static var cache: [String: (String, NSImage)] = [:]
    private static let lock = NSLock()

    static func lookup(_ bundleID: String) -> (String, NSImage) {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[bundleID] { return c }
        var result: (String, NSImage)
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            result = (name, NSWorkspace.shared.icon(forFile: url.path))
        } else {
            let short = bundleID.split(separator: ".").last.map(String.init) ?? bundleID
            let img = NSImage(systemSymbolName: "app.badge", accessibilityDescription: nil) ?? NSImage()
            result = (short.capitalized, img)
        }
        cache[bundleID] = result
        return result
    }
}

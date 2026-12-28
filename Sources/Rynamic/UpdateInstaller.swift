import Foundation
import Security

/// The file side of an update: is this copy able to replace itself, is the download really
/// Rynamic, and putting it in place with a way back. No UI and no network (see Updater.swift).
enum UpdateInstaller {
    /// SHA-1 of the certificate every release is signed with (README, "Publishing a release").
    /// A download signed with anything else is refused, wherever it came from. Changing the
    /// certificate means that copies already installed can't update themselves to the new one.
    static let certificate = "06b024ada70835e5345676886b9f6f0c539f4b5a"
    static let bundleID = "dev.rynamic.app"

    /// The version being installed: set just before the swap, cleared once it runs well.
    static let pendingKey = "updatePending"

    struct Failure: Error, Equatable {
        enum Fix: Equatable { case retry, appManagement, download }
        let message: String
        var fix = Fix.retry
    }

    // MARK: - Can this copy update itself?

    /// Why this copy can't be replaced where it is, or nil when it can.
    static func locationProblem(_ app: URL = Bundle.main.bundleURL) -> Failure? {
        guard app.pathExtension == "app" else {
            return Failure(message: "This copy isn't running from an app, so it can't replace itself.", fix: .download)
        }
        let readOnly = (try? app.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        // macOS runs a freshly downloaded app from a hidden read-only place until Finder moves it.
        if app.path.contains("/AppTranslocation/") || readOnly {
            return Failure(message: "Rynamic can't update itself from here. Quit it, move it to Applications and open it again.", fix: .download)
        }
        // Asks about the folder only: macOS answers "no" for the app itself until it has seen the swap.
        if access(app.deletingLastPathComponent().path, W_OK) != 0 {
            return Failure(message: "Your account can't change \(app.deletingLastPathComponent().path). Ask an administrator, or move Rynamic to a folder of your own.", fix: .download)
        }
        return nil
    }

    // MARK: - Versions

    /// "v1.2.3" or "1.2.3" as numbers; nil for anything else.
    static func numbers(_ version: String) -> [Int]? {
        let s = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        let n = parts.compactMap { p in p.allSatisfy { ("0"..."9").contains($0) } ? Int(p) : nil }
        return parts.count == 3 && n.count == 3 ? n : nil
    }

    static func isNewer(_ a: String, than b: String) -> Bool {
        guard let a = numbers(a), let b = numbers(b) else { return false }
        return b.lexicographicallyPrecedes(a)
    }

    // MARK: - Unpack and check

    /// Unpacks the zip into `folder` and returns the app in it. unzip keeps every file inside
    /// the folder, whatever names the archive has.
    static func unpack(_ zip: URL, into folder: URL) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard run("/usr/bin/unzip", ["-q", "-o", zip.path, "-d", folder.path]) == 0 else {
            throw Failure(message: "The download arrived damaged.")
        }
        return folder.appendingPathComponent("Rynamic.app", isDirectory: true)
    }

    /// Throws unless `app` is an untouched Rynamic signed with the release certificate and,
    /// when given, has exactly this version.
    ///
    /// This shows that it was signed by whoever holds the release key and not changed since.
    /// It can't show that the key or the GitHub account wasn't taken over.
    static func verify(_ app: URL, version: String? = nil) throws {
        let bad = Failure(message: "The download isn't signed by Rynamic's maker, so it was not installed.", fix: .download)
        let kind = try? app.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard kind?.isDirectory == true, kind?.isSymbolicLink != true else { throw bad }

        var code: SecStaticCode?
        var rule: SecRequirement?
        let text = "identifier \"\(bundleID)\" and certificate leaf = H\"\(certificate)\""
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(text as CFString, [], &rule) == errSecSuccess, let rule else { throw bad }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        let status = SecStaticCodeCheckValidity(code, flags, rule)
        guard status == errSecSuccess else {
            Log.write("update: signature refused (\(status))")
            throw bad
        }

        // The signature covers Info.plist, so what it says can be trusted now.
        guard let data = try? Data(contentsOf: app.appendingPathComponent("Contents/Info.plist")),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { throw bad }
        if let version, info["CFBundleShortVersionString"] as? String != version {
            throw Failure(message: "The download isn't version \(version), so it was not installed.", fix: .download)
        }
        if let need = info["LSMinimumSystemVersion"] as? String {
            let n = need.split(separator: ".").compactMap { Int($0) } + [0, 0, 0]
            let v = OperatingSystemVersion(majorVersion: n[0], minorVersion: n[1], patchVersion: n[2])
            if !ProcessInfo.processInfo.isOperatingSystemAtLeast(v) {
                throw Failure(message: "The new version needs macOS \(need) or later.", fix: .download)
            }
        }
    }

    // MARK: - Swap

    /// Exchanges two apps on the same disk. In one step where the disk can (APFS), so there is
    /// no moment without a working app.
    static func swap(_ installed: URL, with other: URL) throws {
        if renamex_np(other.path, installed.path, UInt32(RENAME_SWAP)) == 0 { return }
        var code = errno
        if code == ENOTSUP || code == EINVAL {
            let aside = other.deletingLastPathComponent().appendingPathComponent("aside-\(UUID().uuidString).app")
            if rename(installed.path, aside.path) == 0 {
                if rename(other.path, installed.path) == 0 {
                    if rename(aside.path, other.path) == 0 { return }
                    code = errno
                    _ = rename(installed.path, other.path)
                } else {
                    code = errno
                }
                _ = rename(aside.path, installed.path)
            } else {
                code = errno
            }
        }
        Log.write("update: swap failed (\(code))")
        if code == EPERM || code == EACCES {
            throw Failure(message: "macOS didn't let Rynamic replace itself. Allow it under Privacy & Security → App Management, then try again.",
                          fix: .appManagement)
        }
        throw Failure(message: "The new version could not be put in place: \(String(cString: strerror(code))). Nothing was changed.")
    }

    // MARK: - After the swap

    /// Starts the old copy (now in `old`) as a helper that opens the new one when this
    /// process is gone, and puts the old one back if the new one doesn't stay open.
    static func startHelper(old: URL, installed: URL, folder: URL) throws {
        let p = Process()
        p.executableURL = old.appendingPathComponent("Contents/MacOS/Rynamic")
        p.arguments = ["--finish-update", "\(getpid())", installed.path, old.path, folder.path]
        p.standardInput = FileHandle.nullDevice
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { throw Failure(message: "Rynamic could not restart itself. Nothing was changed.") }
    }

    /// `Rynamic --finish-update <pid> <installed app> <old app> <folder to delete>`
    static func finish(_ args: [String]) -> Never {
        guard args.count == 4, let pid = pid_t(args[0]) else { exit(2) }
        let installed = URL(fileURLWithPath: args[1]), old = URL(fileURLWithPath: args[2]), folder = URL(fileURLWithPath: args[3])
        func leave(_ code: Int32) -> Never {
            Thread.sleep(forTimeInterval: 0.3)   // give the log time to be written
            exit(code)
        }
        _ = setsid()
        if !wait(30, until: { kill(pid, 0) != 0 }) {
            // Still open: the new version starts the next time Rynamic is opened.
            Log.write("update: the old copy didn't quit")
            leave(1)
        }
        if opens(installed) {
            Log.write("update: the new version runs")
            try? FileManager.default.removeItem(at: folder)
            leave(0)
        }
        Log.write("update: the new version didn't stay open, putting the old one back")
        do {
            try swap(installed, with: old)
            _ = run("/usr/bin/open", ["-n", installed.path])
            try? FileManager.default.removeItem(at: folder)
        } catch {
            // Both copies are kept: the old one can still be opened from the folder.
            _ = run("/usr/bin/open", ["-n", old.path])
        }
        leave(1)
    }

    /// Opens the app and watches it for a few seconds.
    private static func opens(_ app: URL) -> Bool {
        guard run("/usr/bin/open", ["-n", app.path]) == 0 else { return false }
        let binary = app.appendingPathComponent("Contents/MacOS/Rynamic")
        var found: pid_t?
        guard wait(20, until: { found = process(running: binary); return found != nil }), let found else { return false }
        guard wait(6, until: { kill(found, 0) != 0 }) else { return true }
        // Gone already. If the user quit it, it said goodbye by clearing this; a crash doesn't.
        CFPreferencesAppSynchronize(bundleID as CFString)
        return CFPreferencesCopyAppValue(pendingKey as CFString, bundleID as CFString) == nil
    }

    private static func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end {
            if done() { return true }
            Thread.sleep(forTimeInterval: 0.1)
        }
        return done()
    }

    /// The process whose program is this file.
    private static func process(running binary: URL) -> pid_t? {
        guard let want = realpath(binary.path, nil) else { return nil }
        defer { free(want) }
        let path = String(cString: want)
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = Int(proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size)))
        guard n > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        return pids.prefix(n).first { pid in
            pid > 0 && pid != getpid() && proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 && String(cString: buffer) == path
        }
    }

    @discardableResult
    private static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }
}

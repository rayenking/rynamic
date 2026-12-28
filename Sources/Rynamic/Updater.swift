import AppKit
import SwiftUI

/// Finds newer releases on GitHub and installs one when the user asks for it.
/// The check sends no identifier: GitHub sees the IP address and "Rynamic/<version>".
/// Nothing is downloaded before the user presses Update.
final class Updater: NSObject, ObservableObject {
    static let shared = Updater()
    static let autoKey = "updateCheck"
    private static let lastKey = "updateLastCheck", skipKey = "updateSkipped"
    private static let day: TimeInterval = 24 * 3600

    struct Release: Equatable {
        let version: String
        var page: URL { Updater.releases.appendingPathComponent("tag/v\(version)") }
        var zip: URL { Updater.releases.appendingPathComponent("download/v\(version)/Rynamic.zip") }
    }

    enum Phase: Equatable {
        case idle, checking, downloading(Double), verifying
        /// Downloaded and checked; restarting now would interrupt something (the text says what).
        case ready(String)
        case restarting
    }

    @Published private(set) var phase = Phase.idle
    @Published private(set) var available: Release?
    @Published private(set) var problem: UpdateInstaller.Failure?
    @Published private(set) var lastCheck = UserDefaults.standard.object(forKey: lastKey) as? Date
    /// "Later" was pressed for this version: it only shows in Settings.
    @Published private var skipped = UserDefaults.standard.string(forKey: skipKey)

    /// Shown in the island: a new version, or the answer to a check the user asked for.
    var announce: ((_ title: String, _ body: String, _ isUpdate: Bool) -> Void)?

    static let releases = URL(string: "https://github.com/rayenking/rynamic/releases")!
    static let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    /// Set by build.sh when it was given a version. Copies people build themselves only check when asked.
    static let isRelease = Bundle.main.object(forInfoDictionaryKey: "RynamicRelease") as? Bool ?? false

    private var timer: Timer?
    private var folder: URL?
    private var staged: URL?
    private var download: URLSessionDownloadTask?
    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": "Rynamic/\(Self.current)"]
        c.httpShouldSetCookies = false
        c.timeoutIntervalForRequest = 30
        return URLSession(configuration: c, delegate: self, delegateQueue: .main)
    }()

    var busy: Bool { phase != .idle }
    var installing: Bool {
        switch phase {
        case .idle, .checking: return false
        default: return true
        }
    }
    /// The row above every tab of the open island.
    var showsRow: Bool { available != nil && (installing || problem != nil || skipped != available?.version) }

    // MARK: - Checking

    func start() {
        reportLastUpdate()
        let t = Timer(timeInterval: 1800, repeats: true) { [weak self] _ in self?.checkIfDue() }
        t.tolerance = 300
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard Self.isRelease, UserDefaults.standard.bool(forKey: Self.autoKey), !busy else { return }
        if let last = lastCheck, last <= Date(), Date().timeIntervalSince(last) < Self.day { return }
        check(asked: false)
    }

    /// `asked`: the user pressed the button, so "nothing new" and errors are answers too.
    func check(asked: Bool, tell: Bool = false) {
        guard !busy else { return }
        phase = .checking
        if asked { problem = nil }
        // GitHub answers with the address of the newest release. (Its API says more, but refuses
        // networks that many people share after 60 questions an hour.)
        var r = URLRequest(url: Self.releases.appendingPathComponent("latest"))
        r.httpMethod = "HEAD"
        r.cachePolicy = .reloadIgnoringLocalCacheData
        session.dataTask(with: r) { [weak self] _, response, error in
            guard let self else { return }
            self.phase = .idle
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            guard status == 200, let url = response?.url, let found = Self.release(at: url) else {
                Log.write("update: check failed (\(status)) \(error?.localizedDescription ?? "")")
                guard asked else { return }   // tried again in half an hour
                let why = error != nil ? "Could not reach GitHub. Check your connection."
                    : status == 403 || status == 429 ? "GitHub is limiting checks from this network. Try again in an hour."
                    : "GitHub gave an answer Rynamic doesn't understand."
                self.problem = .init(message: why)
                if tell { self.announce?("Could not check for updates", why, false) }
                return
            }
            self.lastCheck = Date()
            UserDefaults.standard.set(self.lastCheck, forKey: Self.lastKey)
            guard UpdateInstaller.isNewer(found.version, than: Self.current) else {
                self.available = nil
                self.problem = nil
                if tell { self.announce?("Rynamic is up to date", "\(Self.current) is the newest version.", false) }
                return
            }
            let new = self.available?.version != found.version
            if new { self.problem = nil }
            withAnimation(NotchView.morph) { self.available = found }
            Log.write("update: \(found.version) is out")
            if tell || (!asked && new && self.skipped != found.version) { self.announceAvailable() }
        }.resume()
    }

    private func announceAvailable() {
        guard let a = available else { return }
        announce?("Rynamic \(a.version) is out", "You have \(Self.current). Update now? It takes a moment and Rynamic opens again by itself.", true)
    }

    /// ".../releases/tag/v1.2.3" as a release; nil for any other address.
    static func release(at url: URL) -> Release? {
        let tag = url.lastPathComponent
        guard tag.hasPrefix("v"), UpdateInstaller.numbers(tag) != nil else { return nil }
        let r = Release(version: String(tag.dropFirst()))
        return r.page == url ? r : nil
    }

    func later() {
        guard let a = available, !installing else { return }
        UserDefaults.standard.set(a.version, forKey: Self.skipKey)
        withAnimation(NotchView.morph) { skipped = a.version; problem = nil }
    }

    // MARK: - Installing

    /// Update, Try again or Restart was pressed.
    func install() {
        if case .ready = phase { restart(); return }
        guard phase == .idle, let a = available else { return }
        problem = nil
        if let p = UpdateInstaller.locationProblem() { reset(p); return }
        do {
            // On the same disk as the app, so the two can be exchanged in one step.
            folder = try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                                 appropriateFor: Bundle.main.bundleURL, create: true)
        } catch {
            problem = .init(message: "There is no place to put the download: \(error.localizedDescription)")
            return
        }
        phase = .downloading(0)
        let t = session.downloadTask(with: a.zip)
        download = t
        t.resume()
    }

    func cancel() {
        guard case .downloading = phase else { return }
        download?.cancel()
        reset()
    }

    private func reset(_ failure: UpdateInstaller.Failure? = nil) {
        download = nil
        staged = nil
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
        withAnimation(NotchView.morph) { phase = .idle; problem = failure }
        if let failure { Log.write("update: \(failure.message)") }
    }

    /// The zip is in our folder: unpack and check it off the main thread.
    private func unpack(_ zip: URL, for a: Release) {
        guard let folder else { return }
        phase = .verifying
        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { () throws -> URL in
                let app = try UpdateInstaller.unpack(zip, into: folder.appendingPathComponent("new"))
                try UpdateInstaller.verify(app, version: a.version)
                return app
            }
            DispatchQueue.main.async {
                switch result {
                case .success(let app):
                    self.staged = app
                    guard let why = Self.inTheWay else { self.restart(); return }
                    Log.write("update: ready, waiting for the user. \(why)")
                    withAnimation(NotchView.morph) { self.phase = .ready(why) }
                case .failure(let e):
                    self.reset(e as? UpdateInstaller.Failure ?? .init(message: e.localizedDescription))
                }
            }
        }
    }

    /// What quitting would cut short.
    private static var inTheWay: String? {
        if ActivityCenter.shared.recordingStart != nil { return "The screen recording would stop." }
        if ActivityCenter.shared.timerActive { return "The timer would stop." }
        if !OpenCodeClient.shared.busy.isEmpty { return "The coding agent is still working." }
        return nil
    }

    private func restart() {
        guard let new = staged, let folder, let a = available else { return }
        withAnimation(NotchView.morph) { phase = .restarting }
        // Let the island draw "Restarting" first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let installed = Bundle.main.bundleURL
            let d = UserDefaults.standard
            do {
                // Again, in case it waited here for a while.
                try UpdateInstaller.verify(new, version: a.version)
                try UpdateInstaller.swap(installed, with: new)
                d.set(a.version, forKey: UpdateInstaller.pendingKey)
                d.synchronize()
                do {
                    try UpdateInstaller.startHelper(old: new, installed: installed, folder: folder)
                } catch {
                    d.removeObject(forKey: UpdateInstaller.pendingKey)
                    try UpdateInstaller.swap(installed, with: new)
                    throw error
                }
                Log.write("update: \(Self.current) -> \(a.version), restarting")
                NSApp.terminate(nil)
            } catch {
                self.reset(error as? UpdateInstaller.Failure ?? .init(message: error.localizedDescription))
            }
        }
    }

    // MARK: - After the restart

    /// Says how the last update went. The mark stays for a few seconds: the helper reads it
    /// as a crash when this copy goes away without clearing it.
    private func reportLastUpdate() {
        let d = UserDefaults.standard
        guard let version = d.string(forKey: UpdateInstaller.pendingKey) else { return }
        if UpdateInstaller.isNewer(version, than: Self.current) {
            clearPending()
            d.set(version, forKey: Self.skipKey)   // don't offer it again by itself
            skipped = version
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                self.announce?("Rynamic \(version) didn't start", "The version you had, \(Self.current), is back in place.", false)
            }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            if version == Self.current { self.announce?("Rynamic is updated", "You now have \(version).", false) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { self.clearPending() }
    }

    func clearPending() {
        UserDefaults.standard.removeObject(forKey: UpdateInstaller.pendingKey)
        UserDefaults.standard.synchronize()
    }

    /// Demo mode: `update:available|downloading|ready|failed|off` only show a state;
    /// `update:check` and `update:install` are real.
    func demo(_ what: String) {
        let sample = Release(version: "9.9.9")
        problem = nil
        switch what {
        case "check": phase = .idle; check(asked: true, tell: true)
        case "install": install()
        case "available": available = sample; phase = .idle; skipped = nil; announceAvailable()
        case "downloading": available = sample; phase = .downloading(0.42)
        case "ready": available = sample; phase = .ready("The timer would stop.")
        case "failed":
            available = sample; phase = .idle
            problem = .init(message: "macOS didn't let Rynamic replace itself. Allow it under Privacy & Security → App Management, then try again.",
                            fix: .appManagement)
        default: available = nil; phase = .idle
        }
    }
}

extension Updater: URLSessionDownloadDelegate {
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        guard downloadTask == download, case .downloading = phase else { return }
        if done > 300 << 20 { downloadTask.cancel(); return }   // Rynamic is a few MB
        if total > 0 { phase = .downloading(min(1, Double(done) / Double(total))) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo tmp: URL) {
        guard downloadTask == download, let folder, let a = available else { return }
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else {
            reset(.init(message: "GitHub didn't send the download. Try again later.")); return
        }
        // The file is gone when this returns, so move it now.
        let zip = folder.appendingPathComponent("Rynamic.zip")
        do { try FileManager.default.moveItem(at: tmp, to: zip) } catch {
            reset(.init(message: "The download could not be saved: \(error.localizedDescription)")); return
        }
        download = nil
        unpack(zip, for: a)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard task == download, let error else { return }
        reset(.init(message: "The download stopped: \(error.localizedDescription)"))
    }
}

// MARK: - In the island

/// A new version, its progress, or what went wrong: above the page in every layout.
struct UpdateRow: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var updater = Updater.shared

    var body: some View {
        if let a = updater.available {
            HStack(alignment: updater.problem == nil ? .center : .top, spacing: 10) {
                RynamicMark().fill(fg).frame(width: 12, height: 12)
                    .frame(width: 28, height: 28)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fg.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(a)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                    if case .downloading(let v) = updater.phase {
                        ProgressBar(fg: fg, value: v)
                    } else {
                        Text(detail(a)).font(.system(size: 11)).foregroundStyle(fg.opacity(0.7))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let p = updater.problem { HStack(spacing: 6) { remedies(p, a) }.padding(.top, 4) }
                }
                Spacer(minLength: 4)
                buttons(a)
            }
            .padding(.leading, 9).padding(.trailing, 8).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.07)))
            .foregroundStyle(fg)
        }
    }

    private func title(_ a: Updater.Release) -> String {
        if updater.problem != nil { return "Could not update" }
        switch updater.phase {
        case .idle, .checking: return "Rynamic \(a.version) is out"
        case .downloading: return "Downloading Rynamic \(a.version)"
        case .verifying: return "Checking the download"
        case .ready: return "Restart to update?"
        case .restarting: return "Restarting"
        }
    }

    private func detail(_ a: Updater.Release) -> String {
        if let p = updater.problem { return p.message }
        switch updater.phase {
        case .ready(let why): return why
        case .restarting: return "Rynamic opens again in a moment."
        case .verifying: return "Making sure it comes from Rynamic's maker."
        default: return "You have \(Updater.current)."
        }
    }

    @ViewBuilder private func buttons(_ a: Updater.Release) -> some View {
        switch updater.phase {
        case .downloading(let v):
            Text("\(Int(v * 100))%").font(.system(size: 11, weight: .semibold)).monospacedDigit().foregroundStyle(fg.opacity(0.7))
            close("Cancel") { updater.cancel() }
        case .verifying, .restarting:
            SetupSpinner(fg: fg).frame(width: 15, height: 15).padding(.trailing, 5)
        case .ready:
            UpdatePill(title: "Restart", fg: fg) { updater.install() }
        case .idle, .checking:
            if updater.problem == nil {
                Button { UpdateLinks.page(a) } label: {
                    Text("What's new").font(.system(size: 11, weight: .medium)).foregroundStyle(fg.opacity(0.75)).fixedSize()
                }
                .buttonStyle(.plain)
                UpdatePill(title: "Update", fg: fg) { updater.install() }
            }
            close("Later") { updater.later() }
        }
    }

    @ViewBuilder private func remedies(_ p: UpdateInstaller.Failure, _ a: Updater.Release) -> some View {
        switch p.fix {
        case .retry: UpdatePill(title: "Try again", fg: fg) { updater.install() }
        case .appManagement:
            UpdatePill(title: "Open Privacy & Security", fg: fg) { UpdateLinks.appManagement() }
            UpdatePill(title: "Try again", fg: fg, filled: false) { updater.install() }
        case .download:
            UpdatePill(title: "Download page", fg: fg) { UpdateLinks.page(a) }
            UpdatePill(title: "Try again", fg: fg, filled: false) { updater.install() }
        }
    }

    private func close(_ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(fg.opacity(0.6))
                .frame(width: 20, height: 20).background(Circle().fill(fg.opacity(0.08))).contentShape(Circle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

struct UpdatePill: View {
    let title: String
    let fg: Color
    var filled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 11.5, weight: .semibold)).fixedSize()
                .foregroundStyle(filled ? IslandColors.foreground(for: fg) : fg)
                .padding(.horizontal, 11).frame(height: 25)
                .background(Capsule().fill(filled ? fg : fg.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

enum UpdateLinks {
    static func page(_ a: Updater.Release?) { NSWorkspace.shared.open(a?.page ?? Updater.releases) }
    static func appManagement() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles")!)
    }
}

// MARK: - In Settings

extension Updater {
    /// One line about where things stand, for both settings.
    var status: String {
        if let problem { return problem.message }
        switch phase {
        case .checking: return "Checking…"
        case .downloading(let v): return "Downloading \(Int(v * 100))%"
        case .verifying: return "Checking the download…"
        case .ready(let why): return "Ready to restart. \(why)"
        case .restarting: return "Restarting…"
        case .idle: break
        }
        if let available { return "Rynamic \(available.version) is out. You have \(Self.current)." }
        guard let lastCheck else { return "You have \(Self.current)." }
        return "You have \(Self.current), the newest version. Checked \(lastCheck.formatted(.relative(presentation: .named)))."
    }

    var buttonTitle: String {
        if case .ready = phase { return "Restart" }
        if let available { return problem == nil ? "Update to \(available.version)" : "Try again" }
        return "Check now"
    }

    func press() { available == nil ? check(asked: true) : install() }

    /// The button makes no sense while something runs, except to restart.
    var pressable: Bool {
        if case .ready = phase { return true }
        return phase == .idle
    }
}

/// Settings → General.
struct UpdatesSection: View {
    @ObservedObject private var updater = Updater.shared
    @AppStorage(Updater.autoKey) private var auto = true

    var body: some View {
        Section {
            Toggle("Check for updates once a day", isOn: $auto).disabled(!Updater.isRelease)
            HStack {
                Text(updater.status).foregroundStyle(updater.problem == nil ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                if case .downloading(let v) = updater.phase { ProgressView(value: v).frame(width: 110) }
                if updater.problem?.fix == .appManagement { Button("Open Settings") { UpdateLinks.appManagement() } }
                if updater.available != nil && !updater.installing { Button("What's new") { UpdateLinks.page(updater.available) } }
                Button(updater.buttonTitle) { updater.press() }.disabled(!updater.pressable)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text((Updater.isRelease ? "" : "This copy was built from source, so it only checks when you press the button. ")
                 + "Rynamic asks GitHub for its newest release and sends nothing about you or your Mac. GitHub sees your IP address and the version you have. Nothing is downloaded until you press Update.")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

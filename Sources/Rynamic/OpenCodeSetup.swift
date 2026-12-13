import Foundation
import SwiftUI

/// Installs OpenCode and starts / stops its background service, for Settings → Code.
/// Nothing here runs until the user turns the Code tab on or presses a button.
final class OpenCodeSetup: ObservableObject {
    static let shared = OpenCodeSetup()

    enum Phase: Equatable {
        case idle
        case installing(progress: Double?, step: String)
        case starting
        case stopping
        case failed(String)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var installed = false
    @Published private(set) var version: String?
    @Published private(set) var running = false
    @Published private(set) var port: Int?

    private init() {
        installed = Self.binaryPath != nil
        refresh()
    }

    var busy: Bool {
        switch phase {
        case .installing, .starting, .stopping: return true
        default: return false
        }
    }

    /// Where the official installer puts the binary, then common package manager paths.
    static var binaryPath: String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return [home + "/.opencode/bin/opencode", "/opt/homebrew/bin/opencode", "/usr/local/bin/opencode"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    /// Check what is installed and whether the server runs (off the main thread).
    func refresh() {
        DispatchQueue.global(qos: .utility).async {
            let bin = Self.binaryPath
            let version = bin.flatMap { Self.run($0, ["--version"]) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .split(separator: " ").last.map { $0.hasPrefix("v") ? String($0.dropFirst()) : String($0) }
            let status = bin.flatMap { Self.run($0, ["service", "status"]) } ?? ""
            let port = Self.port(in: status)
            DispatchQueue.main.async {
                self.installed = bin != nil
                self.version = version
                self.port = port
                self.running = port != nil
            }
        }
    }

    // MARK: - Install

    /// Runs OpenCode's official installer (opencode.ai/v2/install) and follows its download progress.
    func install() {
        guard !busy else { return }
        phase = .installing(progress: nil, step: "Preparing…")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/bash")
        p.arguments = ["-c", "set -o pipefail; curl -fsSL https://opencode.ai/v2/install | bash"]
        var env = ProcessInfo.processInfo.environment
        env["TERM"] = "dumb"
        p.environment = env
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        var log = ""
        out.fileHandleForReading.readabilityHandler = { [weak self] h in
            let d = h.availableData
            guard !d.isEmpty, let s = String(data: d, encoding: .utf8) else { return }
            log += s
            // curl -# prints "###   42.1%"; the installer prints short status lines.
            let percent = Self.lastPercent(in: s)
            let line = s.replacingOccurrences(of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
                .components(separatedBy: CharacterSet(charactersIn: "\r\n"))
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .last { !$0.isEmpty && !$0.contains("#") && !$0.hasSuffix("%") }
            DispatchQueue.main.async {
                guard let self, case .installing(let old, let oldStep) = self.phase else { return }
                let step = line.map { $0.count > 60 ? String($0.prefix(60)) + "…" : $0 } ?? oldStep
                self.phase = .installing(progress: percent.map { min(1, $0 / 100) } ?? old,
                                         step: percent != nil ? "Downloading…" : step)
            }
        }
        p.terminationHandler = { [weak self] proc in
            out.fileHandleForReading.readabilityHandler = nil
            Log.write("opencode setup: installer exited \(proc.terminationStatus)")
            DispatchQueue.main.async {
                guard let self else { return }
                if proc.terminationStatus == 0, Self.binaryPath != nil {
                    self.phase = .idle
                    self.refresh()
                    self.start()
                } else {
                    let last = log.split(separator: "\n").last.map(String.init) ?? "exit \(proc.terminationStatus)"
                    self.phase = .failed("Install failed: \(last.prefix(80))")
                }
            }
        }
        do { try p.run() } catch {
            phase = .failed("Could not run the installer")
        }
    }

    /// Demo mode: show a state without running anything ("off" = installed and idle again).
    func demo(_ what: String) {
        switch what {
        case "missing": installed = false; running = false; phase = .idle
        case "stopped": installed = true; running = false; phase = .idle
        case "off": refresh(); phase = .idle
        default:
            installed = false
            phase = .installing(progress: Double(what).map { $0 / 100 }, step: Double(what) == nil ? "Preparing…" : "Downloading…")
        }
    }

    // MARK: - Server

    func start() {
        guard !busy, let bin = Self.binaryPath else { return }
        UserDefaults.standard.set(false, forKey: "ocServerOff")
        phase = .starting
        DispatchQueue.global(qos: .utility).async {
            _ = Self.run(bin, ["service", "start"])
            var port: Int?
            for _ in 0..<20 {   // the service takes a moment to come up
                port = Self.port(in: Self.run(bin, ["service", "status"]) ?? "")
                if port != nil { break }
                Thread.sleep(forTimeInterval: 0.5)
            }
            DispatchQueue.main.async {
                self.port = port
                self.running = port != nil
                self.phase = port == nil ? .failed("The server did not start") : .idle
                if port != nil { OpenCodeClient.shared.retry() }
            }
        }
    }

    func stop() {
        guard !busy, let bin = Self.binaryPath else { return }
        // Remembered so Rynamic doesn't start it again on its own.
        UserDefaults.standard.set(true, forKey: "ocServerOff")
        phase = .stopping
        DispatchQueue.global(qos: .utility).async {
            _ = Self.run(bin, ["service", "stop"])
            let port = Self.port(in: Self.run(bin, ["service", "status"]) ?? "")
            DispatchQueue.main.async {
                self.port = port
                self.running = port != nil
                self.phase = .idle
                OpenCodeClient.shared.disconnect("OpenCode server is stopped")
            }
        }
    }

    // MARK: - Helpers

    private static let percentRegex = try! NSRegularExpression(pattern: #"(\d{1,3}(?:\.\d)?)%"#)

    /// The last "42.1%" in a chunk of installer output.
    private static func lastPercent(in s: String) -> Double? {
        let ns = s as NSString
        guard let m = percentRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        return Double(ns.substring(with: m.range(at: 1)))
    }

    private static func port(in status: String) -> Int? {
        guard let r = status.range(of: #"https?://[^\s:/]+:(\d+)"#, options: .regularExpression) else { return nil }
        return String(status[r]).split(separator: ":").last.flatMap { Int($0) }
    }

    static func run(_ bin: String, _ args: [String]) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: bin)
        p.arguments = args
        let out = Pipe()
        p.standardOutput = out
        p.standardError = Pipe()
        do { try p.run() } catch { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }
}

/// Settings → Code: install OpenCode, run its server, and the Code tab options.
/// Drawn with plain shapes so it matches any island color (`big` = the settings window).
struct OpenCodeSetupCard: View {
    let fg: Color
    var accent: Color? = nil
    @ObservedObject private var setup = OpenCodeSetup.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                OpenCodeMark(color: fg).frame(width: 15, height: 19)
                VStack(alignment: .leading, spacing: 1) {
                    Text("OpenCode").font(.system(size: 13, weight: .semibold))
                    Text(subtitle).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.55)).lineLimit(1)
                }
                Spacer()
                action
            }
            if case .installing(let progress, let step) = setup.phase {
                VStack(alignment: .leading, spacing: 5) {
                    ProgressBar(fg: fg, value: progress)
                    HStack {
                        Text(step).lineLimit(1)
                        Spacer()
                        if let progress { Text("\(Int(progress * 100))%").monospacedDigit() }
                    }
                    .font(.system(size: 10)).foregroundStyle(fg.opacity(0.55))
                }
                .transition(.opacity)
            }
            if case .failed(let why) = setup.phase {
                Label(why, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10.5)).foregroundStyle(OCStyle.orange).lineLimit(2)
            }
            if !setup.installed && !setup.busy {
                Text("Installs the OpenCode coding agent with its official installer (opencode.ai) into ~/.opencode.")
                    .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .foregroundStyle(fg)
        .animation(.easeOut(duration: 0.2), value: setup.phase)
        .onAppear { setup.refresh() }
    }

    private var subtitle: String {
        switch setup.phase {
        case .installing: return "Installing…"
        case .starting: return "Starting the server…"
        case .stopping: return "Stopping the server…"
        default: break
        }
        guard setup.installed else { return "Not installed" }
        let v = setup.version.map { "v\($0) · " } ?? ""
        return v + (setup.running ? "Server running on port \(setup.port ?? 0)" : "Server stopped")
    }

    @ViewBuilder private var action: some View {
        if setup.busy {
            Spinner(fg: fg).frame(width: 18, height: 18).padding(.trailing, 4)
        } else if !setup.installed {
            pill("Install", "arrow.down.circle.fill", filled: true) { setup.install() }
        } else if setup.running {
            pill("Stop", "stop.fill", filled: false) { setup.stop() }
        } else {
            pill("Start", "play.fill", filled: true) { setup.start() }
        }
    }

    private func pill(_ title: String, _ icon: String, filled: Bool, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(filled ? IslandColors.foreground(for: fg) : fg)
                .padding(.horizontal, 11).frame(height: 26)
                .background(Capsule().fill(filled ? fg : fg.opacity(0.1)))
        }
        .buttonStyle(.plain)
    }
}

/// Thin progress bar; with no value it shows a moving stripe (waiting for the download to start).
private struct ProgressBar: View {
    let fg: Color
    let value: Double?
    @State private var phase = false

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(fg.opacity(0.12))
                if let value {
                    Capsule().fill(fg).frame(width: max(6, g.size.width * value))
                        .animation(.easeOut(duration: 0.25), value: value)
                } else {
                    Capsule().fill(fg.opacity(0.8)).frame(width: g.size.width * 0.3)
                        .offset(x: phase ? g.size.width * 0.7 : 0)
                        .animation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true), value: phase)
                        .onAppear { phase = true }
                }
            }
        }
        .frame(height: 5)
        .clipShape(Capsule())
    }
}

/// A small spinning arc in the island's text color.
private struct Spinner: View {
    let fg: Color
    @State private var spin = false
    var body: some View {
        Circle().trim(from: 0, to: 0.72)
            .stroke(fg, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
            .rotationEffect(.degrees(spin ? 360 : 0))
            .animation(.linear(duration: 0.8).repeatForever(autoreverses: false), value: spin)
            .onAppear { spin = true }
    }
}

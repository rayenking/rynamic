import AppKit
import Combine
import CoreAudio
import SwiftUI

/// Live activities in the island: timer, screen recording, and short alerts (charging,
/// audio device connected, unlocked, timer done, ...).
final class ActivityCenter: ObservableObject {
    static let shared = ActivityCenter()

    struct Flash: Equatable {
        let id = UUID()
        let symbol: String
        let color: Color
        let title: String
        let detail: String
        var ring: Double? = nil
        /// A symbol on the right instead of the detail text (Caps Lock's padlock).
        var detailSymbol: String? = nil
        /// Animate the right symbol from this one (the padlock closing or opening).
        var detailFrom: String? = nil
    }

    // Timer
    @Published private(set) var timerEnd: Date?
    @Published private(set) var timerPausedLeft: TimeInterval?
    @Published private(set) var timerTotal: TimeInterval = 0
    // Screen recording
    @Published private(set) var recordingStart: Date?
    // Alerts
    @Published private(set) var flash: Flash?
    // Volume / brightness HUD
    struct HUD: Equatable {
        enum Kind { case volume, brightness }
        let kind: Kind
        let value: Double
        let muted: Bool
    }
    @Published private(set) var hud: HUD?
    private var hudWork: DispatchWorkItem?
    /// Right after a live activity starts: the island grows first, then shrinks (like iPhone).
    @Published private(set) var burst = false
    private var burstWork: DispatchWorkItem?

    var timerActive: Bool { timerEnd != nil || timerPausedLeft != nil }
    var timerPaused: Bool { timerPausedLeft != nil }
    /// Music also shows in the idle pill ("nowPlayingPill" setting).
    var musicActive: Bool { !DemoMode.isOn && NowPlaying.shared.hasTrack && NowPlaying.shared.isPlaying && d.bool(forKey: "nowPlayingPill") }
    /// OpenCode agent working / waiting for a permission ("laOpenCode" setting).
    var openCodeBusy: Bool { d.bool(forKey: "laOpenCode") && OpenCodeClient.shared.pillSession != nil }
    var openCodeAttention: Bool { d.bool(forKey: "laOpenCode") && OpenCodeClient.shared.needsYou }
    /// A call app is using the microphone ("laCall" setting).
    var call: CallMonitor.Call? { CallMonitor.shared.call }
    var incomingCall: CallMonitor.Incoming? { d.bool(forKey: "laCall") ? CallMonitor.shared.incoming : nil }
    /// Rynamic itself is reciting the Quran (Home card / reader).
    var quranActive: Bool { QuranStore.shared.playing != nil }
    var hasActivity: Bool { hud != nil || flash != nil || recordingStart != nil || call != nil || incomingCall != nil || timerActive || openCodeBusy || openCodeAttention || quranActive || musicActive }

    /// A call started, ended or was muted: refresh the pill (pop when it starts).
    func callChanged() {
        let was = lastCall
        lastCall = call != nil || incomingCall != nil
        withAnimation(NotchView.morph) { objectWillChange.send() }
        if lastCall && !was { pulse() }
    }
    private var lastCall = false

    /// OpenCode state changed: refresh the pill (pop when the agent starts / asks).
    func openCodeChanged() {
        let was = lastOpenCode
        lastOpenCode = openCodeBusy || openCodeAttention
        withAnimation(NotchView.morph) { objectWillChange.send() }
        if lastOpenCode && !was { pulse() }
    }
    private var lastOpenCode = false

    func showHUD(_ h: HUD) {
        hudWork?.cancel()
        if hud == nil { withAnimation(NotchView.morph) { hud = h } } else { hud = h }
        let w = DispatchWorkItem { [weak self] in withAnimation(NotchView.morph) { self?.hud = nil } }
        hudWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: w)
    }

    private var tick: Timer?
    private var flashWork: DispatchWorkItem?
    private var recorder: Process?
    private var recorderInput: Pipe?
    private var recordPath: String?
    private var cancellables = Set<AnyCancellable>()
    private var lastOutputDevice: AudioDeviceID = 0
    private var lastOutputName = ""
    private var lastOutputExternal = false
    private var muteDevice: AudioDeviceID = 0
    private var muteBlock: AudioObjectPropertyListenerBlock?
    private var lastMuted = false
    private var lastPercent: Int?
    private var capsTimer: Timer?
    private var lastCaps = false
    private var lastGame: String?
    private var started = false

    private let d = UserDefaults.standard

    // MARK: - Start watchers

    func start() {
        guard !started else { return }
        started = true
        CallMonitor.shared.start()

        // Started charging.
        BatteryMonitor.shared.$charging
            .removeDuplicates()
            .dropFirst()
            .filter { $0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.d.bool(forKey: "laCharging"), let p = BatteryMonitor.shared.percent else { return }
                self.show(Flash(symbol: "bolt.fill", color: Color(hex: "#30D158"), title: "Charging",
                                detail: "\(p)%", ring: Double(p) / 100))
            }
            .store(in: &cancellables)

        // Screen unlocked.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.apple.screenIsUnlocked"),
                                                            object: nil, queue: .main) { [weak self] _ in
            guard let self, self.d.bool(forKey: "laUnlock") else { return }
            self.show(Flash(symbol: "lock.open.fill", color: .primary, title: "Unlocked", detail: ""), seconds: 1.8)
        }

        startExtraWatchers()

        // Audio output device changed (AirPods / headphones connected).
        lastOutputDevice = Self.defaultOutputDevice()
        lastOutputName = Self.deviceName(lastOutputDevice)
        lastOutputExternal = Self.transportType(lastOutputDevice) != kAudioDeviceTransportTypeBuiltIn
        attachMute(lastOutputDevice)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.outputDeviceChanged()
        }
    }

    // MARK: - Alerts

    func pulse(hold: TimeInterval = 1.1) {
        burstWork?.cancel()
        withAnimation(.spring(response: 0.42, dampingFraction: 0.68)) { burst = true }
        let w = DispatchWorkItem { [weak self] in
            withAnimation(.spring(response: 0.5, dampingFraction: 0.82)) { self?.burst = false }
        }
        burstWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + hold, execute: w)
    }

    func show(_ f: Flash, seconds: TimeInterval = 3) {
        // A new alert wins over a HUD bar that is still showing.
        hudWork?.cancel()
        if hud != nil { hud = nil }
        pulse(hold: min(1.2, seconds * 0.4))
        flashWork?.cancel()
        withAnimation(NotchView.morph) { flash = f }
        let w = DispatchWorkItem { [weak self] in withAnimation(NotchView.morph) { self?.flash = nil } }
        flashWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func outputDeviceChanged() {
        let dev = Self.defaultOutputDevice()
        guard dev != lastOutputDevice else { return }
        let name = Self.deviceName(dev)
        let transport = Self.transportType(dev)
        let wasExternal = lastOutputExternal, oldName = lastOutputName
        lastOutputDevice = dev
        lastOutputName = name
        lastOutputExternal = transport != kAudioDeviceTransportTypeBuiltIn
        attachMute(dev)
        guard d.bool(forKey: "laDevice") else { return }
        // Back to the built-in speakers: the previous device was disconnected.
        guard transport != kAudioDeviceTransportTypeBuiltIn else {
            if wasExternal {
                show(Flash(symbol: Self.deviceSymbol(oldName, bluetooth: true), color: .primary,
                           title: oldName, detail: "Disconnected"), seconds: 2.2)
            }
            return
        }
        let symbol = Self.deviceSymbol(name, bluetooth: transport == kAudioDeviceTransportTypeBluetooth)
        show(Flash(symbol: symbol, color: Color(hex: "#0A84FF"), title: name, detail: "Connected"))
    }

    private static func deviceSymbol(_ name: String, bluetooth: Bool) -> String {
        let lower = name.lowercased()
        return lower.contains("airpods max") ? "airpodsmax"
            : lower.contains("airpods pro") ? "airpodspro"
            : lower.contains("airpods") ? "airpods"
            : bluetooth ? "headphones"
            : "hifispeaker.fill"
    }

    // MARK: - More live activities

    private func startExtraWatchers() {
        let battery = BatteryMonitor.shared
        lastPercent = battery.percent

        // Plugging in / unplugging dims or brightens the screen on its own: keep the HUD quiet.
        battery.$charging
            .removeDuplicates()
            .dropFirst()
            .sink { _ in HUDMonitor.shared.quietBrightness(for: 5) }
            .store(in: &cancellables)

        // Charger unplugged.
        battery.$charging
            .removeDuplicates()
            .dropFirst()
            .filter { !$0 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, self.d.bool(forKey: "laUnplug"), let p = BatteryMonitor.shared.percent else { return }
                self.show(Flash(symbol: Self.batterySymbol(p), color: p <= 20 ? Color(hex: "#FF453A") : .primary,
                                title: "On battery", detail: "\(p)%", ring: Double(p) / 100), seconds: 2.4)
            }
            .store(in: &cancellables)

        // Fully charged / low battery.
        battery.$percent
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] p in
                guard let self, let p else { return }
                defer { self.lastPercent = p }
                guard let last = self.lastPercent else { return }
                let charging = BatteryMonitor.shared.charging
                if charging, p >= 100, last < 100, self.d.bool(forKey: "laFullCharge") {
                    self.show(Flash(symbol: "battery.100.bolt", color: Color(hex: "#30D158"),
                                    title: "Fully charged", detail: "100%", ring: 1))
                } else if !charging, self.d.bool(forKey: "laLowBattery"),
                          let level = [20, 10, 5].first(where: { last > $0 && p <= $0 }) {
                    self.show(Flash(symbol: "battery.25", color: Color(hex: "#FF453A"),
                                    title: "Low battery", detail: "\(p)%", ring: Double(p) / 100), seconds: level <= 10 ? 4 : 3)
                }
            }
            .store(in: &cancellables)

        // Low Power Mode on / off.
        NotificationCenter.default.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil,
                                               queue: .main) { [weak self] _ in
            guard let self, self.d.bool(forKey: "laLowPower") else { return }
            let on = ProcessInfo.processInfo.isLowPowerModeEnabled
            self.show(Flash(symbol: on ? "leaf.fill" : "leaf", color: on ? Color(hex: "#FFD60A") : .primary,
                            title: "Low Power Mode", detail: on ? "On" : "Off"), seconds: 2)
        }

        // Caps Lock (polled: needs no permission).
        lastCaps = NSEvent.modifierFlags.contains(.capsLock)
        capsTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { [weak self] _ in
            guard let self else { return }
            let on = NSEvent.modifierFlags.contains(.capsLock)
            guard on != self.lastCaps else { return }
            self.lastCaps = on
            guard self.d.bool(forKey: "laCapsLock") else { return }
            self.show(Flash(symbol: on ? "capslock.fill" : "capslock", color: on ? Color(hex: "#30D158") : .primary,
                            title: "Caps Lock", detail: "",
                            detailSymbol: on ? "lock.fill" : "lock.open.fill",
                            detailFrom: on ? "lock.open.fill" : "lock.fill"), seconds: 1.4)
        }

        // A game came to the front (macOS turns on Game Mode for games in full screen).
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  let url = app.bundleURL, let id = app.bundleIdentifier else { return }
            let category = Bundle(url: url)?.infoDictionary?["LSApplicationCategoryType"] as? String ?? ""
            guard category.contains("games") else { return }
            guard id != self.lastGame else { return }
            self.lastGame = id
            guard self.d.bool(forKey: "laGame") else { return }
            self.show(Flash(symbol: "gamecontroller.fill", color: Color(hex: "#30D158"),
                            title: app.localizedName ?? "Game", detail: "Game Mode"), seconds: 2.4)
        }
        ws.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == self?.lastGame { self?.lastGame = nil }
        }
    }

    private static func batterySymbol(_ p: Int) -> String {
        p <= 12 ? "battery.0" : p <= 37 ? "battery.25" : p <= 62 ? "battery.50" : p <= 87 ? "battery.75" : "battery.100"
    }

    // Mute / unmute of the current output device.
    private func attachMute(_ dev: AudioDeviceID) {
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        if muteDevice != 0, let b = muteBlock {
            AudioObjectRemovePropertyListenerBlock(muteDevice, &addr, .main, b)
        }
        muteDevice = dev
        lastMuted = Self.isMuted(dev)
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.muteChanged() }
        muteBlock = block
        AudioObjectAddPropertyListenerBlock(dev, &addr, .main, block)
    }

    private func muteChanged() {
        let m = Self.isMuted(muteDevice)
        guard m != lastMuted else { return }
        lastMuted = m
        guard d.bool(forKey: "laMute") else { return }
        hudWork?.cancel()
        hud = nil
        show(Flash(symbol: m ? "speaker.slash.fill" : "speaker.wave.2.fill", color: m ? Color(hex: "#FF453A") : .primary,
                   title: m ? "Muted" : "Unmuted", detail: ""), seconds: 1.5)
    }

    static func isMuted(_ dev: AudioDeviceID) -> Bool {
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                              mScope: kAudioDevicePropertyScopeOutput,
                                              mElement: kAudioObjectPropertyElementMain)
        return AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &m) == noErr && m != 0
    }

    private static func defaultOutputDevice() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &id)
        return id
    }

    private static func deviceName(_ id: AudioDeviceID) -> String {
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &name) == noErr, let name else { return "Audio" }
        return name.takeRetainedValue() as String
    }

    private static func transportType(_ id: AudioDeviceID) -> UInt32 {
        var t = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var addr = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyTransportType,
                                              mScope: kAudioObjectPropertyScopeGlobal,
                                              mElement: kAudioObjectPropertyElementMain)
        AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &t)
        return t
    }

    // MARK: - Timer

    func startTimer(_ seconds: TimeInterval) {
        // The island is closing from the menu -> wait a moment before growing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.pulse() }
        timerTotal = seconds
        timerPausedLeft = nil
        timerEnd = Date().addingTimeInterval(seconds)
        scheduleTick()
    }

    func pauseTimer() {
        guard let e = timerEnd else { return }
        timerPausedLeft = max(0, e.timeIntervalSinceNow)
        timerEnd = nil
        tick?.invalidate()
    }

    func resumeTimer() {
        guard let l = timerPausedLeft else { return }
        timerPausedLeft = nil
        timerEnd = Date().addingTimeInterval(l)
        scheduleTick()
    }

    func stopTimer() {
        tick?.invalidate()
        withAnimation(NotchView.morph) { timerEnd = nil; timerPausedLeft = nil }
    }

    func timerLeft(at now: Date) -> TimeInterval {
        timerPausedLeft ?? max(0, (timerEnd ?? now).timeIntervalSince(now))
    }

    private func scheduleTick() {
        tick?.invalidate()
        tick = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] t in
            guard let self, let e = self.timerEnd else { t.invalidate(); return }
            if e <= Date() {
                t.invalidate()
                withAnimation(NotchView.morph) { self.timerEnd = nil }
                NSSound(named: "Glass")?.play()
                self.show(Flash(symbol: "timer", color: Color(hex: "#FF9F0A"), title: "Timer done",
                                detail: Self.format(self.timerTotal)), seconds: 6)
            }
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
                         : String(format: "%d:%02d", s / 60, s % 60)
    }

    // MARK: - Screen recording

    /// Record the whole screen with screencapture -v (needs Screen Recording permission).
    func startRecording() {
        guard recorder == nil else { return }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let dir = (UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"))
            .map { ($0 as NSString).expandingTildeInPath } ?? (NSHomeDirectory() + "/Desktop")
        let path = "\(dir)/Screen Recording \(fmt.string(from: Date())).mov"
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-v", path]
        // screencapture -v stops when it receives a character on stdin.
        let input = Pipe()
        p.standardInput = input
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                guard let self else { return }
                self.recorder = nil
                self.recorderInput = nil
                withAnimation(NotchView.morph) { self.recordingStart = nil }
                if FileManager.default.fileExists(atPath: path) {
                    Log.write("recording saved: \(path)")
                    self.show(Flash(symbol: "checkmark.circle.fill", color: Color(hex: "#30D158"),
                                    title: "Recording saved", detail: ""))
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } else {
                    Log.write("screen recording failed (Screen Recording permission?)")
                    self.show(Flash(symbol: "exclamationmark.triangle.fill", color: Color(hex: "#FF453A"),
                                    title: "Recording failed", detail: "Check access"), seconds: 4)
                }
            }
        }
        do {
            try p.run()
            recorder = p
            recorderInput = input
            recordPath = path
            withAnimation(NotchView.morph) { recordingStart = Date() }
            pulse()
            Log.write("recording started: \(path)")
        } catch {
            Log.write("screen recording failed to start: \(error)")
        }
    }

    func stopRecording() {
        guard let p = recorder else { return }
        recorderInput?.fileHandleForWriting.write("q\n".data(using: .utf8)!)
        // Fallback in case stdin is ignored.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { if p.isRunning { p.interrupt() } }
    }
}

// MARK: - Views

/// Idle pill content while a live activity runs.
/// Priority: HUD > alert > OpenCode permission > recording > timer > OpenCode working > music.
struct ActivityPill: View {
    let fg: Color
    /// Briefly large (burst) before shrinking to the pill.
    var big = false
    /// Cursor over the pill: a permission ask shows its buttons.
    var hovered = false
    @ObservedObject var center = ActivityCenter.shared
    @ObservedObject private var np = NowPlaying.shared
    @ObservedObject private var quran = QuranStore.shared

    private var k: CGFloat { big ? 1.55 : 1 }
    private let orange = Color(hex: "#FF9F0A")

    /// Which activity is showing. A new one replaces the old: the old content leaves quickly
    /// before the new one fades in, so two activities never overlap mid-change.
    private var kind: String {
        if center.hud != nil { return "hud" }
        if let f = center.flash { return "flash-\(f.id)" }
        if center.openCodeAttention { return "oc" }
        if center.recordingStart != nil { return "rec" }
        if center.timerActive { return "timer" }
        if center.openCodeBusy { return "oc" }
        if center.quranActive { return "quran" }
        if center.musicActive { return "music" }
        return "none"
    }

    static let swap: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.92)).animation(.easeOut(duration: 0.2).delay(0.1)),
        removal: .opacity.combined(with: .scale(scale: 0.9)).animation(.easeIn(duration: 0.08)))

    var body: some View {
        ZStack {
            content.id(kind).transition(Self.swap)
        }
        .font(.system(size: 11 * k, weight: .semibold)).monospacedDigit()
        .foregroundStyle(fg)
        .clipped()
    }

    @ViewBuilder private var content: some View {
        Group {
            if let inc = center.incomingCall {
                IncomingCallPill(call: inc, fg: fg, k: k, hovered: hovered)
            } else if let h = center.hud {
                HUDBar(fg: fg, hud: h, big: big)
            } else if let f = center.flash {
                FlashContent(flash: f, fg: fg, k: k).id(f.id)
            } else if center.openCodeAttention {
                OCPillContent(fg: fg, k: k, hovered: hovered)
            } else if let start = center.recordingStart {
                HStack(spacing: 7 * k) {
                    Circle().fill(Color.red).frame(width: 7 * k, height: 7 * k)
                    Text("Recording")
                    Spacer(minLength: 6)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text(ActivityCenter.format(ctx.date.timeIntervalSince(start))).foregroundStyle(Color.red)
                    }
                    Button { center.stopRecording() } label: {
                        Image(systemName: "stop.circle.fill").foregroundStyle(Color.red)
                    }
                    .buttonStyle(.plain)
                    .help("Stop recording")
                }
            } else if let c = center.call {
                CallPill(call: c, fg: fg, k: k, hovered: hovered)
            } else if center.timerActive {
                // Like iPhone: orange progress ring on the left, time left on the right.
                TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                    let left = center.timerLeft(at: ctx.date)
                    HStack(spacing: 7 * k) {
                        ZStack {
                            Ring(value: center.timerTotal > 0 ? left / center.timerTotal : 0, color: orange, width: 2 * k)
                            if center.timerPaused {
                                Image(systemName: "pause.fill").font(.system(size: 5.5 * k, weight: .black))
                                    .foregroundStyle(orange)
                            }
                        }
                        .frame(width: 13 * k, height: 13 * k)
                        Spacer(minLength: 6)
                        Text(ActivityCenter.format(left))
                            .font(.system(size: 12 * k, weight: .semibold)).monospacedDigit()
                            .foregroundStyle(orange)
                            .contentTransition(.numericText(countsDown: true))
                    }
                }
            } else if center.openCodeBusy {
                OCPillContent(fg: fg, k: k, hovered: hovered)
            } else if let r = quran.playing {
                QuranPill(ref: r, fg: fg, k: k, hovered: hovered)
            } else if center.musicActive {
                // Music: only when nothing else is running.
                HStack(spacing: 7 * k) {
                    Artwork(size: 15 * k)
                    Text(np.title).lineLimit(1).foregroundStyle(fg.opacity(0.75))
                        .frame(maxWidth: .infinity)
                    Equalizer(color: fg, playing: np.isPlaying).scaleEffect(k)
                }
                .id(np.title)
            }
        }
    }
}

/// Control card in the open island (timer / screen recording running).
struct ActivityCard: View {
    let fg: Color
    @ObservedObject var center = ActivityCenter.shared

    var body: some View {
        VStack(spacing: 6) {
            if let start = center.recordingStart {
                HStack(spacing: 10) {
                    Circle().fill(Color.red).frame(width: 9, height: 9)
                    VStack(alignment: .leading, spacing: 1) {
                        TimelineView(.periodic(from: .now, by: 1)) { ctx in
                            Text(ActivityCenter.format(ctx.date.timeIntervalSince(start)))
                                .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(Color.red)
                        }
                        Text("Recording screen").font(.system(size: 13, weight: .semibold)).fixedSize()
                    }
                    Spacer()
                    circleButton("stop.fill", tint: .red) { center.stopRecording() }
                }
            }
            if center.timerActive {
                // Like the iPhone timer Live Activity: pause/resume + cancel on the left, "Timer 3:35" on the right.
                HStack(spacing: 10) {
                    circleButton(center.timerPaused ? "play.fill" : "pause.fill", tint: Color(hex: "#FF9F0A")) {
                        center.timerPaused ? center.resumeTimer() : center.pauseTimer()
                    }
                    circleButton("xmark", tint: fg) { center.stopTimer() }
                    Spacer()
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("Timer").font(.system(size: 15, weight: .medium)).fixedSize()
                        TimelineView(.periodic(from: .now, by: 0.25)) { ctx in
                            Text(ActivityCenter.format(center.timerLeft(at: ctx.date)))
                                .font(.system(size: 38, weight: .regular)).monospacedDigit()
                                .lineLimit(1).fixedSize()
                                .contentTransition(.numericText(countsDown: true))
                        }
                    }
                    .foregroundStyle(Color(hex: "#FF9F0A"))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.06)))
    }

    private func circleButton(_ symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 44, height: 44)
                .background(Circle().fill(tint.opacity(0.2)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Small progress ring (e.g. battery percentage).
struct Ring: View {
    let value: Double
    let color: Color
    var width: CGFloat = 2
    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: width)
            Circle().trim(from: 0, to: value).stroke(color, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }
}

/// A short status flash (Caps Lock, Focus, charging…): the icon pops in with a bounce,
/// the title slides in, then the state on the right; colors follow the island's theme.
private struct FlashContent: View {
    let flash: ActivityCenter.Flash
    let fg: Color
    let k: CGFloat
    @State private var shown = false
    @State private var bounce = 0
    @State private var detailIcon: String?
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"

    private var bg: Color {
        let d = UserDefaults.standard
        return IslandColors.background(mode: colorMode, custom: d.string(forKey: IslandColors.customKey) ?? "",
                                       dark: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
    }
    private var tint: Color { flash.color == .primary ? fg : IslandColors.themed(flash.color, on: bg) }

    var body: some View {
        HStack(spacing: 7 * k) {
            Image(systemName: flash.symbol)
                .foregroundStyle(tint)
                .symbolEffect(.bounce, value: bounce)
                .scaleEffect(shown ? 1 : 0.4)
                .opacity(shown ? 1 : 0)
            Text(flash.title).lineLimit(1)
                .opacity(shown ? 1 : 0)
                .offset(x: shown ? 0 : -6)
            Spacer(minLength: 6)
            HStack(spacing: 7 * k) {
                if let r = flash.ring { Ring(value: r, color: tint, width: 2 * k).frame(width: 13 * k, height: 13 * k) }
                if !flash.detail.isEmpty { Text(flash.detail).foregroundStyle(tint) }
                if let s = detailIcon ?? flash.detailSymbol {
                    Image(systemName: s).foregroundStyle(tint)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            .opacity(shown ? 1 : 0)
            .offset(x: shown ? 0 : 8)
        }
        .onAppear {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.6)) { shown = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { bounce += 1 }
            // The padlock starts in the old state and snaps to the new one.
            if let from = flash.detailFrom {
                detailIcon = from
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { detailIcon = flash.detailSymbol }
                }
            }
        }
    }
}

/// On a call: the app, how long, and whether the mic is muted. A call an app reports over the
/// bridge shows just who and how long; hovered, the pill grows downward with Mute / End under
/// the name (only the buttons the app says it can do).
struct CallPill: View {
    let call: CallMonitor.Call
    let fg: Color
    let k: CGFloat
    var hovered = false
    private var green: Color { IslandColors.green }
    private let red = Color(hex: "#FF453A")
    static let hoverExtraHeight: CGFloat = 36

    /// A bridge call with at least one button: it opens on hover.
    static func hasButtons(_ call: CallMonitor.Call?) -> Bool {
        guard let b = call?.bridge else { return false }
        return b.canMute || b.canHangUp
    }

    static func width(_ call: CallMonitor.Call?, hovered: Bool) -> CGFloat {
        hovered && hasButtons(call) ? 240 : 215
    }

    var body: some View {
        let open = hovered && Self.hasButtons(call)
        VStack(alignment: .leading, spacing: 5 * k) {
            HStack(spacing: 7 * k) {
                Image(nsImage: call.icon).resizable()
                    .frame(width: (open ? 18 : 15) * k, height: (open ? 18 : 15) * k)
                Image(systemName: "waveform").foregroundStyle(green)
                    .symbolEffect(.variableColor.iterative, options: .repeating, isActive: muted != true)
                Text(call.name).lineLimit(1).foregroundStyle(fg.opacity(open ? 1 : 0.8))
                Spacer(minLength: 6)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text(ActivityCenter.format(ctx.date.timeIntervalSince(call.since))).foregroundStyle(green)
                }
                // Other calls (no buttons) keep the mute state next to the time.
                if call.bridge == nil, let m = muted {
                    Image(systemName: m ? "mic.slash.fill" : "mic.fill")
                        .foregroundStyle(m ? red : fg.opacity(0.8))
                }
            }
            if open, let b = call.bridge {
                HStack(spacing: 10 * k) {
                    if b.canMute {
                        button(b.muted ? "mic.slash.fill" : "mic.fill", b.muted ? "Unmute" : "Mute",
                               fill: b.muted ? red : fg.opacity(0.16), icon: b.muted ? .white : fg) {
                            CallMonitor.shared.toggleMute()
                        }
                    }
                    if b.canHangUp {
                        button("phone.down.fill", "End call", fill: red, icon: .white) { CallMonitor.shared.hangUp() }
                    }
                }
                .padding(.leading, 25 * k)   // under the name
                .transition(.opacity.combined(with: .move(edge: .top)).combined(with: .scale(scale: 0.9, anchor: .topLeading)))
            }
        }
        .animation(NotchView.morph, value: open)
    }

    private var muted: Bool? { CallMonitor.shared.muted }

    private func button(_ symbol: String, _ help: String, fill: Color, icon: Color,
                        _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 13 * k, weight: .bold))
                .foregroundStyle(icon)
                .frame(width: 30 * k, height: 30 * k)
                .background(Circle().fill(fill))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// A call ringing. Small: who, with a ringing phone. Hovered: it grows, with the app's call
/// kind and big Decline / Accept buttons (they press the app's own buttons).
struct IncomingCallPill: View {
    let call: CallMonitor.Incoming
    let fg: Color
    let k: CGFloat
    var hovered = false
    @State private var ring = false
    static let hoverExtraHeight: CGFloat = 24

    var body: some View {
        HStack(spacing: 8 * k) {
            Image(nsImage: call.icon).resizable().frame(width: (hovered ? 24 : 15) * k, height: (hovered ? 24 : 15) * k)
                .rotationEffect(.degrees(ring ? 8 : -8))
                .animation(.easeInOut(duration: 0.12).repeatForever(autoreverses: true), value: ring)
            VStack(alignment: .leading, spacing: 1) {
                Text(call.caller).lineLimit(1).foregroundStyle(fg)
                    .font(.system(size: (hovered ? 13 : 11) * k, weight: .semibold))
                if hovered {
                    Text(call.kind).lineLimit(1).font(.system(size: 10 * k)).foregroundStyle(fg.opacity(0.55))
                }
            }
            Spacer(minLength: 6)
            if hovered {
                if call.canDecline {
                    circle("phone.down.fill", Color(hex: "#FF453A"), help: "Decline") { CallMonitor.shared.decline() }
                }
                if call.canAnswer {
                    circle("phone.fill", IslandColors.green, help: "Accept") { CallMonitor.shared.answer() }
                }
            } else {
                Image(systemName: "phone.fill").font(.system(size: 10 * k, weight: .semibold))
                    .foregroundStyle(IslandColors.green)
                    .symbolEffect(.pulse, options: .repeating)
            }
        }
        .onAppear { ring = true }
    }

    private func circle(_ symbol: String, _ color: Color, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12 * k, weight: .bold)).foregroundStyle(.white)
                .frame(width: 30 * k, height: 30 * k)
                .background(Circle().fill(color))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Idle pill while Rynamic recites the Quran: the word being read, like a subtitle.
struct QuranPill: View {
    let ref: QuranRef
    let fg: Color
    let k: CGFloat
    var hovered = false
    @ObservedObject private var quran = QuranStore.shared

    static let width: CGFloat = 230

    private var word: String? {
        guard let i = quran.activeWord, let a = quran.ayah(ref) else { return nil }
        let words = QuranStore.words(a.teksArab)
        return i < words.count ? String(words[i]) : nil
    }

    var body: some View {
        HStack(spacing: 7 * k) {
            Image(systemName: "book.fill").font(.system(size: 10 * k, weight: .semibold)).foregroundStyle(IslandColors.quranAccent(fg: fg))
            Group {
                if let word, quran.isPlaying {
                    Text(word).font(QuranFonts.shared.font(size: 14 * k))
                        .foregroundStyle(fg)
                        .id(word + "\(quran.activeWord ?? 0)")
                        .transition(.asymmetric(insertion: .move(edge: .leading).combined(with: .opacity),
                                                removal: .move(edge: .trailing).combined(with: .opacity)))
                } else {
                    Text("\(QuranStore.name(ref.surah)) · \(ref.ayah)").foregroundStyle(fg.opacity(0.75))
                }
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .clipped()
            .animation(.easeOut(duration: 0.18), value: quran.activeWord)
            if hovered || !quran.isPlaying {
                // Hover (or paused): pause / resume and stop.
                HStack(spacing: 2) {
                    pillButton(quran.isPlaying ? "pause.fill" : "play.fill", help: quran.isPlaying ? "Pause" : "Resume") { quran.pauseResume() }
                    pillButton("stop.fill", help: "Stop reciting") { quran.stop() }
                }
            } else {
                Equalizer(color: IslandColors.quranAccent(fg: fg), playing: quran.isPlaying).scaleEffect(k)
            }
        }
    }

    private func pillButton(_ symbol: String, help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 9 * k, weight: .bold)).foregroundStyle(IslandColors.quranAccent(fg: fg))
                .frame(width: 18 * k, height: 18 * k).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

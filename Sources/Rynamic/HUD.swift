import AppKit
import AudioToolbox
import CoreAudio
import SwiftUI

/// Volume & brightness HUD in the island.
/// - Always: when volume / brightness changes, the island shows a bar.
/// - Optional ("Replace system HUD"): the volume / brightness keys are captured (event tap, needs
///   Accessibility) so the macOS HUD doesn't appear; Rynamic changes the values itself.
final class HUDMonitor {
    static let shared = HUDMonitor()

    private var device: AudioDeviceID = 0
    private var lastVolume: Float = -1
    private var lastMuted = false
    private var lastBrightness: Float = -1
    private var brightnessTimer: Timer?
    private var tap: CFMachPort?
    private var started = false
    private var volumeBlock: AudioObjectPropertyListenerBlock?

    private typealias GetBrightness = @convention(c) (UInt32, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (UInt32, Float) -> Int32
    private lazy var displayServices: UnsafeMutableRawPointer? =
        dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
    private lazy var getBrightness: GetBrightness? = displayServices.flatMap { dlsym($0, "DisplayServicesGetBrightness") }
        .map { unsafeBitCast($0, to: GetBrightness.self) }
    private lazy var setBrightnessFn: SetBrightness? = displayServices.flatMap { dlsym($0, "DisplayServicesSetBrightness") }
        .map { unsafeBitCast($0, to: SetBrightness.self) }

    private var enabled: Bool { UserDefaults.standard.bool(forKey: "hudEnabled") }

    func apply() {
        if enabled { start() } else { stop() }
        updateTap()
    }

    private func start() {
        guard !started else { return }
        started = true
        attachVolume()
        var addr = Self.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &addr, .main) { [weak self] _, _ in
            self?.attachVolume()
        }
        lastBrightness = brightness() ?? -1
        brightnessTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.pollBrightness() }
    }

    private func stop() {
        guard started else { return }
        started = false
        brightnessTimer?.invalidate()
        brightnessTimer = nil
        detachVolume()
    }

    // MARK: - Volume

    private static func addr(_ sel: AudioObjectPropertySelector,
                             _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: sel, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func defaultOutput() -> AudioDeviceID {
        var id = AudioDeviceID(0)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var a = Self.addr(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id)
        return id
    }

    private func attachVolume() {
        detachVolume()
        device = defaultOutput()
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.volumeChanged() }
        volumeBlock = block
        for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var a = Self.addr(sel, kAudioDevicePropertyScopeOutput)
            AudioObjectAddPropertyListenerBlock(device, &a, .main, block)
        }
        lastVolume = volume() ?? -1
        lastMuted = muted()
    }

    private func detachVolume() {
        guard device != 0, let block = volumeBlock else { return }
        for sel in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyMute] {
            var a = Self.addr(sel, kAudioDevicePropertyScopeOutput)
            AudioObjectRemovePropertyListenerBlock(device, &a, .main, block)
        }
        volumeBlock = nil
    }

    func volume() -> Float? {
        var v = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var a = Self.addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &v) == noErr ? v : nil
    }

    func muted() -> Bool {
        var m = UInt32(0)
        var size = UInt32(MemoryLayout<UInt32>.size)
        var a = Self.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        return AudioObjectGetPropertyData(device, &a, 0, nil, &size, &m) == noErr && m != 0
    }

    private func setVolume(_ v: Float) {
        var x = Float32(min(max(0, v), 1))
        var a = Self.addr(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
        AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<Float32>.size), &x)
        if x > 0 && muted() { setMuted(false) }
    }

    private func setMuted(_ m: Bool) {
        var x = UInt32(m ? 1 : 0)
        var a = Self.addr(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)
        AudioObjectSetPropertyData(device, &a, 0, nil, UInt32(MemoryLayout<UInt32>.size), &x)
    }

    private func volumeChanged() {
        guard let v = volume() else { return }
        let m = muted()
        defer { lastVolume = v; lastMuted = m }
        guard abs(v - lastVolume) > 0.001 || m != lastMuted else { return }
        if abs(v - lastVolume) <= 0.001 && UserDefaults.standard.bool(forKey: "laMute") { return }
        ActivityCenter.shared.showHUD(.init(kind: .volume, value: Double(v), muted: m))
    }

    // MARK: - Brightness

    func brightness() -> Float? {
        guard let get = getBrightness else { return nil }
        var b: Float = 0
        return get(CGMainDisplayID(), &b) == 0 ? b : nil
    }

    private func setBrightness(_ b: Float) {
        _ = setBrightnessFn?(CGMainDisplayID(), min(max(0, b), 1))
        pollBrightness()
    }

    /// macOS changes brightness by itself when the charger is plugged in or out:
    /// that is not the user, so no HUD for a few seconds after.
    private var quietBrightnessUntil = Date.distantPast
    func quietBrightness(for seconds: TimeInterval) {
        quietBrightnessUntil = Date().addingTimeInterval(seconds)
    }

    private func pollBrightness() {
        guard let b = brightness() else { return }
        defer { lastBrightness = b }
        guard Date() >= quietBrightnessUntil else { return }
        guard lastBrightness >= 0, abs(b - lastBrightness) > 0.004 else { return }
        ActivityCenter.shared.showHUD(.init(kind: .brightness, value: Double(b), muted: false))
    }

    // MARK: - Sliders in the island (no HUD pop-up for these changes)

    private func ensureDevice() { if !started || device == 0 { device = defaultOutput() } }

    func currentVolume() -> Float? { ensureDevice(); return volume() }
    func isMuted() -> Bool { ensureDevice(); return muted() }

    func userSetVolume(_ v: Float) {
        ensureDevice()
        lastVolume = min(max(0, v), 1)
        setVolume(v)
        lastMuted = muted()
    }

    func userToggleMute() {
        ensureDevice()
        lastMuted = !muted()
        setMuted(lastMuted)
    }

    func userSetBrightness(_ b: Float) {
        lastBrightness = min(max(0, b), 1)
        _ = setBrightnessFn?(CGMainDisplayID(), lastBrightness)
    }

    // MARK: - Replace the system HUD (event tap on media keys)

    private func updateTap() {
        let want = enabled && UserDefaults.standard.bool(forKey: "hudReplaceSystem") && AXIsProcessTrusted()
        if want && tap == nil {
            let mask = CGEventMask(1 << 14)   // NX_SYSDEFINED
            let cb: CGEventTapCallBack = { _, type, event, refcon in
                guard let refcon else { return Unmanaged.passUnretained(event) }
                let me = Unmanaged<HUDMonitor>.fromOpaque(refcon).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    if let t = me.tap { CGEvent.tapEnable(tap: t, enable: true) }
                    return Unmanaged.passUnretained(event)
                }
                return me.handle(event) ? nil : Unmanaged.passUnretained(event)
            }
            guard let t = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                            eventsOfInterest: mask, callback: cb,
                                            userInfo: Unmanaged.passUnretained(self).toOpaque()) else {
                Log.write("hud: could not create event tap"); return
            }
            CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, t, 0), .commonModes)
            CGEvent.tapEnable(tap: t, enable: true)
            tap = t
            Log.write("hud: replacing the system HUD")
        } else if !want, let t = tap {
            CGEvent.tapEnable(tap: t, enable: false)
            CFMachPortInvalidate(t)
            tap = nil
        }
    }

    /// true = key handled (the macOS HUD won't appear).
    private func handle(_ cg: CGEvent) -> Bool {
        guard let e = NSEvent(cgEvent: cg), e.subtype.rawValue == 8 else { return false }
        let code = Int((e.data1 & 0xFFFF0000) >> 16)
        let down = ((e.data1 & 0xFF00) >> 8) == 0xA
        let step: Float = 1.0 / 16
        switch code {
        case 0, 1:   // volume up / down
            if down { setVolume((volume() ?? 0) + (code == 0 ? step : -step)) }
            return true
        case 7:      // mute
            if down { setMuted(!muted()); volumeChanged() }
            return true
        case 2, 3:   // brightness up / down
            guard brightness() != nil else { return false }
            if down { setBrightness((brightness() ?? 0) + (code == 2 ? step : -step)) }
            return true
        default:
            return false
        }
    }
}

struct HUDBar: View {
    let fg: Color
    let hud: ActivityCenter.HUD
    var big = false

    private var symbol: String {
        switch hud.kind {
        case .brightness: return hud.value < 0.33 ? "sun.min.fill" : "sun.max.fill"
        case .volume:
            if hud.muted || hud.value == 0 { return "speaker.slash.fill" }
            return hud.value < 0.33 ? "speaker.wave.1.fill" : hud.value < 0.66 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
        }
    }

    var body: some View {
        let k: CGFloat = big ? 1.4 : 1
        HStack(spacing: 8 * k) {
            Image(systemName: symbol).font(.system(size: 11 * k, weight: .semibold))
                .frame(width: 16 * k)
                .contentTransition(.symbolEffect(.replace))
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(fg.opacity(0.2))
                    Capsule().fill(fg).frame(width: g.size.width * CGFloat(hud.muted ? 0 : hud.value))
                }
            }
            .frame(height: 4 * k)
            Text("\(Int((hud.muted ? 0 : hud.value) * 100))")
                .font(.system(size: 10 * k, weight: .semibold)).monospacedDigit()
                .frame(width: 22 * k, alignment: .trailing)
        }
        .foregroundStyle(fg)
        .animation(.easeOut(duration: 0.12), value: hud.value)
    }
}

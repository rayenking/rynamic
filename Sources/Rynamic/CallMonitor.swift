import AppKit
import ApplicationServices
import CoreAudio

/// Calls: an app known for calls (FaceTime, WhatsApp, Zoom, a browser on Meet, …) is using the
/// microphone. Read from CoreAudio's per-process state (macOS 14.2+, public API, no permission),
/// so it works for any of them without knowing their windows.
final class CallMonitor {
    static let shared = CallMonitor()

    struct Call: Equatable {
        let bundleID: String
        let name: String
        let icon: NSImage
        let since: Date
        /// Reported by an app over the bridge (its buttons send actions to it).
        var bridge: AppBridge.Call? = nil
        static func == (a: Call, b: Call) -> Bool { a.bundleID == b.bundleID && a.since == b.since && a.bridge == b.bridge }
    }

    /// Apps whose microphone use means a call. Prefixes, so helper processes count too
    /// (com.google.Chrome.helper, …).
    static let callApps = [
        "com.apple.FaceTime", "com.apple.TelephonyUtilities", "com.apple.mobilephone",
        "net.whatsapp.WhatsApp", "desktop.WhatsApp", "ru.keepcoder.Telegram", "org.telegram.desktop",
        "us.zoom.xos", "com.microsoft.teams", "com.microsoft.teams2", "com.tinyspeck.slackmacgap",
        "com.hnc.Discord", "com.skype.skype", "Cisco-Systems.Spark", "com.cisco.webexmeetingsapp",
        "com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "org.mozilla.firefox",
        "com.microsoft.edgemac", "com.brave.Browser", "com.operasoftware.Opera", "com.vivaldi.Vivaldi",
        "com.apple.WebKit.GPU", "com.apple.avconferenced",
    ]
    /// System processes that carry another app's call audio.
    static let shownAs = ["com.apple.WebKit.GPU": "com.apple.Safari", "com.apple.avconferenced": "com.apple.FaceTime",
                          "com.apple.TelephonyUtilities": "com.apple.FaceTime", "com.apple.mobilephone": "com.apple.FaceTime"]

    /// A call ringing in an app's own window (WhatsApp), with its Accept / Decline buttons.
    struct Incoming: Equatable {
        let bundleID: String
        let caller: String
        let kind: String
        let icon: NSImage
        let accept: AXUIElement?
        let decline: AXUIElement?
        /// Reported by an app over the bridge (Accept / Decline send actions to it).
        var bridge: AppBridge.Call? = nil
        var canAnswer: Bool { bridge?.canAnswer ?? (accept != nil) }
        var canDecline: Bool { bridge?.canDecline ?? (decline != nil) }
        static func == (a: Incoming, b: Incoming) -> Bool {
            a.bundleID == b.bundleID && a.caller == b.caller && a.bridge == b.bridge
        }
    }
    private(set) var incoming: Incoming?
    /// The hang-up button of the call in progress, when its window has one.
    private(set) var hangup: AXUIElement?
    /// The app's own mute button ("mute on" = press to mute, "mute off" = muted, press to unmute).
    private(set) var appMute: AXUIElement?
    private(set) var appMuted: Bool?

    private var timer: Timer?
    private var activeSince: [String: Date] = [:]
    private var lastSeen: [String: Date] = [:]
    private(set) var call: Call?

    func start() {
        guard timer == nil else { return }
        watchLists()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.poll() }
    }

    // MARK: - What to look at (asking every app and audio process who it is each second is slow)

    /// Running apps whose call window we know, kept up to date by launch / quit notifications.
    private var windowProcesses: [NSRunningApplication] = []
    /// CoreAudio processes of call apps -> the app they stand for. nil: read the list again.
    private var micProcesses: [AudioObjectID: String]?
    private var micListRead = Date.distantPast
    /// A new process may not have its bundle id at once: keep reading for a few seconds.
    private var micSettleUntil = Date.distantPast

    private func watchLists() {
        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard let b = app?.bundleIdentifier, Self.windowApps.contains(b) else { return }
                self?.readWindowProcesses()
            }
        }
        readWindowProcesses()
        guard #available(macOS 14.2, *) else { return }
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &a, .main) { [weak self] _, _ in
            self?.micProcesses = nil
            self?.micSettleUntil = Date().addingTimeInterval(4)
        }
    }

    private func readWindowProcesses() {
        windowProcesses = Self.windowApps.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0) }
            .filter { !$0.isTerminated }
    }

    func poll() {
        guard #available(macOS 14.2, *) else { return }
        let now = Date()
        let using = UserDefaults.standard.bool(forKey: "laCall") ? callAppsUsingMic() : []
        for b in using {
            if activeSince[b] == nil {
                activeSince[b] = now
                Log.write("call: mic in use by \(b)")
            }
            lastSeen[b] = now
        }
        // Gone for 3 s (not a blip between audio units): over.
        for (b, seen) in lastSeen where now.timeIntervalSince(seen) > 3 {
            lastSeen[b] = nil; activeSince[b] = nil
            Log.write("call: mic released by \(b)")
        }
        // Count it as a call after 2 s of steady use (a dictation blip or a sound check isn't one).
        let current = activeSince.filter { now.timeIntervalSince($0.value) >= 2 }.min { $0.value < $1.value }
        var next: Call?
        if let (b, since) = current {
            if let c = call, c.bundleID == b { next = c }
            else {
                let app = Self.app(for: b)
                next = Call(bundleID: b, name: app.name, icon: app.icon, since: since)
            }
        }
        let scan = UserDefaults.standard.bool(forKey: "laCall") ? scanCallWindows() : CallScan()
        var ring = scan.incoming
        // Calls an app reports over the bridge win: they come with real state and buttons.
        // The app's own audio (a web view's, which CoreAudio reports as WebKit / Safari) is the
        // same call, so it doesn't get a second pill, also for a few seconds after it ends.
        let bridge = AppBridge.shared
        let bridgedApps = bridge.connectedBundleIDs
        if let n = next, bridgedApps.contains(n.bundleID)
            || (n.bundleID == "com.apple.Safari" && !bridgedApps.isEmpty
                && (!bridge.calls.isEmpty || now.timeIntervalSince(bridge.lastCallEnded ?? .distantPast) < 5)) {
            next = nil
        }
        if let b = bridge.calls.last {
            let (_, appIcon) = AppInfo.lookup(b.bundleID)
            let name = bridge.clients.first { $0.id == b.ref.client }?.app ?? b.bundleID
            if b.state == "incoming" {
                ring = Incoming(bundleID: b.bundleID, caller: b.caller.isEmpty ? name : b.caller,
                                kind: "\(name) \(b.kind) call", icon: b.icon ?? appIcon, accept: nil, decline: nil, bridge: b)
            } else {
                ring = nil
                next = Call(bundleID: b.bundleID, name: b.caller.isEmpty ? name : b.caller, icon: b.icon ?? appIcon,
                            since: b.since, bridge: b)
            }
        }
        let hadHangup = hangup != nil, wasMuted = appMuted
        hangup = scan.hangup
        appMute = scan.mute
        appMuted = scan.muted
        if next != call || ring != incoming || hadHangup != (scan.hangup != nil) || wasMuted != appMuted {
            if ring != incoming {
                if let r = ring { Log.write("call: incoming \(r.kind) in \(r.bundleID)") }
                else if incoming != nil { Log.write("call: stopped ringing") }
            }
            call = next
            incoming = ring
            ActivityCenter.shared.callChanged()
        }
        probeIncomingUI()
    }

    // MARK: - Call windows (Accessibility)

    /// Apps whose call window we know (mapped from a real call): WhatsApp's has
    /// CallUI_AcceptButton / CallUI_DeclineButton.
    private static let windowApps = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]

    struct CallScan {
        var incoming: Incoming?
        var hangup: AXUIElement?
        var mute: AXUIElement?
        var muted: Bool?
    }

    private func scanCallWindows() -> CallScan {
        guard !windowProcesses.isEmpty, AXIsProcessTrusted() else { return CallScan() }
        for app in windowProcesses {
            guard let b = app.bundleIdentifier else { continue }
            let el = AXUIElementCreateApplication(app.processIdentifier)
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &v) == .success,
                  let windows = v as? [AXUIElement] else { continue }
            for w in windows {
                // The main window is just "WhatsApp"; a call has its own ("Name - WhatsApp voice call").
                let title = Self.str(w, kAXTitleAttribute).replacingOccurrences(of: "\u{200E}", with: "")
                guard title != "WhatsApp", !title.isEmpty else { continue }
                var accept: AXUIElement?, decline: AXUIElement?, texts: [String] = []
                var mute: AXUIElement?, muted: Bool?
                Self.find(w, depth: 0, accept: &accept, decline: &decline, mute: &mute, muted: &muted, texts: &texts)
                let clean = texts.map { $0.replacingOccurrences(of: "\u{200E}", with: "") }
                    .filter { !["Accept", "Decline"].contains($0) }
                if let accept {
                    let caller = clean.first ?? title.components(separatedBy: " - ").first ?? "Unknown"
                    let kind = clean.count > 1 ? clean[1] : "WhatsApp call"
                    return CallScan(incoming: Incoming(bundleID: b, caller: caller, kind: kind,
                                                       icon: NSWorkspace.shared.icon(forFile: app.bundleURL?.path ?? ""),
                                                       accept: accept, decline: decline))
                }
                if decline != nil || mute != nil { return CallScan(hangup: decline, mute: mute, muted: muted) }
            }
        }
        return CallScan()
    }

    private static func find(_ el: AXUIElement, depth: Int, accept: inout AXUIElement?, decline: inout AXUIElement?,
                             mute: inout AXUIElement?, muted: inout Bool?, texts: inout [String]) {
        guard depth < 10 else { return }
        let role = str(el, kAXRoleAttribute)
        let id = str(el, "AXIdentifier")
        let desc = str(el, kAXDescriptionAttribute).lowercased()
        if role == kAXButtonRole as String {
            let d = desc.replacingOccurrences(of: "\u{200E}", with: "")
            if id == "CallUI_AcceptButton" || d.contains("accept call") { accept = el }
            else if id == "CallUI_DeclineButton" || id.contains("EndCall") || d.contains("hang up") || d.contains("end call")
                        || d == "leave call" {
                decline = el
            } else if d == "mute on" || d == "mute off" || d == "mute" || d == "unmute" {
                mute = el
                muted = d == "mute off" || d == "unmute"
            }
        } else if role == kAXStaticTextRole as String {
            let d = str(el, kAXDescriptionAttribute)
            let t = d.isEmpty ? str(el, kAXValueAttribute) : d
            if !t.isEmpty { texts.append(t) }
        }
        var c: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &c) == .success, let kids = c as? [AXUIElement] {
            for k in kids { find(k, depth: depth + 1, accept: &accept, decline: &decline, mute: &mute, muted: &muted, texts: &texts) }
        }
    }

    func answer() {
        guard let i = incoming else { return }
        if let b = i.bridge { Self.bringForward(b.bundleID); AppBridge.shared.perform("answer", b.ref); return }
        guard let accept = i.accept else { return }
        AXUIElementPerformAction(accept, kAXPressAction as CFString)
        Log.write("call: accepted from the island")
        poll()
    }

    func decline() {
        if let b = incoming?.bridge { Self.bringForward(b.bundleID); AppBridge.shared.perform("decline", b.ref); return }
        if let d = incoming?.decline { AXUIElementPerformAction(d, kAXPressAction as CFString); Log.write("call: declined from the island") }
        poll()
    }

    /// Answering or declining from the island opens the app, like a native call notification
    /// does (macOS switches to its Space). A web-based app also needs its page visible to
    /// start the call's microphone.
    private static func bringForward(_ bundleID: String) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: cfg)
    }

    /// Muted, from the call app when it says, else from the mic device. nil: can't tell / can't mute.
    var muted: Bool? {
        if let b = call?.bridge { return b.muted }
        return appMute != nil ? (appMuted ?? false) : micMuted
    }

    /// End / mute a call an app reports over the bridge (only when it said it can).
    func hangUp() {
        guard let b = call?.bridge, b.canHangUp else { return }
        AppBridge.shared.perform("hangup", b.ref)
    }

    func toggleMute() {
        guard let b = call?.bridge, b.canMute else { return }
        AppBridge.shared.perform(b.muted ? "unmute" : "mute", b.ref)
    }

    // MARK: - CoreAudio processes

    @available(macOS 14.2, *)
    private func callAppsUsingMic() -> Set<String> {
        // Read again when the list changed, and once a minute in case a change was missed.
        let now = Date()
        if micProcesses == nil || now < micSettleUntil || now.timeIntervalSince(micListRead) > 60 {
            var list: [AudioObjectID: String] = [:]
            for obj in Self.processObjects() {
                guard let b = Self.bundleID(obj),
                      let base = Self.callApps.first(where: { b == $0 || b.hasPrefix($0 + ".") }) else { continue }
                // Safari's audio runs in WebKit's GPU process, FaceTime's in avconferenced: report the app.
                list[obj] = Self.shownAs[base] ?? base
            }
            micProcesses = list
            micListRead = now
        }
        return Set((micProcesses ?? [:]).filter { Self.isRunningInput($0.key) }.values)
    }

    @available(macOS 14.2, *)
    private static func processObjects() -> [AudioObjectID] {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size) == noErr, size > 0
        else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    @available(macOS 14.2, *)
    private static func isRunningInput(_ obj: AudioObjectID) -> Bool {
        var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyIsRunningInput,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr && v != 0
    }

    @available(macOS 14.2, *)
    private static func bundleID(_ obj: AudioObjectID) -> String? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioProcessPropertyBundleID,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var v: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(obj, &a, 0, nil, &size, &v) == noErr, let s = v?.takeRetainedValue() else { return nil }
        let str = s as String
        return str.isEmpty ? nil : str
    }

    private static func app(for bundleID: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            return (name, NSWorkspace.shared.icon(forFile: url.path))
        }
        return (bundleID.split(separator: ".").last.map(String.init) ?? "Call",
                NSImage(systemSymbolName: "phone.fill", accessibilityDescription: nil) ?? NSImage())
    }

    // MARK: - Microphone mute (the default input device)

    private static func defaultInput() -> AudioObjectID? {
        var a = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                           mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var id = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &a, 0, nil, &size, &id) == noErr, id != 0
        else { return nil }
        return id
    }

    private static var muteAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyMute,
                                                                mScope: kAudioDevicePropertyScopeInput,
                                                                mElement: kAudioObjectPropertyElementMain)

    /// nil: the microphone can't be muted from here (no mute control on the device).
    var micMuted: Bool? {
        guard let dev = Self.defaultInput(), AudioObjectHasProperty(dev, &Self.muteAddress) else { return nil }
        var v: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(dev, &Self.muteAddress, 0, nil, &size, &v) == noErr ? v != 0 : nil
    }

    // MARK: - Incoming call UI (temporary: map it from a real call before building on it)

    /// Windows of call apps already logged (so each is dumped once).
    private var loggedWindows: Set<String> = []
    private static let probeApps = ["com.apple.FaceTime", "com.apple.TelephonyUtilities", "net.whatsapp.WhatsApp",
                                    "desktop.WhatsApp", "ru.keepcoder.Telegram", "us.zoom.xos"]

    /// Log the structure of new windows of call apps (roles, buttons), to learn what an incoming
    /// call looks like. Only while "callProbe" is on.
    private func probeIncomingUI() {
        guard UserDefaults.standard.bool(forKey: "callProbe"), AXIsProcessTrusted() else { return }
        for app in NSWorkspace.shared.runningApplications {
            guard let b = app.bundleIdentifier, Self.probeApps.contains(b) || b.contains("callservices") || b.contains("Telephony")
            else { continue }
            let el = AXUIElementCreateApplication(app.processIdentifier)
            var v: CFTypeRef?
            guard AXUIElementCopyAttributeValue(el, kAXWindowsAttribute as CFString, &v) == .success,
                  let windows = v as? [AXUIElement] else { continue }
            for w in windows {
                let title = Self.str(w, kAXTitleAttribute)
                let sub = Self.str(w, kAXSubroleAttribute)
                // Log again when its buttons change (ringing -> in call, mute on / off).
                let key = "\(b)|\(title)|\(sub)|" + Self.buttonSignature(w, depth: 0)
                guard !loggedWindows.contains(key) else { continue }
                loggedWindows.insert(key)
                Log.write("call-probe: window app=\(b) subrole=\(sub) title=\(title.count) chars\n" + Self.dump(w, depth: 0))
            }
        }
        if loggedWindows.count > 200 { loggedWindows.removeAll() }
    }

    /// Ids, descriptions and values of a window's buttons: changes when its state does.
    static func buttonSignature(_ el: AXUIElement, depth: Int) -> String {
        guard depth < 10 else { return "" }
        var s = ""
        if str(el, kAXRoleAttribute) == kAXButtonRole as String || str(el, kAXRoleAttribute) == kAXCheckBoxRole as String {
            s += str(el, "AXIdentifier") + ":" + str(el, kAXDescriptionAttribute) + ":"
            var v: CFTypeRef?
            if AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &v) == .success { s += "\(v!)" }
            s += ";"
        }
        var c: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &c) == .success, let kids = c as? [AXUIElement] {
            for k in kids { s += buttonSignature(k, depth: depth + 1) }
        }
        return s
    }

    static func str(_ el: AXUIElement, _ a: String) -> String {
        var v: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, a as CFString, &v) == .success else { return "" }
        return (v as? String) ?? ""
    }

    /// Roles, subroles, identifiers, button titles and actions of an AX tree (button labels shortened, other texts only as lengths).
    static func dump(_ el: AXUIElement, depth: Int) -> String {
        guard depth < 9 else { return "" }
        let role = str(el, kAXRoleAttribute), sub = str(el, kAXSubroleAttribute)
        let id = str(el, "AXIdentifier"), title = str(el, kAXTitleAttribute)
        let desc = str(el, kAXDescriptionAttribute)
        var rawVal: CFTypeRef?
        let val = AXUIElementCopyAttributeValue(el, kAXValueAttribute as CFString, &rawVal) == .success ? "\(rawVal!)" : ""
        var acts: CFArray?
        AXUIElementCopyActionNames(el, &acts)
        let actions = ((acts as? [String]) ?? []).map { $0.components(separatedBy: "\n").first ?? $0 }
        var s = String(repeating: "  ", count: depth) + "\(role) [\(sub)]"
        if !id.isEmpty { s += " id=\(id)" }
        let isButton = role == kAXButtonRole as String || role == kAXCheckBoxRole as String
        for (k, x) in [("t", title), ("d", desc), ("v", val)] where !x.isEmpty {
            s += isButton ? " \(k)=\(x.prefix(30))" : " \(k)=(\(x.count) chars)"
        }
        if !actions.isEmpty && actions != ["AXShowMenu"] { s += " actions=\(actions)" }
        s += "\n"
        var c: CFTypeRef?
        if AXUIElementCopyAttributeValue(el, kAXChildrenAttribute as CFString, &c) == .success, let kids = c as? [AXUIElement] {
            for k in kids.prefix(30) { s += dump(k, depth: depth + 1) }
        }
        return s
    }
}

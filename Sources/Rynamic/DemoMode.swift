import AppKit

/// Demo mode for README screenshots: `open -a Rynamic --args --demo`.
/// Real notifications are ignored and the island is driven by distributed notifications
/// named "dev.rynamic.demo" whose object is a command, e.g.:
///
///     osascript -l JavaScript -e 'ObjC.import("Foundation");
///       $.NSDistributedNotificationCenter.defaultCenter
///         .postNotificationNameObjectUserInfoDeliverImmediately("dev.rynamic.demo", "open:home", $(), true)'
///
/// Commands: update:<available|downloading|ready|failed|off|check|install>, seed, backdrop:on|off, record:<path>:<seconds>:<width>:<height>, notify, detail, open:<tab>, close, ocform[:off], timer:<seconds>, stoptimer, charging, flash:<kind>, volume, files:<kind>, look:<name>, codelook:<bar|prompt>, song[:off],
/// shoot:<path> (captures the island window; needs Screen Recording).
enum DemoMode {
    static let isOn = CommandLine.arguments.contains("--demo")
    private static var observer: NSObjectProtocol?

    static func start(model: NotchModel) {
        guard isOn else { return }
        Log.write("demo mode on")
        observer = DistributedNotificationCenter.default().addObserver(
            forName: .init("dev.rynamic.demo"), object: nil, queue: .main) { n in
            guard let cmd = n.object as? String else { return }
            run(cmd, model: model)
        }
    }

    private static let samples: [(String, String, String)] = [
        ("com.apple.MobileSMS", "Alex", "Lunch at 12? I found a new ramen place 🍜"),
        ("com.apple.mail", "Design Weekly", "Issue #42: Small details that make interfaces feel alive"),
        ("com.apple.iCal", "Standup", "Starts in 5 minutes · Room 3"),
        ("com.apple.reminders", "Reminder", "Water the plants 🌱"),
    ]

    private static func item(_ i: Int, offset: TimeInterval = 0) -> NotifItem {
        let (bundle, title, body) = samples[i % samples.count]
        let (name, icon) = AppInfo.lookup(bundle)
        return NotifItem(id: Int64(Date().timeIntervalSince1970 * 1000) + Int64(i), bundleID: bundle,
                         appName: name, icon: icon, title: title, subtitle: "", body: body,
                         date: Date().addingTimeInterval(-offset))
    }

    /// A plain dark window behind the island (covers the menu bar and other apps) for clean recordings.
    private static var backdrop: NSWindow?

    private static func setBackdrop(_ on: Bool, key: Bool = false) {
        backdrop?.orderOut(nil)
        backdrop = nil
        guard on, let screen = NSScreen.main,
              let panel = NSApp.windows.first(where: { $0 is NotchPanel }) else { return }
        let f = screen.frame
        let w = NSWindow(contentRect: NSRect(x: f.minX, y: f.maxY - 700, width: f.width, height: 700),
                         styleMask: .borderless, backing: .buffered, defer: false)
        w.level = NSWindow.Level(rawValue: panel.level.rawValue - 1)
        w.ignoresMouseEvents = true
        w.collectionBehavior = [.canJoinAllSpaces, .stationary]
        let g = CAGradientLayer()
        g.colors = key ? [NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1).cgColor, NSColor(srgbRed: 1, green: 0, blue: 1, alpha: 1).cgColor]
            : [NSColor(calibratedRed: 0.07, green: 0.07, blue: 0.11, alpha: 1).cgColor,
               NSColor(calibratedRed: 0.13, green: 0.12, blue: 0.22, alpha: 1).cgColor]
        g.startPoint = CGPoint(x: 0.5, y: 1)
        g.endPoint = CGPoint(x: 0.5, y: 0)
        let v = NSView()
        v.wantsLayer = true
        v.layer = g
        w.contentView = v
        w.orderFrontRegardless()
        backdrop = w
    }

    /// files:<ask|asks|wait|send|lost|done|got|failed|devices|off>
    private static func demoFiles(_ what: String) {
        let pc = RynlinkDevice(key: String(repeating: "0a", count: 32), name: "Alex PC", platform: "windows")
        let mac = RynlinkDevice(key: String(repeating: "0b", count: 32), name: "Studio Mac", platform: "macos")
        let many = ["beach.jpg", "sunset.jpg", "notes.txt", "trip.mov", "map.pdf", "list.md", "song.m4a"]
        func t(_ incoming: Bool, _ names: [String], _ total: Int64, _ share: Double, _ phase: Rynlink.Transfer.Phase, note: String? = nil) -> Rynlink.Transfer {
            .init(id: what, peer: pc, incoming: incoming, names: names, total: total, moved: Int64(Double(total) * share), phase: phase, note: note)
        }
        let transfer: Rynlink.Transfer?
        switch what {
        case "ask": transfer = t(true, ["holiday-plan.pdf"], 2_482_133, 0, .asking)
        case "asks": transfer = t(true, many, 184_000_000, 0, .asking)
        case "wait": transfer = t(false, ["holiday-plan.pdf"], 2_482_133, 0, .waiting)
        case "send": transfer = t(false, many, 184_000_000, 0.43, .moving)
        case "lost": transfer = t(false, many, 184_000_000, 0.43, .reconnecting)
        case "done": transfer = t(false, many, 184_000_000, 1, .done, note: "Photos was left out: folders can't be sent yet.")
        case "got": transfer = t(true, ["holiday-plan.pdf"], 2_482_133, 1, .done)
        case "failed": transfer = t(false, ["holiday-plan.pdf"], 2_482_133, 0, .failed("Couldn't reach Alex PC. Is it on and on the same network?"))
        default: transfer = nil
        }
        Rynlink.shared.demo(devices: what == "off" ? [] : [pc, mac], transfer: transfer,
                            nearby: [.init(id: pc.id, name: pc.name, platform: "windows", version: "1", endpoint: .hostPort(host: "192.168.1.30", port: 47610))])
    }

    private static func run(_ cmd: String, model: NotchModel) {
        Log.write("demo: \(cmd)")
        let parts = cmd.split(separator: ":").map(String.init)
        switch parts.first ?? "" {
        case "seed":
            model.clearHistory()
            model.history = (0..<samples.count).map { item($0, offset: Double($0) * 240) }
        case "stack":
            // Three more messages from the first sample sender (a notification stack).
            let more = ["On my way 🚶", "Got us a table", "Where are you?"].enumerated().map { i, body in
                NotifItem(id: Int64(Date().timeIntervalSince1970 * 1000) + 100 + Int64(i), bundleID: samples[0].0,
                          appName: AppInfo.lookup(samples[0].0).0, icon: AppInfo.lookup(samples[0].0).1,
                          title: samples[0].1, subtitle: "", body: body, date: Date().addingTimeInterval(Double(-30 * i)))
            }
            model.history.insert(contentsOf: more, at: 0)
        case "notify":
            model.mode = .idle
            model.enqueue([item(0)])
            model.history = Array(model.history.dropFirst())   // keep the seeded list unchanged
        case "detail":
            model.tapIsland()
        case "open":
            let tab: IslandPage = switch parts.dropFirst().first ?? "" {
            case "home": .home
            case "shelf": .shelf
            case "calendar": .calendar
            case "mirror": .mirror
            case "menu": .menu
            case "code": .code
            case "settings": .settings
            default: .notifs
            }
            model.mode = .history
            model.tab = tab
            model.hovering = true
        case "close":
            model.hovering = false
            model.collapse()
            if model.mode != .idle { model.dismiss() }
        case "timer":
            ActivityCenter.shared.startTimer(Double(parts.dropFirst().first ?? "") ?? 300)
        case "stoptimer":
            ActivityCenter.shared.stopTimer()
        case "charging":
            ActivityCenter.shared.show(.battery(.charging, percent: 82), seconds: 6)
        case "flash":
            // flash:full|unplugged|low|lowpower|caps|device|timer|unlock
            let f: ActivityCenter.Flash = switch parts.dropFirst().first ?? "" {
            case "full": .battery(.full, percent: 100)
            case "unplugged": .battery(.unplugged, percent: 82)
            case "low": .battery(.low, percent: 10)
            case "lowpower": .lowPower(true)
            case "caps": .init(symbol: "capslock.fill", color: .init(hex: "#30D158"), title: "Caps Lock", detail: "",
                               detailSymbol: "lock.fill", detailFrom: "lock.open.fill")
            case "device": .init(symbol: "airpods", color: .init(hex: "#0A84FF"), title: "AirPods", detail: "Connected")
            case "timer": .init(symbol: "timer", color: .init(hex: "#FF9F0A"), title: "Timer done", detail: "5:00", motion: .beat)
            case "unlock": .init(symbol: "lock.open.fill", color: .primary, title: "Unlocked", detail: "")
            default: .battery(.charging, percent: 82)
            }
            ActivityCenter.shared.show(f, seconds: 3.4)
        case "look":
            UserDefaults.standard.set(parts.count > 1 ? parts[1] : IslandLook.standard.rawValue, forKey: IslandLook.key)
        case "update":
            Updater.shared.demo(parts.count > 1 ? parts[1] : "off")
        case "files":
            demoFiles(parts.count > 1 ? parts[1] : "off")
        case "codelook":
            UserDefaults.standard.set(parts.count > 1 ? parts[1] : CodeLook.standard.rawValue, forKey: CodeLook.key)
        case "song":
            NowPlaying.shared.demoSong(parts.count < 2 || parts[1] != "off")
        case "volume":
            ActivityCenter.shared.showHUD(.init(kind: .volume, value: 0.6, muted: false))
        case "backdrop":
            // backdrop:on (dark), backdrop:key (solid magenta, to key out for compositing), backdrop:off
            let arg = parts.dropFirst().first ?? "off"
            setBackdrop(arg != "off", key: arg == "key")
        case "record":
            // record:<path>:<seconds>:<width>:<height> -> screen video of the top center.
            guard parts.count >= 5, let secs = Int(parts[2]), let w = Double(parts[3]), let h = Double(parts[4]),
                  let screen = NSScreen.main else { return }
            let x = (screen.frame.width - w) / 2
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-v", "-V", "\(secs)", "-R", "\(Int(x)),0,\(Int(w)),\(Int(h))", parts[1]]
            try? p.run()
        case "ocbusy":
            // ocbusy:<label> (spaces as _), ocbusy:off
            let label = parts.dropFirst().joined(separator: ":").replacingOccurrences(of: "_", with: " ")
            OpenCodeClient.shared.demoBusy(label == "off" ? nil : label)
        case "peek":
            model.enqueue([item(0)])
        case "ocdraft":
            OpenCodeClient.shared.draft = parts.dropFirst().joined(separator: ":")
        case "ocmd":
            OpenCodeClient.shared.demoTranscript()
        case "codesize":
            // codesize:<width>:<height>
            if parts.count >= 3, let w = Double(parts[1]), let h = Double(parts[2]) {
                UserDefaults.standard.set(w, forKey: "codeWidth"); UserDefaults.standard.set(h, forKey: "codeHeight")
            }
        case "models":
            OpenCodeClient.shared.picker = .model
        case "theme":
            UserDefaults.standard.set(parts.count > 1 ? parts[1] : "rynamic", forKey: "codeTheme")
        case "ocfolder":
            DispatchQueue.main.async { OpenCodeClient.shared.chooseProject() }
        case "spage":
            UserDefaults.standard.set(parts.count > 1 ? parts[1] : "style", forKey: "islandSettingsPage")
        case "ocsetup":
            // ocsetup:missing|stopped|off|<percent>
            OpenCodeSetup.shared.demo(parts.count > 1 ? parts[1] : "off")
        case "ocsample":
            UserDefaults.standard.set(true, forKey: "tabCode")
            OpenCodeClient.shared.demoSample()
        case "ocrun":
            OpenCodeClient.shared.demoRun()
        case "ocnew":
            OpenCodeClient.shared.startDraft()
        case "ocpick":
            // ocpick:project|session|context|off
            let k: OpenCodeClient.PickerKind? = ["project": .project, "session": .session, "context": .context,
                                                 "model": .model, "agent": .agent, "theme": .theme][parts.count > 1 ? parts[1] : ""]
            if k == .context { OpenCodeClient.shared.loadContext() }
            OpenCodeClient.shared.picker = k
        case "ocform":
            OpenCodeClient.shared.demoForm(parts.count > 1 && parts[1] == "off")
        case "shoot":
            // Only the island's own window, with a transparent background.
            guard parts.count >= 2, let win = NSApp.windows.first(where: { $0 is NotchPanel }) else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
            p.arguments = ["-x", "-o", "-l", "\(win.windowNumber)", parts[1]]
            try? p.run()
        default:
            break
        }
    }
}

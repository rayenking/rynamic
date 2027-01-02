import AppKit
import Combine
import SwiftUI

enum IslandMode: Equatable {
    case idle      // idle pill
    case compact   // new notification (compact)
    case detail    // notification opened: full text + Open/Reply/Close buttons
    case history   // idle pill clicked: tabs (history, home, ...)
}

enum IslandPage: Equatable, CaseIterable {
    case home, notifs, shelf, calendar, mirror, code, menu, settings

    /// Settings key that shows / hides this tab's icon (Settings is always shown).
    var defaultsKey: String? {
        switch self {
        case .home: return "tabHome"
        case .notifs: return "tabNotifs"
        case .shelf: return "tabShelf"
        case .calendar: return "homeCalendar"
        case .mirror: return "homeMirror"
        case .code: return "tabCode"
        case .menu: return "tabMenu"
        case .settings: return nil
        }
    }

    var isShown: Bool { defaultsKey.map { UserDefaults.standard.bool(forKey: $0) } ?? true }
}

final class NotchModel: ObservableObject {
    @Published var tab: IslandPage = .notifs
    @Published var current: NotifItem?
    @Published var mode: IslandMode = .idle {
        didSet {
            guard mode == .idle, homePage != nil else { return }
            // After the island has shrunk, so the page doesn't change on its way out.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                if self?.mode == .idle { self?.homePage = nil }
            }
        }
    }
    /// Picked with Home's dots; forgotten when the island closes.
    @Published var homePage: HomePage?
    /// Home shows one of these ("homeCard": music while something plays, otherwise the verse).
    var shownHomePage: HomePage {
        let timer = ActivityCenter.shared.timerActive && IslandLook.current != .classic
        if let p = homePage, p != .timer || timer, p != .quran || QuranStore.isOn { return p }
        if timer { return .timer }
        guard QuranStore.isOn else { return .music }
        switch UserDefaults.standard.string(forKey: "homeCard") {
        case "music": return .music
        case "quran": return .quran
        default: return NowPlaying.shared.hasTrack ? .music : .quran
        }
    }
    @Published var history: [NotifItem] = []
    @Published var replying = false
    @Published var replyText = ""
    @Published var replyStatus: String?
    @Published var sending = false
    @Published var notchSize = CGSize(width: 200, height: 32)
    @Published var hasNotch = true
    /// A notification that arrived while the island was open: shown as a small row on top
    /// instead of taking over what the user is doing.
    @Published var peek: NotifItem?
    private var peekWork: DispatchWorkItem?
    @Published var isFullscreen = false
    /// In fullscreen: the menu bar slid down (cursor at the top) -> show the island with it.
    @Published var menuBarRevealed = false
    /// How far the menu bar is from its place while it slides (0 = fully down, negative = above).
    @Published var menuBarOffset: CGFloat = 0
    /// The Code tab is being resized (keep taking mouse events even if the cursor slips out).
    var resizing = false

    var expanded: Bool { mode != .idle }

    private var queue: [NotifItem] = []
    private var pruneTimer: Timer?

    init() {
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in self?.pruneHistory() }
    }

    /// The user removed a notification (swipe, ×): bridge apps are told it was dismissed.
    func removeFromHistory(_ id: Int64) {
        if let ref = history.first(where: { $0.id == id })?.bridge { AppBridge.shared.perform("dismiss", ref) }
        history.removeAll { $0.id == id }
    }

    func clearHistory() {
        for ref in history.compactMap(\.bridge) { AppBridge.shared.perform("dismiss", ref) }
        history.removeAll()
    }

    // MARK: - App bridge

    /// A notification from the app bridge. One with the same id replaces the old one (its
    /// chat's stack): in the history, the queue, and on screen if it is showing.
    func upsertBridge(_ item: NotifItem) {
        guard let ref = item.bridge else { return }
        history.removeAll { $0.bridge == ref }
        queue.removeAll { $0.bridge == ref }
        // While this app's call is ringing, the call pill has the island: its notifications
        // (often the app's own "Incoming call" one) only go to the history.
        if AppBridge.shared.calls.contains(where: { $0.ref.client == ref.client && $0.state == "incoming" }) {
            history.insert(item, at: 0)
            if history.count > 20 { history.removeLast(history.count - 20) }
            return
        }
        if current?.bridge == ref && (mode == .compact || mode == .detail) {
            history.insert(item, at: 0)
            withAnimation(NotchView.morph) { current = item }
            if mode == .compact { scheduleHide() }
            return
        }
        enqueue([item])   // while the island is open this replaces the peek row too
    }

    /// A call is ringing from a bridge app: a notification from that app on screen (often the
    /// app's own "Incoming call" one) makes way so the call pill with its buttons shows.
    func makeRoomForCall(client: Int) {
        if let c = current, c.bridge?.client == client, mode == .compact { dismiss() }
        if peek?.bridge?.client == client { clearPeek() }
    }

    /// The app took a notification back (e.g. the chat was read elsewhere): it goes away
    /// everywhere without telling the app anything.
    func retractBridge(_ ref: BridgeRef) {
        history.removeAll { $0.bridge == ref }
        queue.removeAll { $0.bridge == ref }
        if peek?.bridge == ref { clearPeek() }
        if current?.bridge == ref && (mode == .compact || mode == .detail) && !replying { dismiss() }
    }

    /// A captured icon arrived for an app that isn't on this Mac: use it in the island.
    func updateIcon(appName: String, _ icon: NSImage) {
        for i in history.indices where history[i].bundleID == "unknown" && history[i].appName == appName {
            history[i].icon = icon
        }
        if current?.bundleID == "unknown", current?.appName == appName { current?.icon = icon }
        if peek?.bundleID == "unknown", peek?.appName == appName { peek?.icon = icon }
    }

    /// Remove notifications older than the limit in Settings (0 = keep).
    private func pruneHistory() {
        let minutes = UserDefaults.standard.integer(forKey: "historyMinutes")
        guard minutes > 0 else { return }
        let cutoff = Date().addingTimeInterval(-Double(minutes) * 60)
        if history.contains(where: { $0.date < cutoff }) { history.removeAll { $0.date < cutoff } }
    }
    private var hideWork: DispatchWorkItem?
    var hovering = false {
        didSet {
            hovering ? hideWork?.cancel() : scheduleHide()
            if hoverIdle != hovering { hoverIdle = hovering }
        }
    }
    /// The cursor is over the island: the idle pill grows a little and shows more (Settings -> Idle).
    @Published var hoverIdle = false

    private var d: UserDefaults { .standard }

    var displaySeconds: Double {
        let v = d.double(forKey: "displaySeconds")
        return v > 0 ? v : 5
    }

    /// In fullscreen + "hide" on + notifications in fullscreen off -> skip the notification.
    var blockNotifs: Bool {
        isFullscreen && d.bool(forKey: "hideInFullscreen") && !d.bool(forKey: "notifInFullscreen")
    }

    /// Whether the island is visible (used by the view and for mouse hit testing).
    var visible: Bool {
        let fsHide = isFullscreen && d.bool(forKey: "hideInFullscreen") && !menuBarRevealed
        if expanded { return !fsHide || d.bool(forKey: "notifInFullscreen") }
        // A call (ringing or in progress) is as important as a notification: it shows in
        // fullscreen too, so it can be answered or ended without leaving the app. So does
        // somebody asking to send files.
        let a = ActivityCenter.shared
        if fsHide && d.bool(forKey: "notifInFullscreen") && (a.incomingCall != nil || a.call != nil || a.transfer?.phase == .asking) { return true }
        return (hasNotch || d.bool(forKey: "showIdleIsland") || ActivityCenter.shared.hasActivity) && !fsHide
    }

    /// In fullscreen the idle island belongs to the menu bar: it slides in and out with it.
    /// An open island, or a call that shows without the menu bar, stays in place.
    var slideOffset: CGFloat {
        guard isFullscreen, !expanded, d.bool(forKey: "hideInFullscreen") else { return 0 }
        let a = ActivityCenter.shared
        if d.bool(forKey: "notifInFullscreen") && (a.incomingCall != nil || a.call != nil) { return 0 }
        return menuBarOffset
    }

    var canReply: Bool { current?.canReply ?? false }

    // MARK: - Notification flow

    func enqueue(_ items: [NotifItem]) {
        history.insert(contentsOf: items.reversed(), at: 0)
        if history.count > 20 { history.removeLast(history.count - 20) }
        guard !blockNotifs else { return }
        // Island open (a tab in use, e.g. Code): don't take it over, just peek at the top.
        if mode == .history, let last = items.last {
            showPeek(last)
            return
        }
        queue.append(contentsOf: items)
        // Don't interrupt while reading the detail / typing a reply.
        if mode == .idle || mode == .compact || mode == .history { showNext() }
    }

    /// A word from Rynamic itself: shown like a notification, but not kept in the history.
    func say(_ title: String, _ body: String, isUpdate: Bool) {
        guard !blockNotifs else { return }
        let n = NotifItem(id: Int64(Date().timeIntervalSince1970 * 1000), bundleID: UpdateInstaller.bundleID, appName: "Rynamic",
                          icon: NSApp.applicationIconImage, title: title, subtitle: "", body: body, own: isUpdate ? .update : .info)
        if mode == .history {
            if !isUpdate { showPeek(n) }   // a new version already has its row there
            return
        }
        queue.append(n)
        if mode == .idle || mode == .compact { showNext() }
    }

    /// Open the island where the update's progress shows (above any tab).
    func showUpdate() {
        resetReply()
        queue.removeAll { $0.own != nil }
        tab = IslandPage.home.isShown ? .home : .settings
        mode = .history
        scheduleHide()
    }

    func showPeek(_ n: NotifItem) {
        peekWork?.cancel()
        withAnimation(NotchView.morph) { peek = n }
        haptic()
        let w = DispatchWorkItem { [weak self] in withAnimation(NotchView.morph) { self?.peek = nil } }
        peekWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + max(4, displaySeconds), execute: w)
    }

    func clearPeek() {
        peekWork?.cancel()
        withAnimation(NotchView.morph) { peek = nil }
    }

    /// Close the current notification and move on to the next in the queue.
    func dismiss() {
        hideWork?.cancel()
        resetReply()
        // Done in the island -> also close its hidden native banner
        // (Persistent banners never go away by themselves).
        if let c = current, c.bridge == nil, c.own == nil, UserDefaults.standard.bool(forKey: BannerReader.hideKey) {
            BannerActions.close(c)
        }
        if queue.isEmpty {
            mode = .idle
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                if self?.mode == .idle { self?.current = nil }
            }
        } else {
            showNext()
        }
    }

    private func showNext() {
        guard !queue.isEmpty else { return }
        current = queue.removeFirst()
        resetReply()
        mode = .compact
        scheduleHide()
    }

    var onOpenSettings: (() -> Void)?
    /// Island frame (global SwiftUI coordinates, top-left origin) for outside-click checks.
    var islandRect: CGRect = .zero { didSet { onIslandRectChange?() } }
    /// A card shown beside the island (Code tab context panel), in the window's coordinates; .zero = none.
    var sideRect: CGRect = .zero
    /// The second activity's circle beside the pill (Tiles), in the window's coordinates; .zero = none.
    var satelliteRect: CGRect {
        satelliteSize == 0 ? .zero : CGRect(x: islandRect.maxX, y: islandRect.minY, width: satelliteSize + 6, height: satelliteSize)
    }
    var satelliteSize: CGFloat = 0 { didSet { if satelliteSize != oldValue { onIslandRectChange?() } } }
    var onIslandRectChange: (() -> Void)?

    /// Click outside the island: close the open view (unless typing a reply).
    func collapse() {
        switch mode {
        case .history:
            hideWork?.cancel(); mode = .idle; peek = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                if self?.mode == .idle { self?.tab = .home }
            }
        case .detail where !replying: dismiss()
        default: break
        }
    }

    func openSettings() {
        collapse()
        onOpenSettings?()
    }

    func haptic() {
        guard UserDefaults.standard.bool(forKey: "hapticFeedback") else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    }

    /// Files dragged over the island: open the Shelf tab, which also has the paired computers.
    func showShelfForDrop() {
        guard IslandPage.shelf.isShown || Rynlink.shared.isOn else { return }
        hideWork?.cancel()
        tab = .shelf
        if mode != .history { mode = .history; haptic() }
    }

    /// Notifications when there is history, otherwise Home; falls back to the first visible tab.
    private var openingTab: IslandPage {
        if IslandPage.code.isShown && (ActivityCenter.shared.openCodeBusy || ActivityCenter.shared.openCodeAttention) { return .code }
        if !history.isEmpty && IslandPage.notifs.isShown { return .notifs }
        if IslandPage.home.isShown { return .home }
        return IslandPage.allCases.first { $0.isShown } ?? .settings
    }

    /// OpenCode needs the user (e.g. a permission request): open the Code tab.
    func showCode() {
        guard IslandPage.code.isShown, mode == .idle || mode == .history else { return }
        hideWork?.cancel()
        tab = .code
        if mode != .history { mode = .history; haptic() }
    }

    /// Somebody wants to send files. The pill asks; where there is no pill, the open island does.
    func showTransferAsk() {
        haptic()
        guard hasNotch, mode == .idle else { return }
        tab = openingTab
        mode = .history
    }

    func tapIsland() {
        switch mode {
        case .idle:
            if !hasNotch, let t = Rynlink.shared.transfer, t.incoming, t.phase == .done { Rynlink.shared.reveal(); return }
            tab = openingTab
            mode = .history
            haptic()
            scheduleHide()
        case .compact: mode = .detail; hideWork?.cancel()
        case .detail, .history: break
        }
    }

    /// A click on the second activity's circle.
    func openSecond(_ kind: ActivityCenter.Ongoing) {
        switch kind {
        case .agent where IslandPage.code.isShown: tab = .code
        case .timer, .music, .quran:
            guard IslandPage.home.isShown else { tapIsland(); return }
            tab = .home
            homePage = kind == .timer ? .timer : kind == .music ? .music : .quran
        default: tapIsland(); return
        }
        mode = .history
        haptic()
        scheduleHide()
    }

    /// Reply straight from the list: opens the notification with its reply field.
    func reply(to item: NotifItem) {
        resetReply()
        current = item
        mode = .detail
        startReply()
    }

    func open(_ item: NotifItem) {
        guard item.own == nil else { return }   // has its own buttons
        if let ref = item.bridge {
            let bundle = item.bundleID
            AppBridge.shared.perform("open", ref) { ok, _ in
                // The app is gone or couldn't do it: at least bring it forward.
                if !ok, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) {
                    NSWorkspace.shared.openApplication(at: url, configuration: .init())
                }
            }
        } else {
            BannerActions.open(item)
        }
        history.removeAll { $0.id == item.id }
        dismiss()
    }

    func close() {
        if let c = current {
            if let ref = c.bridge {
                AppBridge.shared.perform("dismiss", ref)
                history.removeAll { $0.id == c.id }
            } else if c.own == nil {
                BannerActions.close(c)
            }
        }
        dismiss()
    }

    func startReply() {
        replying = true
        replyStatus = nil
        hideWork?.cancel()
    }

    func sendReply() {
        guard let item = current, !replyText.trimmingCharacters(in: .whitespaces).isEmpty, !sending else { return }
        sending = true
        if let ref = item.bridge {
            AppBridge.shared.perform("reply", ref, text: replyText) { [weak self] ok, err in
                guard let self else { return }
                self.sending = false
                self.replyStatus = ok ? "Sent" : "Could not send: \(err ?? "unknown error")"
                if ok {
                    self.history.removeAll { $0.id == item.id }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.dismiss() }
                }
            }
            return
        }
        BannerActions.reply(item, text: replyText) { [weak self] ok, msg in
            guard let self else { return }
            self.sending = false
            self.replyStatus = msg
            if ok {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self.dismiss() }
            }
        }
    }

    private func resetReply() {
        replying = false
        replyText = ""
        replyStatus = nil
        sending = false
    }

    /// compact: close after the display time. detail/history: close 3 s after the cursor leaves
    /// (unless typing a reply).
    private func scheduleHide() {
        hideWork?.cancel()
        guard mode != .idle, !hovering, !replying else { return }
        // The Code tab stays open until a click outside (agent output is read slowly).
        if mode == .history && tab == .code { return }
        let delay = mode == .compact ? displaySeconds : 3
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.hovering, !self.replying else { return }
            Log.write("auto-hide after \(delay)s (\(self.mode))")
            if self.mode == .history { self.mode = .idle } else { self.dismiss() }
        }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: w)
    }
}

enum NotchMetrics {
    static let compactWidth: CGFloat = 400
    static let detailWidth: CGFloat = 440
    /// Empty history: just the icon row.
    static let emptyHistoryWidth: CGFloat = 260
    /// Only the volume / brightness slider row.
    static let controlsWidth: CGFloat = 340
    /// Code (OpenCode) tab.
    static let codeWidth: CGFloat = 480
    static let codeHeight: Double = 230
    /// Window size when not idle (maximum room for content).
    static let panelWidth: CGFloat = 640
    static let sideCardWidth: CGFloat = 300

    /// The window is up to 1400 wide; is there room for a side card next to an island this wide?
    static func sideCardFits(islandWidth: CGFloat) -> Bool {
        let screen = NSScreen.main?.frame.width ?? 1440
        let window = max(panelWidth, min(screen, 1400))
        return (window - islandWidth) / 2 - 12 >= sideCardWidth
    }
    static let panelHeight: CGFloat = 520
}

struct NotchView: View {
    @ObservedObject var model: NotchModel
    @ObservedObject private var activity = ActivityCenter.shared
    @ObservedObject private var nowPlaying = NowPlaying.shared
    @ObservedObject private var quran = QuranStore.shared
    @ObservedObject private var thinkingPresence = OCThinking.Presence.shared
    @Environment(\.colorScheme) private var scheme
    @AppStorage(IslandColors.modeKey) private var colorMode = "reverse"
    @AppStorage(IslandColors.customKey) private var customColor = IslandColors.defaultCustom
    // Stored here so the view refreshes when settings change.
    @AppStorage("showIdleIsland") private var showIdleIsland = true
    @AppStorage("hideInFullscreen") private var hideInFullscreen = false
    @AppStorage("notifInFullscreen") private var notifInFullscreen = true
    @FocusState private var replyFocused: Bool

    private var themed: Color {
        IslandColors.background(mode: colorMode, custom: customColor, dark: scheme == .dark)
    }
    private var bg: Color {
        // On Macs with a notch, stay black while idle to blend with the physical notch.
        if !model.expanded && model.hasNotch { return .black }
        return themed
    }
    private var fg: Color { IslandColors.isSantoryu(colorMode) ? IslandColors.santoryuText : IslandColors.foreground(for: themed) }
    private var accent: Color? { IslandColors.isSantoryu(colorMode) ? IslandColors.santoryuAccent : nil }
    @AppStorage("logoSize") private var logoSize = 10.0
    @AppStorage("tabIconSize") private var tabIconSize = 13.0
    @AppStorage("homeCalendar") private var showCalendarTab = true
    @State private var controlsOpen = false
    @AppStorage(IslandLook.key) private var lookID = IslandLook.standard.rawValue
    private var look: IslandLook { IslandLook(rawValue: lookID) ?? .standard }
    @AppStorage("tabHome") private var showHomeTab = true
    @AppStorage("tabNotifs") private var showNotifsTab = true
    @AppStorage("tabShelf") private var showShelfTab = true
    @AppStorage("tabMenu") private var showMenuTab = true
    @AppStorage("headerControls") private var showHeaderControls = true
    @AppStorage("homeMirror") private var showMirrorTab = true
    @AppStorage("tabCode") private var showCodeTab = false
    @AppStorage("codeWidth") private var codeWidth = Double(NotchMetrics.codeWidth)
    @AppStorage("codeHeight") private var codeHeight = NotchMetrics.codeHeight
    @State private var resizeStart: CGSize?
    /// Notification stack (same app + sender) opened in the history list.
    @State private var openStack: String?
    @ObservedObject private var openCode = OpenCodeClient.shared
    @ObservedObject private var updater = Updater.shared

    /// Mac without a notch: content starts at the top (over the middle of the menu bar).
    /// Mac with a notch: leave room as tall as the physical notch.
    private var topInset: CGFloat { model.hasNotch && !floating ? model.notchSize.height : 0 }

    /// "island" style: a floating pill with a gap from the top edge (like the iPhone Dynamic Island).
    /// "notch" style: attached to the top edge, only the bottom corners are rounded.
    @AppStorage("islandStyle") private var islandStyle = "notch"
    private var floating: Bool { islandStyle == "island" }
    private var idleHeight: CGFloat {
        (floating ? max(12, model.notchSize.height - 4) : model.notchSize.height) + hoverGrowth
    }
    /// Extra size of the idle pill under the cursor ("idleHoverGrow" points; 0 = off).
    @AppStorage("idleHoverGrow") private var idleHoverGrow = 3.0
    private var hoverGrowth: CGFloat {
        model.mode == .idle && model.hoverIdle && !model.hasNotch && !activity.hasActivity ? CGFloat(idleHoverGrow) : 0
    }
    private var floatGap: CGFloat {
        guard floating else { return 0 }
        return (model.hasNotch ? model.notchSize.height : 0) + (model.expanded ? 6 : 2)
    }
    private var shape: AnyShape {
        if floating {
            return AnyShape(RoundedRectangle(cornerRadius: model.expanded ? look.radius : (activity.burst ? (idleHeight + 26) / 2 : idleHeight / 2),
                                             style: .continuous))
        }
        let r: CGFloat = model.expanded ? look.radius - 2 : (activity.burst ? 20 : 10)
        return AnyShape(UnevenRoundedRectangle(bottomLeadingRadius: r, bottomTrailingRadius: r))
    }

    /// Hovering a pill whose agent is thinking out loud (OpenCode reasoning): widen it to read.
    private var showsThinking: Bool {
        let oc = OpenCodeClient.shared
        guard model.mode == .idle, model.hoverIdle, activity.openCodeBusy, !activity.openCodeAttention,
              activity.hud == nil, activity.flash == nil,
              let sid = oc.pillSession, (oc.activity[sid] ?? "thinking") == "thinking" else { return false }
        return thinkingPresence.sessions.contains(sid)
    }

    /// The call pill is the activity showing, hovered, with buttons to show (bridge calls).
    private var callPillOpen: Bool {
        model.mode == .idle && model.hoverIdle && CallPill.hasButtons(activity.call) && activity.incomingCall == nil
            && activity.hud == nil && activity.flash == nil && !activity.openCodeAttention && activity.recordingStart == nil
    }

    /// The pill asks whether to take files.
    private var askPillOpen: Bool {
        activity.transfer?.phase == .asking && activity.incomingCall == nil && activity.hud == nil && activity.flash == nil
            && !activity.openCodeAttention && activity.recordingStart == nil && activity.call == nil
    }

    private var width: CGFloat { width(for: model.mode) }

    private func width(for mode: IslandMode) -> CGFloat {
        switch mode {
        case .idle:
            guard activity.hasActivity, !model.hasNotch else { return model.notchSize.width + hoverGrowth * 2 }
            let want: CGFloat = activity.incomingCall != nil ? (model.hoverIdle ? 260 : 200) : activity.hud != nil ? 200 : activity.flash != nil ? flashPillWidth
                : activity.openCodeAttention ? (model.hoverIdle && !OpenCodeClient.shared.permissions.isEmpty ? 400 : 280)
                : activity.recordingStart != nil ? 220 : activity.call != nil ? CallPill.width(activity.call, hovered: callPillOpen)
                : activity.transfer != nil ? TransferPill.width(activity.transfer!, hovered: model.hoverIdle) : activity.timerActive ? 170
                : activity.openCodeBusy ? (showsThinking ? 340 : openCodePillWidth)
                : activity.quranActive ? QuranPill.width : 200
            return max(model.notchSize.width, want) + (activity.burst ? 100 : 0)
        case .compact: return NotchMetrics.compactWidth
        case .detail: return NotchMetrics.detailWidth
        case .history:
            if controlsOpen { return NotchMetrics.controlsWidth }
            let bar = look == .flow ? flowBarWidth : 0
            if model.tab == .code { return max(CGFloat(codeWidth), bar) }
            if look != .classic { return max(NotchMetrics.detailWidth, bar) }
            let hasCard = activity.timerActive || activity.recordingStart != nil
            return model.tab == .notifs && model.history.isEmpty && !hasCard
                ? max(NotchMetrics.emptyHistoryWidth, tabBarWidth) : NotchMetrics.detailWidth
        }
    }

    private var tabs: [TabInfo] {
        let on: [IslandPage: Bool] = [.home: showHomeTab, .notifs: showNotifsTab, .shelf: showShelfTab, .calendar: showCalendarTab,
                                      .mirror: showMirrorTab, .code: showCodeTab, .menu: showMenuTab]
        return TabInfo.all.filter { on[$0.page] ?? true }
    }

    /// Flow keeps the tabs, volume, brightness and battery on one row.
    private var flowBarWidth: CGFloat {
        FlowTabs.width(count: tabs.count, size: tabIconSize) + (showHeaderControls ? 54 : 0) + 72 + 28
    }

    /// Narrowest island that fits the tab bar: the tabs, a gap, and the two capture buttons.
    private var tabBarWidth: CGFloat {
        let tabs = [showHomeTab, showNotifsTab, showShelfTab, showCalendarTab, showMirrorTab, showCodeTab, showMenuTab, true]
            .filter { $0 }.count
        let icons = CGFloat(tabs + 2)
        return icons * tabIconSize * 2.4 + (icons - 1) * 6 + 16 + 28
    }

    /// Short status flashes (Caps Lock, Focus, AirPods…) hug their text instead of a fixed width.
    private var flashPillWidth: CGFloat {
        guard let f = activity.flash else { return 200 }
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        func w(_ t: String) -> CGFloat { t.isEmpty ? 0 : ceil((t as NSString).size(withAttributes: [.font: font]).width) }
        let pad = floating ? idleHeight / 2 : 11
        // icon + gap + title + gap before the right side + battery + detail
        let battery: CGFloat = f.motion.showsBattery ? 24 + 7 : 0
        let right = battery + w(f.detail) + (f.detailSymbol != nil ? 14 : 0)
        return min(300, max(150, pad * 2 + 17 + 7 + w(f.title) + 23 + right))
    }

    /// Busy OpenCode pill hugs its label instead of a fixed width.
    private var openCodePillWidth: CGFloat {
        let oc = OpenCodeClient.shared
        guard let sid = oc.pillSession else { return 200 }
        let text = OCActivity.text(oc.activity[sid] ?? "thinking")
        let font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        let textW = min(200, ceil((text as NSString).size(withAttributes: [.font: font]).width))
        let pad = floating ? idleHeight / 2 : 11
        // icon + gaps + label + spacer + elapsed time
        return min(320, max(170, pad * 2 + 11 + 7 + textW + 7 + 14 + 7 + 30))
    }

    /// Code tab: the context panel opens as a card to the right of the island when there's room.
    private var contextBeside: Bool {
        model.mode == .history && model.tab == .code && !controlsOpen && openCode.picker == .context
            && NotchMetrics.sideCardFits(islandWidth: width)
    }

    private var sideCardRect: CGRect {
        let r = model.islandRect
        return CGRect(x: r.maxX + 12, y: r.minY, width: NotchMetrics.sideCardWidth, height: 430)
    }

    private var contextCard: some View {
        OCContextView(fg: fg) { withAnimation(Self.morph) { openCode.picker = nil } }
            .padding(16)
            .frame(width: NotchMetrics.sideCardWidth, height: 430)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(bg))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(fg.opacity(0.08)))
            .shadow(color: .black.opacity(0.25), radius: 14, y: 6)
            // Where the card shows, for mouse hit-testing: right of the island, 12 pt apart.
            // Worked out from the island's frame, because .offset only moves the drawing and a
            // GeometryReader inside it still reports the unshifted frame.
            .onAppear { model.sideRect = sideCardRect }
            .onChange(of: model.islandRect) { _, _ in model.sideRect = sideCardRect }
            .onDisappear { model.sideRect = .zero }
    }

    var body: some View {
        VStack(spacing: 0) {
            island
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Self.morph, value: model.mode)
        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: model.replying)
        .animation(Self.morph, value: model.current?.id)
        .animation(Self.morph, value: model.tab)
        .animation(Self.morph, value: model.history.count)
        .animation(Self.morph, value: activity.hasActivity)
        .animation(.spring(response: 0.45, dampingFraction: 0.7), value: activity.burst)
        .animation(.easeInOut(duration: 0.25), value: bg)
        .onChange(of: colorMode) { _, m in
            // Santoryu brings its own code colors; leaving it goes back to the default.
            // A profile that was just applied has already set both.
            if Profiles.shared.keepsCodeTheme(mode: m) { return }
            let d = UserDefaults.standard
            if IslandColors.isSantoryu(m) { d.set(m, forKey: "codeTheme") }
            else if IslandColors.isSantoryu(d.string(forKey: "codeTheme") ?? "") { d.set("rynamic", forKey: "codeTheme") }
        }
        .animation(.spring(response: 0.38, dampingFraction: 0.8), value: islandStyle)
        .animation(Self.morph, value: look)
        .animation(.easeInOut(duration: 0.25), value: model.visible)
        .animation(.spring(response: 0.32, dampingFraction: 0.72), value: model.hoverIdle)
    }

    /// New content appears a little after the island starts growing; old content fades quickly.
    static let contentTransition: AnyTransition = .asymmetric(
        insertion: .opacity.combined(with: .scale(scale: 0.96, anchor: .top)).combined(with: .offset(y: -6))
            .animation(.easeOut(duration: 0.24).delay(0.06)),
        removal: .opacity.animation(.easeIn(duration: 0.1)))
    /// Tab pages: the old page is gone before the new one fades in, so they never overlap.
    static let tabTransition: AnyTransition = .asymmetric(
        insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.08)),
        removal: .opacity.animation(.easeIn(duration: 0.07)))
    static let morph: Animation = .spring(response: 0.42, dampingFraction: 0.8)

    private var island: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: topInset)
            // ZStack: old and new content overlap during the transition (not side by side), so
            // the island's height follows the new content smoothly.
            ZStack(alignment: .top) {
                switch model.mode {
                case .idle: idleContent.transition(Self.contentTransition)
                case .compact: if let n = model.current { compact(n).frame(width: width(for: .compact)).transition(Self.contentTransition) }
                case .detail: if let n = model.current { detail(n).frame(width: width(for: .detail)).transition(Self.contentTransition) }
                case .history: history.frame(width: width(for: .history)).transition(Self.contentTransition)
                }
            }
        }
        .foregroundStyle(fg)
        .frame(width: width)
        .frame(minHeight: idleHeight)
        .background(shape.fill(bg))
        .clipShape(shape)
        .background(GeometryReader { g in
            Color.clear
                .onAppear { model.islandRect = g.frame(in: .global) }
                .onChange(of: g.frame(in: .global)) { _, r in model.islandRect = r }
        })
        .overlay(alignment: .topTrailing) {
            if contextBeside {
                contextCard
                    .offset(x: NotchMetrics.sideCardWidth + 12)
                    .transition(.opacity.combined(with: .offset(x: -16)))
            }
        }
        .animation(Self.morph, value: contextBeside)
        .overlay(alignment: .topTrailing) {
            if let second {
                Button { model.openSecond(second) } label: { Satellite(kind: second, size: idleHeight - hoverGrowth) }
                    .buttonStyle(.plain)
                    .offset(x: idleHeight - hoverGrowth + 6)
                    .id(second)
                    .transition(.scale(scale: 0.3, anchor: .leading).combined(with: .opacity))
            }
        }
        .animation(Self.morph, value: second)
        .onChange(of: second == nil ? 0 : idleHeight - hoverGrowth) { _, size in model.satelliteSize = size }
        .environment(\.islandLook, look)
        .padding(.top, floatGap)
        .onDrop(of: [.fileURL], isTargeted: Binding(get: { false }, set: { on in if on { model.showShelfForDrop() } })) { providers in
            guard IslandPage.shelf.isShown else { return false }
            ShelfStore.load(providers) { ShelfStore.shared.add($0) }
            return true
        }
        .offset(y: model.slideOffset)
        .opacity(model.visible ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { model.tapIsland() }
    }

    /// Tiles: a second thing going on gets its own circle beside the pill.
    private var second: ActivityCenter.Ongoing? {
        guard look == .tiles, model.mode == .idle, !model.hasNotch, model.visible, !activity.burst else { return nil }
        return activity.second
    }

    // MARK: - Idle

    /// Idle pill content: logo on the left, chosen info (Settings -> Idle) on the right.
    /// Only on Macs without a notch; on notched Macs the middle is covered by the camera.
    @ViewBuilder private var idleContent: some View {
        if !model.hasNotch && activity.hasActivity {
            ActivityPill(fg: fg, big: activity.burst, hovered: model.hoverIdle, bg: bg)
                .padding(.horizontal, activity.burst ? 18 : (floating ? idleHeight / 2 : 11))
                .frame(height: activity.burst ? idleHeight + 26 : idleHeight + (showsThinking ? OCThinking.extraHeight : 0)
                       + (activity.incomingCall != nil && model.hoverIdle ? IncomingCallPill.hoverExtraHeight : 0)
                       + (callPillOpen ? CallPill.hoverExtraHeight : 0) + (askPillOpen ? TransferPill.askHeight : 0))
                .background { pillWash }
        } else if !model.hasNotch {
            HStack(spacing: 7) {
                if logoSize > 0 {
                    if let accent {
                        SantoryuLogo(body_: fg, slashes: accent)
                            .frame(width: logoSize * SantoryuLogo.aspect, height: logoSize)
                    } else {
                        RynamicMark().fill(fg.opacity(0.85)).frame(width: logoSize, height: logoSize)
                    }
                }
                Spacer(minLength: 4)
                IdleInfo(fg: fg, bg: bg, historyCount: model.history.count, hovered: hoverGrowth > 0 || (model.hoverIdle && model.mode == .idle))
            }
            .padding(.horizontal, floating ? idleHeight / 2 : 11)
            .frame(height: idleHeight)
            .background { IdleWash(fg: fg, bg: bg, hovered: model.hoverIdle && model.mode == .idle) }
        }
    }

    /// The color flowing behind the activity in the pill (same order as ActivityPill).
    @ViewBuilder private var pillWash: some View {
        Group {
            if activity.incomingCall != nil {
                RingWash(tint: IslandColors.green, bg: bg)
            } else if let h = activity.hud {
                LevelWash(value: h.level, tint: h.tint(bg: bg)).id(h.kind)
            } else if let f = activity.flash {
                FlashClock(flash: f) { FlashWash(scene: $0, tint: f.tint(fg: fg, bg: bg), bg: bg) }.id(f.id)
            } else if activity.openCodeAttention {
                RingWash(tint: IslandColors.themed(Color(hex: "#FF9F0A"), on: bg), bg: bg, beats: 6)
            } else if askPillOpen || (activity.transfer != nil && activity.recordingStart == nil && activity.call == nil) {
                TransferWash(fg: fg, bg: bg)
            } else if look == .tiles {
                // The icons and the second circle carry the color here.
                EmptyView()
            } else if activity.recordingStart != nil {
                LevelWash(value: 1, tint: IslandColors.themed(Color(hex: "#FF453A"), on: bg), strength: 0.7, rises: true)
            } else if activity.call != nil {
                // Full while the mic is on, drained while muted.
                LevelWash(value: CallMonitor.shared.muted == true ? 0 : 1, tint: IslandColors.green, strength: 0.8, rises: true)
            } else if activity.timerActive {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    LevelWash(value: activity.timerTotal > 0 ? activity.timerLeft(at: ctx.date) / activity.timerTotal : 0,
                              tint: Color(hex: "#FF9F0A"), strength: 0.8, creeps: true)
                }
            } else if activity.openCodeBusy {
                AgentWash(fg: fg, bg: bg)
            } else if activity.quranActive {
                QuranWash(fg: fg)
            } else if activity.musicActive {
                MusicWash(fg: fg, bg: bg)
            }
        }
        .transition(.opacity)
    }

    // MARK: - Compact

    private func compact(_ n: NotifItem) -> some View {
        HStack(spacing: 12) {
            appIcon(n, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(n.title.isEmpty ? n.appName : n.title)
                        .font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Spacer()
                    // Hovered: a close button in place of the app name.
                    if model.hoverIdle {
                        Button { withAnimation(Self.morph) { model.close() } } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(fg.opacity(0.7))
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(fg.opacity(0.1)))
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, -4)   // don't make the row taller
                        .help("Close")
                        .transition(.opacity.combined(with: .scale(scale: 0.6)))
                    } else {
                        Text(n.appName).font(.system(size: 11)).foregroundStyle(fg.opacity(0.5)).lineLimit(1)
                            .transition(.opacity)
                    }
                }
                if !n.subtitle.isEmpty {
                    Text(n.subtitle).font(.system(size: 12, weight: .medium)).lineLimit(1)
                }
                Text(n.body).font(.system(size: 12)).foregroundStyle(fg.opacity(0.8))
                    .lineLimit(n.subtitle.isEmpty ? 2 : 1)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 11)
        .background { appWash(n) }
    }

    /// Flow: a notification fills the island with its app's color.
    @ViewBuilder private func appWash(_ n: NotifItem) -> some View {
        if look == .flow {
            LevelWash(value: 1, tint: PictureTint.wash(PictureTint.icon(n), fg: fg, bg: bg), strength: 0.6, rises: true).id(n.id)
        }
    }

    // MARK: - Detail

    private func detail(_ n: NotifItem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                appIcon(n, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text(n.title.isEmpty ? n.appName : n.title)
                        .font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    if !n.subtitle.isEmpty {
                        Text(n.subtitle).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    }
                }
                Spacer()
                Text(n.appName).font(.system(size: 11)).foregroundStyle(fg.opacity(0.5))
            }
            if !n.body.isEmpty {
                ScrollView {
                    Text(n.body)
                        .font(.system(size: 13))
                        .foregroundStyle(fg.opacity(0.9))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 110)
                .fixedSize(horizontal: false, vertical: true)
            }

            if model.replying {
                HStack(spacing: 8) {
                    TextField("", text: $model.replyText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 13))
                        .islandPlaceholder("Reply…", show: model.replyText.isEmpty, fg: fg, size: 13)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .background(RoundedRectangle(cornerRadius: 9).fill(fg.opacity(0.1)))
                        .focused($replyFocused)
                        .onSubmit { model.sendReply() }
                        .onExitCommand { model.replying = false }
                    Button { model.sendReply() } label: {
                        Image(systemName: model.sending ? "ellipsis.circle.fill" : "arrow.up.circle.fill")
                            .font(.system(size: 24))
                    }
                    .buttonStyle(.plain)
                    .disabled(model.replyText.isEmpty || model.sending)
                }
                .onAppear { DispatchQueue.main.async { replyFocused = true } }
            }
            if let s = model.replyStatus {
                Text(s).font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
            }

            HStack(spacing: 8) {
                if n.own == nil {
                    pill("Open", "arrow.up.forward.app") { model.open(n) }
                } else if n.own == .update {
                    pill("Update now", "arrow.down.circle") { updater.install(); model.showUpdate() }
                    pill("What's new", "sparkles") { UpdateLinks.page(updater.available); model.dismiss() }
                }
                if model.canReply && !model.replying {
                    pill("Reply", "arrowshape.turn.up.left") { model.startReply() }
                }
                Spacer()
                pill(n.own == .update ? "Later" : "Close", "xmark") {
                    if n.own == .update { updater.later() }
                    model.close()
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .padding(.bottom, 14)
        .background { appWash(n) }
    }

    // MARK: - Open island (tabs)

    @ViewBuilder private var history: some View {
        switch look {
        case .classic: classicHistory
        case .flow: flowHistory
        case .tiles: tilesHistory
        }
    }

    private var flowHistory: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 4) {
                if !controlsOpen {
                    FlowTabs(tabs: tabs, selected: model.tab, fg: fg, bg: bg, size: tabIconSize) { model.tab = $0 }
                        .transition(.opacity)
                    Spacer(minLength: 2)
                }
                if showHeaderControls {
                    SystemControls(fg: fg, bg: bg, active: $controlsOpen, hovering: model.hoverIdle,
                                   bleed: EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 14))
                }
                if !controlsOpen { BatteryBadge(fg: fg, bg: bg).padding(.leading, 2).padding(.trailing, 4).transition(.opacity) }
            }
            if !controlsOpen {
                VStack(alignment: .leading, spacing: 10) {
                    extras(timerOnHome: true)
                    pageContent
                }
                .padding(.horizontal, 4)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, controlsOpen ? 12 : 14)
        .background { if !controlsOpen { FlowBackdrop(model: model, fg: fg, bg: bg).transition(.opacity) } }
        .overlay(alignment: .bottomTrailing) { if model.tab == .code && !controlsOpen { resizeGrip } }
        .animation(NotchView.morph, value: controlsOpen)
        .animation(NotchView.morph, value: model.tab)
    }

    private var tilesHistory: some View {
        VStack(alignment: .leading, spacing: 10) {
            extras(timerOnHome: true)
            pageContent
            TileDock(tabs: tabs, selected: model.tab, fg: fg, bg: bg, size: tabIconSize) { model.tab = $0 }
        }
        .padding(12)
        .overlay(alignment: .bottomTrailing) { if model.tab == .code { resizeGrip } }
        .animation(NotchView.morph, value: model.tab)
        .onAppear { controlsOpen = false }
    }

    /// Above the page in the newer looks: a new notification, a running timer or recording.
    @ViewBuilder private func extras(timerOnHome: Bool) -> some View {
        if updater.showsRow { UpdateRow(fg: fg, bg: bg).transition(.opacity) }
        if activity.transfer != nil { TransferRow(fg: fg, bg: bg).transition(.opacity) }
        if let p = model.peek { peekRow(p).transition(.move(edge: .top).combined(with: .opacity)) }
        if activity.recordingStart != nil || (activity.timerActive && !(timerOnHome && model.tab == .home)) {
            ActivityCard(fg: fg).transition(.opacity)
        }
    }

    private var classicHistory: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if updater.showsRow, !controlsOpen { UpdateRow(fg: fg, bg: bg).transition(.opacity) }
            if activity.transfer != nil, !controlsOpen { TransferRow(fg: fg, bg: bg).transition(.opacity) }
            if let p = model.peek, !controlsOpen {
                peekRow(p).transition(.move(edge: .top).combined(with: .opacity))
            }
            if !controlsOpen {
            if activity.timerActive || activity.recordingStart != nil {
                ActivityCard(fg: fg).transition(.opacity)
            }
            // Tab bar.
            HStack(spacing: 6) {
                if showHomeTab {
                    tabIcon("house", selected: model.tab == .home, help: "Home") { model.tab = .home }
                }
                if showNotifsTab {
                    tabIcon("bell", selected: model.tab == .notifs, help: "Notifications") { model.tab = .notifs }
                }
                if showShelfTab {
                    tabIcon("tray", selected: model.tab == .shelf, help: "Shelf") { model.tab = .shelf }
                }
                if showCalendarTab {
                    tabIcon("calendar", selected: model.tab == .calendar, help: "Calendar") { model.tab = .calendar }
                }
                if showMirrorTab {
                    tabIcon("web.camera", selected: model.tab == .mirror, help: "Mirror") { model.tab = .mirror }
                }
                if showCodeTab {
                    tabIcon("chevron.left.forwardslash.chevron.right", selected: model.tab == .code, help: "Code (OpenCode)") { model.tab = .code }
                }
                if showMenuTab {
                    tabIcon("square.grid.2x2", selected: model.tab == .menu, help: "Tools") { model.tab = .menu }
                }
                tabIcon("gearshape", selected: model.tab == .settings, help: "Settings") { model.tab = .settings }
                Spacer()
                if model.tab == .notifs && !model.history.isEmpty {
                    Button { withAnimation { model.clearHistory() } } label: {
                        Text("Clear").font(.system(size: 11, weight: .medium)).lineLimit(1).fixedSize()
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .background(Capsule().fill(fg.opacity(0.08)))
                    }
                    .buttonStyle(.plain).foregroundStyle(fg.opacity(0.7))
                }
                // Quick capture, pinned to the right.
                quickIcon("camera.viewfinder", help: "Capture area") { IslandActions.screenshot(interactive: true) }
                if activity.recordingStart == nil {
                    quickIcon("record.circle", help: "Record screen") { ActivityCenter.shared.startRecording() }
                } else {
                    quickIcon("stop.circle.fill", tint: .red, help: "Stop recording", collapse: false) {
                        ActivityCenter.shared.stopRecording()
                    }
                }
            }
            pageContent
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, controlsOpen ? 10 : model.tab == .notifs && model.history.isEmpty ? 10 : 12)
        .overlay(alignment: .bottomTrailing) {
            if model.tab == .code && !controlsOpen { resizeGrip }
        }
        .animation(NotchView.morph, value: controlsOpen)
        .animation(NotchView.morph, value: model.tab)
    }

    private var pageContent: some View {
        ZStack(alignment: .top) {
            switch model.tab {
            case .home:
                HomeView(model: model, fg: fg, bg: bg).transition(NotchView.tabTransition)
            case .shelf:
                ShelfView(fg: fg) { model.collapse() }.transition(NotchView.tabTransition)
            case .calendar:
                CalendarCard(fg: fg).padding(.vertical, 4).transition(NotchView.tabTransition)
            case .mirror:
                MirrorView(fg: fg).transition(NotchView.tabTransition)
            case .notifs:
                notifications.transition(NotchView.tabTransition)
            case .code:
                CodeTabView(fg: fg, bg: bg, contextBeside: contextBeside).transition(NotchView.tabTransition)
            case .menu:
                IslandMenuView(fg: fg, collapse: { model.collapse() })
                    .transition(NotchView.tabTransition)
            case .settings:
                IslandSettingsView(fg: fg, bg: bg, openFull: { model.openSettings() })
                    .transition(NotchView.tabTransition)
            }
        }
    }

    @ViewBuilder private var notifications: some View {
        let stacks = Array(historyStacks.prefix(look == .classic ? 5 : 4))
        if look == .classic {
            VStack(spacing: 8) { ForEach(stacks, id: \.key) { st in stackView(st) } }
        } else if stacks.isEmpty {
            VStack(spacing: 5) {
                Image(systemName: "bell").font(.system(size: 20)).foregroundStyle(fg.opacity(0.45))
                Text("No notifications").font(.system(size: 13, weight: .semibold))
                Text("New ones show here for a while.").font(.system(size: 12)).foregroundStyle(fg.opacity(0.7))
            }
            .frame(maxWidth: .infinity, minHeight: 110)
        } else {
            VStack(spacing: look == .tiles ? 8 : 4) {
                ForEach(stacks, id: \.key) { st in stackView(st, lead: st.key == stacks.first?.key) }
                HStack {
                    let n = model.history.count
                    Text(n == 1 ? "1 notification" : "\(n) notifications").foregroundStyle(fg.opacity(0.7))
                    Spacer()
                    Button("Clear all") { withAnimation { model.clearHistory() } }.buttonStyle(.plain).fontWeight(.semibold)
                }
                .font(.system(size: 11.5)).padding(.horizontal, look == .tiles ? 8 : 2).padding(.top, 2)
            }
        }
    }

    /// Notification that came in while the island was open (tap: open it, x: dismiss).
    private func peekRow(_ n: NotifItem) -> some View {
        HStack(spacing: 9) {
            appIcon(n, size: 22)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 5) {
                    Text(n.title.isEmpty ? n.appName : n.title).font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text(n.appName).font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.45)).lineLimit(1)
                }
                Text(n.body).font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.75)).lineLimit(1)
            }
            Spacer(minLength: 4)
            Button { model.clearPeek() } label: {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(fg.opacity(0.5))
                    .frame(width: 20, height: 20).background(Circle().fill(fg.opacity(0.08)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9).padding(.vertical, 6)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fg.opacity(0.08)))
        .contentShape(Rectangle())
        .onTapGesture { model.clearPeek(); model.open(n) }
    }

    /// Bottom-right grip on the Code tab: drag to resize the island like a window
    /// (it grows from the center, so the width changes twice the drag). Double-click resets.
    private var resizeGrip: some View {
        let screen = NSScreen.main?.frame.size ?? CGSize(width: 1440, height: 900)
        let maxW = min(Double(screen.width) - 40, 1360)
        let maxH = Double(screen.height) - 330
        return ResizeGripShape()
            .stroke(fg.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            .frame(width: 11, height: 11)
            .padding(9)
            .contentShape(Rectangle())
            .onHover { inside in
                if inside { NSCursor.diagonalResize.push() } else { NSCursor.pop() }
            }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { g in
                        let start = resizeStart ?? CGSize(width: codeWidth, height: codeHeight)
                        if resizeStart == nil { resizeStart = start; model.resizing = true }
                        var t = Transaction(); t.disablesAnimations = true
                        withTransaction(t) {
                            codeWidth = min(maxW, max(380, start.width + g.translation.width * 2))
                            codeHeight = min(maxH, max(120, start.height + g.translation.height))
                        }
                    }
                    .onEnded { _ in resizeStart = nil; model.resizing = false }
            )
            .onTapGesture(count: 2) {
                withAnimation(NotchView.morph) {
                    codeWidth = Double(NotchMetrics.codeWidth); codeHeight = NotchMetrics.codeHeight
                }
            }
            .help("Drag to resize · double-click to reset")
    }

    /// Logo + name on the left, volume / brightness and battery on the right.
    private var header: some View {
        HStack(spacing: 6) {
            // The logo is the "R": it sits on the baseline, tight against "ynamic".
            if !controlsOpen {
                // The logo is the "R": it sits on the baseline, tight against "ynamic".
                if let accent {
                    // Santoryu: the slashed "R" logo stands in for the R, like the default mark.
                    HStack(alignment: .firstTextBaseline, spacing: 1) {
                        SantoryuLogo(body_: fg, slashes: accent)
                            .frame(width: 11 * SantoryuLogo.aspect, height: 11)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] }
                        Text("ynamic").font(.system(size: 15, weight: .bold)).kerning(-0.2)
                    }
                    .transition(.opacity)
                } else {
                    HStack(alignment: .firstTextBaseline, spacing: 0.5) {
                        RynamicMark().fill(fg)
                            .frame(width: 10.6, height: 10.6)
                            .alignmentGuide(.firstTextBaseline) { d in d[.bottom] }
                        Text("ynamic").font(.system(size: 15, weight: .bold)).kerning(-0.2)
                    }
                    .transition(.opacity)
                }
                Spacer(minLength: 8)
            }
            if showHeaderControls {
                SystemControls(fg: fg, bg: bg, active: $controlsOpen, hovering: model.hoverIdle,
                               bleed: EdgeInsets(top: 10, leading: 18, bottom: 10, trailing: 18))
            }
            if !controlsOpen { BatteryBadge(fg: fg, bg: bg).padding(.leading, 4).transition(.opacity) }
        }
        .padding(.horizontal, 4)
    }

    private func tabIcon(_ symbol: String, selected: Bool, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: tabIconSize, weight: selected ? .semibold : .medium))
                .foregroundStyle(selected && accent != nil ? bg : fg.opacity(selected ? 1 : 0.7))
                .frame(width: tabIconSize * 2.4, height: tabIconSize * 2.25)
                .background(RoundedRectangle(cornerRadius: tabIconSize * 0.7, style: .continuous)
                    .fill(selected ? (accent ?? fg.opacity(0.1)) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    /// A one-tap action in the tab bar. Collapses the island first so it stays out of the capture.
    private func quickIcon(_ symbol: String, tint: Color? = nil, help: String, collapse: Bool = true,
                           action: @escaping () -> Void) -> some View {
        Button {
            guard collapse else { action(); return }
            model.collapse()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }
        } label: {
            Image(systemName: symbol)
                .font(.system(size: tabIconSize, weight: .medium))
                .foregroundStyle(tint ?? fg.opacity(0.7))
                .frame(width: tabIconSize * 2.4, height: tabIconSize * 2.25)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Small parts

    struct NotifStack { let key: String; let items: [NotifItem] }

    /// History grouped like iOS: same app and same sender (title) form one stack, newest first.
    private var historyStacks: [NotifStack] {
        var order: [String] = []
        var map: [String: [NotifItem]] = [:]
        for n in model.history {
            let k = n.bundleID + "|" + (n.title.isEmpty ? n.appName : n.title)
            if map[k] == nil { order.append(k) }
            map[k, default: []].append(n)
        }
        return order.map { NotifStack(key: $0, items: map[$0]!) }
    }

    @ViewBuilder private func stackView(_ st: NotifStack, lead: Bool = false) -> some View {
        let first = st.items[0]
        if st.items.count == 1 {
            row(first, lead: lead)
        } else if openStack == st.key {
            VStack(spacing: 5) {
                HStack {
                    Text(first.title.isEmpty ? first.appName : first.title)
                        .font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.6)).lineLimit(1)
                    Spacer()
                    Button { withAnimation(NotchView.morph) { openStack = nil } } label: {
                        Text("Show less").font(.system(size: 10.5, weight: .medium))
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Capsule().fill(fg.opacity(0.08)))
                    }
                    .buttonStyle(.plain).foregroundStyle(fg.opacity(0.7))
                }
                .padding(.horizontal, 4)
                ForEach(st.items.prefix(8)) { n in row(n) }
            }
            .transition(.opacity)
        } else {
            HistoryRow(item: first, fg: fg, icon: AnyView(appIcon(first, size: iconSize(lead))), stackCount: st.items.count,
                       lead: lead, onAction: { act(first) },
                       onOpen: { withAnimation(NotchView.morph) { openStack = st.key } },
                       onRemove: {
                           withAnimation(.easeOut(duration: 0.2)) { st.items.forEach { model.removeFromHistory($0.id) } }
                       })
                .transition(.move(edge: .leading).combined(with: .opacity))
        }
    }

    private func iconSize(_ lead: Bool) -> CGFloat { look == .classic ? 26 : lead ? 42 : 30 }

    /// The newest one's button: reply when the app takes replies, otherwise open it.
    private func act(_ n: NotifItem) { n.canReply ? model.reply(to: n) : model.open(n) }

    private func row(_ n: NotifItem, lead: Bool = false) -> some View {
        HistoryRow(item: n, fg: fg, icon: AnyView(appIcon(n, size: iconSize(lead))), lead: lead, onAction: { act(n) },
                   onOpen: { model.open(n) },
                   onRemove: { withAnimation(.easeOut(duration: 0.2)) { model.removeFromHistory(n.id) } })
            .transition(.move(edge: .leading).combined(with: .opacity))
    }

    private func appIcon(_ n: NotifItem, size: CGFloat) -> some View {
        Image(nsImage: n.icon)
            .resizable()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
    }

    private func pill(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .medium))
                .padding(.horizontal, 11).padding(.vertical, 6)
                .background(Capsule().fill(fg.opacity(0.12)))
        }
        .buttonStyle(.plain)
    }
}

final class NotchPanel: NSPanel {
    // Can become key so the reply field can be typed in (without activating the app).
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that shows a menu when the island is right-clicked.
extension Notification.Name {
    /// Posted with `true` / `false` around a system dialog the island must not cover.
    static let rynamicModal = Notification.Name("rynamic.modal")
}

final class NotchHostingView: NSHostingView<NotchView> {
    var menuProvider: (() -> NSMenu)?

    override func rightMouseDown(with event: NSEvent) {
        guard let menu = menuProvider?() else { return super.rightMouseDown(with: event) }
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class NotchController {
    let model = NotchModel()
    private let panel: NotchPanel
    private let host: NotchHostingView
    private var cancellables = Set<AnyCancellable>()
    /// The last other app that was active (editor / terminal), focused again when the island lets go.
    private var lastApp: NSRunningApplication?
    /// A system dialog (folder chooser) is open: the island steps out of its way and ignores clicks.
    private var modalOpen = false
    private var globalClick: Any?
    private var globalMove: Any?
    private var localMove: Any?
    private var localClick: Any?
    private var localScroll: Any?
    /// Swipe distance not yet turned into a volume step.
    private var swipeCarry: CGFloat = 0

    var menuProvider: (() -> NSMenu)? {
        get { host.menuProvider }
        set { host.menuProvider = newValue }
    }


    /// Stop taking keyboard input; if Rynamic became the active app (typing in the island,
    /// a folder dialog…), hand focus back to the app the user was in.
    private func giveFocusBack() {
        if panel.isKeyWindow { panel.resignKey() }
        guard NSApp.isActive else { return }
        let visible = NSApp.windows.contains { $0.isVisible && $0 !== panel && $0.canBecomeMain && !($0 is NSPanel) }
        guard !visible else { return }
        if let app = lastApp, !app.isTerminated { app.activate() }
    }
    init() {
        panel = NotchPanel(contentRect: .zero,
                           styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.becomesKeyOnlyIfNeeded = true
        host = NotchHostingView(rootView: NotchView(model: model))
        panel.contentView = host

        layout()
        panel.orderFrontRegardless()

        // A click anywhere outside the island -> close the open view.
        let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        globalMove = NSEvent.addGlobalMonitorForEvents(matching: moves) { [weak self] _ in self?.updateMouse() }
        localMove = NSEvent.addLocalMonitorForEvents(matching: moves) { [weak self] e in self?.updateMouse(); return e }
        panel.acceptsMouseMovedEvents = true
        model.onIslandRectChange = { [weak self] in self?.updateMouse() }
        updateMouse()

        NotificationCenter.default.addObserver(forName: .rynamicModal, object: nil, queue: .main) { [weak self] n in
            guard let self else { return }
            let on = (n.object as? Bool) ?? false
            self.modalOpen = on
            // The open panel runs in its own process and ignores window levels, so hide the island instead.
            self.panel.alphaValue = on ? 0 : 1
            self.panel.ignoresMouseEvents = on
            if !on { self.panel.makeKey(); self.updateMouse() }
        }
        // Two fingers over the idle island: up / right = louder, down / left = quieter (Settings).
        localScroll = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] e in
            guard let self, e.window === self.panel, self.model.mode == .idle, self.model.hovering,
                  UserDefaults.standard.bool(forKey: "swipeVolume") else { return e }
            self.swipeVolume(e)
            return nil
        }
        globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            DispatchQueue.main.async {
                if self?.modalOpen == true { return }
                if self?.model.mode == .history { Log.write("click outside (other app) -> collapse") }
                self?.model.collapse()
            }
        }
        localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            guard let self, !self.modalOpen else { return e }
            // Clicks in the island's own pop-up menus (e.g. a Picker in settings) are not outside clicks.
            if let w = e.window, w !== self.panel, w.level.rawValue >= NSWindow.Level.popUpMenu.rawValue { return e }
            if e.window is NSColorPanel { return e }   // picking a custom color
            if e.window !== self.panel {
                self.model.collapse()
            } else if self.model.mode == .history || self.model.mode == .detail {
                // A click in the window's transparent area (outside the island shape) = outside click.
                // The island is always at the top center of the window; use only its size (the stored position
                // can be stale after the window is resized).
                var p = self.host.convert(e.locationInWindow, from: nil)
                if !self.host.isFlipped { p.y = self.host.bounds.height - p.y }
                let r = self.model.islandRect
                let hit = CGRect(x: (self.host.bounds.width - r.width) / 2, y: 0,
                                 width: r.width, height: r.maxY).insetBy(dx: -4, dy: -4)
                if !hit.contains(p) && !self.model.sideRect.insetBy(dx: -4, dy: -4).contains(p) {
                    Log.write("click in transparent area -> collapse")
                    self.model.collapse()
                    return nil
                }
            }
            return e
        }

        // @Published fires before the value changes -> update on the next tick.
        Publishers.Merge4(model.$mode.map { _ in () },
                          model.$isFullscreen.map { _ in () },
                          model.$menuBarRevealed.map { _ in () },
                          NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.updatePanel() }
            .store(in: &cancellables)

        // Idle width changed in Settings -> resize.
        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, !self.model.hasNotch else { return }
                let w = UserDefaults.standard.double(forKey: "idleWidth")
                let h = UserDefaults.standard.double(forKey: "idleHeight")
                if (w > 0 && abs(self.model.notchSize.width - w) > 0.5)
                    || (h > 0 && abs(self.model.notchSize.height - h) > 0.5) { self.layout() }
            }
            .store(in: &cancellables)

        // Reply mode: make the panel key so it can be typed in; done -> give up focus.
        model.$replying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self else { return }
                if on { self.panel.makeKey() } else { self.giveFocusBack() }
            }
            .store(in: &cancellables)

        // Code tab open: the panel takes keyboard input (prompt field); closed -> give focus back.
        Publishers.CombineLatest(model.$mode, model.$tab)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] mode, tab in
                guard let self else { return }
                if mode == .history && tab == .code {
                    self.panel.makeKey()
                } else if !self.model.replying {
                    self.giveFocusBack()
                }
            }
            .store(in: &cancellables)

        // Remember the app the user was in (their editor / terminal) to hand focus back to it.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification,
                                                          object: nil, queue: .main) { [weak self] n in
            guard let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
            self?.lastApp = app
        }
        lastApp = NSWorkspace.shared.frontmostApplication

        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.layout()
            self?.scheduleFullscreenCheck()
        }

        // Entering / leaving fullscreen = switching Spaces; switching apps can also change it.
        let ws = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.didActivateApplicationNotification] {
            ws.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.scheduleFullscreenCheck()
            }
        }
        checkFullscreen()
    }

    private var screen: NSScreen {
        NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main ?? NSScreen.screens[0]
    }

    /// Window as big as the idle pill (doesn't block the menu bar), grows when there is content.
    private func frame(expanded: Bool) -> NSRect {
        let f = screen.frame
        // Room for a resized Code tab (the window is click-through outside the island).
        let w = expanded ? max(NotchMetrics.panelWidth, min(f.width, 1400)) : model.notchSize.width
        let h = expanded ? max(NotchMetrics.panelHeight, f.height - 40) : model.notchSize.height
        return NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h)
    }

    /// The window always stays full size (never resized, so SwiftUI animations stay smooth).
    /// Clicks are only taken while the cursor is over the island shape; otherwise they pass through.
    private func updatePanel() {
        updateMouse()
    }

    /// Island shape in screen coordinates (the island is always at the top center of the window).
    private var islandScreenRect: NSRect {
        let r = model.islandRect
        let f = panel.frame
        let w = max(r.width, 1), h = max(r.maxY, 1)
        return NSRect(x: f.midX - w / 2, y: f.maxY - h, width: w, height: h).insetBy(dx: -2, dy: -2)
    }

    /// The side card in screen coordinates (window coordinates are top-left based).
    private var sideScreenRect: NSRect { screenRect(model.sideRect) }
    private var satelliteScreenRect: NSRect { screenRect(model.satelliteRect) }

    private func screenRect(_ r: CGRect) -> NSRect {
        guard r.width > 0 else { return .zero }
        let f = panel.frame
        return NSRect(x: f.minX + r.minX, y: f.maxY - r.maxY, width: r.width, height: r.height).insetBy(dx: -2, dy: -2)
    }

    private var hoverWork: DispatchWorkItem?

    private var menuBarTimer: Timer?
    private var menuBarDeadline = Date.distantPast
    /// Where the island waits while the menu bar is hidden.
    private static let menuBarHiddenOffset: CGFloat = -60

    /// Fullscreen hides the menu bar until the cursor reaches the top. Follow it frame by frame
    /// while it can move: from the cursor touching the top edge, and while the bar is down.
    private func watchMenuBar() {
        guard model.isFullscreen else { stopMenuBarTimer(); checkMenuBar(); return }
        guard model.menuBarRevealed || NSEvent.mouseLocation.y >= screen.frame.maxY - 3 else { return }
        menuBarDeadline = Date().addingTimeInterval(1)
        runMenuBarTimer(every: 1 / 60)
    }

    /// Every frame while the bar can move; a few times a second while it just stays down (it can
    /// leave without the cursor moving, e.g. a menu closed with Esc); not at all while hidden.
    private func runMenuBarTimer(every interval: TimeInterval) {
        if let t = menuBarTimer, t.timeInterval == interval { return }
        stopMenuBarTimer()
        let t = Timer(timeInterval: interval, repeats: true) { [weak self] _ in
            guard let self else { return }
            self.checkMenuBar()
            let sliding = self.model.menuBarRevealed && self.model.menuBarOffset != 0
            if sliding || Date() <= self.menuBarDeadline { self.runMenuBarTimer(every: 1 / 60) }
            else if self.model.menuBarRevealed { self.runMenuBarTimer(every: 0.2) }
            else { self.stopMenuBarTimer() }
        }
        RunLoop.main.add(t, forMode: .common)
        menuBarTimer = t
    }

    private func stopMenuBarTimer() {
        menuBarTimer?.invalidate()
        menuBarTimer = nil
    }

    private func checkMenuBar() {
        let offset = model.isFullscreen ? menuBarPosition() : nil
        let shown = offset != nil
        let y = model.isFullscreen ? offset ?? Self.menuBarHiddenOffset : 0
        guard model.menuBarRevealed != shown || model.menuBarOffset != y else { return }
        // The menu bar's own movement is the animation.
        var t = Transaction()
        t.disablesAnimations = true
        withTransaction(t) {
            if model.menuBarOffset != y { model.menuBarOffset = y }
            if model.menuBarRevealed != shown { model.menuBarRevealed = shown }
        }
    }

    /// The menu bar's distance from the top edge in fullscreen (0 = fully down), nil when hidden.
    private func menuBarPosition() -> CGFloat? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let f = screen.frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? f.height
        let top = primaryHeight - f.maxY   // top edge of this screen in window-list coordinates
        // macOS 27: status items have no windows of their own any more; the bar itself is one
        // window that is on screen only while it is down (or sliding). Before: look for the items.
        let barWindow = ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(majorVersion: 27, minorVersion: 0, patchVersion: 0))
        let level = Int(CGWindowLevelForKey(barWindow ? .mainMenuWindow : .statusWindow))
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        for w in list {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  (w[kCGWindowLayer as String] as? Int) == level,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary),
                  r.minX >= f.minX - 1, r.minX < f.maxX, r.height < 80 else { continue }
            let y = r.minY - top
            if barWindow {
                if abs(r.width - f.width) < 2, y > -80, y < 2 { return min(0, y) }
            } else if abs(y) < 2 {
                return 0
            }
        }
        return nil
    }

    /// Turn a scroll over the idle island into volume steps, with the HUD as feedback.
    private func swipeVolume(_ e: NSEvent) {
        // Momentum after the fingers lift would overshoot.
        guard e.momentumPhase.isEmpty else { return }
        if e.phase == .began { swipeCarry = 0 }
        // Where the fingers went, whatever the natural-scrolling setting: + = up / right.
        let flip: CGFloat = e.isDirectionInvertedFromDevice ? -1 : 1
        let up = e.scrollingDeltaY * flip
        let right = -e.scrollingDeltaX * flip
        var amount = abs(up) >= abs(right) ? up : right
        if UserDefaults.standard.bool(forKey: "swipeVolumeReverse") { amount = -amount }
        let hud = HUDMonitor.shared
        guard var v = hud.currentVolume() else { return }
        if e.hasPreciseScrollingDeltas {
            // Trackpad: about 1/16 of the range per 24 points of finger travel.
            swipeCarry += amount
            let steps = (swipeCarry / 24).rounded(.towardZero)
            guard steps != 0 else { return }
            swipeCarry -= steps * 24
            v += Float(steps) / 16
        } else {
            // Mouse wheel: one notch, one step.
            guard amount != 0 else { return }
            v += amount > 0 ? 1 / 16 : -1 / 16
        }
        v = min(1, max(0, (v * 16).rounded() / 16))
        hud.userSetVolume(v)
        ActivityCenter.shared.showHUD(.init(kind: .volume, value: Double(v), muted: v == 0))
    }

    private func updateMouse() {
        if modalOpen { return }
        watchMenuBar()
        let inside = model.resizing || (model.visible && (islandScreenRect.contains(NSEvent.mouseLocation)
            || sideScreenRect.contains(NSEvent.mouseLocation) || satelliteScreenRect.contains(NSEvent.mouseLocation)))
        if panel.ignoresMouseEvents == inside { panel.ignoresMouseEvents = !inside }
        if model.hovering != inside {
            model.hovering = inside
            // Open when the cursor rests on the island for a moment ("hoverExpand" setting).
            hoverWork?.cancel()
            if inside, model.mode == .idle, UserDefaults.standard.bool(forKey: "hoverExpand") {
                let w = DispatchWorkItem { [weak self] in
                    guard let self, self.model.hovering, self.model.mode == .idle else { return }
                    self.model.tapIsland()
                }
                hoverWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35, execute: w)
            }
        }
    }

    /// Check a few times because the fullscreen animation takes a while.
    private func scheduleFullscreenCheck() {
        for delay in [0.1, 0.6, 1.2] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.checkFullscreen() }
        }
    }

    /// Fullscreen = the active Space has a layer-0 window of another app covering the whole screen
    /// (a maximized normal window stays below the menu bar, so it doesn't count).
    /// Doesn't depend on the frontmost app, since Rynamic itself may be frontmost.
    private func checkFullscreen() {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let f = screen.frame
        let primaryHeight = NSScreen.screens.first?.frame.height ?? f.height
        let target = CGRect(x: f.minX, y: primaryHeight - f.maxY, width: f.width, height: f.height)
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        let full = list.contains { w in
            guard (w[kCGWindowOwnerPID as String] as? pid_t) != ownPID,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = w[kCGWindowBounds as String] as? NSDictionary,
                  let r = CGRect(dictionaryRepresentation: b as CFDictionary) else { return false }
            return abs(r.minX - target.minX) < 1 && abs(r.minY - target.minY) < 1
                && r.width >= target.width - 1 && r.height >= target.height - 1
        }
        if model.isFullscreen != full { model.isFullscreen = full }
        checkMenuBar()
    }

    func layout() {
        let screen = self.screen
        let f = screen.frame
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            model.hasNotch = true
            model.notchSize = CGSize(width: f.width - left.width - right.width,
                                     height: screen.safeAreaInsets.top)
        } else {
            model.hasNotch = false
            // Fake notch: attached to the top center, as tall as the menu bar.
            let w = UserDefaults.standard.double(forKey: "idleWidth")
            let h = UserDefaults.standard.double(forKey: "idleHeight")
            model.notchSize = CGSize(width: w > 0 ? w : 130, height: h > 0 ? h : NSStatusBar.system.thickness)
        }
        panel.setFrame(frame(expanded: true), display: true)
    }
}

struct BatteryBadge: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var battery = BatteryMonitor.shared

    var body: some View {
        if let p = battery.percent {
            HStack(spacing: 5) {
                Text("\(p)%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                BatteryGlyph(percent: p, charging: battery.charging, fg: fg, bg: bg, scale: 1.15)
            }
            .foregroundStyle(fg)
        }
    }
}

/// Battery icon like the system's: on macOS 27 a rounder body with the fill flush to the outline
/// and a bolt cut out of it while charging; before that a thin outline with a gap around the fill.
struct BatteryGlyph: View {
    let percent: Int
    let charging: Bool
    let fg: Color
    let bg: Color
    var scale: CGFloat = 1
    /// Instead of the usual charging / red / text color.
    var tint: Color? = nil
    var boltScale: CGFloat = 1
    @AppStorage(ChargeColor.key) private var chargeColor = ChargeColor.standard.rawValue

    private var fill: Color {
        if let tint { return tint }
        if charging { return (ChargeColor(rawValue: chargeColor) ?? .standard).color(fg: fg, bg: bg) }
        if percent <= 20 { return Color(hex: "#FF453A") }
        return fg
    }

    var body: some View {
        if #available(macOS 27, *) { solid } else { outlined }
    }

    /// Proportions measured from the macOS 27 battery symbols.
    private var solid: some View {
        let w: CGFloat = 21 * scale, h: CGFloat = 10.5 * scale, line: CGFloat = 1.25 * scale
        let level = CGFloat(min(100, max(0, percent))) / 100
        let shape = RoundedRectangle(cornerRadius: 4 * scale, style: .continuous)
        let bolt = Image(systemName: "bolt.fill").font(.system(size: 9.5 * scale, weight: .bold))
        let gap: CGFloat = 1 * scale
        return HStack(spacing: 1 * scale) {
            ZStack {
                ZStack(alignment: .leading) {
                    shape.strokeBorder(fill, lineWidth: line)
                    Rectangle().fill(fill)
                        .frame(width: level >= 1 ? w : line + (w - line * 2) * level)
                }
                .frame(width: w, height: h)   // the bolt is taller and must not stretch the body
                .clipShape(shape)
                if charging {
                    // Cut the bolt's outline out of the body, so it reads on any island color.
                    ForEach(0..<8, id: \.self) { i in
                        let angle = Double(i) * .pi / 4
                        bolt.scaleEffect(boltScale).offset(x: cos(angle) * gap, y: sin(angle) * gap)
                    }
                    .blendMode(.destinationOut)
                    bolt.scaleEffect(boltScale).foregroundStyle(fg)
                }
            }
            .frame(width: w, height: h)
            .compositingGroup()
            UnevenRoundedRectangle(bottomTrailingRadius: 2 * scale, topTrailingRadius: 2 * scale)
                .fill(fill)
                .frame(width: 1.5 * scale, height: 4 * scale)
        }
    }

    private var outlined: some View {
        let w: CGFloat = 21 * scale, h: CGFloat = 10.5 * scale, inset: CGFloat = 2 * scale
        return HStack(spacing: 1 * scale) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3 * scale, style: .continuous)
                    .strokeBorder(fg.opacity(0.4), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.6 * scale, style: .continuous)
                    .fill(fill)
                    .frame(width: max(1.5 * scale, (w - inset * 2) * CGFloat(min(100, percent)) / 100))
                    .padding(inset)
                if charging {
                    Image(systemName: "bolt.fill")
                        .font(.system(size: 7.5 * scale, weight: .black))
                        .foregroundStyle(fg)
                        .shadow(color: bg.opacity(0.9), radius: 0.6)
                        .scaleEffect(boltScale)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(width: w, height: h)
            RoundedRectangle(cornerRadius: 0.8 * scale)
                .fill(fg.opacity(0.4))
                .frame(width: 1.4 * scale, height: 3.6 * scale)
        }
    }
}

/// Small info on the right of the idle pill. Each item can be turned on in Settings.
struct IdleInfo: View {
    let fg: Color
    let bg: Color
    let historyCount: Int
    var hovered = false
    @AppStorage("idleShowBatteryPercent") private var showPercent = true
    @AppStorage("idleHoverPercent") private var hoverPercent = true
    @AppStorage("idleShowCount") private var showCount = false
    @AppStorage("idleShowDate") private var showDate = false
    @AppStorage("idleShowClock") private var showClock = false
    @AppStorage("idleShowBattery") private var showBattery = false
    @ObservedObject private var battery = BatteryMonitor.shared
    @ObservedObject private var bridge = AppBridge.shared

    var body: some View {
        HStack(spacing: 7) {
            if showCount && historyCount > 0 {
                Text("\(historyCount)")
                    .font(.system(size: 9, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(fg.opacity(0.18)))
            }
            // Unread chats an app reports over the bridge (e.g. a WhatsApp client).
            if showCount && bridge.totalUnread > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "bubble.left.fill").font(.system(size: 7.5, weight: .bold))
                    Text(bridge.totalUnread > 99 ? "99+" : "\(bridge.totalUnread)")
                }
                .font(.system(size: 9, weight: .bold)).monospacedDigit()
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(Capsule().fill(IslandColors.green.opacity(0.3)))
                .help("Unread chats")
            }
            if showDate || showClock {
                TimelineView(.everyMinute) { ctx in
                    HStack(spacing: 5) {
                        if showDate {
                            Text(ctx.date, format: .dateTime.weekday(.abbreviated).day())
                                .foregroundStyle(fg.opacity(0.7))
                        }
                        if showClock { Text(ctx.date, format: .dateTime.hour().minute()) }
                    }
                }
            }
            if showBattery || (hovered && hoverPercent), let p = battery.percent {
                HStack(spacing: 4) {
                    if (showBattery && showPercent) || (hovered && hoverPercent) {
                        Text("\(p)%").transition(.opacity.combined(with: .scale(scale: 0.7, anchor: .trailing)))
                    }
                    BatteryGlyph(percent: p, charging: battery.charging, fg: fg, bg: bg)
                }
            }
        }
        .font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
        .foregroundStyle(fg.opacity(0.9))
        .lineLimit(1)
    }
}

/// Three diagonal lines, like a window's resize corner.
struct ResizeGripShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        for k in [0.0, 0.4, 0.8] {
            p.move(to: CGPoint(x: r.maxX, y: r.minY + r.height * k))
            p.addLine(to: CGPoint(x: r.minX + r.width * k, y: r.maxY))
        }
        return p
    }
}

extension NSCursor {
    /// The system's diagonal window-resize cursor (falls back to the crosshair).
    static var diagonalResize: NSCursor {
        let sel = NSSelectorFromString("_windowResizeNorthWestSouthEastCursor")
        if NSCursor.responds(to: sel), let c = NSCursor.perform(sel)?.takeUnretainedValue() as? NSCursor { return c }
        return .crosshair
    }
}

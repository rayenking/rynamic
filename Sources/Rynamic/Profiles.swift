import SwiftUI

/// A named set of the settings that decide how the island looks and behaves.
struct IslandProfile: Identifiable, Equatable {
    let id: String
    var name: String
    var values: [String: NSObject]
}

/// Saves the current setup under a name and switches between saved ones.
final class Profiles: ObservableObject {
    static let shared = Profiles()
    private static let listKey = "profiles", activeKey = "activeProfile"

    /// What a profile holds, with the value used while a setting was never touched.
    /// Left out on purpose: permissions, reading or hiding system banners, replacing the system
    /// HUD, the coding agent and what it may do. Switching a look must not change those.
    static let settings: [String: NSObject] = {
        var all: [String: Any] = [
            // Look
            IslandLook.key: IslandLook.standard.rawValue, "islandStyle": "notch",
            IslandColors.modeKey: "reverse", IslandColors.customKey: IslandColors.defaultCustom,
            ChargeColor.key: ChargeColor.standard.rawValue,
            CodeLook.key: CodeLook.standard.rawValue, "codeTheme": "rynamic",
            "idleWidth": 130.0, "idleHeight": Double(NSStatusBar.system.thickness),
            "logoSize": 10.0, "tabIconSize": 13.0,
            // Idle island
            "showIdleIsland": true, "idleShowBattery": false, "idleShowBatteryPercent": true,
            "idleShowClock": false, "idleShowDate": false, "idleShowCount": false,
            "idleHoverGrow": 3.0, "idleHoverPercent": true,
            // Open island
            "nowPlaying": true, "nowPlayingPill": true, "homeCard": "auto", QuranStore.enabledKey: false,
            "homeCalendar": true, "homeMirror": true, "tabHome": true, "tabNotifs": true,
            "tabShelf": true, "tabMenu": true, "headerControls": true,
            // Behavior
            "hudEnabled": true, "hoverExpand": false, "hapticFeedback": true,
            "swipeVolume": true, "swipeVolumeReverse": false,
            "hideInFullscreen": false, "notifInFullscreen": true,
        ]
        for k in ["laCharging", "laUnplug", "laFullCharge", "laLowBattery", "laLowPower", "laDevice", "laMute",
                  "laCapsLock", "laCall", "laGame", "laUnlock", "laOpenCode"] { all[k] = true }
        return all.compactMapValues { $0 as? NSObject }
    }()

    @Published private(set) var list: [IslandProfile] = []
    @Published private(set) var activeID: String?
    /// The settings right now.
    @Published private(set) var current: [String: NSObject] = [:]
    /// The setup that was replaced by a profile without being saved anywhere.
    @Published private(set) var before: [String: NSObject]?

    private var beforeID: String?

    /// What was applied last. The island gives Santoryu colors their own code theme, except when
    /// the profile chose another one (see `NotchView`).
    private var applied: [String: NSObject] = [:]
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        list = (defaults.array(forKey: Self.listKey) as? [[String: Any]] ?? []).compactMap {
            guard let id = $0["id"] as? String, let name = $0["name"] as? String,
                  let values = $0["values"] as? [String: NSObject] else { return nil }
            return IslandProfile(id: id, name: name, values: values)
        }
        activeID = defaults.string(forKey: Self.activeKey)
        current = read()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let now = self.read()
            if now != self.current { self.current = now }
        }
    }

    var active: IslandProfile? { list.first { $0.id == activeID } }
    /// The profile in use was changed since it was saved.
    var edited: Bool { active.map { !matches($0) } ?? false }

    func save(name: String) {
        current = read()
        let p = IslandProfile(id: UUID().uuidString, name: unique(name), values: current)
        list.append(p)
        activeID = p.id
        before = nil
        store()
    }

    /// Put the current settings into a saved profile.
    func update(_ id: String) {
        guard let i = list.firstIndex(where: { $0.id == id }) else { return }
        current = read()
        list[i].values = current
        activeID = id
        before = nil
        store()
    }

    func rename(_ id: String, to name: String) {
        guard let i = list.firstIndex(where: { $0.id == id }), !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        list[i].name = unique(name, except: id)
        store()
    }

    func delete(_ id: String) {
        list.removeAll { $0.id == id }
        if activeID == id { activeID = nil }
        store()
    }

    func use(_ id: String) {
        guard let p = list.first(where: { $0.id == id }) else { return }
        current = read()
        let unsaved = list.contains(where: matches) ? nil : current
        let previous = activeID
        apply(p.values)
        activeID = id
        before = unsaved
        beforeID = previous
        store()
    }

    /// Back to the setup that `use` replaced.
    func undo() {
        guard let old = before else { return }
        apply(old)
        activeID = list.contains { $0.id == beforeID } ? beforeID : nil
        before = nil
        store()
    }

    func keepsCodeTheme(mode: String) -> Bool {
        applied[IslandColors.modeKey] == mode as NSString
            && applied["codeTheme"] == defaults.string(forKey: "codeTheme") as NSString?
    }

    // MARK: - Internal

    private func read() -> [String: NSObject] {
        Self.settings.reduce(into: [:]) { $0[$1.key] = defaults.object(forKey: $1.key) as? NSObject ?? $1.value }
    }

    /// A profile from an older version may not know every setting; those don't count.
    private func matches(_ p: IslandProfile) -> Bool {
        p.values.allSatisfy { Self.settings[$0.key] == nil || current[$0.key] == $0.value }
    }

    private func apply(_ values: [String: NSObject]) {
        applied = values
        let quran = defaults.bool(forKey: QuranStore.enabledKey)
        for (key, value) in values where Self.settings[key] != nil && current[key] != value {
            defaults.set(value, forKey: key)
        }
        current = read()
        if defaults.bool(forKey: QuranStore.enabledKey) != quran { QuranStore.shared.enabledChanged() }
    }

    private func store() {
        defaults.set(list.map { ["id": $0.id, "name": $0.name, "values": $0.values] as [String: Any] }, forKey: Self.listKey)
        defaults.set(activeID, forKey: Self.activeKey)
    }

    /// "Work", "Work 2", "Work 3"; without a name "Profile 1", "Profile 2".
    private func unique(_ raw: String, except id: String? = nil) -> String {
        let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let taken = Set(list.filter { $0.id != id }.map { $0.name.lowercased() })
        if !name.isEmpty, !taken.contains(name.lowercased()) { return name }
        let base = name.isEmpty ? "Profile" : name
        return ((name.isEmpty ? 1 : 2)...).lazy.map { "\(base) \($0)" }.first { !taken.contains($0.lowercased()) }!
    }
}

// MARK: - Views

/// A small idle island in a profile's own colors.
struct ProfileSample: View {
    let values: [String: NSObject]
    let dark: Bool

    private func on(_ key: String) -> Bool { (values[key] ?? Profiles.settings[key]) as? Bool ?? false }
    private func text(_ key: String) -> String { (values[key] ?? Profiles.settings[key]) as? String ?? "" }
    private var mode: String { text(IslandColors.modeKey) }

    var bg: Color { IslandColors.background(mode: mode, custom: text(IslandColors.customKey), dark: dark) }
    private var fg: Color {
        switch mode {
        case "santoryu": return Color(hex: "#F2F0E8")
        case "santoryu-light": return Color(hex: "#19231B")
        default: return IslandColors.foreground(for: bg)
        }
    }
    private var charge: Color {
        let c = ChargeColor(rawValue: text(ChargeColor.key)) ?? .standard
        guard c == .theme else { return c.color(fg: fg, bg: bg) }
        return Color(hex: mode == "santoryu" ? "#80B96A" : mode == "santoryu-light" ? "#4F7A42" : "#6FAE6A")
    }

    var body: some View {
        HStack(spacing: 5) {
            RynamicMark().fill(fg).frame(width: 9, height: 9)
            Spacer(minLength: 0)
            if on("idleShowClock") { Text("9:41").font(.system(size: 10, weight: .semibold)) }
            if on("idleShowBattery") { BatteryGlyph(percent: 82, charging: true, fg: fg, bg: bg, scale: 0.8, tint: charge) }
            else { Circle().fill(charge).frame(width: 7, height: 7) }
        }
        .foregroundStyle(fg)
        .padding(.horizontal, 9)
        .frame(width: 104, height: 24)
        .background(shape.fill(bg))
        .overlay(shape.strokeBorder(Color.primary.opacity(0.15), lineWidth: 1))
        .accessibilityHidden(true)
    }

    private var shape: UnevenRoundedRectangle {
        let top: CGFloat = text("islandStyle") == "island" ? 12 : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: 12, bottomTrailingRadius: 12, topTrailingRadius: top, style: .continuous)
    }

    /// "Flow, battery, clock"
    var summary: String {
        var parts = [(IslandLook(rawValue: text(IslandLook.key)) ?? .standard).title]
        for (key, name) in [("idleShowBattery", "battery"), ("idleShowClock", "clock"), ("idleShowDate", "date"),
                            ("idleShowCount", "notification count")] where on(key) { parts.append(name) }
        return parts.joined(separator: ", ")
    }
}

struct ProfilesTab: View {
    @ObservedObject private var profiles = Profiles.shared
    @Environment(\.colorScheme) private var scheme
    @State private var newName = ""
    @State private var renaming: String?
    @State private var draft = ""
    @State private var deleting: IslandProfile?
    @FocusState private var renameFocused: Bool

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Name", text: $newName, prompt: Text("Work, Night, Gaming…")).onSubmit(save)
                    Button("Save", action: save)
                }
            } header: {
                Text("Save the current setup")
            } footer: {
                Text("A profile keeps the layout, colors, size, idle indicators, tabs, live activities and behavior. Permissions, system banners, the system HUD and the coding agent are not part of it.")
                    .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if profiles.before != nil {
                Section {
                    HStack {
                        Text("Your setup before this wasn't saved.")
                        Spacer()
                        Button("Go back to it") { profiles.undo() }
                    }
                }
            }
            if !profiles.list.isEmpty {
                Section("Your profiles") { ForEach(profiles.list) { row($0) } }
            }
        }
        .formStyle(.grouped)
        .alert("Delete \(deleting?.name ?? "")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { p in
            Button("Delete", role: .destructive) { profiles.delete(p.id) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The island keeps its current look.")
        }
    }

    private func row(_ p: IslandProfile) -> some View {
        let sample = ProfileSample(values: p.values, dark: scheme == .dark)
        let on = p.id == profiles.activeID
        return HStack(spacing: 12) {
            sample
            VStack(alignment: .leading, spacing: 2) {
                if renaming == p.id {
                    TextField("Name", text: $draft).labelsHidden().textFieldStyle(.roundedBorder).frame(maxWidth: 180)
                        .focused($renameFocused)
                        .onSubmit { finishRename() }
                        .onExitCommand { renaming = nil }
                        .onChange(of: renameFocused) { _, focused in if !focused { finishRename() } }
                } else {
                    Text(p.name).lineLimit(1)
                    Text(sample.summary).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if on && profiles.edited {
                Button("Save changes") { profiles.update(p.id) }
                Button("Revert") { profiles.use(p.id) }
            } else if on {
                Label("In use", systemImage: "checkmark").font(.callout).foregroundStyle(.secondary)
            } else {
                Button("Use") { profiles.use(p.id) }
            }
            Menu {
                Button("Rename") { draft = p.name; renaming = p.id; DispatchQueue.main.async { renameFocused = true } }
                if !on { Button("Replace with current setup") { profiles.update(p.id) } }
                Divider()
                Button("Delete…", role: .destructive) { deleting = p }
            } label: {
                Image(systemName: "ellipsis")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("More for \(p.name)")
        }
    }

    private func save() {
        profiles.save(name: newName)
        newName = ""
    }

    private func finishRename() {
        guard let id = renaming else { return }
        renaming = nil
        profiles.rename(id, to: draft)
    }
}

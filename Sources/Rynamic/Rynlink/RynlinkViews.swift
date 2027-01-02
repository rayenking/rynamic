import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension Rynlink.Transfer {
    static func size(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    /// "report.pdf, 482 KB" or "3 files, 12 MB"
    var summary: String { total > 0 ? "\(what), \(Self.size(total))" : what }

    var symbol: String {
        switch phase {
        case .done: return "checkmark"
        case .failed: return "exclamationmark.triangle.fill"
        default: return incoming ? "arrow.down" : "arrow.up"
        }
    }

    /// The short line in the pill.
    var pillTitle: String {
        switch phase {
        case .connecting: return "Connecting to \(peer.name)"
        case .waiting: return "Waiting for \(peer.name)"
        case .asking: return peer.name
        case .moving: return what
        case .reconnecting: return "Reconnecting"
        case .done: return incoming ? "Received \(what)" : "Sent to \(peer.name)"
        case .failed: return incoming ? "Not received" : "Not sent"
        }
    }

    func tint(fg: Color) -> Color {
        switch phase {
        case .done: return IslandColors.green
        case .failed: return Color(hex: "#FF9F0A")
        default: return Color(hex: "#0A84FF")
        }
    }
}

/// Buttons that answer a question which appeared by itself: a click in the first 0.6 seconds was
/// meant for something else.
private struct AnswerButtons<Content: View>: View {
    @ViewBuilder let content: (@escaping (@escaping () -> Void) -> Void) -> Content
    @State private var since = Date()
    @State private var ready = false

    var body: some View {
        content { action in if Date().timeIntervalSince(since) >= 0.6 { action() } }
            .opacity(ready ? 1 : 0.45)
            .onAppear {
                since = Date()
                withAnimation(.easeOut(duration: 0.15).delay(0.55)) { ready = true }
            }
    }
}

// MARK: - Pill

/// Files on their way, in the small pill. Somebody who wants to send something gets a taller one
/// with Accept and Decline; it doesn't wait for the cursor like a call does.
struct TransferPill: View {
    let fg: Color
    let k: CGFloat
    var hovered = false
    @ObservedObject private var link = Rynlink.shared
    static let askHeight: CGFloat = 24

    static func width(_ t: Rynlink.Transfer, hovered: Bool) -> CGFloat {
        if t.phase == .asking { return 300 }
        let text = ceil((t.pillTitle as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold)]).width)
        return min(300, max(180, text + 100))
    }

    var body: some View {
        if let t = link.transfer {
            if t.phase == .asking { ask(t) } else { line(t) }
        }
    }

    private func line(_ t: Rynlink.Transfer) -> some View {
        HStack(spacing: 7 * k) {
            Image(systemName: t.symbol).font(.system(size: 10 * k, weight: .bold)).foregroundStyle(t.tint(fg: fg))
                .frame(width: 13 * k)
            Text(t.pillTitle).lineLimit(1).truncationMode(.middle).foregroundStyle(fg.opacity(0.9))
            Spacer(minLength: 6)
            if t.running, hovered {
                Button { link.cancel() } label: {
                    Image(systemName: "xmark").font(.system(size: 8 * k, weight: .black))
                        .frame(width: 17 * k, height: 17 * k)
                        .background(Circle().fill(fg.opacity(0.16))).contentShape(Circle())
                }
                .buttonStyle(.plain).help("Cancel").accessibilityLabel("Cancel")
            } else if t.phase == .moving {
                Text("\(Int(t.fraction * 100))%").foregroundStyle(fg.opacity(0.75)).contentTransition(.numericText())
            } else if t.running {
                SetupSpinner(fg: fg).frame(width: 11 * k, height: 11 * k)
            } else if t.phase == .done, t.incoming {
                Image(systemName: "folder").foregroundStyle(fg.opacity(0.6))
            }
        }
    }

    private func ask(_ t: Rynlink.Transfer) -> some View {
        HStack(spacing: 9 * k) {
            Image(systemName: t.peer.symbol).font(.system(size: 17 * k, weight: .medium)).frame(width: 24 * k)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(t.peer.name) sends").font(.system(size: 12.5 * k, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(t.summary).font(.system(size: 10.5 * k)).lineLimit(1).truncationMode(.middle).foregroundStyle(fg.opacity(0.65))
            }
            Spacer(minLength: 4)
            AnswerButtons { guarded in
                HStack(spacing: 7 * k) {
                    circle("xmark", fg.opacity(0.16), fg, "Decline") { guarded { link.decide(.decline("declined")) } }
                    circle("checkmark", IslandColors.green, .white, "Accept") { guarded { link.decide(.accept) } }
                }
            }
            .id(t.id)
        }
    }

    private func circle(_ symbol: String, _ fill: Color, _ icon: Color, _ help: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12 * k, weight: .bold)).foregroundStyle(icon)
                .frame(width: 30 * k, height: 30 * k)
                .background(Circle().fill(fill)).contentShape(Circle())
        }
        .buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

/// The pill fills up as the files go.
struct TransferWash: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var link = Rynlink.shared

    var body: some View {
        if let t = link.transfer {
            let tint = IslandColors.themed(t.tint(fg: fg), on: bg)
            if t.phase == .asking { RingWash(tint: tint, bg: bg, beats: 3) } else {
                LevelWash(value: level(t), tint: tint, strength: 0.9, creeps: true)
            }
        }
    }

    private func level(_ t: Rynlink.Transfer) -> Double {
        switch t.phase {
        case .done, .failed: return 1
        default: return t.fraction
        }
    }
}

// MARK: - Open island

/// The same transfer above the page: every name, the progress, and what went wrong.
struct TransferRow: View {
    let fg: Color
    let bg: Color
    @ObservedObject private var link = Rynlink.shared

    var body: some View {
        if let t = link.transfer {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: t.running ? t.peer.symbol : t.symbol).font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(t.running ? fg : t.tint(fg: fg))
                    .frame(width: 30, height: 30)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fg.opacity(0.1)))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title(t)).font(.system(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if t.phase == .moving || t.phase == .reconnecting { ProgressBar(fg: fg, value: t.fraction) }
                    Text(detail(t)).font(.system(size: 11)).foregroundStyle(fg.opacity(0.7))
                        .lineLimit(t.phase == .asking ? 4 : 2).fixedSize(horizontal: false, vertical: true)
                    if let n = t.note { Text(n).font(.system(size: 11)).foregroundStyle(fg.opacity(0.7)).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 4)
                buttons(t)
            }
            .padding(.leading, 9).padding(.trailing, 9).padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.07)))
            .foregroundStyle(fg)
        }
    }

    private func title(_ t: Rynlink.Transfer) -> String {
        switch t.phase {
        case .asking: return "\(t.peer.name) sends \(t.summary)"
        case .moving: return (t.incoming ? "From " : "To ") + t.peer.name
        default: return t.pillTitle
        }
    }

    private func detail(_ t: Rynlink.Transfer) -> String {
        switch t.phase {
        case .asking: return t.names.count == 1 ? "It goes to your \(link.config.folder().lastPathComponent) folder." : names(t)
        case .moving: return "\(Rynlink.Transfer.size(t.moved)) of \(Rynlink.Transfer.size(t.total)), \(t.what)"
        case .reconnecting: return "The connection was lost. It goes on from here."
        case .failed(let why): return why
        case .done: return t.summary
        case .connecting, .waiting: return t.summary
        }
    }

    private func names(_ t: Rynlink.Transfer) -> String {
        let more = t.names.count - 5
        return t.names.prefix(5).joined(separator: ", ") + (more > 0 ? " and \(more) more" : "")
    }

    @ViewBuilder private func buttons(_ t: Rynlink.Transfer) -> some View {
        switch t.phase {
        case .asking:
            AnswerButtons { guarded in
                HStack(spacing: 6) {
                    UpdatePill(title: "Decline", fg: fg, filled: false) { guarded { link.decide(.decline("declined")) } }
                    UpdatePill(title: "Accept", fg: fg) { guarded { link.decide(.accept) } }
                }
            }
            .id(t.id)
        case .done:
            if t.incoming { UpdatePill(title: "Show in Finder", fg: fg) { link.reveal() } }
        case .failed:
            if link.canTryAgain { UpdatePill(title: "Try again", fg: fg) { link.tryAgain() } }
        default:
            UpdatePill(title: "Cancel", fg: fg, filled: false) { link.cancel() }
        }
    }
}

/// Where to drop files for a paired device, on the Shelf page.
struct DeviceDrops: View {
    let fg: Color
    var sent: () -> Void = {}
    @ObservedObject private var link = Rynlink.shared

    var body: some View {
        if link.devices.isEmpty {
            Button { RynlinkPages.open() } label: {
                Label("Pair a device to send files to it", systemImage: "laptopcomputer.and.arrow.down")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(0.07)))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: min(link.devices.count, 2)), spacing: 8) {
                ForEach(link.devices) { d in DeviceDrop(device: d, near: link.isNear(d), fg: fg, sent: sent) }
            }
        }
    }
}

private struct DeviceDrop: View {
    let device: RynlinkDevice
    let near: Bool
    let fg: Color
    let sent: () -> Void
    @State private var targeted = false
    @State private var hover = false

    var body: some View {
        let on = IslandColors.foreground(for: fg)
        Button(action: choose) {
            HStack(spacing: 10) {
                Image(systemName: targeted ? "arrow.down" : device.symbol).font(.system(size: 18, weight: .medium)).frame(width: 26)
                    .contentTransition(.symbolEffect(.replace))
                VStack(alignment: .leading, spacing: 1) {
                    Text(device.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 4) {
                        if near, !targeted { Circle().fill(IslandColors.green).frame(width: 6, height: 6) }
                        Text(targeted ? "Let go to send" : near ? "On this network" : "Not seen nearby")
                            .font(.system(size: 11)).opacity(0.7).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12).frame(height: 58)
            .foregroundStyle(targeted ? on : fg)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(targeted ? fg : fg.opacity(hover ? 0.13 : 0.08)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .animation(.easeOut(duration: 0.15), value: targeted)
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            ShelfStore.load(providers) { urls in
                guard !urls.isEmpty else { return }
                Rynlink.shared.send(urls, to: device)
                sent()
            }
            return true
        }
        .help("Drop files here, or click to choose them")
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = false
        p.prompt = "Send"
        p.message = "Choose files to send to \(device.name)"
        sent()
        NSApp.activate(ignoringOtherApps: true)
        p.begin { r in if r == .OK { Rynlink.shared.send(p.urls, to: device) } }
    }
}

// MARK: - Settings

enum RynlinkPages {
    /// Opens Settings on the File sharing page.
    static var open: () -> Void = {}
}

/// The address of a paired device away from home.
private struct FixedAddress: View {
    let device: RynlinkDevice
    @State private var text = ""
    @State private var wrong = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Address away from home", text: $text, prompt: Text("100.x.x.x or a Tailscale name"))
                .focused($focused)
                .onSubmit(save)
                .onChange(of: focused) { _, f in if !f { save() } }
            if wrong { Text("That isn't an address. Type a name or an IP, like 100.101.102.103.").font(.caption).foregroundStyle(.red) }
        }
        .onAppear { text = shown(device.fixed) }
        .onDisappear(perform: save)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { n in
            if (n.object as? NSWindow)?.title == "Rynamic Settings" { save() }
        }
        .onChange(of: device.fixed) { _, f in text = shown(f) }
    }

    /// Without the usual port.
    private func shown(_ f: String?) -> String {
        guard let a = f.flatMap({ RynlinkAddress($0) }) else { return "" }
        return a.port == RynlinkLimits.port ? a.host : a.text
    }

    private func save() {
        let empty = text.trimmingCharacters(in: .whitespaces).isEmpty
        let a = RynlinkAddress(text)
        wrong = !empty && a == nil
        if !wrong { Rynlink.shared.setFixed(a, for: device) }
    }
}

struct RynlinkTab: View {
    @ObservedObject private var link = Rynlink.shared
    @AppStorage(Rynlink.onKey) private var on = false
    @AppStorage(Rynlink.nameKey) private var name = ""
    @AppStorage(Rynlink.folderKey) private var folder = ""
    @State private var address = ""
    @State private var removing: RynlinkDevice?
    @FocusState private var nameFocused: Bool

    var body: some View {
        Form {
            Section {
                Toggle("Share files with your other computers", isOn: $on)
            } footer: {
                small("Drag files onto the island and drop them on a computer's name. They go straight there, encrypted, without a server. Works with Rynamic on a Mac and Rynbar on Windows, on the same network or a VPN like Tailscale. You are asked before anything is received.")
            }
            if on {
                if let t = link.trouble { Section { Label(t, systemImage: "exclamationmark.triangle") } }
                devices
                pairing
                this
            }
        }
        .formStyle(.grouped)
        .onDisappear { link.closePairing() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { n in
            if (n.object as? NSWindow)?.title == "Rynamic Settings" { link.closePairing() }
        }
        .alert("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { d in
            Button("Remove", role: .destructive) { link.remove(d) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The two computers can't send each other files until you pair them again.")
        }
    }

    @ViewBuilder private var devices: some View {
        if !link.devices.isEmpty {
            Section {
                ForEach(link.devices) { d in
                    HStack(spacing: 11) {
                        Image(systemName: d.symbol).font(.system(size: 16)).frame(width: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name).lineLimit(1)
                            Text(link.isNear(d) ? "On this network" : "Not seen nearby").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { removing = d }
                    }
                    FixedAddress(device: d)
                }
            } header: {
                Text("Paired")
            } footer: {
                small("On the same network the address is found by itself. Away from it, Rynamic also tries the one you type here, such as the computer's Tailscale address.")
            }
        }
    }

    @ViewBuilder private var pairing: some View {
        switch link.pairing {
        case nil:
            Section {
                HStack {
                    Text(link.devices.isEmpty ? "No computer is paired yet." : "Another computer")
                    Spacer()
                    Button("Pair a device") { link.openPairing() }
                }
            }
        case .open?, .failed?:
            Section {
                if case .failed(let why) = link.pairing {
                    Label(why, systemImage: "exclamationmark.triangle").fixedSize(horizontal: false, vertical: true)
                }
                ForEach(link.nearby) { n in
                    HStack(spacing: 11) {
                        Image(systemName: n.platform == "windows" ? "pc" : "laptopcomputer").font(.system(size: 16)).frame(width: 24)
                        Text(n.name).lineLimit(1)
                        if link.devices.contains(where: { $0.id == n.id }) { Text("Paired").font(.caption).foregroundStyle(.secondary) }
                        Spacer()
                        Button("Pair") { link.pair(with: n) }
                    }
                }
                if link.nearby.isEmpty {
                    HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Looking for computers").foregroundStyle(.secondary) }
                }
                HStack {
                    TextField("Or type its address", text: $address, prompt: Text("192.168.1.20 or a Tailscale name")).onSubmit(connect)
                    Button("Connect", action: connect).disabled(RynlinkAddress(address) == nil)
                }
                HStack { Spacer(); Button("Stop pairing") { link.closePairing() } }
            } header: {
                Text("Pair a device")
            } footer: {
                small("Open the pairing screen on the other computer too, then pick it here or there. This screen closes by itself after two minutes.")
            }
        case .connecting(let who)?:
            Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Connecting to \(who)"); Spacer(); Button("Stop") { link.closePairing() } } }
        case .compare(let who, let code)?:
            Section {
                VStack(spacing: 10) {
                    Text("Is this the code on \(who)?").font(.headline)
                    Text(code.prefix(3) + " " + code.suffix(3))
                        .font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                        .textSelection(.disabled)
                        .accessibilityLabel(code.map(String.init).joined(separator: " "))
                    Text("Look at both screens. If even one digit differs, somebody else may be in between.")
                        .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    HStack {
                        Button("They don't match") { link.answerCode(false) }
                        Button("The codes match") { link.answerCode(true) }.buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 4)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
            }
        case .waiting(let who)?:
            Section { HStack(spacing: 10) { ProgressView().controlSize(.small); Text("Now confirm it on \(who)"); Spacer(); Button("Stop") { link.closePairing() } } }
        case .done(let who)?:
            Section { Label("Paired with \(who). Drag a file onto the island to send it there.", systemImage: "checkmark.circle") }
        }
    }

    private var this: some View {
        Section("This Mac") {
            TextField("Name", text: $name, prompt: Text(Host.current().localizedName ?? "Mac"))
                .focused($nameFocused)
                .onSubmit { link.renamed() }
                .onChange(of: nameFocused) { _, f in if !f { link.renamed() } }
            LabeledContent("Save files to") {
                HStack {
                    Text(link.config.folder().lastPathComponent).lineLimit(1)
                    Button("Choose") { pickFolder() }
                    if !folder.isEmpty { Button("Use Downloads") { folder = "" } }
                }
            }
            if let p = link.port {
                LabeledContent("Address") {
                    Text(Self.addresses().map { p == RynlinkLimits.port ? $0 : "\($0):\(p)" }.joined(separator: "\n"))
                        .multilineTextAlignment(.trailing).textSelection(.enabled)
                }
            }
        }
    }

    private func connect() {
        guard let a = RynlinkAddress(address) else { return }
        link.pair(address: a)
    }

    private func pickFolder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Choose"
        p.directoryURL = link.config.folder()
        if p.runModal() == .OK, let u = p.url { folder = u.path }
    }

    private func small(_ t: String) -> some View {
        Text(t).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// IPv4 addresses of this Mac that another computer could use.
    static func addresses() -> [String] {
        guard !DemoMode.isOn else { return ["192.168.1.20"] }
        var out: [String] = [], first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        var p = first
        while let a = p {
            p = a.pointee.ifa_next
            guard let sa = a.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET), a.pointee.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  a.pointee.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let s = String(cString: host)
            if !s.hasPrefix("169.254.") { out.append(s) }
        }
        return out
    }
}

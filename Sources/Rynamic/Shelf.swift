import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// File shelf: drop files on the island to hold them, drag them out to use them,
/// or send them with AirDrop. Only references (paths) are kept, not copies.
final class ShelfStore: ObservableObject {
    static let shared = ShelfStore()
    @Published private(set) var urls: [URL] = []
    private let key = "shelfItems"

    private init() {
        urls = (UserDefaults.standard.stringArray(forKey: key) ?? [])
            .map { URL(fileURLWithPath: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    func add(_ new: [URL]) {
        let fresh = new.filter { u in !urls.contains(u) }
        guard !fresh.isEmpty else { return }
        withAnimation(NotchView.morph) { urls.append(contentsOf: fresh) }
        save()
    }

    func remove(_ u: URL) {
        withAnimation(NotchView.morph) { urls.removeAll { $0 == u } }
        save()
    }

    func clear() {
        withAnimation(NotchView.morph) { urls.removeAll() }
        save()
    }

    private func save() { UserDefaults.standard.set(urls.map(\.path), forKey: key) }

    /// Get file URLs from dragged items.
    static func load(_ providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var out: [URL] = []
        let group = DispatchGroup()
        for p in providers where p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { DispatchQueue.main.async { out.append(url) } }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(out) }
    }

    func airDrop(_ items: [URL]) {
        guard !items.isEmpty, let s = NSSharingService(named: .sendViaAirDrop), s.canPerform(withItems: items) else { return }
        s.perform(withItems: items)
    }
}

struct ShelfView: View {
    let fg: Color
    /// Files went to another computer: the island closes and the pill takes over.
    var sent: () -> Void = {}
    @ObservedObject private var link = Rynlink.shared
    @ObservedObject var shelf = ShelfStore.shared
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 8) {
            if link.isOn { DeviceDrops(fg: fg, sent: sent) }
            if IslandPage.shelf.isShown { keep }
        }
        .foregroundStyle(fg)
    }

    private var keep: some View {
        VStack(alignment: .leading, spacing: 8) {
            if shelf.urls.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "tray.and.arrow.down").font(.system(size: 22))
                    Text(link.isOn && !link.devices.isEmpty ? "Drop here to keep them" : "Drop files here").font(.system(size: 12, weight: .medium))
                    Text(link.isOn && !link.devices.isEmpty ? "Drag them out anytime, or send with AirDrop" : "Keep them here, drag them out anytime, or send with AirDrop")
                        .font(.system(size: 10)).foregroundStyle(fg.opacity(0.5)).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 18)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(shelf.urls, id: \.self) { u in ShelfItem(fg: fg, url: u) }
                    }
                    .padding(.vertical, 2)
                }
                HStack {
                    pill("AirDrop all", "airplayaudio") { shelf.airDrop(shelf.urls) }
                    Spacer()
                    pill("Clear", "trash") { shelf.clear() }
                }
            }
        }
        .padding(8)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(fg.opacity(targeted ? 0.6 : 0.18), style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(fg.opacity(targeted ? 0.1 : 0.03)))
        )
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            ShelfStore.load(providers) { shelf.add($0) }
            return true
        }
    }

    private func pill(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol).font(.system(size: 11, weight: .medium))
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(fg.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

private struct ShelfItem: View {
    let fg: Color
    let url: URL
    @State private var hover = false

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 40, height: 40)
            Text(url.lastPathComponent).font(.system(size: 9.5)).lineLimit(1).truncationMode(.middle)
                .frame(width: 64)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).fill(fg.opacity(hover ? 0.1 : 0)))
        .overlay(alignment: .topTrailing) {
            if hover {
                Button { ShelfStore.shared.remove(url) } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 13)).foregroundStyle(fg.opacity(0.7))
                }
                .buttonStyle(.plain)
                .offset(x: 3, y: -3)
            }
        }
        .onHover { hover = $0 }
        .onDrag { NSItemProvider(contentsOf: url) ?? NSItemProvider() }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(url) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            Button("AirDrop") { ShelfStore.shared.airDrop([url]) }
            if Rynlink.shared.isOn {
                ForEach(Rynlink.shared.devices) { d in Button("Send to \(d.name)") { Rynlink.shared.send([url], to: d) } }
            }
            Divider()
            Button("Remove from shelf") { ShelfStore.shared.remove(url) }
        }
        .help(url.path)
    }
}

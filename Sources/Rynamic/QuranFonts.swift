import AppKit
import CoreText
import SwiftUI

/// Arabic fonts for the Quran text. The open-licensed ones (SIL OFL) are downloaded from the
/// Google Fonts repository the first time they're picked and kept in Application Support.
/// LPMQ Isep Misbah (Kemenag's Indonesian mushaf font) is used only when the user installed it.
final class QuranFonts: ObservableObject {
    static let shared = QuranFonts()

    struct Choice: Hashable {
        let id: String
        let name: String
        /// Download URL (nil: system font, or one the user installs).
        let url: String?
        /// Relative size: fonts draw Arabic at quite different sizes.
        let scale: CGFloat
    }

    static let choices: [Choice] = [
        .init(id: "system", name: "System", url: nil, scale: 1),
        .init(id: "amiri", name: "Amiri Quran",
              url: "https://github.com/google/fonts/raw/main/ofl/amiriquran/AmiriQuran-Regular.ttf", scale: 1.05),
        .init(id: "scheherazade", name: "Scheherazade",
              url: "https://github.com/google/fonts/raw/main/ofl/scheherazadenew/ScheherazadeNew-Regular.ttf", scale: 1.25),
        .init(id: "noto", name: "Noto Naskh",
              url: "https://github.com/google/fonts/raw/main/ofl/notonaskharabic/NotoNaskhArabic%5Bwght%5D.ttf", scale: 1.05),
        .init(id: "lpmq", name: "LPMQ (Kemenag)", url: nil, scale: 1.1),
    ]

    /// Font family per choice, once it's ready to draw.
    @Published private(set) var families: [String: String] = [:]
    @Published private(set) var downloading: Set<String> = []
    @Published private(set) var failed: Set<String> = []

    private let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Rynamic/Fonts", isDirectory: true)

    private init() {
        for c in Self.choices where c.url != nil {
            let file = folder.appendingPathComponent("\(c.id).ttf")
            if FileManager.default.fileExists(atPath: file.path) { register(c.id, file) }
        }
        if let lpmq = Self.installedLPMQ { families["lpmq"] = lpmq }
    }

    /// The LPMQ family if the user installed it (names vary between releases).
    static var installedLPMQ: String? {
        NSFontManager.shared.availableFontFamilies.first {
            let f = $0.lowercased()
            return f.contains("lpmq") || f.contains("isep misbah") || f.contains("isepmisbah")
        }
    }

    static var selectedID: String { UserDefaults.standard.string(forKey: "quranFont") ?? "system" }

    /// Choices that can be picked now: LPMQ only when installed.
    var available: [Choice] { Self.choices.filter { $0.id != "lpmq" || families["lpmq"] != nil } }

    /// The font for Arabic text at `size` (falls back to the system font until it's ready).
    func font(size: CGFloat) -> Font {
        let id = Self.selectedID
        guard let c = Self.choices.first(where: { $0.id == id }), let family = families[id] else {
            return .system(size: size)
        }
        return .custom(family, size: size * c.scale)
    }

    /// Picked in Settings or the reader: download it if needed.
    func select(_ id: String) {
        UserDefaults.standard.set(id, forKey: "quranFont")
        objectWillChange.send()
        if id == "lpmq", let lpmq = Self.installedLPMQ { families["lpmq"] = lpmq }
        guard let c = Self.choices.first(where: { $0.id == id }), let s = c.url, families[id] == nil,
              !downloading.contains(id), let url = URL(string: s) else { return }
        downloading.insert(id)
        failed.remove(id)
        URLSession.shared.downloadTask(with: url) { [weak self] tmp, response, error in
            guard let self else { return }
            let file = self.folder.appendingPathComponent("\(id).ttf")
            let ok = (response as? HTTPURLResponse)?.statusCode == 200 && tmp != nil
            if ok, let tmp {
                try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                try? FileManager.default.removeItem(at: file)
                try? FileManager.default.moveItem(at: tmp, to: file)
            }
            DispatchQueue.main.async {
                self.downloading.remove(id)
                if ok, FileManager.default.fileExists(atPath: file.path) {
                    self.register(id, file)
                } else {
                    self.failed.insert(id)
                    Log.write("quran font: could not download \(id) (\(error?.localizedDescription ?? "bad response"))")
                }
            }
        }.resume()
    }

    private func register(_ id: String, _ file: URL) {
        var err: Unmanaged<CFError>?
        CTFontManagerRegisterFontsForURL(file as CFURL, .process, &err)
        // Already registered (e.g. a second call) is fine; read the family from the file itself.
        guard let descs = CTFontManagerCreateFontDescriptorsFromURL(file as CFURL) as? [CTFontDescriptor],
              let first = descs.first,
              let family = CTFontDescriptorCopyAttribute(first, kCTFontFamilyNameAttribute) as? String else {
            failed.insert(id)
            Log.write("quran font: \(id) is not a usable font file")
            return
        }
        families[id] = family
    }
}

/// Font picker row: a chip per font, with a spinner while one downloads.
struct QuranFontPicker: View {
    let fg: Color
    @ObservedObject private var fonts = QuranFonts.shared
    @AppStorage("quranFont") private var selected = "system"

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(fonts.available, id: \.id) { c in
                    let on = selected == c.id
                    Button { fonts.select(c.id) } label: {
                        HStack(spacing: 4) {
                            if fonts.downloading.contains(c.id) {
                                ProgressView().controlSize(.mini)
                            }
                            Text(c.name).font(.system(size: 11, weight: on ? .semibold : .regular))
                        }
                        .padding(.horizontal, 9).frame(height: 24)
                        .background(Capsule().fill(fg.opacity(on ? 0.16 : 0.06)))
                        .overlay(Capsule().stroke(on ? IslandColors.quranAccent(fg: fg) : .clear, lineWidth: 1))
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(fg.opacity(on ? 1 : 0.75))
                }
            }
            }
            if fonts.failed.contains(selected) {
                Text("Couldn't download the font. Check your connection.").font(.system(size: 10)).foregroundStyle(fg.opacity(0.5))
            } else if fonts.families["lpmq"] == nil {
                Text("Install LPMQ Isep Misbah from Kemenag to use the Indonesian mushaf style.")
                    .font(.system(size: 10)).foregroundStyle(fg.opacity(0.45))
            }
        }
    }
}

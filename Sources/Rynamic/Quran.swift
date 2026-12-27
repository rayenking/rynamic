import AVFoundation
import SwiftUI

/// Quran text, Indonesian translation and recitations from equran.id (API v2).
/// Each surah is downloaded once and kept in Application Support, so it works offline afterwards.
struct QuranAyah: Codable, Identifiable, Equatable {
    let nomorAyat: Int
    let teksArab: String
    let teksLatin: String
    let teksIndonesia: String
    let audio: [String: String]?
    var id: Int { nomorAyat }
}

struct QuranSurah: Codable {
    let nomor: Int
    let nama: String
    let namaLatin: String
    let jumlahAyat: Int
    let arti: String
    let ayat: [QuranAyah]
}

struct QuranReciter: Hashable {
    let id: String
    let name: String
    /// Quran.com recitation id (audio + word timings).
    let qc: Int?
    /// equran.id audio key.
    let eq: String?
    /// Quran.com has the whole surah as one file (verses read joined aren't cut); all but Tablawi.
    var wholeSurah: Bool { qc != nil && qc != 11 }
}

struct QuranRef: Equatable, Hashable {
    let surah: Int
    let ayah: Int
}

final class QuranStore: ObservableObject {
    static let shared = QuranStore()
    static let enabledKey = "quranEnabled"
    /// Off until turned on in Settings: nothing about the Quran is shown and nothing is downloaded.
    static var isOn: Bool { UserDefaults.standard.bool(forKey: enabledKey) }

    /// Verses per surah (6236 in all), so a verse can be picked before anything is downloaded.
    static let counts = [7, 286, 200, 176, 120, 165, 206, 75, 129, 109, 123, 111, 43, 52, 99, 128, 111, 110, 98, 135,
                         112, 78, 118, 64, 77, 227, 93, 88, 69, 60, 34, 30, 73, 54, 45, 83, 182, 88, 75, 85,
                         54, 53, 89, 59, 37, 35, 38, 29, 18, 45, 60, 49, 62, 55, 78, 96, 29, 22, 24, 13,
                         14, 11, 11, 18, 12, 12, 30, 52, 52, 44, 28, 28, 20, 56, 40, 31, 50, 40, 46, 42,
                         29, 19, 36, 25, 22, 17, 19, 26, 30, 20, 15, 21, 11, 8, 8, 19, 5, 8, 8, 11,
                         11, 8, 3, 9, 5, 4, 7, 3, 6, 3, 5, 4, 5, 6]
    static let total = 6236
    /// Surah names, so the picker works offline (transliteration as equran.id spells it).
    static let names = ["Al-Fatihah", "Al-Baqarah", "Ali 'Imran", "An-Nisa'", "Al-Ma'idah", "Al-An'am", "Al-A'raf", "Al-Anfal", "At-Taubah", "Yunus",
                        "Hud", "Yusuf", "Ar-Ra'd", "Ibrahim", "Al-Hijr", "An-Nahl", "Al-Isra'", "Al-Kahf", "Maryam", "Taha",
                        "Al-Anbiya'", "Al-Hajj", "Al-Mu'minun", "An-Nur", "Al-Furqan", "Asy-Syu'ara'", "An-Naml", "Al-Qasas", "Al-'Ankabut", "Ar-Rum",
                        "Luqman", "As-Sajdah", "Al-Ahzab", "Saba'", "Fatir", "Yasin", "As-Saffat", "Sad", "Az-Zumar", "Ghafir",
                        "Fussilat", "Asy-Syura", "Az-Zukhruf", "Ad-Dukhan", "Al-Jasiyah", "Al-Ahqaf", "Muhammad", "Al-Fath", "Al-Hujurat", "Qaf",
                        "Az-Zariyat", "At-Tur", "An-Najm", "Al-Qamar", "Ar-Rahman", "Al-Waqi'ah", "Al-Hadid", "Al-Mujadilah", "Al-Hasyr", "Al-Mumtahanah",
                        "As-Saff", "Al-Jumu'ah", "Al-Munafiqun", "At-Tagabun", "At-Talaq", "At-Tahrim", "Al-Mulk", "Al-Qalam", "Al-Haqqah", "Al-Ma'arij",
                        "Nuh", "Al-Jinn", "Al-Muzzammil", "Al-Muddassir", "Al-Qiyamah", "Al-Insan", "Al-Mursalat", "An-Naba'", "An-Nazi'at", "'Abasa",
                        "At-Takwir", "Al-Infitar", "Al-Mutaffifin", "Al-Insyiqaq", "Al-Buruj", "At-Tariq", "Al-A'la", "Al-Gasyiyah", "Al-Fajr", "Al-Balad",
                        "Asy-Syams", "Al-Lail", "Ad-Duha", "Al-Insyirah", "At-Tin", "Al-'Alaq", "Al-Qadr", "Al-Bayyinah", "Az-Zalzalah", "Al-'Adiyat",
                        "Al-Qari'ah", "At-Takasur", "Al-'Asr", "Al-Humazah", "Al-Fil", "Quraisy", "Al-Ma'un", "Al-Kausar", "Al-Kafirun", "An-Nasr",
                        "Al-Lahab", "Al-Ikhlas", "Al-Falaq", "An-Nas"]
    /// Indonesian meanings (equran.id), searchable in the surah picker.
    static let meanings = [
                           "Pembukaan", "Sapi", "Keluarga Imran", "Wanita", "Hidangan", "Binatang Ternak",
                           "Tempat Tertinggi", "Rampasan Perang", "Pengampunan", "Yunus", "Hud", "Yusuf",
                           "Guruh", "Ibrahim", "Hijr", "Lebah", "Memperjalankan Malam Hari", "Goa",
                           "Maryam", "Taha", "Para Nabi", "Haji", "Orang-Orang Mukmin", "Cahaya",
                           "Pembeda", "Para Penyair", "Semut-semut", "Kisah-Kisah", "Laba-Laba", "Romawi",
                           "Luqman", "Sajdah", "Golongan Yang Bersekutu", "Saba'", "Maha Pencipta", "Yasin",
                           "Barisan-Barisan", "Sad", "Rombongan", "Maha Pengampun", "Yang Dijelaskan", "Musyawarah",
                           "Perhiasan", "Kabut", "Berlutut", "Bukit Pasir", "Muhammad", "Kemenangan",
                           "Kamar-Kamar", "Qaf", "Angin yang Menerbangkan", "Bukit Tursina", "Bintang", "Bulan",
                           "Maha Pengasih", "Hari Kiamat", "Besi", "Gugatan", "Pengusiran", "Wanita Yang Diuji",
                           "Barisan", "Jumat", "Orang-Orang Munafik", "Pengungkapan Kesalahan", "Talak", "Pengharaman",
                           "Kerajaan", "Pena", "Hari Kiamat", "Tempat Naik", "Nuh", "Jin",
                           "Orang Yang Berselimut", "Orang Yang Berkemul", "Hari Kiamat", "Manusia", "Malaikat Yang Diutus", "Berita Besar",
                           "Malaikat Yang Mencabut", "Bermuka Masam", "Penggulungan", "Terbelah", "Orang-Orang Curang", "Terbelah",
                           "Gugusan Bintang", "Yang Datang Di Malam Hari", "Maha Tinggi", "Hari Kiamat", "Fajar", "Negeri",
                           "Matahari", "Malam", "Duha", "Lapang", "Buah Tin", "Segumpal Darah",
                           "Kemuliaan", "Bukti Nyata", "Guncangan", "Kuda Yang Berlari Kencang", "Hari Kiamat", "Bermegah-Megahan",
                           "Masa", "Pengumpat", "Gajah", "Quraisy", "Barang Yang Berguna", "Pemberian Yang Banyak",
                           "Orang-Orang kafir", "Pertolongan", "Api Yang Bergejolak", "Ikhlas", "Subuh", "Manusia"]
    /// Quran.com reciters have word timings (highlight); the equran.id ones don't.
    static let reciters: [QuranReciter] = [
        .init(id: "qc7", name: "Mishary Alafasy", qc: 7, eq: "05"),
        .init(id: "qc3", name: "Abdurrahman As-Sudais", qc: 3, eq: "03"),
        .init(id: "qc10", name: "Sa'ud Asy-Syuraim", qc: 10, eq: nil),
        .init(id: "qc4", name: "Abu Bakr Asy-Syatri", qc: 4, eq: nil),
        .init(id: "qc5", name: "Hani Ar-Rifa'i", qc: 5, eq: nil),
        .init(id: "qc6", name: "Mahmoud Khalil Al-Husary", qc: 6, eq: nil),
        .init(id: "qc12", name: "Al-Husary (Muallim)", qc: 12, eq: nil),
        .init(id: "qc2", name: "Abdul Basit (Murattal)", qc: 2, eq: nil),
        .init(id: "qc1", name: "Abdul Basit (Mujawwad)", qc: 1, eq: nil),
        .init(id: "qc9", name: "Al-Minshawi (Murattal)", qc: 9, eq: nil),
        .init(id: "qc8", name: "Al-Minshawi (Mujawwad)", qc: 8, eq: nil),
        .init(id: "qc11", name: "Mohamed At-Tablawi", qc: 11, eq: nil),
        .init(id: "eq01", name: "Abdullah Al-Juhany", qc: nil, eq: "01"),
        .init(id: "eq02", name: "Abdul Muhsin Al-Qasim", qc: nil, eq: "02"),
        .init(id: "eq04", name: "Ibrahim Al-Dossari", qc: nil, eq: "04"),
        .init(id: "eq06", name: "Yasser Al-Dosari", qc: nil, eq: "06"),
    ]

    /// The chosen reciter ("quranReciter"; older builds stored equran.id numbers).
    static var reciter: QuranReciter {
        var id = UserDefaults.standard.string(forKey: "quranReciter") ?? "qc7"
        let legacy = ["01": "eq01", "02": "eq02", "03": "qc3", "04": "eq04", "05": "qc7", "06": "eq06"]
        id = legacy[id] ?? id
        return reciters.first { $0.id == id } ?? reciters[0]
    }

    /// "off", "word" or "letter".
    static var highlightMode: String { UserDefaults.standard.string(forKey: "quranHighlight") ?? "word" }

    @Published private(set) var surahs: [Int: QuranSurah] = [:]
    @Published private(set) var loading: Set<Int> = []
    @Published private(set) var failed: Set<Int> = []
    /// The verse on the Home card.
    @Published private(set) var pick = QuranRef(surah: 1, ayah: 1)
    /// The verse being recited, and whether the audio is running.
    @Published private(set) var playing: QuranRef?
    @Published private(set) var isPlaying = false
    /// Word being recited (0-based, counting only words of `teksArab`), for the highlight.
    @Published private(set) var activeWord: Int?
    /// How far into the active word the reciter is (0...1), for the letter highlight.
    @Published private(set) var activeProgress: Double = 0
    /// Where the reader was left ("Continue reading" on the card).
    @Published private(set) var lastRead: QuranRef?
    /// Saved verses, oldest first.
    @Published private(set) var bookmarks: [QuranRef] = []

    /// Quran.com audio per verse with word timings: "<reciter>-<surah>" -> verse -> data.
    struct TimedVerse: Codable {
        let url: String
        /// [word number from 1, start ms, end ms]
        let segs: [[Int]]
    }
    private var timings: [String: [Int: TimedVerse]] = [:]
    private var timingLoading: Set<String> = []

    /// A whole surah in one file: where each verse starts and ends, and its word timings (ms).
    struct Chapter: Codable {
        let url: String
        /// verse -> [from, to]
        let verses: [Int: [Int]]
        /// verse -> [word number from 1, start, end]
        let segs: [Int: [[Int]]]
    }
    private var chapters: [String: Chapter] = [:]
    private var chapterLoading: Set<String> = []

    private var player: AVQueuePlayer?
    private var endObserver: NSObjectProtocol?
    private var timeObserver: Any?
    private var failObserver: NSObjectProtocol?
    private var stateObserver: NSKeyValueObservation?
    private var itemObservers: [ObjectIdentifier: NSKeyValueObservation] = [:]
    /// Gives up when the audio stays stuck loading this long (offline, server down).
    private static let stallLimit: TimeInterval = 20
    private var stallWork: DispatchWorkItem?
    /// The queued next verse could not be loaded: say so when the current one ends.
    private var nextFailed = false
    /// The reciter changed while paused: resuming starts the verse over with the new one.
    private var staleRecitation = false
    /// Keep reciting the next verses of the surah (reader); off for a single verse (card).
    private var continuous = false
    /// Whole-surah file playing ("<reciter>-<surah>"): the verse comes from the time.
    private var chapterKey: String?
    /// One file per verse: the verse each queued item recites, and which ones have word timings.
    private var queued: [ObjectIdentifier: QuranRef] = [:]
    private var timedItems: Set<ObjectIdentifier> = []
    private let folder = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Rynamic/Quran", isDirectory: true)

    private init() {
        if DemoMode.isOn {
            // Sample data for screenshots: nothing is downloaded.
            surahs[1] = QuranSurah(nomor: 1, nama: "الفاتحة", namaLatin: "Al-Fatihah", jumlahAyat: 7, arti: "The Opening",
                                   ayat: [QuranAyah(nomorAyat: 1, teksArab: "بِسْمِ اللّٰهِ الرَّحْمٰنِ الرَّحِيْمِ",
                                                    teksLatin: "Bismillāhir-raḥmānir-raḥīm(i).",
                                                    teksIndonesia: "In the name of Allah, the Most Gracious, the Most Merciful.",
                                                    audio: nil)])
            return
        }
        let d = UserDefaults.standard
        // Older builds stored equran.id reciter numbers.
        if let old = d.string(forKey: "quranReciter"), !old.hasPrefix("qc"), !old.hasPrefix("eq") {
            d.set(Self.reciter.id, forKey: "quranReciter")
        }
        if d.integer(forKey: "quranReadSurah") > 0 {
            lastRead = QuranRef(surah: d.integer(forKey: "quranReadSurah"), ayah: max(1, d.integer(forKey: "quranReadAyah")))
        }
        bookmarks = (d.stringArray(forKey: "quranBookmarks") ?? []).compactMap(Self.parse)
        refreshPick()
    }

    // MARK: - Reading position and bookmarks

    func setLastRead(_ r: QuranRef) {
        guard !DemoMode.isOn, r != lastRead else { return }
        lastRead = r
        UserDefaults.standard.set(r.surah, forKey: "quranReadSurah")
        UserDefaults.standard.set(r.ayah, forKey: "quranReadAyah")
    }

    func isBookmarked(_ r: QuranRef) -> Bool { bookmarks.contains(r) }

    func toggleBookmark(_ r: QuranRef) {
        if let i = bookmarks.firstIndex(of: r) { bookmarks.remove(at: i) } else { bookmarks.append(r) }
        guard !DemoMode.isOn else { return }
        UserDefaults.standard.set(bookmarks.map { "\($0.surah):\($0.ayah)" }, forKey: "quranBookmarks")
    }

    private static func parse(_ s: String) -> QuranRef? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (1...114).contains(p[0]), p[1] >= 1, p[1] <= counts[p[0] - 1] else { return nil }
        return QuranRef(surah: p[0], ayah: p[1])
    }

    // MARK: - Picking the verse

    private var mode: String { UserDefaults.standard.string(forKey: "quranMode") ?? "daily" }
    private var today: Int { Int(Calendar.current.startOfDay(for: Date()).timeIntervalSince1970 / 86_400) }

    /// A new day: pick the verse for it (once; stays the same for the rest of the day).
    func refreshPick() {
        guard Self.isOn, !DemoMode.isOn else { return }
        let d = UserDefaults.standard
        var index = d.object(forKey: "quranPick") as? Int ?? -1
        if index < 0 || d.integer(forKey: "quranPickDay") != today {
            switch mode {
            case "random": index = Int.random(in: 0..<Self.total)
            case "order": index = index < 0 ? 0 : (index + 1) % Self.total
            default: index = Self.dailyIndex(today)
            }
            d.set(index, forKey: "quranPick")
            d.set(today, forKey: "quranPickDay")
        }
        setPick(index)
    }

    /// Another verse now: the next one in order, otherwise a random one.
    func nextPick() {
        let d = UserDefaults.standard
        let current = d.object(forKey: "quranPick") as? Int ?? 0
        let index = mode == "order" ? (current + 1) % Self.total : Int.random(in: 0..<Self.total)
        d.set(index, forKey: "quranPick")
        d.set(today, forKey: "quranPickDay")
        setPick(index)
    }

    /// Turned on or off in Settings.
    func enabledChanged() {
        if Self.isOn { refreshPick() } else { stop() }
    }

    /// The mode changed in Settings: pick again under the new rule.
    func modeChanged() {
        UserDefaults.standard.removeObject(forKey: "quranPickDay")
        refreshPick()
    }

    private func setPick(_ index: Int) {
        let r = Self.ref(index)
        if r != pick { pick = r }
        load(r.surah)
    }

    /// Spreads the days over the whole Quran (same verse for everyone on the same day).
    static func dailyIndex(_ day: Int) -> Int { Int((UInt64(day) &* 2_654_435_761) % UInt64(total)) }

    static func ref(_ index: Int) -> QuranRef {
        var rest = max(0, index) % total
        for (i, n) in counts.enumerated() {
            if rest < n { return QuranRef(surah: i + 1, ayah: rest + 1) }
            rest -= n
        }
        return QuranRef(surah: 1, ayah: 1)
    }

    func ayah(_ r: QuranRef) -> QuranAyah? {
        surahs[r.surah]?.ayat.first { $0.nomorAyat == r.ayah }
    }

    /// Surahs closest to `query` first: by number, name or meaning, forgiving typos and
    /// spelling ("yasin", "al mulk", "ar rahman", "rahman", "mlk", "sapi" all work).
    static func search(_ query: String) -> [Int] {
        let q = fold(query)
        guard !q.isEmpty else { return Array(1...114) }
        if let n = Int(query.trimmingCharacters(in: .whitespaces)) {
            return (1...114).contains(n) ? [n] + (1...114).filter { $0 != n && String($0).hasPrefix(String(n)) } : []
        }
        var scored: [(Int, Double)] = []
        for n in 1...114 {
            let name = fold(names[n - 1])
            let bare = fold(stripArticle(names[n - 1]))
            let meaning = fold(meanings[n - 1])
            var best = Double.infinity
            for (text, weight) in [(bare, 0.0), (name, 0.05), (meaning, 0.3)] {
                if text == q { best = min(best, weight - 1) }
                else if text.hasPrefix(q) { best = min(best, weight) }
                else if text.contains(q) { best = min(best, weight + 0.1) }
                else {
                    let d = Double(substringDistance(q, in: text))
                    let allowed = max(1.0, Double(q.count) / 3)
                    if d <= allowed { best = min(best, weight + 0.3 + d / Double(q.count)) }
                }
            }
            if best.isFinite { scored.append((n, best)) }
        }
        return scored.sorted { $0.1 != $1.1 ? $0.1 < $1.1 : $0.0 < $1.0 }.map(\.0)
    }

    /// Lowercase letters and digits only, accents and apostrophes dropped.
    private static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil)
            .lowercased().filter { $0.isLetter || $0.isNumber }
    }

    /// "Al-Mulk" -> "Mulk", "Asy-Syams" -> "Syams".
    private static func stripArticle(_ s: String) -> String {
        guard let dash = s.firstIndex(of: "-"), s.distance(from: s.startIndex, to: dash) <= 3 else { return s }
        return String(s[s.index(after: dash)...])
    }

    /// Fewest edits to turn `q` into some part of `text` (approximate substring match).
    private static func substringDistance(_ q: String, in text: String) -> Int {
        let a = Array(q), b = Array(text)
        guard !a.isEmpty else { return 0 }
        guard !b.isEmpty else { return a.count }
        var prev = [Int](repeating: 0, count: b.count + 1)   // free start anywhere in text
        for i in 1...a.count {
            var cur = [Int](repeating: 0, count: b.count + 1)
            cur[0] = i
            for j in 1...b.count {
                cur[j] = min(prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1), prev[j] + 1, cur[j - 1] + 1)
            }
            prev = cur
        }
        return prev.min() ?? a.count                          // free end anywhere in text
    }

    static func name(_ surah: Int) -> String { (1...114).contains(surah) ? names[surah - 1] : "" }

    // MARK: - Download

    func load(_ n: Int) {
        guard (1...114).contains(n), !DemoMode.isOn else { return }
        loadTimings(n, Self.reciter)
        loadChapter(n, Self.reciter)
        guard surahs[n] == nil, !loading.contains(n) else { return }
        let file = folder.appendingPathComponent(String(format: "surah-%03d.json", n))
        if let data = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(QuranSurah.self, from: data) {
            surahs[n] = s
            return
        }
        loading.insert(n)
        failed.remove(n)
        let url = URL(string: "https://equran.id/api/v2/surat/\(n)")!
        URLSession.shared.dataTask(with: url) { [weak self] data, _, error in
            struct Envelope: Decodable { let data: QuranSurah }
            let s = data.flatMap { try? JSONDecoder().decode(Envelope.self, from: $0).data }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loading.remove(n)
                guard let s else {
                    self.failed.insert(n)
                    Log.write("quran: could not load surah \(n) (\(error?.localizedDescription ?? "bad data"))")
                    return
                }
                self.surahs[n] = s
                try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                if let out = try? JSONEncoder().encode(s) { try? out.write(to: file, options: .atomic) }
            }
        }.resume()
    }

    private func loadTimings(_ n: Int, _ rc: QuranReciter) {
        guard let qc = rc.qc, !DemoMode.isOn else { return }
        let key = "\(rc.id)-\(n)"
        guard timings[key] == nil, !timingLoading.contains(key) else { return }
        let file = folder.appendingPathComponent(String(format: "recite-%@-%03d.json", rc.id, n))
        if let data = try? Data(contentsOf: file), let t = try? JSONDecoder().decode([Int: TimedVerse].self, from: data) {
            timings[key] = t
            return
        }
        timingLoading.insert(key)
        let url = URL(string: "https://api.quran.com/api/v4/recitations/\(qc)/by_chapter/\(n)?per_page=300&fields=segments")!
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            struct File: Decodable { let verse_key: String; let url: String?; let segments: [[LooseNumber]]? }
            struct Envelope: Decodable { let audio_files: [File] }
            var out: [Int: TimedVerse] = [:]
            if let data, let env = try? JSONDecoder().decode(Envelope.self, from: data) {
                for f in env.audio_files {
                    guard let v = f.verse_key.split(separator: ":").last.flatMap({ Int($0) }), var u = f.url else { continue }
                    // Paths are relative to verses.quran.com, or protocol-relative mirrors.
                    if u.hasPrefix("//") { u = "https:" + u } else if !u.hasPrefix("http") { u = "https://verses.quran.com/" + u }
                    // [index, word, start, end] -> [word, start, end]
                    let segs = (f.segments ?? []).compactMap { x in
                        x.count >= 4 ? [Int(x[1].value), Int(x[2].value), Int(x[3].value)] : nil
                    }
                    out[v] = TimedVerse(url: u, segs: segs)
                }
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.timingLoading.remove(key)
                guard !out.isEmpty else { Log.write("quran: no word timings for surah \(n), \(rc.id)"); return }
                self.timings[key] = out
                try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                if let d = try? JSONEncoder().encode(out) { try? d.write(to: file, options: .atomic) }
            }
        }.resume()
    }

    private func loadChapter(_ n: Int, _ rc: QuranReciter) {
        guard rc.wholeSurah, let qc = rc.qc, !DemoMode.isOn else { return }
        let key = "\(rc.id)-\(n)"
        guard chapters[key] == nil, !chapterLoading.contains(key) else { return }
        let file = folder.appendingPathComponent(String(format: "surah-audio-%@-%03d.json", rc.id, n))
        if let data = try? Data(contentsOf: file), let c = try? JSONDecoder().decode(Chapter.self, from: data) {
            chapters[key] = c
            return
        }
        chapterLoading.insert(key)
        let url = URL(string: "https://api.quran.com/api/v4/chapter_recitations/\(qc)/\(n)?segments=true")!
        URLSession.shared.dataTask(with: url) { [weak self] data, _, _ in
            struct Stamp: Decodable { let verse_key: String; let timestamp_from: Int; let timestamp_to: Int; let segments: [[LooseNumber]]? }
            struct AudioFile: Decodable { let audio_url: String; let timestamps: [Stamp]? }
            struct Envelope: Decodable { let audio_file: AudioFile }
            var chapter: Chapter?
            if let data, let env = try? JSONDecoder().decode(Envelope.self, from: data), let stamps = env.audio_file.timestamps, !stamps.isEmpty {
                var verses: [Int: [Int]] = [:], segs: [Int: [[Int]]] = [:]
                for st in stamps {
                    guard let v = st.verse_key.split(separator: ":").last.flatMap({ Int($0) }) else { continue }
                    verses[v] = [st.timestamp_from, st.timestamp_to]
                    // [word, start, end], sometimes with a leading index.
                    segs[v] = (st.segments ?? []).compactMap { y in
                        let x = y.map { Int($0.value) }
                        return x.count >= 4 ? [x[1], x[2], x[3]] : x.count == 3 ? x : nil
                    }
                }
                chapter = Chapter(url: env.audio_file.audio_url, verses: verses, segs: segs)
            }
            DispatchQueue.main.async {
                guard let self else { return }
                self.chapterLoading.remove(key)
                guard let chapter else { Log.write("quran: no whole-surah audio for surah \(n), \(rc.id)"); return }
                self.chapters[key] = chapter
                try? FileManager.default.createDirectory(at: self.folder, withIntermediateDirectories: true)
                if let d = try? JSONEncoder().encode(chapter) { try? d.write(to: file, options: .atomic) }
            }
        }.resume()
    }

    /// Words of a verse as shown (stop signs that stand alone are not words).
    static func words(_ text: String) -> [Substring] {
        text.split(separator: " ").filter { w in w.unicodeScalars.contains { (0x0621...0x064A).contains($0.value) } }
    }

    func retry(_ n: Int) {
        failed.remove(n)
        load(n)
    }

    // MARK: - Recitation

    /// Recite from verse `r`; `continuing` goes on with the rest of the surah (reader).
    /// Continuing plays the surah as one file when Quran.com has it, so verses the reciter
    /// joins aren't cut; otherwise one file per verse, the next one queued ahead (no gap).
    func play(_ r: QuranRef, continuing: Bool) {
        let rc = Self.reciter
        guard ayah(r) != nil else { return }
        let player = ensurePlayer()
        continuous = continuing
        staleRecitation = false
        nextFailed = false
        activeWord = nil
        activeProgress = 0
        let key = "\(rc.id)-\(r.surah)"
        if continuing, let ch = chapters[key], let span = ch.verses[r.ayah], let url = URL(string: ch.url) {
            if chapterKey != key || player.currentItem == nil {
                clearQueue()
                let item = AVPlayerItem(url: url)
                watch(item)
                player.insert(item, after: nil)
                chapterKey = key
            }
            player.seek(to: CMTime(value: CMTimeValue(span[0]), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            if continuing { loadChapter(r.surah, rc) }
            chapterKey = nil
            clearQueue()
            guard let item = verseItem(r) else { ended(); return }
            player.insert(item, after: nil)
            if continuing { enqueueNext(after: r) }
        }
        player.play()
        playing = r
        isPlaying = true
        checkStall()   // a new verse gets the full wait
    }

    private func ensurePlayer() -> AVQueuePlayer {
        if let player { return player }
        let p = AVQueuePlayer()
        p.actionAtItemEnd = .advance
        player = p
        endObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            guard let self, let item = n.object as? AVPlayerItem else { return }
            self.itemEnded(item)
        }
        timeObserver = p.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            self?.tick(t)
        }
        // The connection dropped halfway through a file.
        failObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            guard let self, let item = n.object as? AVPlayerItem, self.itemObservers[ObjectIdentifier(item)] != nil else { return }
            self.itemFailed(item)
        }
        stateObserver = p.observe(\.timeControlStatus) { [weak self] _, _ in
            DispatchQueue.main.async { self?.checkStall() }
        }
        return p
    }

    private func clearQueue() {
        player?.removeAllItems()
        queued = [:]
        timedItems = []
        itemObservers = [:]
    }

    /// A file that can't be loaded just leaves the queue, with no "ended" notification.
    private func watch(_ item: AVPlayerItem) {
        itemObservers[ObjectIdentifier(item)] = item.observe(\.status) { [weak self] item, _ in
            guard item.status == .failed else { return }
            DispatchQueue.main.async {
                guard let self, self.itemObservers[ObjectIdentifier(item)] != nil else { return }
                self.itemFailed(item)
            }
        }
    }

    private func itemFailed(_ item: AVPlayerItem) {
        let id = ObjectIdentifier(item)
        Log.write("quran: audio failed (\(item.error?.localizedDescription ?? "no reason given"))")
        // The verse queued ahead: let the current one finish first.
        if chapterKey == nil, let r = queued[id], r != playing {
            queued[id] = nil
            timedItems.remove(id)
            itemObservers[id] = nil
            player?.remove(item)
            nextFailed = true
            return
        }
        playbackFailed()
    }

    /// Playing but waiting for data: fine for a moment, not forever.
    private func checkStall() {
        stallWork?.cancel()
        stallWork = nil
        guard isPlaying, player?.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
        let w = DispatchWorkItem { [weak self] in
            guard let self, self.isPlaying, self.player?.timeControlStatus == .waitingToPlayAtSpecifiedRate else { return }
            Log.write("quran: audio stuck loading, giving up")
            self.playbackFailed()
        }
        stallWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stallLimit, execute: w)
    }

    private func playbackFailed() {
        stop()
        ActivityCenter.shared.show(.init(symbol: "wifi.exclamationmark", color: .primary,
                                         title: "Can't play recitation", detail: "Check internet"))
    }

    /// The file for one verse: Quran.com's (with word timings) once loaded, else equran.id's.
    private func verseItem(_ r: QuranRef) -> AVPlayerItem? {
        let rc = Self.reciter
        let timed = timings["\(rc.id)-\(r.surah)"]?[r.ayah]
        if timed == nil { loadTimings(r.surah, rc) }
        guard let source = timed?.url ?? ayah(r).flatMap({ $0.audio?[rc.eq ?? "05"] ?? $0.audio?["05"] }),
              let url = URL(string: source) else { return nil }
        let item = AVPlayerItem(url: url)
        queued[ObjectIdentifier(item)] = r
        watch(item)
        if timed != nil { timedItems.insert(ObjectIdentifier(item)) }
        return item
    }

    /// Queue the verse after `r` so it starts the moment `r` ends.
    private func enqueueNext(after r: QuranRef) {
        let next = QuranRef(surah: r.surah, ayah: r.ayah + 1)
        guard ayah(next) != nil, let player, let item = verseItem(next) else { return }
        player.insert(item, after: player.items().last)
    }

    private func itemEnded(_ item: AVPlayerItem) {
        if chapterKey != nil {
            // The surah's file ran out: done.
            if player?.currentItem == nil || player?.currentItem === item { ended() }
            return
        }
        guard queued.removeValue(forKey: ObjectIdentifier(item)) != nil else { return }
        timedItems.remove(ObjectIdentifier(item))
        itemObservers[ObjectIdentifier(item)] = nil
        // The queue moves on by itself; follow it.
        DispatchQueue.main.async { [weak self] in
            guard let self, let cur = self.player?.currentItem, let r = self.queued[ObjectIdentifier(cur)] else {
                if self?.nextFailed == true { self?.playbackFailed() } else { self?.ended() }
                return
            }
            self.playing = r
            self.activeWord = nil
            self.activeProgress = 0
            if self.continuous { self.enqueueNext(after: r) }
        }
    }

    private func ended() {
        stallWork?.cancel()
        stallWork = nil
        itemObservers = [:]
        nextFailed = false
        staleRecitation = false
        chapterKey = nil
        queued = [:]
        timedItems = []
        playing = nil
        isPlaying = false
        activeWord = nil
    }

    /// 30 times a second while reciting: which verse (whole-surah file) and which word.
    private func tick(_ t: CMTime) {
        guard isPlaying, let r = playing, t.isNumeric else { return }
        let ms = Int(t.seconds * 1000)
        var current = r
        var segs: [[Int]]?
        if let key = chapterKey, let ch = chapters[key] {
            if let span = ch.verses[r.ayah], ms >= span[0], ms < span[1] {
                current = r
            } else if let v = ch.verses.first(where: { ms >= $0.value[0] && ms < $0.value[1] })?.key {
                current = QuranRef(surah: r.surah, ayah: v)
            }
            segs = ch.segs[current.ayah]
        } else if let cur = player?.currentItem, timedItems.contains(ObjectIdentifier(cur)) {
            segs = timings["\(Self.reciter.id)-\(r.surah)"]?[r.ayah]?.segs
        }
        if current != r {
            playing = current
            activeWord = nil
            activeProgress = 0
        }
        let mode = Self.highlightMode
        guard mode != "off", let segs, !segs.isEmpty, let a = ayah(current) else { return }
        guard let seg = segs.last(where: { $0[1] <= ms }) else {
            if activeWord != nil { activeWord = nil }
            return
        }
        // Segment word numbers follow Quran.com's word list; when the shown text splits a
        // few words differently, spread them over the shown words instead.
        let shown = Self.words(a.teksArab).count
        let count = segs.map { $0[0] }.max() ?? shown
        let word = count == shown ? seg[0] - 1 : (seg[0] - 1) * shown / max(count, 1)
        if word != activeWord { activeWord = word }
        if mode == "letter" {
            let f = seg[2] > seg[1] ? min(1, Double(ms - seg[1]) / Double(seg[2] - seg[1])) : 1
            let q = (f * 20).rounded(.up) / 20
            if q != activeProgress { activeProgress = q }
        }
    }

    /// Another reciter or highlight mode: restart the verse being recited with it.
    func recitationChanged() {
        surahs.keys.forEach { loadTimings($0, Self.reciter); loadChapter($0, Self.reciter) }
        guard let r = playing else { return }
        if isPlaying { play(r, continuing: continuous) } else { staleRecitation = true }
    }

    /// Play / pause the verse `r` (starts it when something else is playing).
    func toggle(_ r: QuranRef, continuing: Bool) {
        if playing == r {
            pauseResume()
        } else {
            play(r, continuing: continuing)
        }
    }

    /// Pause or resume whatever is being recited.
    func pauseResume() {
        guard let r = playing else { return }
        if !isPlaying && staleRecitation { play(r, continuing: continuous); return }
        if isPlaying { player?.pause() } else { player?.play() }
        isPlaying.toggle()
    }

    func stop() {
        player?.pause()
        clearQueue()
        ended()
    }
}

// MARK: - Views

/// Arabic text, right-aligned. While it is recited, the current word is colored,
/// words already read stay full and the rest are dimmed (like subtitles).
struct ArabicText: View {
    let text: String
    let size: CGFloat
    var lines: Int? = nil
    var fg: Color = .primary
    /// Word being recited (see `QuranStore.words`), nil when this verse isn't playing.
    var active: Int? = nil
    /// Letter highlight: how far into the active word (0...1); nil highlights whole words.
    var progress: Double? = nil
    @ObservedObject private var fonts = QuranFonts.shared
    @AppStorage("quranFont") private var fontID = "system"
    @AppStorage("quranFontScale") private var scale = 1.0

    var body: some View {
        Text(styled)
            .font(fonts.font(size: size * scale))
            .lineSpacing(size * scale * 0.35)
            .multilineTextAlignment(.trailing)
            .lineLimit(lines)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .animation(.easeOut(duration: 0.15), value: active)
    }

    private var styled: AttributedString {
        guard let active else { return AttributedString(text) }
        var out = AttributedString()
        var word = 0
        let parts = text.split(separator: " ", omittingEmptySubsequences: false)
        for (i, p) in parts.enumerated() {
            var piece = AttributedString(String(p) + (i < parts.count - 1 ? " " : ""))
            let isWord = p.unicodeScalars.contains { (0x0621...0x064A).contains($0.value) }
            let index = isWord ? word : max(0, word - 1)
            if index == active, isWord, let progress {
                // Letter by letter: a letter with its harakat is one Character.
                let chars = Array(String(p))
                let letters = chars.filter { c in c.unicodeScalars.contains { (0x0621...0x064A).contains($0.value) } }.count
                let done = Int((progress * Double(letters)).rounded(.up))
                var seen = 0
                for c in chars {
                    if c.unicodeScalars.contains(where: { (0x0621...0x064A).contains($0.value) }) { seen += 1 }
                    var ch = AttributedString(String(c))
                    ch.foregroundColor = seen <= done && seen > 0 ? IslandColors.quranAccent(fg: fg) : fg.opacity(0.4)
                    out += ch
                }
                if i < parts.count - 1 { out += AttributedString(" ") }
            } else {
                piece.foregroundColor = index == active ? IslandColors.quranAccent(fg: fg) : fg.opacity(index < active ? 1 : 0.4)
                out += piece
            }
            if isWord { word += 1 }
        }
        return out
    }
}

private struct QuranButton: View {
    let symbol: String
    let fg: Color
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                .frame(width: 24, height: 24)
                .background(Circle().fill(fg.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Home card: the verse of the day, with recitation; opens the reader.
struct QuranCard: View {
    let fg: Color
    @ObservedObject private var store = QuranStore.shared
    @AppStorage("quranLatin") private var showLatin = true
    @AppStorage("quranHighlight") private var highlight = "word"
    @State private var reading: QuranRef?
    @State private var copied = false

    var body: some View {
        Group {
            if let r = reading {
                QuranReader(fg: fg, start: r) { withAnimation(NotchView.morph) { reading = nil } }
            } else {
                card
            }
        }
        .onAppear { store.refreshPick() }
    }

    private var card: some View {
        let r = store.pick
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "book.closed").font(.system(size: 10, weight: .semibold))
                Text("QS \(QuranStore.name(r.surah)) · \(r.ayah)").font(.system(size: 11, weight: .semibold))
                Spacer()
                QuranButton(symbol: store.playing == r && store.isPlaying ? "pause.fill" : "play.fill", fg: fg, help: "Recite") {
                    store.toggle(r, continuing: false)
                }
                QuranButton(symbol: "arrow.clockwise", fg: fg, help: "Another verse") { store.nextPick() }
                QuranButton(symbol: copied ? "checkmark" : "doc.on.doc", fg: fg, help: "Copy") { copy(r) }
                QuranButton(symbol: "book", fg: fg, help: "Read") {
                    withAnimation(NotchView.morph) { reading = r }
                }
            }
            .foregroundStyle(fg.opacity(0.75))
            if let a = store.ayah(r) {
                ArabicText(text: a.teksArab, size: 20, lines: 2, fg: fg,
                           active: store.playing == r && store.isPlaying ? store.activeWord : nil,
                           progress: highlight == "letter" ? store.activeProgress : nil)
                    .padding(.top, 2)
                if showLatin {
                    Text(a.teksLatin).font(.system(size: 11).italic()).foregroundStyle(fg.opacity(0.55)).lineLimit(1)
                }
                Text(a.teksIndonesia).font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.8)).lineLimit(3)
                if let last = store.lastRead {
                    continueRow(last)
                }
            } else if store.failed.contains(r.surah) {
                HStack {
                    Text("Couldn't load the verse. Check your connection.").font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                    Button("Retry") { store.retry(r.surah) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                }
                .frame(maxWidth: .infinity, minHeight: 60)
            } else {
                QuranLoading(fg: fg, rows: 1, label: "Loading \(QuranStore.name(r.surah))…")
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(NotchView.morph) { reading = r } }
    }

    /// Back to where the reader was left.
    private func continueRow(_ last: QuranRef) -> some View {
        Button { withAnimation(NotchView.morph) { reading = last } } label: {
            HStack(spacing: 6) {
                Image(systemName: "bookmark.fill").font(.system(size: 9, weight: .semibold))
                Text("Continue reading").font(.system(size: 11, weight: .semibold))
                Text("\(QuranStore.name(last.surah)) · \(last.ayah)").font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                Spacer()
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(fg.opacity(0.5))
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fg.opacity(0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
    }

    private func copy(_ r: QuranRef) {
        guard let a = store.ayah(r) else { return }
        let text = "\(a.teksArab)\n\n\(a.teksIndonesia)\n(QS \(QuranStore.name(r.surah)): \(r.ayah))"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
    }
}

/// Reader: a whole surah, recited verse after verse with the current one highlighted.
struct QuranReader: View {
    let fg: Color
    let start: QuranRef
    let close: () -> Void
    @ObservedObject private var store = QuranStore.shared
    @AppStorage("quranLatin") private var showLatin = true
    @AppStorage("quranHighlight") private var highlight = "word"
    @AppStorage("quranReciter") private var reciterID = "qc7"
    @State private var surah = 1
    @State private var target: Int?
    /// Bumped to scroll to `target` (jumps inside the same surah).
    @State private var jump = 0
    /// Verses on screen; the top one is the reading position.
    @State private var visible: Set<Int> = []
    /// The reader only becomes the reading position once the user reads in it (scrolls,
    /// plays, jumps); just peeking at the verse of the day doesn't move "Continue reading".
    @State private var settledAt = Date.distantFuture
    /// The surah picker is open (replaces the verses).
    @State private var picking = false
    /// The reciter / highlight panel is open.
    @State private var voices = false
    /// The reading settings panel (highlight, font, size) is open.
    @State private var options = false
    private var panelOpen: Bool { picking || voices || options }

    static let height: CGFloat = 300

    var body: some View {
        VStack(spacing: 8) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    if let s = store.surahs[surah] {
                        LazyVStack(spacing: 4) {
                            ForEach(s.ayat) { a in
                                row(a).id(a.nomorAyat)
                                    .onAppear { visible.insert(a.nomorAyat); scrolled() }
                                    .onDisappear { visible.remove(a.nomorAyat); scrolled() }
                            }
                        }
                        .padding(.trailing, 4)
                    } else if store.failed.contains(surah) {
                        VStack(spacing: 6) {
                            Text("Couldn't load this surah.").font(.system(size: 11)).foregroundStyle(fg.opacity(0.6))
                            Button("Retry") { store.retry(surah) }.buttonStyle(.plain).font(.system(size: 11, weight: .semibold))
                        }
                        .frame(maxWidth: .infinity, minHeight: 120)
                    } else {
                        QuranLoading(fg: fg, rows: 3, label: "Loading \(QuranStore.name(surah))…")
                    }
                }
                .frame(maxWidth: .infinity)
                .frame(height: Self.height)
                // Hidden (not removed) under a panel, so the list keeps its width and scroll spot.
                .opacity(panelOpen ? 0 : 1)
                .allowsHitTesting(!panelOpen)
                .overlay {
                    if picking {
                        SurahPicker(fg: fg, current: surah) { n in
                            withAnimation(NotchView.morph) { picking = false }
                            if let n { go(n) }
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                    } else if voices {
                        ReciterPicker(fg: fg) { withAnimation(NotchView.morph) { voices = false } }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .transition(.opacity)
                    } else if options {
                        QuranReadingOptions(fg: fg)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .transition(.opacity)
                    }
                }
                .onChange(of: store.surahs[surah] != nil) { _, ready in
                    if ready, let t = target { proxy.scrollTo(t, anchor: .top); settle() }
                }
                .onChange(of: jump) { _, _ in
                    if store.surahs[surah] != nil, let t = target { proxy.scrollTo(t, anchor: .top); settle() }
                }
                .onChange(of: store.playing) { _, p in
                    guard let p, p.surah == surah else { return }
                    withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(p.ayah, anchor: .center) }
                    remember(p.ayah)
                }
                .onAppear {
                    surah = start.surah
                    target = start.ayah
                    store.load(surah)
                    if store.surahs[surah] != nil {
                        DispatchQueue.main.async { proxy.scrollTo(start.ayah, anchor: .top); settle() }
                    }
                    // Opened from "Continue reading": already the reading position.
                    if start == store.lastRead { settledAt = .distantPast }
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            QuranButton(symbol: "chevron.left", fg: fg, help: "Back") { close() }
            QuranButton(symbol: "backward.end.fill", fg: fg, help: "Previous surah") { go(surah - 1) }
                .disabled(surah <= 1).opacity(surah <= 1 ? 0.35 : 1)
            Button { withAnimation(NotchView.morph) { voices = false; options = false; picking.toggle() } } label: {
                HStack(spacing: 5) {
                    Text("\(surah). \(QuranStore.name(surah))").font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(fg)
                    Text(QuranStore.meanings[surah - 1]).font(.system(size: 11)).foregroundStyle(fg.opacity(0.5)).lineLimit(1)
                    if store.loading.contains(surah) {
                        Spinner(color: fg.opacity(0.6)).frame(width: 9, height: 9)
                    } else {
                        Image(systemName: picking ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                            .foregroundStyle(fg.opacity(0.6))
                    }
                }
                .padding(.horizontal, 9).frame(height: 24)
                .background(Capsule().fill(fg.opacity(picking ? 0.14 : 0.08)))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .help("Pick a surah")
            QuranButton(symbol: "forward.end.fill", fg: fg, help: "Next surah") { go(surah + 1) }
                .disabled(surah >= 114).opacity(surah >= 114 ? 0.35 : 1)
            Spacer()
            if !store.bookmarks.isEmpty {
                Menu {
                    ForEach(store.bookmarks.reversed(), id: \.self) { b in
                        Button("\(QuranStore.name(b.surah)) · \(b.ayah)") { go(b.surah, ayah: b.ayah) }
                    }
                } label: {
                    Image(systemName: "bookmark.fill").font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(fg.opacity(0.08)))
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("Bookmarks")
            }
            QuranButton(symbol: "person.wave.2", fg: fg, help: "Reciter: \(QuranStore.reciter.name)") {
                withAnimation(NotchView.morph) { picking = false; options = false; voices.toggle() }
            }
            if store.playing?.surah == surah {
                // Reciting this surah (playing or paused): pause / resume, and stop.
                QuranButton(symbol: "stop.fill", fg: fg, help: "Stop") { store.stop() }
                QuranButton(symbol: store.isPlaying ? "pause.fill" : "play.fill", fg: fg,
                            help: store.isPlaying ? "Pause" : "Resume") { store.pauseResume() }
            } else {
                QuranButton(symbol: "play.fill", fg: fg, help: "Recite from the top") {
                    store.play(QuranRef(surah: surah, ayah: 1), continuing: true)
                }
            }
            QuranButton(symbol: "textformat.size", fg: fg, help: "Reading settings") {
                withAnimation(NotchView.morph) { picking = false; voices = false; options.toggle() }
            }
        }
        .foregroundStyle(fg.opacity(0.8))
    }

    private func row(_ a: QuranAyah) -> some View {
        let r = QuranRef(surah: surah, ayah: a.nomorAyat)
        let current = store.playing == r
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .top, spacing: 8) {
                VStack(spacing: 4) {
                    Text("\(a.nomorAyat)").font(.system(size: 10, weight: .semibold)).monospacedDigit()
                        .frame(width: 22, height: 22).background(Circle().stroke(fg.opacity(0.25)))
                    let saved = store.isBookmarked(r)
                    Button { store.toggleBookmark(r) } label: {
                        Image(systemName: saved ? "bookmark.fill" : "bookmark")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(saved ? IslandColors.quranAccent(fg: fg) : fg.opacity(0.35))
                            .frame(width: 22, height: 18).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(saved ? "Remove bookmark" : "Bookmark this verse")
                }
                ArabicText(text: a.teksArab, size: 19, fg: fg, active: current ? store.activeWord : nil,
                           progress: highlight == "letter" ? store.activeProgress : nil)
            }
            if showLatin {
                Text(a.teksLatin).font(.system(size: 11).italic()).foregroundStyle(fg.opacity(0.55))
            }
            Text(a.teksIndonesia).font(.system(size: 11.5)).foregroundStyle(fg.opacity(0.8))
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fg.opacity(current ? 0.12 : 0.03)))
        .contentShape(Rectangle())
        .onTapGesture {
            remember(a.nomorAyat)
            store.toggle(r, continuing: true)
        }
        .help("Recite from this verse")
    }

    private func go(_ n: Int, ayah: Int = 1) {
        guard (1...114).contains(n) else { return }
        surah = n
        target = ayah
        visible = []
        store.load(n)
        jump += 1
        settledAt = .distantPast
        remember(ayah)
    }

    private func remember(_ ayah: Int) {
        settledAt = .distantPast
        store.setLastRead(QuranRef(surah: surah, ayah: ayah))
    }

    /// The jump to the start verse is done; scrolling after this is the user's.
    private func settle() {
        if settledAt != .distantPast { settledAt = Date().addingTimeInterval(0.6) }
    }

    private func scrolled() {
        guard Date() >= settledAt, let top = visible.min() else { return }
        settledAt = .distantPast
        store.setLastRead(QuranRef(surah: surah, ayah: top))
    }
}

/// Surah list with a search field (closest matches first, not exact text).
private struct SurahPicker: View {
    let fg: Color
    let current: Int
    let done: (Int?) -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private var results: [Int] { QuranStore.search(query) }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.5))
                TextField("", text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12))
                    .foregroundStyle(fg)
                    .islandPlaceholder("Search surah: name, number or meaning", show: query.isEmpty, fg: fg, size: 12)
                    .frame(maxWidth: .infinity)
                    .focused($focused)
                    .onSubmit { if let n = results[safe: selected] { done(n) } }
                    .onKeyPress(.downArrow) { selected = min(selected + 1, max(0, results.count - 1)); return .handled }
                    .onKeyPress(.upArrow) { selected = max(selected - 1, 0); return .handled }
                    .onKeyPress(.escape) { done(nil); return .handled }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(fg.opacity(0.4))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10).frame(height: 30)
            .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(fg.opacity(0.08)))
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(results.enumerated()), id: \.element) { i, n in
                            row(n, highlighted: i == selected).id(n)
                        }
                        if results.isEmpty {
                            Text("No surah matches \u{201C}\(query)\u{201D}").font(.system(size: 11)).foregroundStyle(fg.opacity(0.5))
                                .padding(.top, 20)
                        }
                    }
                }
                .onChange(of: selected) { _, i in
                    if let n = results[safe: i] { proxy.scrollTo(n) }
                }
                .onAppear { DispatchQueue.main.async { proxy.scrollTo(current, anchor: .center) } }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black.opacity(0.001)))
        .onChange(of: query) { _, _ in selected = 0 }
        .onAppear {
            NSApp.windows.first { $0 is NotchPanel }?.makeKey()
            DispatchQueue.main.async { focused = true }
        }
    }

    private func row(_ n: Int, highlighted: Bool) -> some View {
        Button { done(n) } label: {
            HStack(spacing: 10) {
                Text("\(n)").font(.system(size: 10.5, weight: .semibold)).monospacedDigit()
                    .frame(width: 26, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fg.opacity(n == current ? 0.18 : 0.07)))
                VStack(alignment: .leading, spacing: 0) {
                    Text(QuranStore.name(n)).font(.system(size: 12, weight: .semibold))
                    Text("\(QuranStore.meanings[n - 1]) · \(QuranStore.counts[n - 1]) verses")
                        .font(.system(size: 10.5)).foregroundStyle(fg.opacity(0.5))
                }
                Spacer()
                if n == current {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(IslandColors.quranAccent(fg: fg))
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fg.opacity(highlighted && !query.isEmpty ? 0.1 : 0)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(fg)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

/// Reciter list and the highlight mode.
private struct ReciterPicker: View {
    let fg: Color
    let done: () -> Void
    @AppStorage("quranReciter") private var reciterID = "qc7"

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reciter").font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(QuranStore.reciters, id: \.id) { rc in
                        let on = QuranStore.reciter.id == rc.id
                        Button {
                            reciterID = rc.id
                            QuranStore.shared.recitationChanged()
                            done()
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 12)).foregroundStyle(on ? IslandColors.quranAccent(fg: fg) : fg.opacity(0.3))
                                Text(rc.name).font(.system(size: 12, weight: on ? .semibold : .regular))
                                Spacer()
                                if rc.qc == nil {
                                    Text("no highlight").font(.system(size: 10)).foregroundStyle(fg.opacity(0.4))
                                }
                            }
                            .padding(.horizontal, 8).padding(.vertical, 6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(fg.opacity(on ? 0.08 : 0)))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(fg)
                    }
                }
            }
        }
        .padding(8)
    }
}

/// Placeholder verses with a moving shine while a surah downloads.
struct QuranLoading: View {
    let fg: Color
    let rows: Int
    let label: String
    @State private var phase: CGFloat = -1

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Spinner(color: IslandColors.quranAccent(fg: fg)).frame(width: 11, height: 11)
                Text(label).font(.system(size: 11, weight: .medium)).foregroundStyle(fg.opacity(0.55))
            }
            ForEach(0..<rows, id: \.self) { i in
                VStack(alignment: .trailing, spacing: 6) {
                    bar(0.9 - CGFloat(i % 2) * 0.25, height: 14)
                    bar(0.55, height: 14)
                    bar(0.95, height: 8).frame(maxWidth: .infinity, alignment: .leading)
                    bar(0.7, height: 8).frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(fg.opacity(0.03)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mask(shine)
        .onAppear {
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.6 }
        }
    }

    private func bar(_ width: CGFloat, height: CGFloat) -> some View {
        GeometryReader { g in
            Capsule().fill(fg.opacity(0.1)).frame(width: g.size.width * width)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .frame(height: height)
    }

    /// Bright band sweeping across; the rest stays dim.
    private var shine: some View {
        GeometryReader { g in
            LinearGradient(stops: [.init(color: .black.opacity(0.55), location: 0),
                                   .init(color: .black, location: 0.5),
                                   .init(color: .black.opacity(0.55), location: 1)],
                           startPoint: .leading, endPoint: .trailing)
                .frame(width: g.size.width * 2)
                .offset(x: g.size.width * (phase - 0.5) - g.size.width / 2)
        }
    }
}

/// Small rotating arc.
private struct Spinner: View {
    let color: Color
    @State private var turn = false

    var body: some View {
        Circle().trim(from: 0, to: 0.7)
            .stroke(color, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .rotationEffect(.degrees(turn ? 360 : 0))
            .onAppear { withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { turn = true } }
    }
}

/// Reading settings: highlight, Arabic font and size, transliteration.
private struct QuranReadingOptions: View {
    let fg: Color
    @AppStorage("quranHighlight") private var highlight = "word"
    @AppStorage("quranFontScale") private var scale = 1.0
    @AppStorage("quranLatin") private var showLatin = true

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                section("Highlight while reciting") {
                    Segments(fg: fg, selection: $highlight, options: [("Off", "off"), ("Word", "word"), ("Letter", "letter")])
                        .fixedSize()
                        .onChange(of: highlight) { _, _ in QuranStore.shared.recitationChanged() }
                }
                section("Arabic font") { QuranFontPicker(fg: fg) }
                section("Arabic size") {
                    HStack(spacing: 8) {
                        step("textformat.size.smaller", enabled: scale > 0.8) { scale = max(0.8, ((scale - 0.1) * 10).rounded() / 10) }
                        Text("\(Int((scale * 100).rounded()))%").font(.system(size: 12, weight: .semibold)).monospacedDigit()
                            .frame(width: 44)
                        step("textformat.size.larger", enabled: scale < 1.6) { scale = min(1.6, ((scale + 0.1) * 10).rounded() / 10) }
                        if scale != 1 {
                            Button("Reset") { scale = 1 }.buttonStyle(.plain)
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(fg.opacity(0.6))
                        }
                    }
                }
                section("Transliteration") {
                    Segments(fg: fg, selection: $showLatin, options: [("Show", true), ("Hide", false)]).fixedSize()
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(fg.opacity(0.7))
            content()
        }
    }

    private func step(_ symbol: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 30, height: 26)
                .background(Capsule().fill(fg.opacity(0.08)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled).opacity(enabled ? 1 : 0.35)
    }
}

/// A number Quran.com sends either as a number or as a string ("420").
private struct LooseNumber: Decodable {
    let value: Double
    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let d = try? c.decode(Double.self) { value = d }
        else if let s = try? c.decode(String.self), let d = Double(s) { value = d }
        else { value = 0 }
    }
}

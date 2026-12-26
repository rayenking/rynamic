import Foundation

/// Simple log at ~/Library/Logs/Rynamic.log (for diagnosing latency). It never gets the text of
/// notifications or messages, only lengths, and is trimmed to its newest part when it grows.
enum Log {
    private static let url = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/Rynamic.log")
    private static let queue = DispatchQueue(label: "rynamic.log")
    private static let fmt: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private static let maxSize: UInt64 = 1 << 20
    private static let keep: UInt64 = 256 << 10
    private static var onceKeys: Set<String> = []

    /// Write `msg` only the first time `key` comes by (for things checked many times a second).
    static func once(_ key: String, _ msg: String) {
        queue.async {
            guard onceKeys.count < 500, onceKeys.insert(key).inserted else { return }
            write(msg)
        }
    }

    /// Over 1 MB: keep the last 256 KB, from the start of a line (log queue).
    private static func trim(_ h: FileHandle, size: UInt64) {
        guard size > maxSize else { return }
        try? h.seek(toOffset: size - keep)
        guard let tail = try? h.readToEnd() else { return }
        let start = tail.firstIndex(of: 0x0A).map { tail.index(after: $0) } ?? tail.startIndex
        try? Data(tail[start...]).write(to: url, options: .atomic)
    }

    static func write(_ msg: String) {
        let line = "\(fmt.string(from: Date())) \(msg)\n"
        queue.async {
            if let h = try? FileHandle(forUpdating: url) {
                h.seekToEndOfFile()
                h.write(line.data(using: .utf8)!)
                trim(h, size: h.offsetInFile)
                try? h.close()
            } else {
                try? line.data(using: .utf8)!.write(to: url)
            }
        }
    }
}

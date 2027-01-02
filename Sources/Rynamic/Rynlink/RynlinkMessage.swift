import Foundation

/// Limits and messages of Rynlink version 1. docs/rynlink.md is the contract with Rynbar:
/// nothing here changes on its own.
enum RynlinkLimits {
    static let port: UInt16 = 47610
    static let service = "_rynlink._tcp"
    static let chunk = 65518
    static let json = 1024 * 1024
    static let files = 1000
    static let number: Int64 = 1 << 53 - 1
    static let partSuffix = ".rynlink-part"
}

enum RynlinkError: Error, Equatable {
    /// The other side broke the protocol (what is for the log only).
    case broken(String)
    /// The connection went away.
    case lost
    case unreachable
    /// It answered with another key than the paired one.
    case stranger
    /// An "error" message, with its code.
    case refused(String)
    /// The offer was declined, with the reason.
    case declined(String)
    /// A "cancel" message, with the reason, or cancelled here.
    case cancelled(String)
    case pairingStopped
    case file(String)
}

struct RynlinkMessage: Codable, Equatable {
    struct File: Codable, Equatable { var name: String; var size: Int64 }
    struct Have: Codable, Equatable { var file: Int; var offset: Int64 }

    var type: String
    var `protocol`: Int?
    var app: String?
    var version: String?
    var device: String?
    var platform: String?
    var mode: String?
    var value: String?
    var code: String?
    var message: String?
    var id: String?
    var files: [File]?
    var accept: Bool?
    var have: [Have]?
    var reason: String?
    var file: Int?
    var offset: Int64?
    var sha256: String?
    var ok: Bool?

    static let known: Set = ["hello", "ping", "error", "bye", "pairCommit", "pairNonce", "pairConfirm", "pairCancel",
                             "offer", "answer", "file", "fileEnd", "fileResult", "cancel"]

    func encoded() throws -> Data { try JSONEncoder().encode(self) }

    /// nil for a type from a newer version, which is skipped.
    static func decode(_ data: Data) throws -> RynlinkMessage? {
        struct Kind: Decodable { let type: String }
        guard let kind = try? JSONDecoder().decode(Kind.self, from: data) else { throw RynlinkError.broken("json") }
        guard known.contains(kind.type) else { return nil }
        guard let m = try? JSONDecoder().decode(RynlinkMessage.self, from: data) else { throw RynlinkError.broken("fields of \(kind.type)") }
        return m
    }
}

/// File names from the other computer (docs/rynlink.md, section 8).
enum RynlinkName {
    static func clean(_ raw: String) -> String {
        let nfc = raw.precomposedStringWithCanonicalMapping.unicodeScalars
        let last = nfc.lastIndex { $0 == "/" || $0 == "\\" }.map { nfc.index(after: $0) } ?? nfc.startIndex
        var kept = String.UnicodeScalarView()
        for u in nfc[last...] {
            switch u.value {
            case 0...0x1F, 0x7F...0x9F, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069: continue
            default: kept.append("<>:\"|?*".unicodeScalars.contains(u) ? "_" : u)
            }
        }
        var s = trimEnd(String(kept))
        while s.unicodeScalars.first == " " { s.unicodeScalars.removeFirst() }
        if s.prefix(while: { $0 != "." }).range(of: "^(con|prn|aux|nul|com[1-9]|lpt[1-9])$", options: [.regularExpression, .caseInsensitive]) != nil {
            s = "_" + s
        }
        if s.utf8.count > 200 {
            var (stem, ext) = (s, "")
            if let dot = s.unicodeScalars.lastIndex(of: "."), dot != s.unicodeScalars.startIndex, s[dot...].utf8.count <= 20 {
                (stem, ext) = (String(s.unicodeScalars[..<dot]), String(s.unicodeScalars[dot...]))
            }
            s = trimEnd(cut(stem, bytes: 200 - ext.utf8.count)) + ext
        }
        return s.unicodeScalars.allSatisfy { $0 == "." } ? "file" : s
    }

    /// A name for a device, safe to show.
    static func device(_ raw: String?) -> String {
        let s = String(clean(raw ?? "").prefix(64))
        return s == "file" ? "Unnamed device" : s
    }

    static func cut(_ s: String, bytes: Int) -> String {
        var out = String.UnicodeScalarView(), n = 0
        for u in s.unicodeScalars {
            n += String(u).utf8.count
            if n > bytes { break }
            out.append(u)
        }
        return String(out)
    }

    private static func trimEnd(_ s: String) -> String {
        var v = s.unicodeScalars
        while let l = v.last, l == " " || l == "." { v.removeLast() }
        return String(v)
    }

    /// `name`, `name (2).ext`, ... : the first that is free in the folder.
    static func free(_ name: String, in folder: URL) -> URL {
        let fm = FileManager.default
        func taken(_ n: String) -> Bool {
            [n, n + RynlinkLimits.partSuffix].contains { (try? fm.attributesOfItem(atPath: folder.appendingPathComponent($0).path)) != nil }
        }
        guard taken(name) else { return folder.appendingPathComponent(name) }
        let ext = (name as NSString).pathExtension, stem = ext.isEmpty ? name : (name as NSString).deletingPathExtension
        var n = 2
        while true {
            let next = "\(stem) (\(n))" + (ext.isEmpty ? "" : ".\(ext)")
            if !taken(next) { return folder.appendingPathComponent(next) }
            n += 1
        }
    }
}

/// An address typed by hand: host, host:port, IPv4 or [IPv6]:port.
struct RynlinkAddress: Equatable {
    let host: String
    let port: UInt16

    init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var host = s, port: Substring?
        if s.hasPrefix("[") {
            guard let end = s.firstIndex(of: "]") else { return nil }
            host = String(s[s.index(after: s.startIndex)..<end])
            let rest = s[s.index(after: end)...]
            guard rest.isEmpty || rest.hasPrefix(":") else { return nil }
            port = rest.isEmpty ? nil : rest.dropFirst()
        } else if s.filter({ $0 == ":" }).count == 1, let c = s.firstIndex(of: ":") {
            host = String(s[..<c])
            port = s[s.index(after: c)...]
        }
        guard !host.isEmpty, !host.contains(where: { $0.isWhitespace || $0 == "/" }) else { return nil }
        if let port {
            guard let p = UInt16(port), p > 0 else { return nil }
            self.port = p
        } else { self.port = RynlinkLimits.port }
        self.host = host
    }

    /// Tailscale's own ranges: 100.64.0.0/10 and fd7a:115c:a1e0::/48.
    var isTailscale: Bool {
        let p = host.split(separator: ".").compactMap { UInt8($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1]) || host.lowercased().hasPrefix("fd7a:115c:a1e0:")
    }

    init(host: String, port: UInt16) { self.host = host; self.port = port }
    var text: String { (host.contains(":") ? "[\(host)]" : host) + ":\(port)" }
}

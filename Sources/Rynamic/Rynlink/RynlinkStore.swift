import CryptoKit
import Foundation
import Security

struct RynlinkDevice: Codable, Equatable, Identifiable {
    /// Public key, hex. Trust is decided with this, never with a name or the short id.
    let key: String
    var name: String
    var platform: String
    var paired = Date()
    /// Where it was last reached.
    var host: String?
    var port: UInt16?
    /// An address that stays the same away from home (a VPN), typed by hand or learned when
    /// pairing. Kept apart, so that the last one on the Wi-Fi never replaces it.
    var fixed: String?

    /// The addresses to try, in this order.
    var addresses: [RynlinkAddress] {
        let last = host.map { RynlinkAddress(host: $0, port: port ?? RynlinkLimits.port) }
        let other = fixed.flatMap { RynlinkAddress($0) }
        return [last, other == last ? nil : other].compactMap { $0 }
    }

    var id: String { Self.shortID(Data(hex: key, count: 32) ?? Data()) }
    var symbol: String { platform == "windows" ? "pc" : "laptopcomputer" }
    static func shortID(_ key: Data) -> String { String(Data(SHA256.hash(data: key)).hex.prefix(16)) }
}

/// An offer that was accepted and isn't finished, so it can go on after the connection broke.
struct RynlinkReceipt: Codable {
    struct Done: Codable { let path: String; let sha256: String }
    let key: String
    let id: String
    let files: [RynlinkMessage.File]
    var date = Date()
    var parts: [Int: String] = [:]
    var done: [Int: Done] = [:]
}

/// Where Rynlink keeps what it has to remember. Tests use a folder and a key of their own.
final class RynlinkStore {
    private struct Saved: Codable {
        var devices: [RynlinkDevice] = []
        var receipts: [RynlinkReceipt] = []
    }

    private let file: URL
    private let lock = NSLock()
    private var saved: Saved
    private let makeKey: () throws -> NoiseXX.Key

    init(folder: URL, key: @escaping () throws -> NoiseXX.Key) {
        file = folder.appendingPathComponent("rynlink.json")
        makeKey = key
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        saved = (try? JSONDecoder().decode(Saved.self, from: Data(contentsOf: file))) ?? Saved()
    }

    func key() throws -> NoiseXX.Key { try makeKey() }

    var devices: [RynlinkDevice] { lock.withLock { saved.devices } }

    func set(_ devices: [RynlinkDevice]) { change { $0.devices = devices } }

    func receipt(key: String, id: String) -> RynlinkReceipt? {
        lock.withLock { saved.receipts.first { $0.key == key && $0.id == id } }
    }

    func keep(_ r: RynlinkReceipt) {
        change { s in
            s.receipts.removeAll { $0.key == r.key && $0.id == r.id }
            s.receipts.append(r)
        }
    }

    func forget(_ r: RynlinkReceipt, deleteParts: Bool) {
        if deleteParts { Self.deleteParts(r) }
        change { $0.receipts.removeAll { $0.key == r.key && $0.id == r.id } }
    }

    /// Unfinished files are kept for a day.
    func sweep(now: Date = Date()) {
        let old = lock.withLock { saved.receipts.filter { now.timeIntervalSince($0.date) > 24 * 3600 } }
        for r in old { forget(r, deleteParts: true) }
    }

    private static func deleteParts(_ r: RynlinkReceipt) {
        for p in r.parts.values where p.hasSuffix(RynlinkLimits.partSuffix) { try? FileManager.default.removeItem(atPath: p) }
    }

    private func change(_ f: (inout Saved) -> Void) {
        lock.withLock {
            f(&saved)
            guard let d = try? JSONEncoder().encode(saved) else { return }
            try? d.write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
    }
}

/// This Mac's private key, in the login keychain.
enum RynlinkKeychain {
    private static let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "dev.rynamic.app.rynlink",
        kSecAttrAccount as String: "identity",
    ]

    static func key() throws -> NoiseXX.Key {
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query.merging([kSecReturnData as String: true]) { $1 } as CFDictionary, &found)
        if status == errSecSuccess, let d = found as? Data { return try NoiseXX.Key(rawRepresentation: d) }
        // Anything but "there is none" must not replace the key: every paired device would be lost.
        guard status == errSecItemNotFound else { throw RynlinkError.file("keychain \(status)") }
        let key = NoiseXX.Key()
        let add = SecItemAdd(query.merging([
            kSecValueData as String: key.rawRepresentation,
            kSecAttrLabel as String: "Rynamic file sharing",
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]) { $1 } as CFDictionary, nil)
        guard add == errSecSuccess else { throw RynlinkError.file("keychain \(add)") }
        return key
    }
}

import CryptoKit
import Foundation

/// Noise_XX_25519_ChaChaPoly_SHA256 (noiseprotocol.org, revision 34) with CryptoKit.
/// Checked against docs/rynlink-vectors.json. Payloads in the handshake are always empty.
struct NoiseCipher {
    private let key: SymmetricKey
    private var nonce: UInt64 = 0

    init(_ key: Data) { self.key = SymmetricKey(data: key) }

    private mutating func next() throws -> ChaChaPoly.Nonce {
        guard nonce < UInt64.max else { throw RynlinkError.broken("nonce") }
        defer { nonce += 1 }
        return try ChaChaPoly.Nonce(data: Data(count: 4) + withUnsafeBytes(of: nonce.littleEndian) { Data($0) })
    }

    mutating func seal(_ plain: Data, ad: Data = Data()) throws -> Data {
        let box = try ChaChaPoly.seal(plain, using: key, nonce: next(), authenticating: ad)
        return box.ciphertext + box.tag
    }

    mutating func open(_ data: Data, ad: Data = Data()) throws -> Data {
        guard data.count >= 16 else { throw RynlinkError.broken("short") }
        do {
            return try ChaChaPoly.open(.init(nonce: next(), ciphertext: data.dropLast(16), tag: data.suffix(16)), using: key, authenticating: ad)
        } catch { throw RynlinkError.broken("decrypt") }
    }
}

struct NoiseXX {
    typealias Key = Curve25519.KeyAgreement.PrivateKey
    /// Sizes of the three messages.
    static let sizes = [32, 96, 64]

    private let initiator: Bool
    private let own: Key
    private let ephemeral: Key
    private var ck: Data
    private(set) var hash: Data
    private var cipher: NoiseCipher?
    private var step = 0
    private var remoteEphemeral = Data()
    private(set) var remoteStatic = Data()

    init(initiator: Bool, own: Key, ephemeral: Key = Key(), prologue: Data = Data("rynlink/1".utf8)) {
        self.initiator = initiator
        self.own = own
        self.ephemeral = ephemeral
        ck = Data("Noise_XX_25519_ChaChaPoly_SHA256".utf8)
        hash = ck
        mix(prologue)
    }

    mutating func write() throws -> Data {
        guard step < 3, (step % 2 == 0) == initiator else { throw RynlinkError.broken("order") }
        var out = Data()
        if step < 2 {
            out = ephemeral.publicKey.rawRepresentation
            mix(out)
        }
        if step == 1 { try mixKey(ephemeral, remoteEphemeral) }
        if step > 0 {
            out += try seal(own.publicKey.rawRepresentation)
            try mixKey(own, remoteEphemeral)
        }
        out += try seal(Data())
        step += 1
        return out
    }

    mutating func read(_ message: Data) throws {
        guard step < 3, (step % 2 == 0) != initiator, message.count == Self.sizes[step] else { throw RynlinkError.broken("order") }
        var rest = Data(message)
        if step < 2 {
            remoteEphemeral = Data(rest.prefix(32))
            rest = Data(rest.dropFirst(32))
            mix(remoteEphemeral)
        }
        if step == 1 { try mixKey(ephemeral, remoteEphemeral) }
        if step > 0 {
            remoteStatic = try open(Data(rest.prefix(48)))
            rest = Data(rest.dropFirst(48))
            try mixKey(ephemeral, remoteStatic)
        }
        _ = try open(rest)
        step += 1
    }

    /// The ciphers for sending and receiving, once all three messages are through.
    func split() throws -> (send: NoiseCipher, receive: NoiseCipher) {
        guard step == 3 else { throw RynlinkError.broken("order") }
        let (a, b) = Self.kdf(ck, Data())
        return initiator ? (NoiseCipher(a), NoiseCipher(b)) : (NoiseCipher(b), NoiseCipher(a))
    }

    private mutating func mix(_ d: Data) { hash = Data(SHA256.hash(data: hash + d)) }

    private mutating func mixKey(_ a: Key, _ b: Data) throws {
        let secret: Data
        do {
            // CryptoKit refuses keys that lead to an all-zero secret.
            secret = try a.sharedSecretFromKeyAgreement(with: .init(rawRepresentation: b)).withUnsafeBytes { Data($0) }
        } catch { throw RynlinkError.broken("key") }
        let (c, k) = Self.kdf(ck, secret)
        ck = c
        cipher = NoiseCipher(k)
    }

    private mutating func seal(_ p: Data) throws -> Data {
        let c = try cipher?.seal(p, ad: hash) ?? p
        mix(c)
        return c
    }

    private mutating func open(_ c: Data) throws -> Data {
        let p = try cipher?.open(c, ad: hash) ?? c
        mix(c)
        return p
    }

    private static func kdf(_ ck: Data, _ input: Data) -> (Data, Data) {
        func mac(_ k: Data, _ d: Data) -> Data { Data(HMAC<SHA256>.authenticationCode(for: d, using: SymmetricKey(data: k))) }
        let t = mac(ck, input), a = mac(t, Data([1]))
        return (a, mac(t, a + Data([2])))
    }
}

/// The values both sides compare when pairing (docs/rynlink.md, section 6).
enum RynlinkCode {
    static func commit(hash: Data, nonce: Data) -> Data {
        Data(SHA256.hash(data: Data("rynlink/1 commit".utf8) + hash + nonce))
    }

    static func code(hash: Data, initiator: Data, responder: Data) -> String {
        let bytes = HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: initiator + responder), salt: hash,
                                           info: Data("rynlink/1 code".utf8), outputByteCount: 8).withUnsafeBytes { Data($0) }
        return String(format: "%06llu", bytes.reduce(UInt64(0)) { $0 << 8 | UInt64($1) } % 1_000_000)
    }
}

extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }

    /// Lowercase hex only, as the protocol asks.
    init?(hex: String, count: Int) {
        let a = Array(hex.utf8)
        func digit(_ c: UInt8) -> UInt8? { c >= 48 && c <= 57 ? c - 48 : c >= 97 && c <= 102 ? c - 87 : nil }
        guard a.count == count * 2 else { return nil }
        self.init(capacity: count)
        for i in stride(from: 0, to: a.count, by: 2) {
            guard let h = digit(a[i]), let l = digit(a[i + 1]) else { return nil }
            append(h << 4 | l)
        }
    }
}

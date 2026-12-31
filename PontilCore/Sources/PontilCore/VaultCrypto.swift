import CommonCrypto
import CryptoKit
import Foundation

public enum VaultError: Error, Equatable, Sendable {
    case keyDerivationFailed
    case weakServerParameters
    case wrongPassword
    case malformedRecoveryKey
    case corruptedRecord
}

/// Keys that come from the password. The server only ever sees `authKey`, which cannot open anything.
public struct PasswordKeys: Sendable {
    public let authKey: Data
    let wrapKey: SymmetricKey

    public static let iterations = 600_000

    /// Slow by design, so call it off the main actor.
    public static func derive(password: String, salt: Data, iterations: Int = iterations) throws -> PasswordKeys {
        // A hostile server could ask for a trivial amount of work to make guessing cheap. Refuse.
        guard iterations >= Self.iterations, salt.count >= 16 else { throw VaultError.weakServerParameters }
        let secret = Array(password.precomposedStringWithCompatibilityMapping.utf8)
        var master = [UInt8](repeating: 0, count: 32)
        let status = salt.withUnsafeBytes { saltBytes in
            secret.withUnsafeBytes { secretBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    secretBytes.bindMemory(to: CChar.self).baseAddress, secretBytes.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress, saltBytes.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(iterations), &master, master.count)
            }
        }
        guard status == kCCSuccess else { throw VaultError.keyDerivationFailed }
        return PasswordKeys(root: SymmetricKey(data: master), purpose: "password")
    }

    fileprivate init(root: SymmetricKey, purpose: String) {
        authKey = root.subkey("pontil/v1/\(purpose)/auth").withUnsafeBytes { Data($0) }
        wrapKey = root.subkey("pontil/v1/\(purpose)/wrap")
    }
}

/// A one-time code that restores access when the password is lost. Pontil shows it once and never stores it.
public struct RecoveryKey: Sendable {
    private static let alphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ")
    private let bytes: Data

    public init() {
        var generator = SystemRandomNumberGenerator()
        bytes = Data((0..<20).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }

    /// Accepts the printed form in any case, with or without separators, and forgives O/0 and I/L/1 mix-ups.
    public init(text: String) throws {
        let symbols = text.uppercased().compactMap { character -> Int? in
            let fixed: Character = switch character {
            case "O": "0"
            case "I", "L": "1"
            default: character
            }
            return Self.alphabet.firstIndex(of: fixed)
        }
        guard symbols.count == 32 else { throw VaultError.malformedRecoveryKey }
        var data = Data(), buffer = 0, bits = 0
        for symbol in symbols {
            buffer = (buffer << 5 | symbol) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                data.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        bytes = data
    }

    public var text: String {
        var symbols: [Character] = [], buffer = 0, bits = 0
        for byte in bytes {
            buffer = (buffer << 8 | Int(byte)) & 0xFFFF
            bits += 8
            while bits >= 5 {
                bits -= 5
                symbols.append(Self.alphabet[buffer >> bits & 31])
            }
        }
        return stride(from: 0, to: symbols.count, by: 4)
            .map { String(symbols[$0..<min($0 + 4, symbols.count)]) }
            .joined(separator: "-")
    }

    public var keys: PasswordKeys { PasswordKeys(root: SymmetricKey(data: bytes), purpose: "recovery") }
}

/// The random key that encrypts an account's data. It exists only on the person's Macs.
public struct Vault: Sendable {
    private let root: SymmetricKey
    private let sealKey: SymmetricKey
    private let nameKey: SymmetricKey

    public init() { self.init(root: SymmetricKey(size: .bits256)) }

    public init(rawKey: Data) { self.init(root: SymmetricKey(data: rawKey)) }

    private init(root: SymmetricKey) {
        self.root = root
        sealKey = root.subkey("pontil/v1/vault/seal")
        nameKey = root.subkey("pontil/v1/vault/name")
    }

    public var rawKey: Data { root.withUnsafeBytes { Data($0) } }

    public func wrapped(by keys: PasswordKeys, username: String) throws -> Data {
        let context = Data("pontil/v1/key/\(username)".utf8)
        guard let box = try AES.GCM.seal(rawKey, using: keys.wrapKey, authenticating: context).combined else {
            throw VaultError.keyDerivationFailed
        }
        return box
    }

    public init(unwrapping data: Data, with keys: PasswordKeys, username: String) throws {
        let context = Data("pontil/v1/key/\(username)".utf8)
        guard let box = try? AES.GCM.SealedBox(combined: data),
            let key = try? AES.GCM.open(box, using: keys.wrapKey, authenticating: context), key.count == 32
        else { throw VaultError.wrongPassword }
        self.init(rawKey: key)
    }

    // MARK: Records

    private struct Envelope: Codable {
        var kind: RecordKind
        var id: String
        var updated: Double
        var deleted: Bool
        var payload: Data
    }

    /// The name the server files an item under. It reveals neither what the item is nor what it points to.
    public func name(of record: StoredRecord) -> String {
        let code = HMAC<SHA256>.authenticationCode(
            for: Data("\(record.kind.rawValue)\u{0}\(record.id)".utf8), using: nameKey)
        return Data(code).map { String(format: "%02x", $0) }.joined()
    }

    public func seal(_ record: StoredRecord) throws -> Data {
        let envelope = Envelope(
            kind: record.kind, id: record.id, updated: record.updated, deleted: record.isDeleted,
            payload: record.payload)
        let body = try JSONEncoder().encode(envelope)
        // Pad to a 256-byte step so sizes do not hint at which page or bookmark an item is.
        var plain = withUnsafeBytes(of: UInt32(body.count).littleEndian) { Data($0) } + body
        plain.append(Data(count: (256 - plain.count % 256) % 256))
        let box = try AES.GCM.seal(plain, using: sealKey, authenticating: Data(name(of: record).utf8))
        guard let combined = box.combined else { throw VaultError.corruptedRecord }
        return combined
    }

    public func open(_ data: Data, name: String, sequence: Int) throws -> StoredRecord {
        guard let box = try? AES.GCM.SealedBox(combined: data),
            let plain = try? AES.GCM.open(box, using: sealKey, authenticating: Data(name.utf8)), plain.count >= 4
        else { throw VaultError.corruptedRecord }
        let length = plain.prefix(4).enumerated().reduce(0) { $0 | Int($1.element) << (8 * $1.offset) }
        guard length <= plain.count - 4,
            let envelope = try? JSONDecoder().decode(Envelope.self, from: plain.dropFirst(4).prefix(length))
        else { throw VaultError.corruptedRecord }
        return StoredRecord(
            kind: envelope.kind, id: envelope.id, payload: envelope.payload, updated: envelope.updated,
            isDeleted: envelope.deleted, sequence: sequence)
    }
}

extension SymmetricKey {
    fileprivate func subkey(_ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: self, info: Data(info.utf8), outputByteCount: 32)
    }
}

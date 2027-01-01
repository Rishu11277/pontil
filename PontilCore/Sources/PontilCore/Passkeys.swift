import CryptoKit
import Foundation

/// A key that signs someone in to one site without a password. It lives in the encrypted vault and never leaves it:
/// the site only gets the public half.
public struct Passkey: Codable, Identifiable, Sendable, Hashable {
    /// The name the site knows it by, in Base64url.
    public var id: String
    public var site: String
    public var siteName: String
    public var userHandle: Data
    public var username: String
    public var displayName: String
    public var privateKey: Data
    public var created: Date

    public init(id: String, site: String, siteName: String, userHandle: Data, username: String, displayName: String, privateKey: Data, created: Date = .now) {
        self.id = id
        self.site = site
        self.siteName = siteName
        self.userHandle = userHandle
        self.username = username
        self.displayName = displayName
        self.privateKey = privateKey
        self.created = created
    }
}

/// The part of a passkey provider that browsers and sites agree on: Web Authentication level 3, with ES256 keys.
public enum WebAuthn {
    /// What a page asks for when it wants a new passkey. Binary values are Base64url.
    public struct Creation: Decodable, Sendable {
        public var challenge: String
        public var site: String?
        public var siteName: String?
        public var userHandle: String
        public var username: String?
        public var displayName: String?
        public var algorithms: [Int]?
        public var excluded: [String]?
    }

    /// What a page asks for when it wants someone to sign in.
    public struct Request: Decodable, Sendable {
        public var challenge: String
        public var site: String?
        public var allowed: [String]?
    }

    /// Where the page lives.
    public struct Origin: Sendable, Equatable {
        public var scheme: String
        public var host: String
        public var port: Int

        public init(scheme: String, host: String, port: Int) { (self.scheme, self.host, self.port) = (scheme.lowercased(), host.lowercased(), port) }

        public var isSecure: Bool { !host.isEmpty && (scheme == "https" || scheme == "http" && host == "localhost") }
        public var text: String {
            let usual = scheme == "https" ? 443 : 80
            return "\(scheme)://\(host)\(port == 0 || port == usual ? "" : ":\(port)")"
        }
    }

    public static let algorithm = -7

    /// A page may use passkeys for its own host or for a parent of it, but never for an ending that belongs to everyone.
    public static func site(_ asked: String?, for origin: Origin) -> String? {
        guard origin.isSecure else { return nil }
        // Numbers are not a name, and passkeys are only for names.
        guard origin.host.contains(where: \.isLetter), !origin.host.contains(":") else { return nil }
        guard let site = asked?.lowercased(), !site.isEmpty, site != origin.host else { return origin.host }
        return origin.host.hasSuffix("." + site) && !PublicSuffixes.contains(site) ? site : nil
    }

    /// Marks who made the passkey. Sites can show it next to the passkey in their settings.
    static let maker = Data([0x70, 0x6F, 0x6E, 0x74, 0x69, 0x6C, 0x4E, 0x5A, 0x9A, 0x3C, 0x61, 0x70, 0x70, 0x2E, 0x76, 0x31])

    // MARK: Making one

    public static func make(_ creation: Creation, site: String, origin: Origin, isSynced: Bool) throws -> (passkey: Passkey, reply: [String: String]) {
        let key = P256.Signing.PrivateKey()
        var generator = SystemRandomNumberGenerator()
        let name = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        return try make(creation, site: site, origin: origin, isSynced: isSynced, key: key, name: name)
    }

    static func make(
        _ creation: Creation, site: String, origin: Origin, isSynced: Bool, key: P256.Signing.PrivateKey, name: Data
    ) throws -> (passkey: Passkey, reply: [String: String]) {
        guard let handle = Data(base64URL: creation.userHandle), !handle.isEmpty, handle.count <= 64, Data(base64URL: creation.challenge) != nil else { throw Problem.malformed }
        let username = creation.username ?? "", id = name.base64URL
        let passkey = Passkey(
            id: id, site: site, siteName: creation.siteName ?? site, userHandle: handle, username: username, displayName: creation.displayName ?? username,
            privateKey: key.rawRepresentation)
        var data = facts(site, isSynced: isSynced, hasKey: true)
        data.append(maker)
        data.append(contentsOf: [UInt8(name.count >> 8), UInt8(name.count & 0xFF)])
        data.append(name)
        data.append(publicKey(key.publicKey))
        let statement = CBOR.map([("fmt", CBOR.text("none")), ("attStmt", CBOR.map([])), ("authData", CBOR.bytes(data))])
        return (
            passkey,
            [
                "id": id, "clientDataJSON": clientData("webauthn.create", creation.challenge, origin).base64URL, "attestationObject": statement.base64URL,
                "authenticatorData": data.base64URL, "publicKey": key.publicKey.derRepresentation.base64URL,
            ]
        )
    }

    // MARK: Signing in

    public static func sign(_ request: Request, with passkey: Passkey, origin: Origin, isSynced: Bool) throws -> [String: String] {
        guard Data(base64URL: request.challenge) != nil, let key = try? P256.Signing.PrivateKey(rawRepresentation: passkey.privateKey) else { throw Problem.malformed }
        let data = facts(passkey.site, isSynced: isSynced, hasKey: false), client = clientData("webauthn.get", request.challenge, origin)
        let signature = try key.signature(for: data + Data(SHA256.hash(data: client)))
        return [
            "id": passkey.id, "clientDataJSON": client.base64URL, "authenticatorData": data.base64URL, "signature": signature.derRepresentation.base64URL,
            "userHandle": passkey.userHandle.base64URL,
        ]
    }

    public enum Problem: Error { case malformed }

    /// Says that the person was there and proved who they are, that the passkey can move between Macs, and whether it did.
    private static func facts(_ site: String, isSynced: Bool, hasKey: Bool) -> Data {
        var flags: UInt8 = 0x01 | 0x04 | 0x08
        if isSynced { flags |= 0x10 }
        if hasKey { flags |= 0x40 }
        // No counter: with the same passkey on several Macs, it would only look like a copy.
        return Data(SHA256.hash(data: Data(site.utf8))) + Data([flags, 0, 0, 0, 0])
    }

    private static func clientData(_ kind: String, _ challenge: String, _ origin: Origin) -> Data {
        // Hosts are plain ASCII by now, and a challenge is Base64url, so nothing here needs escaping.
        Data(#"{"type":"\#(kind)","challenge":"\#(challenge)","origin":"\#(origin.text)","crossOrigin":false}"#.utf8)
    }

    private static func publicKey(_ key: P256.Signing.PublicKey) -> Data {
        // An elliptic curve key, for ES256, on the curve P-256, with its two coordinates.
        let point = key.rawRepresentation
        let parts: [Data] = [
            CBOR.head(5, 5), CBOR.number(1), CBOR.number(2), CBOR.number(3), CBOR.number(algorithm), CBOR.number(-1), CBOR.number(1), CBOR.number(-2),
            CBOR.bytes(Data(point.prefix(32))), CBOR.number(-3), CBOR.bytes(Data(point.suffix(32))),
        ]
        return parts.reduce(Data(), +)
    }
}

/// Just enough of CBOR to write an answer.
enum CBOR {
    static func head(_ kind: UInt8, _ count: Int) -> Data {
        switch count {
        case ..<24: Data([kind << 5 | UInt8(count)])
        case ..<256: Data([kind << 5 | 24, UInt8(count)])
        default: Data([kind << 5 | 25, UInt8(count >> 8 & 0xFF), UInt8(count & 0xFF)])
        }
    }

    static func number(_ value: Int) -> Data { value < 0 ? head(1, -1 - value) : head(0, value) }
    static func bytes(_ data: Data) -> Data { head(2, data.count) + data }
    static func text(_ text: String) -> Data { head(3, text.utf8.count) + Data(text.utf8) }
    static func map(_ items: [(String, Data)]) -> Data { items.reduce(head(5, items.count)) { $0 + text($1.0) + $1.1 } }
}

extension Data {
    public init?(base64URL text: String) {
        guard text.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_=".contains($0)) }) else { return nil }
        var plain = text.replacing("-", with: "+").replacing("_", with: "/").replacing("=", with: "")
        plain += String(repeating: "=", count: (4 - plain.count % 4) % 4)
        self.init(base64Encoded: plain)
    }

    public var base64URL: String { base64EncodedString().replacing("+", with: "-").replacing("/", with: "_").replacing("=", with: "") }
}

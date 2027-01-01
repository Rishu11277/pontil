import CryptoKit
import Foundation

/// The six digits that change every half minute, as in an authenticator app (RFC 6238).
public struct OneTimeCode: Equatable, Sendable {
    public enum Algorithm: String, Sendable { case sha1 = "SHA1", sha256 = "SHA256", sha512 = "SHA512" }

    public var secret: Data
    public var digits = 6
    public var period = 30
    public var algorithm = Algorithm.sha1
    /// Who the code is for, if the setup link says so.
    public var issuer = ""
    public var account = ""

    /// Takes the setup key that a site shows, with or without spaces, or the `otpauth://` link inside its QR code.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.lowercased().hasPrefix("otpauth:") else {
            guard let secret = Self.decode(text), secret.count >= 5 else { return nil }
            self.secret = secret
            return
        }
        guard let parts = URLComponents(string: text), parts.host?.lowercased() == "totp" else { return nil }
        func value(_ name: String) -> String? { parts.queryItems?.first { $0.name.lowercased() == name }?.value }
        guard let secret = value("secret").flatMap(Self.decode), !secret.isEmpty else { return nil }
        self.secret = secret
        if let number = value("digits").flatMap({ Int($0) }) { digits = number }
        if let number = value("period").flatMap({ Int($0) }) { period = number }
        if let name = value("algorithm") {
            guard let known = Algorithm(rawValue: name.uppercased().replacing("-", with: "")) else { return nil }
            algorithm = known
        }
        guard (6...8).contains(digits), (10...300).contains(period) else { return nil }
        let label = (parts.path.hasPrefix("/") ? String(parts.path.dropFirst()) : parts.path).split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        issuer = value("issuer") ?? (label.count > 1 ? label[0] : "")
        account = label.last ?? ""
    }

    /// Base32, the way sites write setup keys.
    static func decode(_ text: String) -> Data? {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")
        var data = Data(), buffer = 0, bits = 0
        for character in text.uppercased() where !" -=\u{A0}".contains(character) {
            guard let value = alphabet.firstIndex(of: character) else { return nil }
            buffer = (buffer << 5 | value) & 0xFFFF
            bits += 5
            if bits >= 8 {
                bits -= 8
                data.append(UInt8(buffer >> bits & 0xFF))
            }
        }
        return data.isEmpty ? nil : data
    }

    public func code(at date: Date = .now) -> String {
        let counter = UInt64(max(0, date.timeIntervalSince1970)) / UInt64(period)
        let message = withUnsafeBytes(of: counter.bigEndian) { Data($0) }, key = SymmetricKey(data: secret)
        let hash: [UInt8] = switch algorithm {
        case .sha1: Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        case .sha256: Array(HMAC<SHA256>.authenticationCode(for: message, using: key))
        case .sha512: Array(HMAC<SHA512>.authenticationCode(for: message, using: key))
        }
        let start = Int(hash[hash.count - 1] & 0x0F)
        let number = hash[start..<start + 4].reduce(UInt32(0)) { $0 << 8 | UInt32($1) } & 0x7FFF_FFFF
        let limit = (0..<digits).reduce(UInt32(1)) { total, _ in total * 10 }
        let text = String(number % limit)
        return String(repeating: "0", count: digits - text.count) + text
    }

    public func secondsLeft(at date: Date = .now) -> Int { period - Int(max(0, date.timeIntervalSince1970)) % period }

    /// “123 456”, which is easier to read.
    public static func spaced(_ code: String) -> String {
        let half = code.count / 2
        return code.count < 6 ? code : "\(code.prefix(half)) \(code.dropFirst(half))"
    }
}

import CryptoKit
import Foundation
import Security

/// Opens the packages that Chrome extensions come in, and checks who signed them.
public enum ExtensionPackage {
    public enum Problem: Error, Equatable { case notAPackage, damaged, wrongExtension, badSignature }

    /// A .crx is a .zip with a signed header in front. This only finds the .zip.
    public static func archive(from data: Data) throws -> Data {
        guard !data.starts(with: [0x50, 0x4B]) else { return data }
        let data = Data(data)
        guard data.count > 16, data.starts(with: Data("Cr24".utf8)) else { throw Problem.notAPackage }
        let start = number(data, 4) == 2 ? 16 + number(data, 8) + number(data, 12) : 12 + number(data, 8)
        guard start < data.count else { throw Problem.damaged }
        return data.subdata(in: start..<data.count)
    }

    /// The .zip inside a package from the Chrome Web Store, if its maker really signed it as this extension.
    public static func verifiedArchive(from data: Data, id: String) throws -> Data {
        let data = Data(data)
        guard data.count > 16, data.starts(with: Data("Cr24".utf8)), number(data, 4) == 3 else { throw Problem.notAPackage }
        let archive = try archive(from: data)
        let header = try fields(data.subdata(in: 12..<12 + number(data, 8)))
        guard let signed = header.first(where: { $0.number == 10_000 })?.data,
            let name = try fields(signed).first(where: { $0.number == 1 })?.data, Self.id(from: name) == id
        else { throw Problem.wrongExtension }

        var message = Data("CRX3 SignedData\0".utf8)
        withUnsafeBytes(of: UInt32(signed.count).littleEndian) { message.append(contentsOf: $0) }
        message.append(signed)
        message.append(archive)
        // The extension's name is made from its maker's key, so nobody else can sign for it.
        for proof in header where proof.number == 2 || proof.number == 3 {
            let parts = try fields(proof.data)
            guard let key = parts.first(where: { $0.number == 1 })?.data, let signature = parts.first(where: { $0.number == 2 })?.data,
                Data(SHA256.hash(data: key).prefix(16)) == name
            else { continue }
            if proof.number == 2 ? isSignedRSA(message, signature, key) : isSignedECDSA(message, signature, key) { return archive }
        }
        throw Problem.badSignature
    }

    /// Chrome writes the first half of a key's hash with the letters a to p.
    public static func id(from hash: Data) -> String {
        String(hash.prefix(16).flatMap { [$0 >> 4, $0 & 15] }.map { Character(UnicodeScalar(UInt8(ascii: "a") + $0)) })
    }

    public static func isID(_ text: String) -> Bool { text.count == 32 && text.utf8.allSatisfy { (UInt8(ascii: "a")...UInt8(ascii: "p")).contains($0) } }

    private static func number(_ data: Data, _ offset: Int) -> Int { (0..<4).reduce(0) { $0 | Int(data[data.startIndex + offset + $1]) << (8 * $1) } }

    private struct Field {
        var number: Int
        var data: Data
    }

    /// Reads the parts of a protocol buffer that hold data.
    private static func fields(_ data: Data) throws -> [Field] {
        let bytes = [UInt8](data)
        var result: [Field] = [], position = 0
        func varint() throws -> Int {
            var value = 0, shift = 0
            while position < bytes.count, shift < 35 {
                let byte = bytes[position]
                position += 1
                value |= Int(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            throw Problem.damaged
        }
        while position < bytes.count {
            let tag = try varint()
            switch tag & 7 {
            case 0: _ = try varint()
            case 2:
                let length = try varint()
                guard length <= bytes.count - position else { throw Problem.damaged }
                result.append(Field(number: tag >> 3, data: Data(bytes[position..<position + length])))
                position += length
            default: throw Problem.damaged
            }
        }
        return result
    }

    private static func isSignedRSA(_ message: Data, _ signature: Data, _ key: Data) -> Bool {
        guard let inner = rsaKey(in: key),
            let key = SecKeyCreateWithData(inner as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
        else { return false }
        return SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256, message as CFData, signature as CFData, nil)
    }

    private static func isSignedECDSA(_ message: Data, _ signature: Data, _ key: Data) -> Bool {
        guard let key = try? P256.Signing.PublicKey(derRepresentation: key), let signature = try? P256.Signing.ECDSASignature(derRepresentation: signature) else { return false }
        return key.isValidSignature(signature, for: message)
    }

    /// The key itself, without the envelope that says which kind of key it is.
    private static func rsaKey(in envelope: Data) -> Data? {
        let bytes = [UInt8](envelope)
        func open(_ tag: UInt8, at start: Int) -> Range<Int>? {
            guard start + 2 <= bytes.count, bytes[start] == tag else { return nil }
            var length = Int(bytes[start + 1]), position = start + 2
            if length > 0x80 {
                let count = length - 0x80
                guard count <= 3, position + count <= bytes.count else { return nil }
                length = bytes[position..<position + count].reduce(0) { $0 << 8 | Int($1) }
                position += count
            }
            return position + length <= bytes.count ? position..<position + length : nil
        }
        guard let outer = open(0x30, at: 0), let kind = open(0x30, at: outer.lowerBound), let key = open(0x03, at: kind.upperBound), key.count > 1 else { return nil }
        return Data(bytes[key.lowerBound + 1..<key.upperBound])
    }
}

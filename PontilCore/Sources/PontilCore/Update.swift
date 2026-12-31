import CryptoKit
import Foundation

/// The small file next to every release that says what the newest version is. It is signed with a key that only the
/// developer has, so a copy of Pontil never installs anything that somebody else put there.
public struct Update: Codable, Equatable, Sendable {
    public var version: String
    /// The oldest macOS this version runs on, such as "26.0".
    public var system: String
    public var file: String
    public var size: Int
    /// SHA-256 of the disk image, in hex.
    public var digest: String
    public var signature: Data

    public init(version: String, system: String, file: String, size: Int, digest: String, signature: Data = Data()) {
        (self.version, self.system, self.file, self.size, self.digest, self.signature) = (version, system, file, size, digest, signature)
    }

    /// The exact bytes that are signed. scripts/sign.swift builds the same ones.
    public var message: Data { Data(["Pontil update", version, system, file, String(size), digest].joined(separator: "\n").utf8) }

    public static let largest = 400_000_000

    /// Reads the file, and refuses it unless the signature and every value are right.
    public static func read(_ data: Data, key: Data) throws -> Update {
        guard data.count < 20_000, let update = try? JSONDecoder().decode(Update.self, from: data) else { throw UpdateProblem.unreadable }
        guard let key = try? Curve25519.Signing.PublicKey(rawRepresentation: key), key.isValidSignature(update.signature, for: update.message)
        else { throw UpdateProblem.unsigned }
        guard update.version.wholeMatch(of: /[0-9]+(\.[0-9]+){1,3}/) != nil, update.file == "Pontil-\(update.version).dmg",
            (1...largest).contains(update.size), update.digest.wholeMatch(of: /[0-9a-f]{64}/) != nil
        else { throw UpdateProblem.unreadable }
        return update
    }

    /// Only a higher version counts, so an old release can't be passed off as a new one.
    public func isNewer(than current: String) -> Bool { version.compare(current, options: .numeric) == .orderedDescending }

    public func runs(on system: OperatingSystemVersion) -> Bool {
        "\(system.majorVersion).\(system.minorVersion)".compare(self.system, options: .numeric) != .orderedAscending
    }

    /// Compares the downloaded disk image with what was signed, without loading it all into memory.
    public func matches(_ image: URL) throws -> Bool {
        let handle = try FileHandle(forReadingFrom: image)
        defer { try? handle.close() }
        var hash = SHA256(), count = 0
        while let part = try handle.read(upToCount: 1 << 20), !part.isEmpty {
            hash.update(data: part)
            count += part.count
        }
        return count == size && hash.finalize().map { String(format: "%02x", $0) }.joined() == digest
    }
}

public enum UpdateProblem: LocalizedError {
    case unreadable, unsigned, damaged, notOpened

    public var errorDescription: String? {
        switch self {
        case .unreadable: "The update information couldn't be read."
        case .unsigned: "The update isn't signed by Pontil's developer, so it wasn't installed."
        case .damaged: "The download doesn't match what was published, so it wasn't installed."
        case .notOpened: "The disk image couldn't be opened."
        }
    }
}

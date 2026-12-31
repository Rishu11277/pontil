import CryptoKit
import Foundation
import PontilCore

/// The one secret Pontil keeps in the Keychain: the key that protects saved passwords, and the sync account.
/// Keeping both in a single item means macOS asks at most once after an update.
nonisolated struct Safe: Codable, Sendable {
    var localKey: Data
    var account: Account?

    private static var item: [CFString: Any] {
        [
            kSecClass: kSecClassGenericPassword, kSecAttrService: Demo.dataFolder == nil ? "app.pontil.safe" : "app.pontil.safe.test",
            kSecAttrAccount: "Pontil",
        ]
    }

    /// Opens the safe, or makes a new one if there has never been one. If macOS refuses access this throws, so an
    /// existing key is never replaced by accident.
    @concurrent static func open() async throws -> Safe {
        if let data = try Keychain.read(item) { return try JSONDecoder().decode(Safe.self, from: data) }
        let new = Safe(localKey: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }, account: nil)
        try await new.save()
        return new
    }

    @concurrent func save() async throws { try Keychain.write(JSONEncoder().encode(self), Self.item, label: "Pontil") }
}

/// Opens the safe once and shares it.
final class SafeKeeper {
    private let database: Database
    private var opening: Task<Safe, any Error>?
    private(set) var safe: Safe?

    init(database: Database) { self.database = database }

    /// Whether a safe exists, known without touching the Keychain.
    var hasSafe: Bool { UserDefaults.standard.bool(forKey: Self.flag) }
    private static let flag = Demo.dataFolder == nil ? "hasSafe" : "hasSafe.test"

    func open() async throws -> Safe {
        if let safe { return safe }
        let task = opening ?? Task { try await Safe.open() }
        opening = task
        defer { opening = nil }
        let opened = try await task.value
        await database.unlock(with: opened.localKey)
        safe = opened
        UserDefaults.standard.set(true, forKey: Self.flag)
        return opened
    }

    func setAccount(_ account: Account?) async throws {
        var updated = try await open()
        updated.account = account
        try await updated.save()
        safe = updated
    }
}

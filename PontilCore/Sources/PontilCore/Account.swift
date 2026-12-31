import Foundation

/// A signed-in account on this Mac. Keep it in the Keychain: it holds the key to the person's data.
public struct Account: Codable, Sendable, Equatable {
    public var server: URL
    public var username: String
    public var token: String
    var vaultKey: Data

    public var vault: Vault { Vault(rawKey: vaultKey) }

    /// Usernames are compared the way people type them, so "Asha" and "asha " are the same account.
    public static func normalize(_ username: String) -> String {
        username.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    public static func isValid(username: String) -> Bool {
        let name = normalize(username)
        return (3...32).contains(name.count) && name.utf8.allSatisfy {
            ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 46 || $0 == 95
        }
    }

    /// Creates an account and returns the recovery key, which is the only way back in without the password.
    public static func create(
        server: URL, username: String, password: String, invite: String? = nil
    ) async throws -> (account: Account, recoveryKey: RecoveryKey) {
        let client = try SyncClient(server: server)
        let name = normalize(username)
        let vault = Vault(), recovery = RecoveryKey(), salt = randomSalt()
        let keys = try await derive(password, salt)
        let recoveryKeys = recovery.keys
        let session = try await client.register(
            .init(
                username: name, salt: salt, iterations: PasswordKeys.iterations, authKey: keys.authKey,
                wrappedKey: vault.wrapped(by: keys, username: name), recoveryAuthKey: recoveryKeys.authKey,
                recoveryWrappedKey: vault.wrapped(by: recoveryKeys, username: name), invite: invite))
        let account = Account(server: server, username: name, token: session.token, vaultKey: vault.rawKey)
        return (account, recovery)
    }

    public static func signIn(server: URL, username: String, password: String) async throws -> Account {
        let client = try SyncClient(server: server)
        let name = normalize(username)
        let challenge = try await client.challenge(username: name)
        let keys = try await derive(password, challenge.salt, challenge.iterations)
        let session = try await client.signIn(username: name, authKey: keys.authKey)
        guard let wrapped = session.wrappedKey else { throw SyncError.notAPontilServer }
        let vault = try Vault(unwrapping: wrapped, with: keys, username: name)
        return Account(server: server, username: name, token: session.token, vaultKey: vault.rawKey)
    }

    /// Uses the recovery key to set a new password. Every other Mac is signed out.
    public static func recover(
        server: URL, username: String, recoveryKey: RecoveryKey, newPassword: String
    ) async throws -> Account {
        let client = try SyncClient(server: server)
        let name = normalize(username)
        let keys = recoveryKey.keys
        let session = try await client.recover(username: name, authKey: keys.authKey)
        guard let wrapped = session.wrappedKey else { throw SyncError.notAPontilServer }
        let vault = try Vault(unwrapping: wrapped, with: keys, username: name)
        let account = Account(server: server, username: name, token: session.token, vaultKey: vault.rawKey)
        return try await account.changingPassword(to: newPassword)
    }

    /// Sets a new password without re-encrypting any data. Every other Mac is signed out.
    public func changingPassword(to newPassword: String) async throws -> Account {
        let client = try SyncClient(server: server)
        let salt = Self.randomSalt()
        let keys = try await Self.derive(newPassword, salt)
        let session = try await client.changePassword(
            .init(
                salt: salt, iterations: PasswordKeys.iterations, authKey: keys.authKey,
                wrappedKey: vault.wrapped(by: keys, username: username)),
            token: token)
        var copy = self
        copy.token = session.token
        return copy
    }

    public func delete(password: String) async throws {
        let client = try SyncClient(server: server)
        let challenge = try await client.challenge(username: username)
        let keys = try await Self.derive(password, challenge.salt, challenge.iterations)
        try await client.deleteAccount(authKey: keys.authKey, token: token)
    }

    public func signOut() async throws { try await SyncClient(server: server).signOut(token: token) }

    @concurrent
    private static func derive(
        _ password: String, _ salt: Data, _ iterations: Int = PasswordKeys.iterations
    ) async throws -> PasswordKeys {
        try PasswordKeys.derive(password: password, salt: salt, iterations: iterations)
    }

    private static func randomSalt() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<16).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
    }
}

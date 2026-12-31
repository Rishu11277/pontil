import Foundation
import Testing

@testable import PontilCore

@Suite struct CryptoTests {
    let salt = Data(repeating: 7, count: 16)

    @Test func passwordKeysAreStableAndDistinct() throws {
        let one = try PasswordKeys.derive(password: "correct horse", salt: salt)
        let same = try PasswordKeys.derive(password: "correct horse", salt: salt)
        let other = try PasswordKeys.derive(password: "correct horsf", salt: salt)
        #expect(one.authKey == same.authKey)
        #expect(one.authKey != other.authKey)
        #expect(one.authKey.count == 32)
        #expect(one.wrapKey.withUnsafeBytes { Data($0) } != one.authKey)
    }

    @Test func composedAndDecomposedPasswordsMatch() throws {
        let composed = try PasswordKeys.derive(password: "caf\u{E9}", salt: salt)
        let decomposed = try PasswordKeys.derive(password: "cafe\u{301}", salt: salt)
        #expect(composed.authKey == decomposed.authKey)
    }

    @Test func refusesWeakServerParameters() {
        #expect(throws: VaultError.weakServerParameters) {
            try PasswordKeys.derive(password: "x", salt: salt, iterations: 1_000)
        }
        #expect(throws: VaultError.weakServerParameters) {
            try PasswordKeys.derive(password: "x", salt: Data([1, 2, 3]))
        }
    }

    @Test func onlyTheRightPasswordOpensTheVault() throws {
        let vault = Vault()
        let keys = try PasswordKeys.derive(password: "right", salt: salt)
        let wrong = try PasswordKeys.derive(password: "wrong", salt: salt)
        let wrapped = try vault.wrapped(by: keys, username: "asha")
        #expect(try Vault(unwrapping: wrapped, with: keys, username: "asha").rawKey == vault.rawKey)
        #expect(throws: VaultError.wrongPassword) { try Vault(unwrapping: wrapped, with: wrong, username: "asha") }
        #expect(throws: VaultError.wrongPassword) { try Vault(unwrapping: wrapped, with: keys, username: "ravi") }
    }

    @Test func recoveryKeysSurviveRetyping() throws {
        for _ in 0..<50 {
            let key = RecoveryKey()
            #expect(key.text.count == 39)
            #expect(try RecoveryKey(text: key.text).keys.authKey == key.keys.authKey)
            let sloppy = key.text.lowercased().replacing("-", with: " ").replacing("0", with: "o")
                .replacing("1", with: "l")
            #expect(try RecoveryKey(text: sloppy).keys.authKey == key.keys.authKey)
        }
        #expect(throws: VaultError.malformedRecoveryKey) { try RecoveryKey(text: "ABCD-1234") }
    }

    @Test func recordsRoundTripAndResistTampering() throws {
        let vault = Vault()
        let record = StoredRecord(
            kind: .history, id: "https://example.com/private", payload: Data("hello".utf8), updated: 12.5,
            isDeleted: false, sequence: 0)
        let name = vault.name(of: record)
        #expect(name.count == 64)
        #expect(name == vault.name(of: record))
        #expect(name != Vault().name(of: record))

        var sealed = try vault.seal(record)
        var expected = record
        expected.sequence = 9
        #expect(try vault.open(sealed, name: name, sequence: 9) == expected)
        #expect(throws: VaultError.corruptedRecord) {
            try vault.open(sealed, name: String(repeating: "0", count: 64), sequence: 9)
        }
        sealed[20] ^= 1
        #expect(throws: VaultError.corruptedRecord) { try vault.open(sealed, name: name, sequence: 9) }
    }

    @Test func sizesDoNotLeak() throws {
        let vault = Vault()
        let sizes = try ["a", "a much longer page title that would otherwise stand out"].map {
            try vault.seal(
                StoredRecord(
                    kind: .bookmark, id: "x", payload: Data($0.utf8), updated: 1, isDeleted: false, sequence: 0)
            ).count
        }
        #expect(sizes[0] == sizes[1])
    }

    @Test func usernamesAreForgiving() {
        #expect(Account.normalize("  Asha ") == "asha")
        #expect(Account.isValid(username: "Asha.R-1_x"))
        #expect(!Account.isValid(username: "ab"))
        #expect(!Account.isValid(username: "has space"))
        #expect(!Account.isValid(username: "आशा"))
    }

    @Test func refusesUnencryptedServers() {
        #expect(throws: SyncError.insecureServer) { try SyncClient(server: URL(string: "http://example.com")!) }
        #expect(throws: Never.self) { try SyncClient(server: URL(string: "http://localhost:8787")!) }
    }
}

import Foundation
import Testing

@testable import PontilCore

/// Two simulated Macs against a real local server. CI starts one and sets the address.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["PONTIL_TEST_SERVER"] != nil), .serialized)
struct SyncTests {
    let server = URL(string: ProcessInfo.processInfo.environment["PONTIL_TEST_SERVER"] ?? "http://localhost")!
    let username = "t" + UUID().uuidString.prefix(12).lowercased()
    let password = "a long test password"

    private func mac(_ account: Account) throws -> (database: Database, engine: SyncEngine) {
        let database = try Database(url: nil)
        return (database, try SyncEngine(database: database, account: account))
    }

    @Test func twoMacsConverge() async throws {
        let created = try await Account.create(server: server, username: username, password: password)
        let first = try mac(created.account)
        let second = try mac(try await Account.signIn(server: server, username: username.uppercased(), password: password))

        let work = Space(name: "Work", symbol: "briefcase", tint: .cobalt)
        try await first.database.save(work, kind: .space, id: work.id.uuidString)
        try await first.database.recordVisit(url: URL(string: "https://example.com/notes")!, title: "Notes")
        _ = try await first.engine.sync()

        #expect(try await second.engine.sync() == [.space, .history])
        #expect(try await second.database.load(.space, as: Space.self) == [work])
        #expect(try await second.database.searchHistory("notes").count == 1)

        // Both Macs edit the same Space before either syncs. The later edit must win on both.
        var early = work, late = work
        early.name = "Early"
        late.name = "Late"
        try await first.database.save(early, kind: .space, id: work.id.uuidString, at: .now)
        try await second.database.save(late, kind: .space, id: work.id.uuidString, at: .now.addingTimeInterval(1))
        _ = try await second.engine.sync()
        _ = try await first.engine.sync()
        _ = try await second.engine.sync()
        #expect(try await first.database.load(.space, as: Space.self).first?.name == "Late")
        #expect(try await second.database.load(.space, as: Space.self).first?.name == "Late")

        try await second.database.remove(kind: .space, id: work.id.uuidString, at: .now.addingTimeInterval(2))
        _ = try await second.engine.sync()
        _ = try await first.engine.sync()
        #expect(try await first.database.load(.space, as: Space.self).isEmpty)
        #expect(try await first.database.pendingChanges(limit: 1).isEmpty)
        #expect(try await second.database.pendingChanges(limit: 1).isEmpty)
        try await created.account.delete(password: password)
    }

    @Test func largeHistoriesArrive() async throws {
        let account = try await Account.create(server: server, username: username, password: password).account
        let first = try mac(account), second = try mac(account)
        try await first.database.importHistory((0..<1_300).map {
            HistoryEntry(url: URL(string: "https://e.com/\($0)")!, title: "P\($0)", visits: 1, lastVisit: .now)
        })
        _ = try await first.engine.sync()
        #expect(try await first.database.pendingChanges(limit: 1).isEmpty)
        _ = try await second.engine.sync()
        #expect(try await second.database.recentHistory(limit: 5_000).count == 1_300)
        try await account.delete(password: password)
    }

    @Test func recoveryRestoresAccessAndData() async throws {
        let created = try await Account.create(server: server, username: username, password: password)
        await #expect(throws: SyncError.wrongCredentials) {
            try await Account.signIn(server: server, username: username, password: "wrong password")
        }
        let restored = try await Account.recover(
            server: server, username: username, recoveryKey: try RecoveryKey(text: created.recoveryKey.text),
            newPassword: "another password")
        #expect(restored.vault.rawKey == created.account.vault.rawKey)
        let old = try mac(created.account)
        await #expect(throws: SyncError.signedOut) { try await old.engine.sync() }
        let again = try await Account.signIn(server: server, username: username, password: "another password")
        #expect(again.vault.rawKey == created.account.vault.rawKey)
        await #expect(throws: SyncError.usernameTaken) {
            try await Account.create(server: server, username: username, password: password)
        }
        try await again.delete(password: "another password")
    }
}

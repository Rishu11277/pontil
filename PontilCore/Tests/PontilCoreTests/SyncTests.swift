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

    @Test func everythingTravels() async throws {
        let account = try await Account.create(server: server, username: username, password: password).account
        let first = try mac(account), second = try mac(account)
        // Each Mac protects its passwords with a key of its own.
        await first.database.unlock(with: Data(repeating: 1, count: 32))
        await second.database.unlock(with: Data(repeating: 2, count: 32))

        let login = Login(host: "bank.example", username: "asha", password: "s3cret")
        let space = Space(name: "Home", symbol: "house", tint: .rose)
        let pin = Pin(spaceID: space.id, url: URL(string: "https://pin.example")!, title: "Pin", order: 1)
        let bookmark = Bookmark(url: URL(string: "https://mark.example")!, title: "Mark", createdAt: Date(timeIntervalSince1970: 5))
        var settings = SharedSettings()
        settings.zoomBySite = ["a.example": 1.5]
        let tabs = DeviceTabs(id: "mac-1", name: "Air", tabs: [.init(url: URL(string: "https://open.example")!, title: "Open")])
        let package = Data((0..<900_000).map { UInt8(truncatingIfNeeded: ($0 &* 7) ^ ($0 >> 8)) })
        let parts = ExtensionPart.split(package, id: "ext")
        let info = ExtensionInfo(id: "ext", name: "Ext", isEnabled: true, partCount: parts.count, checksum: ExtensionPart.checksum(package))

        try await first.database.save(login, kind: .login, id: login.id)
        try await first.database.save(space, kind: .space, id: space.id.uuidString)
        try await first.database.save(pin, kind: .pin, id: pin.id.uuidString)
        try await first.database.save(bookmark, kind: .bookmark, id: bookmark.id.uuidString)
        try await first.database.save(settings, kind: .settings, id: "main")
        try await first.database.save(tabs, kind: .deviceTabs, id: tabs.id)
        try await first.database.recordVisit(url: URL(string: "https://seen.example")!, title: "Seen")
        for part in parts { try await first.database.save(part, kind: .extensionPart, id: part.id) }
        try await first.database.save(info, kind: .extensionInfo, id: info.id)
        _ = try await first.engine.sync()
        #expect(try await !first.database.hasPendingChanges())

        #expect(try await second.engine.sync() == Set(RecordKind.allCases))
        #expect(try await second.database.load(.login, as: Login.self) == [login])
        #expect(try await second.database.load(.pin, as: Pin.self) == [pin])
        #expect(try await second.database.load(.bookmark, as: Bookmark.self) == [bookmark])
        #expect(try await second.database.load(.settings, as: SharedSettings.self) == [settings])
        #expect(try await second.database.load(.deviceTabs, as: DeviceTabs.self) == [tabs])
        #expect(try await second.database.searchHistory("seen").count == 1)
        #expect(ExtensionPart.join(try await second.database.load(.extensionPart), for: info) == package)
        #expect(try await second.engine.sync().isEmpty)
        try await account.delete(password: password)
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

import Foundation
import Testing

@testable import PontilCore

@Suite struct DatabaseTests {
    let page = URL(string: "https://github.com/swiftlang/swift")!

    @Test func savesAndRemovesRecords() async throws {
        let database = try Database(url: nil)
        let bookmark = Bookmark(url: page, title: "Swift")
        try await database.save(bookmark, kind: .bookmark, id: bookmark.id.uuidString)
        #expect(try await database.load(.bookmark, as: Bookmark.self) == [bookmark])
        try await database.remove(kind: .bookmark, id: bookmark.id.uuidString)
        #expect(try await database.load(.bookmark, as: Bookmark.self).isEmpty)
    }

    @Test func unchangedSavesDoNotSyncAgain() async throws {
        let database = try Database(url: nil)
        let space = Space(name: "Home", symbol: "house", tint: .moss)
        try await database.save(space, kind: .space, id: space.id.uuidString)
        let record = try #require(try await database.pendingChanges(limit: 10).first)
        try await database.acknowledge(record, sequence: 4)
        try await database.save(space, kind: .space, id: space.id.uuidString)
        #expect(try await database.pendingChanges(limit: 10).isEmpty)
    }

    @Test func countsVisitsAndSearches() async throws {
        let database = try Database(url: nil)
        try await database.recordVisit(url: page, title: "swiftlang/swift: The Swift Programming Language")
        try await database.recordVisit(url: page, title: "")
        try await database.recordVisit(url: URL(string: "https://example.com/tailor")!, title: "Taylor, a tailor")
        let found = try await database.searchHistory("prog swi")
        #expect(found.map(\.url) == [page])
        #expect(found.first?.visits == 2)
        #expect(found.first?.title.hasPrefix("swiftlang") == true)
        #expect(try await database.searchHistory("github").count == 1)
        #expect(try await database.searchHistory("\" OR *").isEmpty)
        #expect(try await database.searchHistory("  ").isEmpty)
    }

    @Test func renamedPagesAreFoundByTheirNewTitle() async throws {
        let database = try Database(url: nil)
        try await database.recordVisit(url: page, title: "Loading")
        try await database.updateTitle("Compiler", for: page)
        #expect(try await database.searchHistory("compiler").count == 1)
        #expect(try await database.searchHistory("loading").isEmpty)
    }

    @Test func clearsOnlyRecentHistory() async throws {
        let database = try Database(url: nil)
        let old = URL(string: "https://old.example")!
        try await database.recordVisit(url: old, title: "Old", at: .now.addingTimeInterval(-90_000))
        try await database.recordVisit(url: page, title: "New")
        try await database.clearHistory(since: .now.addingTimeInterval(-3_600))
        #expect(try await database.recentHistory().map(\.url) == [old])
        try await database.clearHistory()
        #expect(try await database.recentHistory().isEmpty)
        #expect(try await database.searchHistory("old").isEmpty)
    }

    @Test func survivesReopening() async throws {
        let file = URL.temporaryDirectory.appending(path: "pontil-\(UUID()).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        try await Database(url: file).recordVisit(url: page, title: "Swift")
        #expect(try await Database(url: file).recentHistory().count == 1)
    }

    @Test func newestEditWins() async throws {
        let database = try Database(url: nil)
        let id = UUID(), now = Date.now
        let mine = Space(id: id, name: "Mine", symbol: "a", tint: .rose)
        try await database.save(mine, kind: .space, id: id.uuidString, at: now)

        func incoming(_ name: String, at date: Date, sequence: Int) throws -> StoredRecord {
            let space = Space(id: id, name: name, symbol: "a", tint: .rose)
            return StoredRecord(
                kind: .space, id: id.uuidString, payload: try JSONEncoder().encode(space),
                updated: date.timeIntervalSince1970, isDeleted: false, sequence: sequence)
        }
        #expect(try await database.merge([incoming("Older", at: now.addingTimeInterval(-5), sequence: 3)]).isEmpty)
        #expect(try await database.load(.space, as: Space.self).first?.name == "Mine")
        #expect(try await database.pendingChanges(limit: 1).first?.sequence == 3)
        #expect(try await database.merge([incoming("Newer", at: now.addingTimeInterval(5), sequence: 4)]) == [.space])
        #expect(try await database.load(.space, as: Space.self).first?.name == "Newer")
        #expect(try await database.pendingChanges(limit: 1).isEmpty)
    }

    @Test func handlesManyVisitsQuickly() async throws {
        let database = try Database(url: nil)
        try await database.importHistory((0..<20_000).map {
            HistoryEntry(
                url: URL(string: "https://site\($0 % 500).example/page/\($0)")!, title: "Article number \($0)",
                visits: $0 % 9 + 1, lastVisit: .now.addingTimeInterval(Double(-$0) * 60))
        })
        let clock = ContinuousClock()
        let time = try await clock.measure { _ = try await database.searchHistory("arti num 19", limit: 8) }
        #expect(time < .milliseconds(120))
    }

    @Test func passwordsAreEncryptedOnDisk() async throws {
        let file = URL.temporaryDirectory.appending(path: "pontil-\(UUID()).sqlite")
        defer { for end in ["", "-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + end) } }
        let login = Login(host: "example.com", username: "asha", password: "hunter2-secret")
        let key = Data(repeating: 9, count: 32)
        let database = try Database(url: file)
        await #expect(throws: Database.Locked.self) { try await database.save(login, kind: .login, id: login.id) }
        await database.unlock(with: key)
        try await database.save(login, kind: .login, id: login.id)
        #expect(try await database.value(.login, id: login.id, as: Login.self) == login)
        for end in ["", "-wal"] {
            guard let bytes = try? Data(contentsOf: URL(filePath: file.path + end)) else { continue }
            #expect(bytes.range(of: Data("hunter2".utf8)) == nil)
            #expect(bytes.range(of: Data("asha".utf8)) == nil)
        }

        let record = try #require(try await database.pendingChanges(limit: 5).first)
        #expect(record.payload.range(of: Data("hunter2".utf8)) != nil)
        try await database.acknowledge(record, sequence: 1)
        try await database.save(login, kind: .login, id: login.id)
        #expect(try await !database.hasPendingChanges())

        let locked = try Database(url: file)
        await #expect(throws: Database.Locked.self) { try await locked.load(.login, as: Login.self) }
    }

    @Test func extensionPackagesSurviveSplitting() {
        let package = Data((0..<70_001).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let parts = ExtensionPart.split(package, id: "x")
        let info = ExtensionInfo(id: "x", name: "X", isEnabled: true, partCount: parts.count, checksum: ExtensionPart.checksum(package))
        #expect(parts.count == 3)
        #expect(ExtensionPart.join(parts.shuffled(), for: info) == package)
        #expect(ExtensionPart.join(Array(parts.dropLast()), for: info) == nil)
    }

    @Test func settingsReadOldAndNewVersions() throws {
        var settings = SharedSettings()
        #expect(settings.searchEngine == .brave)
        settings.allowedSites = ["b.com", "a.com"]
        settings.zoomBySite = ["a.com": 1.25]
        let data = try JSONEncoder().encode(settings)
        #expect(try JSONDecoder().decode(SharedSettings.self, from: data) == settings)
        let odd = Data(#"{"searchEngine":"future","blocksAds":false,"extra":1}"#.utf8)
        let read = try JSONDecoder().decode(SharedSettings.self, from: odd)
        #expect(read.searchEngine == .brave)
        #expect(read.blocksAds == false)
    }

    /// Catches a setting that was added but never stored, which would silently reset at every launch.
    @Test func everySettingIsStored() {
        #expect(Mirror(reflecting: SharedSettings()).children.count == SharedSettings.fieldCount)
    }

    @Test func customSearchNeedsAPlaceForTheQuery() {
        var settings = SharedSettings()
        settings.searchEngine = .custom
        #expect(settings.searchURL(for: "a b").host() == "search.brave.com")
        settings.customSearch = "https://find.example/?q=%s&x=1"
        #expect(settings.searchURL(for: "a&b c").absoluteString == "https://find.example/?q=a%26b%20c&x=1")
        #expect(settings.url(for: "example.com")?.absoluteString == "https://example.com")
    }
}

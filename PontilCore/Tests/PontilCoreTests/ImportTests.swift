import Foundation
import Testing

@testable import PontilCore

@Suite struct ImportTests {
    @Test func readsChromium() throws {
        let json = """
            {"checksum":"x","roots":{"bookmark_bar":{"type":"folder","name":"Bookmarks bar","children":[
            {"type":"url","name":"Apple","url":"https://apple.com/"},
            {"type":"folder","name":"Work","children":[{"type":"url","name":"Mail","url":"https://mail.example/"}]},
            {"type":"url","name":"Script","url":"javascript:void(0)"}]},
            "other":{"type":"folder","name":"Other","children":[]},"sync_transaction_version":"1"},"version":1}
            """
        let found = try BookmarkImport.chromium(Data(json.utf8))
        #expect(found.map(\.title) == ["Apple", "Mail"])
        #expect(found.map(\.folder) == [nil, "Work"])
    }

    @Test func readsSafari() throws {
        let leaf: [String: Any] = ["URLString": "https://webkit.org/", "URIDictionary": ["title": "WebKit"]]
        let root: [String: Any] = [
            "Children": [
                ["Title": "BookmarksBar", "Children": [leaf]],
                ["Title": "Reading", "Children": [leaf]],
            ]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        #expect(try BookmarkImport.safari(data).map(\.folder) == [nil, "Reading"])
    }

    @Test func readsHTML() {
        let html = """
            <!DOCTYPE NETSCAPE-Bookmark-file-1>
            <DL><p>
              <DT><A HREF="https://one.example/?a=1&amp;b=2" ADD_DATE="1">One &amp; only</A>
              <DT><H3 ADD_DATE="1">Reading</H3>
              <DL><p><DT><A HREF="https://two.example/">Two</A></DL><p>
              <DT><A HREF="https://three.example/">Three</A>
            </DL><p>
            """
        let found = BookmarkImport.html(html)
        #expect(found.map(\.title) == ["One & only", "Two", "Three"])
        #expect(found.map(\.folder) == [nil, "Reading", nil])
        #expect(found.first?.url.absoluteString == "https://one.example/?a=1&b=2")
    }

    @Test func findsAndReadsOtherBrowsers() throws {
        let root = URL.temporaryDirectory.appending(path: "pontil-browsers-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let chrome = root.appending(path: "Google/Chrome/Default"), zen = root.appending(path: "zen/Profiles/x.default")
        for folder in [chrome, zen] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

        do {
            let database = try SQLiteConnection(path: chrome.appending(path: "History").path)
            try database.execute(
                """
                CREATE TABLE urls(url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
                INSERT INTO urls VALUES('https://a.example/', 'A', 3, 13400000000000000, 0), ('chrome://settings', 'S', 1, 13400000000000000, 0);
                """)
            let places = try SQLiteConnection(path: zen.appending(path: "places.sqlite").path)
            try places.execute(
                """
                CREATE TABLE moz_places(id INTEGER, url TEXT, title TEXT, visit_count INTEGER, last_visit_date INTEGER, hidden INTEGER);
                CREATE TABLE moz_bookmarks(id INTEGER, type INTEGER, fk INTEGER, parent INTEGER, title TEXT, dateAdded INTEGER);
                INSERT INTO moz_places VALUES(1, 'https://z.example/', 'Z', 2, 1760000000000000, 0);
                INSERT INTO moz_bookmarks VALUES(5, 2, NULL, 1, 'Recipes', 0), (6, 1, 1, 5, 'Zed', 1760000000000000);
                """)
        }
        let profiles = BrowserImport.profiles(applicationSupport: root, library: root)
        #expect(profiles.map(\.name) == ["Chrome", "Zen", "Safari"])
        // A second profile, under a name of its own. Then both say whose they are.
        let school = root.appending(path: "Google/Chrome/School")
        try FileManager.default.createDirectory(at: school, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: school.appending(path: "Bookmarks"))
        try Data(#"{"profile":{"name":"Classes"}}"#.utf8).write(to: school.appending(path: "Preferences"))
        #expect(BrowserImport.profiles(applicationSupport: root, library: root).map(\.name) == ["Chrome", "Chrome (Classes)", "Zen", "Safari"])
        let fromChrome = try BrowserImport.read(profiles[0])
        #expect(fromChrome.history.map(\.title) == ["A"])
        #expect(fromChrome.history.first?.lastVisit == Date(timeIntervalSince1970: 1_755_526_400))
        let fromZen = try BrowserImport.read(profiles[1])
        #expect(fromZen.history.first?.visits == 2)
        #expect(fromZen.bookmarks.first?.folder == "Recipes")
        #expect(throws: (any Error).self) { try BrowserImport.read(profiles[2]) }
    }
}

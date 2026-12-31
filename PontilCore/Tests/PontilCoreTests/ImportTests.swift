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
}

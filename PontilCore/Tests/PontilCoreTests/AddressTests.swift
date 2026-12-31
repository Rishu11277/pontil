import Foundation
import Testing

@testable import PontilCore

@Suite struct AddressTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("example.com/path?q=1#top", "https://example.com/path?q=1#top"),
        ("  www.apple.com ", "https://www.apple.com"),
        ("http://example.com", "http://example.com"),
        ("HTTPS://Example.com", "HTTPS://Example.com"),
        ("localhost:3000", "http://localhost:3000"),
        ("localhost", "http://localhost"),
        ("printer.local", "http://printer.local"),
        ("192.168.1.1/admin", "http://192.168.1.1/admin"),
        ("[::1]:8080", "http://[::1]:8080"),
        ("devbox:8080", "http://devbox:8080"),
        ("main.py/docs", "https://main.py/docs"),
        ("about:blank", "about:blank"),
        ("medium.com/@someone", "https://medium.com/@someone"),
    ])
    func readsAddresses(input: String, expected: String) {
        #expect(AddressParser.parse(input) == .address(URL(string: expected)!))
    }

    @Test(arguments: [
        "weather", "how to fix main.py", "main.py", "node.js", "what is 3.14", "3.14", "1.2.3", "swift: a tour",
        "user@example.com", "hello.", "a..b", "-bad.com", "http://", "example.com:99999", "define:entropy",
    ])
    func readsSearches(input: String) {
        #expect(AddressParser.parse(input) == .search(input))
    }

    @Test func emptyInputGoesNowhere() {
        #expect(AddressParser.parse("   ") == nil)
        #expect(AddressParser.parse("?") == nil)
    }

    @Test func questionMarkForcesSearch() {
        #expect(AddressParser.parse("? example.com") == .search("example.com"))
    }

    @Test func searchesKeepPlusSigns() {
        let url = SearchEngine.google.searchURL(for: "c++ & rust")
        #expect(url.absoluteString == "https://www.google.com/search?q=c%2B%2B%20%26%20rust")
    }

    @Test(arguments: SearchEngine.allCases)
    func everyEngineHasSecureEndpoints(engine: SearchEngine) {
        #expect(engine.searchURL(for: "x").scheme == "https")
        #expect(engine.suggestionURL(for: "x").scheme == "https")
    }

    @Test func parsesSuggestions() {
        #expect(SearchEngine.parseSuggestions(Data(#"["sw",["swift","swim"]]"#.utf8)) == ["swift", "swim"])
        #expect(SearchEngine.parseSuggestions(Data("<html>".utf8)).isEmpty)
    }

    @Test(arguments: [
        ("https://a.com/?utm_source=x&id=7&fbclid=z", "https://a.com/?id=7"),
        ("https://a.com/?utm_source=x", "https://a.com/"),
        ("https://a.com/p?id=7", "https://a.com/p?id=7"),
        ("https://youtu.be/abc?si=xyz&t=9", "https://youtu.be/abc?t=9"),
        ("https://a.com/?si=keep", "https://a.com/?si=keep"),
        ("https://a.com/?q=a%2Bb&gclid=1", "https://a.com/?q=a%2Bb"),
    ])
    func removesTracking(input: String, expected: String) {
        #expect(URLCleaner.clean(URL(string: input)!).absoluteString == expected)
    }

    @Test func ranksBetterMatchesHigher() throws {
        let exact = try #require(FuzzyMatcher.score("mail", in: "Mail"))
        let prefix = try #require(FuzzyMatcher.score("mail", in: "Mailbox settings"))
        let inside = try #require(FuzzyMatcher.score("mail", in: "My Gmail inbox"))
        #expect(exact > prefix)
        #expect(prefix > inside)
        #expect(FuzzyMatcher.score("gh", in: "GitHub") != nil)
        #expect(FuzzyMatcher.score("cafe", in: "Café Lumière") != nil)
        #expect(FuzzyMatcher.score("xyz", in: "GitHub") == nil)
        #expect(FuzzyMatcher.score("toolong", in: "tool") == nil)
    }
}

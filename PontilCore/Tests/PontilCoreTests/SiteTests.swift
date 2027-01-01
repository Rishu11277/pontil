import Foundation
import Testing

@testable import PontilCore

@Suite struct SiteTests {
    private func snippet(_ sites: String) -> Snippet { Snippet(sites: sites, code: "x") }

    private static let examples: [(text: String, hosts: [String])] = [
        ("example.com", ["example.com"]),
        ("example.com, www.Example.org;docs.rs", ["example.com", "example.org", "docs.rs"]),
        ("https://example.com/path?q=1 example.com", ["example.com"]),
        ("*.example.org", ["example.org"]),
        ("*://*.example.org/*", ["example.org"]),
        ("localhost:8080", ["localhost"]),
        ("example.com, *", ["*"]),
        ("<all_urls>", ["*"]),
        ("*://*/*", ["*"]),
        ("exam*ple.com, just words", []),
        ("", []),
    ]

    @Test func readsSites() { for example in Self.examples { #expect(snippet(example.text).hosts == example.hosts, "\(example.text)") } }

    @Test func matchesHosts() {
        let one = snippet("example.com")
        for host in ["example.com", "www.example.com", "a.b.example.com", "EXAMPLE.com"] { #expect(one.matches(host: host), "\(host)") }
        for host in ["", "com", "badexample.com", "example.com.evil.org", "example.org"] { #expect(!one.matches(host: host), "\(host)") }
        #expect(snippet("*").matches(host: "anything.example"))
        #expect(!snippet("").matches(host: "example.com"))
    }

    @Test func matchesOnlyWebsites() {
        let every = snippet("*")
        #expect(every.matches(URL(string: "https://example.com/a")))
        #expect(every.matches(URL(string: "http://localhost:8080")))
        for other in ["webkit-extension://abc/page.html", "file:///Users/a/page.html", "about:blank"] { #expect(!every.matches(URL(string: other)), "\(other)") }
        #expect(!every.matches(nil))
    }

    @Test func readsFiles() {
        let script = Snippet(file: "tidy.user.js", text: "// ==UserScript==\n// @name  Tidy the page\n// @match  *://*.example.com/*\n// @match https://example.org/a/*\n// ==/UserScript==\nalert(1)\n")
        #expect(script.kind == .js && script.name == "Tidy the page")
        #expect(script.hosts == ["example.com", "example.org"])
        #expect(script.code.hasSuffix("alert(1)\n"))
        let style = Snippet(file: "Big text.css", text: "@media print { p { color: red } }")
        #expect(style.kind == .css && style.name == "Big text" && style.hosts.isEmpty)
        #expect(!style.isTooLong)
        #expect(Snippet(code: String(repeating: "a", count: Snippet.longest + 1)).isTooLong)
    }

    @Test func remembersSites() throws {
        var settings = SharedSettings()
        settings.changeSite("example.com") {
            $0.runsJavaScript = false
            $0.agent = .firefox
            $0.autoplay = .never
        }
        settings.zoomBySite["zoomed.example"] = 1.5
        settings.allowedSites = ["ads.example"]
        let read = try JSONDecoder().decode(SharedSettings.self, from: JSONEncoder().encode(settings))
        #expect(read == settings)
        #expect(read.site(for: URL(string: "https://www.example.com/page")).agent == .firefox)
        #expect(read.site(for: URL(string: "https://sub.example.com")).isEmpty)
        #expect(read.site(for: URL(string: "webkit-extension://example.com/")).isEmpty)
        #expect(read.changedSites == ["ads.example", "example.com", "zoomed.example"])
    }

    @Test func forgetsSitesWithoutChanges() {
        var settings = SharedSettings()
        settings.changeSite("example.com") { $0.opensReader = true }
        #expect(settings.isChanged("example.com"))
        settings.changeSite("example.com") { $0.opensReader = nil }
        #expect(settings == SharedSettings())
        settings.changeSite("") { $0.opensReader = true }
        #expect(settings.sites.isEmpty)
        settings.zoomBySite["example.com"] = 2
        settings.allowedSites.insert("example.com")
        settings.changeSite("example.com") { $0.allowsPopUps = true }
        settings.resetSite("example.com")
        #expect(settings == SharedSettings())
    }
}

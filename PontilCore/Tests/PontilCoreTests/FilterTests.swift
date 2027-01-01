import Foundation
import Testing
import WebKit

@testable import PontilCore

@Suite struct FilterTests {
    private func temporaryFolder() throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: "filters-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func siteRulesSurviveTheirStore() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "news.com,~old.news.com##.ad\nexample.*##.promo\nnews.com##+js(set, ads, false)\n$removeparam=fbclid\n||scam.com^$doc"
        let output = FilterCompiler.compile([FilterSource(text: text, isTrusted: true)])
        let file = folder.appending(path: "sites.sqlite")
        try await SiteFilterStore.write(output.siteRules, to: file)
        let store = try await SiteFilterStore.open(file)

        func fixes(_ host: String) async -> SiteFixes { SiteLookup.fixes(from: await store.matches(SiteLookup.keys(host: host)), url: "https://\(host)/") }
        #expect(await fixes("www.news.com").styles == ".ad{display:none!important}")
        #expect(await fixes("www.news.com").calls == [["set", "ads", "false"]])
        #expect(await fixes("old.news.com").styles.isEmpty)
        #expect(await fixes("example.co.uk").styles == ".promo{display:none!important}")

        let link = try #require(URL(string: "https://other.org/?a=1&fbclid=2"))
        #expect(SiteLookup.verdict(from: await store.matches(SiteLookup.keys(host: "other.org")), url: link) == .openInstead(URL(string: "https://other.org/?a=1")!))
        let scam = try #require(URL(string: "https://www.scam.com/"))
        #expect(SiteLookup.verdict(from: await store.matches(SiteLookup.keys(host: "www.scam.com")), url: scam) == .stop)
        await #expect(throws: (any Error).self) { try await SiteFilterStore.open(folder.appending(path: "missing.sqlite")) }
    }

    @Test func namesAreLookedUp() async throws {
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "##.ad\n###top\n##.box > a[href]\n~shop.com##.promo\n##[onclick^=\"ad\"]\n~shop.com##[src*=\"/ads/\"]"
        let output = FilterCompiler.compile([FilterSource(text: text, isTrusted: true)], separatesNames: true)
        let file = folder.appending(path: "sites.sqlite")
        try await SiteFilterStore.write(output.siteRules, names: output.names, to: file)
        let store = try await SiteFilterStore.open(file)
        let here = SiteLookup.keys(host: "www.news.com"), shop = SiteLookup.keys(host: "www.shop.com")
        #expect(Set(await store.hidden(among: [".ad", "#top", ".box", ".promo", ".text", ".'\""], keys: here)) == [".ad", "#top", ".box > a[href]", ".promo"])
        #expect(await store.hidden(among: [".promo", ".text"], keys: shop).isEmpty)
        #expect(await store.hidden(among: [], keys: here).isEmpty)
        #expect(await store.general(keys: here) == "[onclick^=\"ad\"]{display:none!important}\n[src*=\"/ads/\"]{display:none!important}")
        #expect(await store.general(keys: shop) == "[onclick^=\"ad\"]{display:none!important}")
        #expect(await store.matches(here).isEmpty)
    }

    @Test func ownRulesAreReadAndProblemsReported() {
        let own = OwnFilters("! A note\nshop.com##.banner\n@@||good.com^\nshop.com##.x{}y\n||ads.net^")
        #expect(own.used == 3)
        #expect(own.skippedLines == ["shop.com##.x{}y"])
        #expect(own.exceptions == "@@||good.com^")
        #expect(SiteLookup.fixes(from: own.matches(SiteLookup.keys(host: "www.shop.com")), url: "https://www.shop.com/").styles == ".banner{display:none!important}")
        #expect(own.documents.count == 1)
    }

    /// The real check: WebKit itself must accept everything the engine writes, for every list at once.
    @MainActor @Test func webKitAcceptsTheRealLists() async throws {
        var sources = [FilterSource(text: try String(contentsOf: Bundle.baselineFilters, encoding: .utf8))]
        sources.append(FilterSource(text: "@@||x.com^$document\n@@||y.com^$elemhide\n||z.com^$popup\n||w.com^$~script,~image\n|ws://$websocket"))
        if let path = ProcessInfo.processInfo.environment["PONTIL_FILTER_LISTS"] {
            for file in try FileManager.default.contentsOfDirectory(at: URL(filePath: path), includingPropertiesForKeys: nil) where file.pathExtension == "txt" {
                sources.append(FilterSource(text: try String(contentsOf: file, encoding: .utf8), isTrusted: !file.lastPathComponent.hasPrefix("easy")))
            }
        }
        let clock = ContinuousClock(), start = clock.now
        let output = FilterCompiler.compile(sources, separatesNames: true)
        let read = clock.now
        let folder = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try #require(WKContentRuleListStore(url: folder))
        for document in output.documents {
            let list = try await store.compileContentRuleList(forIdentifier: document.name, encodedContentRuleList: document.json)
            #expect(list != nil, "\(document.name)")
        }
        let compiled = clock.now
        try await SiteFilterStore.write(output.siteRules, names: output.names, to: folder.appending(path: "sites.sqlite"))
        print("LISTS \(output.used) used, \(output.skipped) skipped. Reading \(read - start), WebKit \(compiled - read), sites \(clock.now - compiled)")
        #expect(output.used > 80)
        #expect(output.skipped * 50 < output.used)
    }

    /// Pontil promises to contact nothing but the servers it lists in Settings. This reads all of its code to make sure.
    @Test func contactsOnlyWhatItLists() throws {
        let root = URL(filePath: #filePath).appending(path: "../../../..").standardized
        // Names in document formats, examples in text fields, and pages on the person's own Mac. None of these is ever contacted.
        let names: Set<String> = ["www.w3.org", "www.apple.com", "www.iab.net", "example.com", "api.example.com", "en.wikipedia.org", "localhost", "127.0.0.1", "nothing.invalid"]
        // Results and the store open as pages, when someone asks for them.
        let stores: Set<String> = [
            ChromeStore.page.host()!, FirefoxStore.page.host()!, "mail.google.com", "outlook.office.com", "teams.microsoft.com",
            // Where people get a key for the assistant.
            "platform.claude.com", "platform.openai.com", "aistudio.google.com", "console.mistral.ai",
        ]
        let searches = SearchEngine.allCases.compactMap { $0.searchURL(for: "x").host() }
        let known = names.union(stores).union(Connection.all.flatMap(\.servers)).union(searches)
        var unknown: Set<String> = [], count = 0
        for folder in ["App", "PontilCore/Sources", "Support"] {
            let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
            while let file = files?.nextObject() as? URL {
                // Mozilla's reader code has links to its own documentation in comments.
                guard ["swift", "js", "plist", "entitlements", "xcconfig"].contains(file.pathExtension), file.lastPathComponent != "Readability.js",
                    let text = try? String(contentsOf: file, encoding: .utf8)
                else { continue }
                count += 1
                for match in text.matches(of: /(?:https?|wss?):\/\/([A-Za-z0-9][A-Za-z0-9.-]*)/) where !known.contains(String(match.1)) {
                    unknown.insert("\(match.1) in \(file.lastPathComponent)")
                }
            }
        }
        #expect(count > 40)
        #expect(unknown.isEmpty, "\(unknown.sorted())")
    }
}

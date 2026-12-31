import Foundation
import Testing
import WebKit

@testable import PontilCore

@Suite struct FilterTests {
    private func rules(_ text: String) throws -> [[String: Any]] {
        try FilterListConverter().convert([text]).documents.flatMap {
            try #require(try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [[String: Any]])
        }
    }

    private func matches(_ filter: String, _ url: String) throws -> Bool {
        let pattern = try #require(FilterListConverter.regex(for: Substring(filter)))
        return url.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    @Test func domainAnchorsMatchSubdomainsOnly() throws {
        #expect(try matches("||ads.com^", "https://ads.com/x"))
        #expect(try matches("||ads.com^", "https://cdn.ads.com/x"))
        #expect(try !matches("||ads.com^", "https://myads.com/x"))
        #expect(try !matches("||ads.com^", "https://ads.com.evil.org/x"))
        #expect(try !matches("||ads.com^", "https://site.org/?u=ads.com/x"))
        #expect(try matches("/banner/*/ad.", "https://site.org/banner/7/ad.png"))
        #expect(try matches("|https://a.com/x|", "https://a.com/x"))
        #expect(try !matches("|https://a.com/x|", "https://a.com/xy"))
    }

    @Test func readsOptions() throws {
        let rule = try #require(try rules("||t.io^$third-party,script,domain=a.com|~b.a.com").first)
        let trigger = try #require(rule["trigger"] as? [String: Any])
        #expect(trigger["load-type"] as? [String] == ["third-party"])
        #expect(trigger["resource-type"] as? [String] == ["script"])
        #expect(trigger["if-domain"] as? [String] == ["*a.com"])
        #expect(trigger["unless-domain"] == nil)
    }

    @Test func blockingNeverStopsWholePages() throws {
        let trigger = try #require(try rules("||t.io^").first?["trigger"] as? [String: Any])
        let types = try #require(trigger["resource-type"] as? [String])
        #expect(!types.contains("document") && !types.contains("top-document"))
    }

    @Test func exceptionsComeLast() throws {
        let types = try rules("@@||good.com/ads.js$script\n||bad.com^\n/ads.js$script").map {
            ($0["action"] as? [String: Any])?["type"] as? String
        }
        #expect(types == ["block", "block", "ignore-previous-rules"])
    }

    @Test func hidesElementsWithPerSiteExceptions() throws {
        let found = try rules("##.ad\n##.promo\nshop.com#@#.promo\nnews.com,~x.news.com##.sponsor")
        #expect(found.count == 3)
        let promo = found.first { (($0["action"] as? [String: Any])?["selector"] as? String) == ".promo" }
        #expect((promo?["trigger"] as? [String: Any])?["unless-domain"] as? [String] == ["*shop.com"])
    }

    @Test func skipsWhatWebKitCannotExpress() {
        let text = """
            ||a.com^$redirect=noop.js
            ||b.com^$csp=script-src 'none'
            /(a|b)\\d+/$script
            example.com#?#.x:-abp-has(.y)
            ##.x:has-text(Ad)
            ! comment
            [Adblock Plus 2.0]
            """
        let output = FilterListConverter().convert([text])
        #expect(output.documents.isEmpty)
        #expect(output.skippedCount == 5)
    }

    @Test func splitsLargeListsAndKeepsExceptions() throws {
        let text = (0..<25).map { "||d\($0).com^" }.joined(separator: "\n") + "\n@@||fine.com/x"
        let output = FilterListConverter(rulesPerDocument: 10).convert([text])
        #expect(output.documents.count == 3)
        #expect(output.documents.allSatisfy { $0.contains("ignore-previous-rules") })
    }

    /// The real check: WebKit itself must accept everything the converter writes.
    @MainActor @Test func webKitCompilesTheResult() async throws {
        var lists = [try String(contentsOf: Bundle.baselineFilters, encoding: .utf8)]
        lists.append("@@||x.com^$document\n@@||y.com^$elemhide\n||z.com^$popup\n||w.com^$~script,~image\n|ws://$websocket")
        if let folder = ProcessInfo.processInfo.environment["PONTIL_FILTER_LISTS"] {
            for file in try FileManager.default.contentsOfDirectory(at: URL(filePath: folder), includingPropertiesForKeys: nil)
            where file.pathExtension == "txt" {
                lists.append(try String(contentsOf: file, encoding: .utf8))
            }
        }
        let output = FilterListConverter().convert(lists)
        print("Converted \(output.ruleCount) rules, skipped \(output.skippedCount), in \(output.documents.count) lists")
        let folder = URL.temporaryDirectory.appending(path: "rules-\(UUID())")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try #require(WKContentRuleListStore(url: folder))
        for (index, document) in output.documents.enumerated() {
            let list = try await store.compileContentRuleList(forIdentifier: "t\(index)", encodedContentRuleList: document)
            #expect(list != nil)
        }
        #expect(output.ruleCount > 60)
    }
}

import Foundation
import Testing

@testable import PontilFilters

@Suite struct CompilerTests {
    private func compile(_ text: String, isTrusted: Bool = true) -> CompiledFilters {
        FilterCompiler.compile([FilterSource(text: text, isTrusted: isTrusted)])
    }

    private func rules(_ text: String) throws -> [[String: Any]] {
        try compile(text).documents.flatMap { try #require(try JSONSerialization.jsonObject(with: Data($0.json.utf8)) as? [[String: Any]]) }
    }

    private func trigger(_ text: String) throws -> [String: Any] { try #require(try rules(text).first?["trigger"] as? [String: Any]) }

    private func matches(_ filter: String, _ url: String) throws -> Bool {
        let patterns = try #require(AddressPattern.webKit(Substring(filter)))
        return patterns.contains { url.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    private func fixes(_ text: String, on host: String, top: String? = nil, url: String? = nil) -> SiteFixes {
        SiteLookup.fixes(from: found(text, host, top), url: url ?? "https://\(host)/")
    }

    private func verdict(_ text: String, _ url: String) throws -> SiteLookup.Verdict {
        let url = try #require(URL(string: url))
        return SiteLookup.verdict(from: found(text, url.host()!, nil), url: url)
    }

    private func found(_ text: String, _ host: String, _ top: String?) -> [SiteMatch] {
        let keys = Set(SiteLookup.keys(host: host, top: top) + ["*"])
        return compile(text).siteRules.enumerated().flatMap { index, rule in
            rule.hosts.filter(keys.contains).map { _ in SiteMatch(rule: index, kind: rule.kind, text: rule.text, isExcluded: false) }
                + rule.excluded.filter(keys.contains).map { _ in SiteMatch(rule: index, kind: rule.kind, text: rule.text, isExcluded: true) }
        }
    }

    // MARK: Addresses

    @Test func domainAnchorsMatchSubdomainsOnly() throws {
        #expect(try matches("||ads.com^", "https://ads.com/x"))
        #expect(try matches("||ads.com^", "https://cdn.ads.com/x"))
        #expect(try !matches("||ads.com^", "https://myads.com/x"))
        #expect(try !matches("||ads.com^", "https://ads.com.evil.org/x"))
        #expect(try !matches("||ads.com^", "https://site.org/?u=ads.com/x"))
        #expect(try matches("/banner/*/ad.", "https://site.org/banner/7/ad.png"))
        #expect(try matches("|https://a.com/x|", "https://a.com/x"))
        #expect(try !matches("|https://a.com/x|", "https://a.com/xy"))
        #expect(try matches("/ads.js^", "https://a.com/ads.js"))
        #expect(try matches("/ads.js^", "https://a.com/ads.js?v=2"))
        #expect(try !matches("/ads.js^", "https://a.com/ads.json"))
    }

    @Test(arguments: [
        ("a(b|c)d", ["abd", "acd"]), ("x\\d+", ["x[0-9]+"]), ("[a-f]{3}", ["[a-f][a-f][a-f]"]), ("a{2,4}", ["aaa?a?"]), ("a{2,}", ["aaa*"]),
        ("(?:ab)?c", ["(ab)?c"]), ("(a|bc)?d", ["d", "ad", "bcd"]), ("^https:\\/\\/a\\.com$", ["^https://a\\.com$"]), ("a+?b", ["a+b"]),
        ("[\\w-]{2}", ["[a-zA-Z0-9_-][a-zA-Z0-9_-]"]), ("\\.js\\b", ["\\.js[^a-zA-Z0-9_]", "\\.js$"]), ("(a|b|\\d)*", ["[ab0-9]*"]),
    ])
    func rewritesExpressions(_ expression: String, _ expected: [String]) {
        #expect(PatternRegex.patterns(for: Substring(expression)) == expected)
    }

    @Test(arguments: ["(?=a)b", "(?!a)b", "a(b", "(a)\\1", "[a", "a^b", "\\p{L}"])
    func refusesWhatWebKitCannotExpress(_ expression: String) { #expect(PatternRegex.patterns(for: Substring(expression)) == nil) }

    // MARK: Requests

    @Test func readsOptions() throws {
        let trigger = try trigger("||t.io/x^$third-party,script,domain=a.com|b.com")
        #expect(trigger["load-type"] as? [String] == ["third-party"])
        #expect(trigger["resource-type"] as? [String] == ["script"])
        #expect(trigger["if-domain"] as? [String] == ["*a.com", "*b.com"])
    }

    @Test func blockingARequestNeverStopsWholePages() throws {
        let types = try #require(try trigger("||t.io^")["resource-type"] as? [String])
        #expect(!types.contains("document") && !types.contains("top-document") && !types.contains("popup"))
    }

    @Test func exceptionsComeLast() throws {
        let types = try rules("@@||good.com/ads.js$script\n||bad.com^\n/ads.js$script").map { ($0["action"] as? [String: Any])?["type"] as? String }
        #expect(types == ["block", "block", "ignore-previous-rules"])
    }

    @Test func importantRulesIgnoreExceptions() {
        let output = compile("||a.com/x$important\n@@||a.com^")
        #expect(output.documents.count == 1)
        #expect(!output.documents[0].json.contains("ignore-previous-rules"))
    }

    @Test func aFilterCanBeCancelled() {
        #expect(compile("||a.com/x$script,3p\n||a.com/x$third-party,script,badfilter").documents.isEmpty)
        #expect(!compile("||a.com/x$script,3p\n||a.com/x$script,badfilter").documents.isEmpty)
    }

    @Test func hostsInsideBlockedHostsNeedNoRule() throws {
        #expect(try rules("||b.com^\n||a.b.com^\n127.0.0.1 c.b.com\n||a.b.com^$third-party").filter { !"\($0)".contains("popup") }.count == 1)
    }

    @Test func allowedDestinationsOnlyAffectTheirOwnFilter() throws {
        let found = try rules("*$script,3p,denyallow=good.com,domain=site.com\n||good.com/ad.js")
        #expect(found.map { ($0["action"] as? [String: Any])?["type"] as? String } == ["block", "ignore-previous-rules", "block"])
    }

    @Test func familiesOfHostsBecomePatterns() throws {
        let patterns = try #require(try trigger("/ad.js$domain=example.*")["if-top-url"] as? [String])
        #expect("https://www.example.co.uk/x".range(of: patterns[0], options: .regularExpression) != nil)
        #expect("https://notexample.com/".range(of: patterns[0], options: .regularExpression) == nil)
    }

    @Test func leavesOutFiltersThatWouldBlockTooMuch() {
        for filter in ["*$script", "||a.com^$header=x", "||a.com^$method=post", "/x$domain=~/a/", "||a.com^$unknown"] { #expect(compile(filter).documents.isEmpty, "\(filter)") }
    }

    // MARK: Pages

    @Test func hidesElementsWithPerSiteExceptions() throws {
        let found = try rules("##.ad\n##.promo\nshop.com#@#.promo")
        #expect(found.count == 2)
        let promo = found.first { (($0["action"] as? [String: Any])?["selector"] as? String) == ".promo" }
        #expect((promo?["trigger"] as? [String: Any])?["unless-domain"] as? [String] == ["*shop.com"])
    }

    @Test func siteRulesFollowTheirHosts() {
        let text = "news.com,~x.news.com##.sponsor\nexample.*##.ad\nnews.com##.a:style(top: 0 !important)\nplayer.com>>##.in-frame"
        #expect(fixes(text, on: "www.news.com").styles == ".sponsor{display:none!important}\n.a{top: 0 !important}")
        #expect(fixes(text, on: "x.news.com").styles == ".a{top: 0 !important}")
        #expect(fixes(text, on: "example.co.uk").styles == ".ad{display:none!important}")
        #expect(fixes(text, on: "embed.tv", top: "player.com").styles == ".in-frame{display:none!important}")
        #expect(fixes(text, on: "other.com").isEmpty)
    }

    @Test func namesAreKeptApart() {
        let text = "##.ad-banner\n###ad_top\n##.a > .b\n##[href^=\"//ads.\"]\n~shop.com##.promo\n##.x, .y\nnews.com##.ad-banner\n@@||quiet.com^$generichide\n@@||calm.com/free/$ghide\n##.shown\n#@#.shown"
        let output = FilterCompiler.compile([FilterSource(text: text, isTrusted: true)], separatesNames: true)
        #expect(output.names == [".ad-banner", "#ad_top"])
        #expect(output.documents.isEmpty)
        let general = output.siteRules.filter { $0.kind == .general }
        #expect(general.map(\.text) == [".a > .b", "[href^=\"//ads.\"]", ".promo", ".x, .y"])
        #expect(general.map(\.hosts) == [[".a"], [SiteLookup.everyPage], [".promo"], [SiteLookup.everyPage]])
        #expect(general.map(\.excluded) == [[], [], ["shop.com"], []])
        #expect(fixes(text, on: "quiet.com").showsGeneral && !fixes(text, on: "news.com").showsGeneral)
        #expect(fixes(text, on: "calm.com", url: "https://calm.com/free/").showsGeneral && !fixes(text, on: "calm.com").showsGeneral)
        #expect(fixes(text, on: "news.com").styles == ".ad-banner{display:none!important}")
    }

    @Test(arguments: [
        ("div.ad > a", ".ad"), ("a[href=\".x\"]#top", "#top"), (":not(.a)", nil), (".a, .b", nil), ("div[id^=\"ad\"]", nil), (".a\\:b", nil), ("x:has(.a) .b-c", ".b-c"), (".größe", nil), ("[title=\"a, .b\"] .c", ".c"),
    ] as [(String, String?)])
    func findsTheNameASelectorNeeds(_ selector: String, _ expected: String?) { #expect(FilterCompiler.name(in: selector) == expected) }

    @Test func exceptionsUndoSiteRules() {
        let text = "a.com##.ad\na.com##+js(set, x, 1)\nb.a.com#@#.ad\nb.a.com#@#+js(set, x, 1)\nc.a.com#@#+js()\n@@||d.a.com^$specifichide\n@@||e.a.com^$document"
        #expect(fixes(text, on: "a.com").calls == [["set", "x", "1"]])
        #expect(fixes(text, on: "b.a.com").isEmpty)
        #expect(fixes(text, on: "c.a.com").calls.isEmpty)
        #expect(fixes(text, on: "d.a.com").styles.isEmpty && !fixes(text, on: "d.a.com").calls.isEmpty)
        #expect(fixes(text, on: "e.a.com").isEmpty)
    }

    @Test func readsArguments() {
        #expect(FilterCompiler.arguments("set, a.b, 'x, y'") == ["set", "a.b", "x, y"])
        #expect(FilterCompiler.arguments("rmnt, script, /a\\,b/") == ["rmnt", "script", "/a,b/"])
        #expect(FilterCompiler.arguments("nano-sib, , ,0") == ["nano-sib", "", "", "0"])
        #expect(FilterCompiler.arguments("").isEmpty)
    }

    @Test func onlyTrustedListsMayUsePowerfulFixes() {
        #expect(compile("a.com##+js(trusted-set-cookie, a, b)", isTrusted: false).siteRules.isEmpty)
        #expect(!compile("a.com##+js(trusted-set-cookie, a, b)").siteRules.isEmpty)
        #expect(!compile("a.com##+js(set, a, true)", isTrusted: false).siteRules.isEmpty)
    }

    @Test func aSelectorCannotEscapeItsRule() {
        for filter in ["a.com##.x{}body", "a.com##.x) , (y", "a.com##[a=\"b]", "a.com##.x:style(background: url(https://t.io/))"] { #expect(compile(filter).siteRules.isEmpty, "\(filter)") }
    }

    @Test func followsConditions() {
        let text = "!#if env_firefox\n##.a\n!#else\n##.b\n!#endif\n!#if !env_mobile && env_safari\n##.c\n!#if env_mobile\n##.d\n!#endif\n!#endif\n##.e"
        #expect(compile(text).documents.first?.json.contains(".b, .c, .e") == true)
    }

    // MARK: Whole pages

    @Test func decidesAboutPages() throws {
        let text = """
            ||scam.com^$doc
            ||partly.com/bad/$document
            ||out.com/go?$doc,urlskip=?to
            ||code.com/r/$urlskip=/\\/r\\/([^?]+)/ -base64
            $removeparam=fbclid
            $removeparam=/^utm_/
            ||keep.com^$removeparam=ref
            @@||stay.com^$removeparam
            """
        #expect(try verdict(text, "https://www.scam.com/") == .stop)
        #expect(try verdict(text, "https://partly.com/bad/x") == .stop)
        #expect(try verdict(text, "https://partly.com/good") == .open)
        #expect(try verdict(text, "https://out.com/go?to=https%3A%2F%2Fa.com%2Fb") == .openInstead(URL(string: "https://a.com/b")!))
        #expect(try verdict(text, "https://out.com/go?to=javascript%3Aalert(1)") == .open)
        #expect(try verdict(text, "https://code.com/r/aHR0cHM6Ly9iLmNvbS8") == .openInstead(URL(string: "https://b.com/")!))
        #expect(try verdict(text, "https://a.com/?id=1&fbclid=2&utm_source=x") == .openInstead(URL(string: "https://a.com/?id=1")!))
        #expect(try verdict(text, "https://keep.com/?ref=1&b=2") == .openInstead(URL(string: "https://keep.com/?b=2")!))
        #expect(try verdict(text, "https://stay.com/?fbclid=1") == .open)
        #expect(try verdict(text, "https://a.com/?q=caf%C3%A9+x") == .open)
    }

    @Test func splitsLargeListsAndKeepsExceptions() {
        let text = (0..<25).map { "||d\($0).com/x" }.joined(separator: "\n") + "\n@@||fine.com/x"
        let output = FilterCompiler.compile([FilterSource(text: text)], rulesPerDocument: 11)
        #expect(output.documents.count == 3)
        #expect(output.documents.allSatisfy { $0.json.contains("ignore-previous-rules") })
    }

    @Test func defaultsMatchUBlockOrigin() {
        let lists = FilterList.all.filter { $0.startsOn(languages: ["en-US"]) }.map(\.id)
        #expect(lists == ["ublock", "easylist", "easyprivacy", "ublock-privacy", "ublock-badware", "urlhaus", "plowe", "ublock-quick-fixes", "ublock-unbreak"])
        #expect(FilterList.all.filter { $0.group == .annoyances }.allSatisfy { !$0.startsOn(languages: ["en-US"]) })
        #expect(FilterList.all.contains { $0.id == "region-german" && $0.startsOn(languages: ["de-DE", "en"]) })
        #expect(Set(FilterList.all.map(\.id)).count == FilterList.all.count)
    }
}

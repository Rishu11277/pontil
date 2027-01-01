import Foundation
import Testing

@testable import PontilCore

@Suite struct LinkRuleTests {
    private func matches(_ pattern: String, _ link: String) -> Bool { LinkRule(pattern: pattern, spaceID: UUID()).matches(URL(string: link)!) }

    @Test(arguments: [
        ("github.com", "https://github.com/pontil"), ("github.com", "http://github.com"), ("github.com", "https://www.github.com/"), ("github.com", "https://gist.github.com/x?y=1"),
        ("GitHub.com", "https://github.com/"), ("www.github.com", "https://github.com/"), ("github.com", "https://github.com./x"), ("https://github.com*", "https://github.com/pontil"),
        ("https://github.com/*", "https://github.com"), ("http://github.com", "https://github.com/x"), ("*.example.com", "https://mail.example.com/"), ("*.example.com", "https://example.com/"),
        ("github.com/work/*", "https://github.com/work/app"), ("github.com/work/*", "https://github.com/work"), ("github.com/work/*", "https://github.com/work?tab=repositories"),
        ("github.com/work", "https://github.com/Work/app"), ("github.com/work/", "https://github.com/work"), ("github.com/*/issues", "https://github.com/work/app/issues"),
        ("example.com/search?q=*", "https://example.com/search?q=glass"), ("localhost:3000", "http://localhost:3000/a"), ("localhost", "http://localhost:8080/a"), ("http://wiki/", "http://wiki/Home"),
        ("münchen.de", "https://xn--mnchen-3ya.de/"), ("*", "https://anything.org/"),
    ])
    func linksMatch(pattern: String, link: String) { #expect(matches(pattern, link), "\(pattern) should match \(link)") }

    @Test(arguments: [
        ("github.com", "https://github.com.evil.org/"), ("github.com", "https://evilgithub.com/"), ("https://github.com*", "https://github.com.evil.org/"), ("https://github.com*", "https://github.community/"),
        ("*.example.com", "https://notexample.com/"), ("github.com", "https://evil.org/github.com"), ("github.com", "https://evil.org/?u=https://github.com"), ("github.com", "https://github.com@evil.org/"),
        ("gist.github.com", "https://github.com/"), ("github.com/work/*", "https://github.com/workshop"), ("github.com/work", "https://github.com/workshop"), ("github.com/*/issues", "https://github.com/work/issues/1"),
        ("localhost:3000", "http://localhost:8080/"), ("http://wiki/", "https://example.wiki/"), ("github.com", "file:///github.com"), ("", "https://github.com/"), ("com", "https://github.com/"),
        ("github.com.*", "https://github.com/"), ("git*", "https://github.com/"),
    ])
    func lookAlikesDoNot(pattern: String, link: String) { #expect(!matches(pattern, link), "\(pattern) should not match \(link)") }

    @Test func typedPatternsBecomeShort() {
        #expect(LinkRule.normalized(" https://GitHub.com* ") == "github.com")
        #expect(LinkRule.normalized("https://www.reddit.com/") == "reddit.com")
        #expect(LinkRule.normalized("*.example.com") == "example.com")
        #expect(LinkRule.normalized("github.com/work/*") == "github.com/work/*")
        #expect(LinkRule.normalized("localhost:3000/app#top") == "localhost:3000/app")
        #expect(LinkRule.normalized("http://wiki/") == "http://wiki/")
        #expect(LinkRule.normalized("*") == "*")
        for wrong in ["", "  ", "github", "git hub.com", "github.com*/x", "github.*", "ftp://example.com", "me@example.com", "example..com", "example.com:99999"] {
            #expect(LinkRule.normalized(wrong) == nil, "\(wrong)")
        }
    }

    @Test func theFirstRuleDecides() {
        let work = UUID(), home = UUID(), link = URL(string: "https://github.com/work/app")!
        var rules = [LinkRule(pattern: "github.com/work/*", spaceID: work), LinkRule(pattern: "github.com", spaceID: home)]
        #expect(rules.first(for: link)?.spaceID == work)
        rules[0].isOn = false
        #expect(rules.first(for: link)?.spaceID == home)
        #expect(rules.first(for: URL(string: "https://example.com")!) == nil)
    }

    @Test func aWholeSiteGetsOneRule() {
        let work = UUID(), home = UUID()
        var rules = [LinkRule(pattern: "github.com/work/*", spaceID: work), LinkRule(pattern: "*", spaceID: home)]
        rules.setSpace(home, forSite: "github.com")
        #expect(rules.map(\.pattern) == ["github.com/work/*", "github.com", "*"])
        rules.setSpace(work, forSite: "github.com")
        #expect(rules.count == 3 && rules.rule(forSite: "github.com")?.spaceID == work)
        rules.setSpace(nil, forSite: "github.com")
        #expect(rules.map(\.pattern) == ["github.com/work/*", "*"])
    }
}

@Suite struct OwnRuleTests {
    private let text = "! Mine\nshop.com##.banner\n!off shop.com##.chat\n\n||ads.net^$script,domain=news.com|old.org\n||track.er^\nshop.com##.banner\n##.ad\n# a note"

    @Test func rulesAreReadWithTheirSites() {
        let rules = OwnRules.read(text), groups = OwnRules.groups(rules)
        #expect(rules.map(\.text) == ["shop.com##.banner", "shop.com##.chat", "||ads.net^$script,domain=news.com|old.org", "||track.er^", "shop.com##.banner", "##.ad"])
        #expect(rules.map(\.isOn) == [true, false, true, true, true, true])
        #expect(Set(rules.map(\.id)).count == rules.count)
        #expect(groups.map(\.title) == ["news.com, old.org", "shop.com", "Every site"])
        #expect(groups[1].rules.count == 3)
        #expect(rules[0].concerns("www.shop.com") && rules[0].concerns("shop.com") && !rules[0].concerns("myshop.com") && !rules[3].concerns("shop.com"))
        #expect(OwnRules.read("example.*##.ad")[0].concerns("www.example.co.uk"))
        #expect(OwnRules.read("").isEmpty && OwnRules.read("! nothing\n\n").isEmpty)
    }

    /// The engine has to take a switched-off rule for a comment.
    @Test func switchedOffRulesDoNothing() {
        let on = "shop.com##.banner\n||ads.net^\n@@||good.com^\n", off = OwnRules.setting(OwnRules.read(on), isOn: false, in: on)
        #expect(off == "!off shop.com##.banner\n!off ||ads.net^\n!off @@||good.com^\n")
        let engine = OwnFilters(off)
        #expect(engine.used == 0 && engine.skippedLines.isEmpty && engine.exceptions.isEmpty)
        #expect(OwnRules.setting(OwnRules.read(off), isOn: true, in: off) == on)
    }

    @Test func rulesLeaveAndComeBack() {
        let rules = OwnRules.read(text), gone = OwnRules.removing([rules[0], rules[1]], from: text)
        #expect(OwnRules.read(gone).map(\.text) == rules.dropFirst(2).map(\.text))
        #expect(OwnRules.restoring([rules[1], rules[0]], to: gone) == text)
        #expect(OwnRules.removing([rules[4]], from: text).hasPrefix("! Mine\nshop.com##.banner"))
        #expect(OwnRules.removing(OwnRules.read("a.com##.x\n"), from: "a.com##.x\n").isEmpty)
    }

    @Test func addingNeverMakesCopies() {
        #expect(OwnRules.adding("a.com##.x", to: "") == "a.com##.x\n")
        #expect(OwnRules.adding("a.com##.y", to: "a.com##.x") == "a.com##.x\na.com##.y\n")
        #expect(OwnRules.adding("a.com##.x", to: "a.com##.x\n") == "a.com##.x\n")
        #expect(OwnRules.adding("a.com##.x", to: "!off a.com##.x\n") == "a.com##.x\n")
    }

    @Test func filesGoOutAndComeBackIn() throws {
        let day = Date(timeIntervalSince1970: 1_798_675_200), file = OwnRules.exported("! Mine\na.com##.x\n!off ||b.net^", on: day)
        #expect(file == "! Title: My Pontil rules\n! Exported: 2026-12-31\n! Switched off: lines that start with !off\n! Mine\na.com##.x\n!off ||b.net^\n")
        #expect(OwnFilters(file).used == 1)
        let fresh = try #require(OwnRules.merging(file, into: ""))
        #expect(fresh.text == "! Mine\na.com##.x\n!off ||b.net^\n" && fresh.added == 2)
        let again = try #require(OwnRules.merging(file, into: fresh.text))
        #expect(again.text == fresh.text && again.added == 0)
        let windows = try #require(OwnRules.merging("[Adblock Plus 2.0]\r\nc.com##.z\r\n!#if env_safari\r\na.com##.x\r\n!#endif\r\n", into: fresh.text))
        #expect(windows.added == 2 && windows.text.hasSuffix("c.com##.z\n!#if env_safari\na.com##.x\n!#endif\n"))
        let many = (0..<5_000).map { "site\($0).com##.ad" }.joined(separator: "\n")
        #expect(OwnRules.merging(many, into: "") == nil)
    }

    @Test(arguments: [
        ("shop.com##.banner", "Hides “.banner”"), ("shop.com#@#.banner", "Never hides “.banner”"), ("shop.com##.post:has-text(Sponsored)", "Hides “.post” with the words “Sponsored”"),
        ("shop.com##.promo:style(height: 0)", "Changes the look of “.promo”"), ("shop.com##.pop:remove()", "Removes “.pop”"), ("shop.com##+js(set, a, 1)", "Repairs the page with “set”"),
        ("||ads.net^", "Blocks everything from ads.net"), ("||ads.net^$script", "Blocks scripts from ads.net"), ("||ads.net/banner/*$popup", "Blocks pop-ups from ads.net/banner"),
        ("/banner/", "Blocks everything from addresses with “/banner/”"), ("@@||good.com^", "Always allows good.com"), ("@@||good.com^$generichide", "Hides nothing on good.com"),
        ("$removeparam=fbclid", "Removes “fbclid” from links"), ("||scam.com^$doc", "Stops scam.com from opening"), ("||ads.net/a.js$script,redirect=noopjs", "Swaps files from ads.net/a.js for harmless ones"),
        ("0.0.0.0 ads.net", "Blocks everything from ads.net"),
    ])
    func rulesExplainThemselves(rule: String, summary: String) { #expect(OwnRules.read(rule).first?.summary == summary) }
}

import AppKit
import PontilCore
import Testing
import WebKit

@testable import Pontil

extension BrowserTests {
    @Test func sitesCanTurnOffJavaScript() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("site.html"), in: .newTab)
        try await loaded(tab, "Site")
        #expect(await tab.text(limit: 100).contains("Changed by the page"))
        tab.changeSite { $0.runsJavaScript = false }
        #expect(browser.settings.sites["localhost"]?.runsJavaScript == false)
        try await until("the page loads without its script") { await tab.text(limit: 100).contains("As it was served") }
        tab.resetSite()
        #expect(browser.settings.sites.isEmpty)
        try await until("the script is back") { await tab.text(limit: 100).contains("Changed by the page") }
    }

    @Test func sitesCanMeetAnotherBrowser() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("agent-name"), in: .newTab)
        try await loaded(tab, "Agent")
        #expect(await tab.text(limit: 300).contains("Safari/605.1.15"))
        tab.changeSite { $0.agent = .firefox }
        try await until("the server hears Firefox") { await tab.text(limit: 300).contains("Firefox/") }
        #expect((try await script(tab, "return navigator.userAgent") as? String)?.contains("Firefox/") == true)
        tab.changeSite { $0.agent = nil }
        try await until("it is Pontil again") { await tab.text(limit: 300).contains("Safari/605.1.15") }
    }

    @Test func privateWindowsNeverChangeSites() async throws {
        let window = try await newWindow(isPrivate: true)
        defer { close(window) }
        let tab = window.open(page("site.html"), in: .newTab)
        try await loaded(tab, "Site")
        tab.changeSite { $0.runsJavaScript = false }
        #expect(browser.settings.sites.isEmpty)
    }

    @Test func opensArticlesInTheReaderOnce() async throws {
        let window = try await newWindow()
        defer { close(window) }
        browser.settings.sites["localhost", default: SiteSettings()].opensReader = true
        let tab = window.open(page("article.html"), in: .newTab)
        try await until("the reader opens by itself") { tab.reader != nil }
        tab.toggleReader()
        tab.reload()
        try await until("the page is back") { !tab.isLoading && tab.isReadable }
        try await Task.sleep(for: .milliseconds(600))
        #expect(tab.reader == nil)
    }

    @Test func ownStylesApplyAtOnce() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("site.html"), in: .newTab)
        try await loaded(tab, "Site")
        var style = Snippet(name: "Color", sites: "localhost", code: "body { background: rgb(1, 2, 3) }")
        let other = Snippet(name: "Elsewhere", sites: "example.com", code: "body { background: rgb(9, 9, 9) !important }")
        defer { for snippet in browser.snippets { browser.remove(snippet) } }
        browser.save(other)
        browser.save(style)
        try await until("the style shows") { await background(tab) == "rgb(1, 2, 3)" }
        style.code = "body { background: rgb(4, 5, 6) }"
        browser.save(style)
        try await until("the change shows") { await background(tab) == "rgb(4, 5, 6)" }
        tab.reload()
        try await until("it stays after a reload") { await background(tab) == "rgb(4, 5, 6)" && !tab.isLoading }
        style.isOn = false
        browser.save(style)
        try await until("it is gone") { await background(tab) == "rgba(0, 0, 0, 0)" }
    }

    @Test func ownScriptsRunInThePage() async throws {
        let window = try await newWindow()
        defer { close(window) }
        defer { for snippet in browser.snippets { browser.remove(snippet) } }
        browser.save(Snippet(name: "Broken", kind: .js, sites: "localhost", code: "this is not (a script"))
        browser.save(Snippet(name: "Elsewhere", kind: .js, sites: "example.com", code: "document.title = 'Wrong'"))
        browser.save(Snippet(name: "Title", kind: .js, sites: "localhost", code: "window.mine = (window.mine ?? 0) + 1; document.title = 'Scripted ' + window.mine"))
        let tab = window.open(page("site.html"), in: .newTab)
        try await loaded(tab, "Scripted 1")
        for snippet in browser.snippets { browser.remove(snippet) }
        tab.reload()
        try await loaded(tab, "Site")
    }

    private func background(_ tab: Tab) async -> String {
        (try? await script(tab, "return getComputedStyle(document.body).backgroundColor")) as? String ?? ""
    }
}

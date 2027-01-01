import AppKit
import PontilCore
import Testing

@testable import Pontil

extension BrowserTests {
    @Test func linksFromOtherAppsFollowTheirRules() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let home = window.spaceID, work = browser.addSpace(name: "Work", symbol: "briefcase", tint: .cobalt, isIsolated: false)
        browser.settings.linkRules = [LinkRule(pattern: "localhost/notes*", spaceID: work.id), LinkRule(pattern: "localhost", spaceID: UUID())]

        let notes = browser.openFromOutside(page("notes.html"))
        #expect(notes.window === window && notes.spaceID == work.id)
        #expect(window.spaceID == work.id && window.currentTab === notes)
        try await loaded(notes, "Notes")
        // A rule whose Space is gone changes nothing.
        window.select(space: home)
        #expect(browser.openFromOutside(page("basic.html")).spaceID == home)

        // A private window in front never gets the link.
        let hidden = browser.openWindow(isPrivate: true)
        defer { close(hidden) }
        let again = browser.openFromOutside(page("notes.html"))
        #expect(again.window?.isPrivate == false && again.spaceID == work.id && hidden.tabs.isEmpty)

        browser.remove(work)
        #expect(!browser.settings.linkRules.contains { $0.spaceID == work.id })
        #expect(browser.openFromOutside(page("notes.html")).spaceID != work.id)
    }

    @Test func ownRulesSwitchOffAndHidingIsUndone() async throws {
        let window = try await newWindow()
        defer { close(window) }
        browser.settings.ownFilters = "localhost###story\n"
        let tab = window.open(page("blocking.html"), in: .newTab)
        try await loaded(tab, "Blocking")
        func display(_ id: String) async -> String? { (try? await script(tab, "return getComputedStyle(document.getElementById('\(id)')).display")) as? String }
        try await until("the rule hides the story", seconds: 30) { await display("story") == "none" }

        let text = browser.settings.ownFilters
        browser.settings.ownFilters = OwnRules.setting(OwnRules.read(text), isOn: false, in: text)
        #expect(browser.settings.ownFilters == "!off localhost###story\n" && tab.ownRulesHere.isEmpty)
        try await until("the story comes back") { await display("story") == "block" }

        tab.startPicking()
        let press = "const node = document.getElementById('promo'), box = node.getBoundingClientRect(); node.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true, clientX: box.x + 5, clientY: box.y + 5 }))"
        try await until("the banner is chosen") {
            _ = try? await script(tab, press)
            return tab.picking?.selector != nil
        }
        tab.hidePicked()
        #expect(browser.settings.ownFilters == "!off localhost###story\nlocalhost###promo\n")
        try await until("it is hidden") { await display("promo") == "none" }
        tab.undoHiding()
        #expect(browser.settings.ownFilters == "!off localhost###story\n" && tab.lastHidden == nil)
        try await until("it comes back") { await display("promo") == "block" }
    }
}

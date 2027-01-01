import AppKit
import PontilCore
import Testing

@testable import Pontil

/// Screenshots, the reading list and translation, on real pages.
extension BrowserTests {
    @Test func capturesPages() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        let view = try #require(tab.webView)
        tab.startCapturing()
        #expect(tab.capturing != nil && tab.capturing?.size == nil)

        try await until("the whole page is chosen") {
            tab.capture(whole: true)
            return tab.capturing?.isWhole == true
        }
        let size = try #require(tab.capturing?.size), scale = try #require(view.window).backingScaleFactor
        let whole = try #require(await tab.takePicture()), picture = try #require(NSBitmapImageRep(data: whole))
        #expect(size.height > 200 && abs(CGFloat(picture.pixelsHigh) - size.height * scale) < size.height * scale * 0.03)
        #expect(abs(CGFloat(picture.pixelsWide) - size.width * scale) < size.width * scale * 0.03)

        try await until("the visible part is chosen") {
            tab.capture(whole: false)
            return tab.capturing?.isWhole == false && tab.capturing?.size != nil
        }
        let part = try #require(await tab.takePicture()), visible = try #require(NSBitmapImageRep(data: part))
        #expect(abs(CGFloat(visible.pixelsWide) - view.bounds.width * scale) < 40 && abs(CGFloat(visible.pixelsHigh) - view.bounds.height * scale) < 40)
        // The page is really in there, not just its background.
        var colors: Set<String> = []
        for x in stride(from: 0, to: visible.pixelsWide, by: 7) { for y in stride(from: 0, to: visible.pixelsHigh, by: 7) { if let color = visible.colorAt(x: x, y: y) { colors.insert("\(color)") } } }
        #expect(colors.count > 5)
        #expect(window.dismissTopmost() && tab.capturing == nil)
    }

    @Test func keepsPagesForLater() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        tab.toggleSaved()
        let saved = try #require(browser.savedPage(tab.url))
        #expect(!saved.isRead && saved.title == "How glass learned to hold light")
        try await until("the copy is there") { browser.copies.ids.contains(saved.id) }

        let other = window.open(page("notes.html"), in: .newTab)
        try await loaded(other, "Notes")
        other.load(saved.url)
        try await until("the live page opens") { other.title == saved.title && !other.isLoading }
        #expect(!other.isSavedCopy)
        #expect(await other.openSavedCopy())
        try await until("the copy opens") { other.isSavedCopy && !other.isLoading }
        #expect(other.url == saved.url && other.title == saved.title)
        other.reload()

        browser.mark(saved, isRead: true)
        #expect(browser.savedPage(saved.url)?.isRead == true)
        browser.remove(saved)
        #expect(browser.savedPage(saved.url) == nil && !browser.copies.ids.contains(saved.id))
    }

    @Test func tellsLanguagesApart() async throws {
        let german = "Glas ist ein amorpher Feststoff, der beim Abkühlen einer Schmelze entsteht, ohne zu kristallisieren."
        #expect(await PageTranslation.language(of: german, declared: "en")?.languageCode?.identifier == "de")
        #expect(await PageTranslation.language(of: "Ja", declared: "de-AT")?.languageCode?.identifier == "de")
        #expect(await PageTranslation.language(of: "", declared: "") == nil)
        #expect(PageTranslation.name(.init(identifier: "de")) == Locale.current.localizedString(forIdentifier: "de"))

        // A page's sentences can be read, replaced and brought back.
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        _ = try await tab.webView?.evaluateJavaScript(WebSetup.resource("Translate") + "\n;0", in: nil, contentWorld: WebSetup.world)
        let batch = try #require(await tab.call("return pontilTranslate.next(2)") as? [[String: Any]])
        let pieces = try #require(batch.first?["pieces"] as? [String])
        #expect(batch.count == 2 && !pieces.isEmpty)
        _ = await tab.call("pontilTranslate.put([{ id, whole, parts }])", ["id": batch[0]["id"] ?? 0, "whole": pieces.map { _ in "Wort" }.joined(separator: " "), "parts": pieces.map { _ in "Wort" }])
        #expect(await tab.call("return document.body.innerText.includes('Wort')") as? Bool == true)
        _ = await tab.call("pontilTranslate.turn(false)")
        #expect(await tab.call("return document.body.innerText.includes('Wort')") as? Bool == false)
    }

    /// Runs only on a Mac that has German already, because downloading a language needs the person.
    @Test func translatesAPageWithLinks() async throws {
        let german = Locale.Language(identifier: "de"), english = Locale.Language(identifier: "en")
        guard await PageTranslation.isInstalled(german, into: english) else { return }
        let window = try await newWindow()
        defer { close(window) }
        browser.settings.translatesInto = "en"
        let tab = window.open(page("german.html"), in: .newTab)
        try await loaded(tab, "Glasbläser")
        try await until("Pontil offers it") { tab.translation?.state == .offered }
        let began = ContinuousClock.now
        tab.translate()
        try await until("the first sentences are there", seconds: 30) { await tab.call("return !document.querySelector('h1').textContent.includes('Glasbläser')") as? Bool == true }
        let first = ContinuousClock.now - began
        try await until("the page is translated", seconds: 60) { tab.translation?.state == .done }
        // Nobody can check the words here, so scripts/test.sh puts them where they can be read.
        let result = await tab.call("return document.body.innerText") as? String ?? ""
        let note = "First words after \(first), the whole page after \(ContinuousClock.now - began)\n\n" + result
        if let folder = Demo.dataFolder { try note.write(to: folder.appending(path: "translation.txt"), atomically: true, encoding: .utf8) }
        let links = try #require(await tab.call("return [...document.querySelectorAll('a')].map((link) => link.textContent)") as? [String])
        #expect(links.count == 6 && links.allSatisfy { !$0.trimmingCharacters(in: .whitespaces).isEmpty })
        let text = try #require(await tab.call("return document.querySelector('#first').textContent") as? String)
        #expect(text.localizedCaseInsensitiveContains("glass") && !text.contains("fertigen") && !text.contains("kleine"))
        tab.translate()
        try await until("the original is back") { await tab.call("return document.querySelector('h1').textContent") as? String == "Glasbläser" }
    }

    /// A toolbar would cover Pontil's buttons in full screen.
    @Test func fullScreenHasNoToolbar() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let shown = try #require(window.controller?.window)
        #expect(shown.toolbar != nil)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: shown)
        #expect(shown.toolbar == nil)
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: shown)
        #expect(shown.toolbar != nil)
    }
}

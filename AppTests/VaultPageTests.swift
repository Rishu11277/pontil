import AppKit
import PontilCore
import Testing
import WebKit

@testable import Pontil

/// Downloads and the vault, on real pages.
extension BrowserTests {
    private func answer(_ tab: Tab, _ source: String = "result") async -> String? {
        let value = try? await script(tab, "return " + source)
        return value as? String
    }

    @Test func downloadsShowProgressPauseAndGoOn() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("notes.html"), in: .newTab)
        try await loaded(tab, "Notes")
        _ = try await script(tab, "location.href = '/parts'")
        try await until("the download starts") { browser.downloads.items.first?.name.hasPrefix("glass") == true }
        let item = try #require(browser.downloads.items.first)
        #expect(window.downloadsPanel == .byItself)
        try await until("progress shows") { item.received > 0 && item.expected == 3_145_728 }
        #expect(item.status.contains(" of ") && item.canPause && browser.downloads.active.count == 1)

        browser.downloads.pause(item)
        try await until("it pauses") { item.state == .paused && browser.downloads.active.isEmpty }
        let soFar = item.received
        #expect(soFar < item.expected)
        browser.downloads.resume(item)
        try await until("it finishes") { item.state == .finished }
        let file = try #require(item.file)
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try Data(contentsOf: file) == Data((0..<3_145_728).map { UInt8($0 % 256) }))

        // One that is cancelled before it begins stays cancelled.
        browser.downloads.retry(item)
        browser.downloads.cancel(item)
        try await Task.sleep(for: .milliseconds(400))
        #expect(item.state == .cancelled && browser.downloads.active.isEmpty)

        // Cancelling leaves nothing behind.
        browser.downloads.retry(item)
        try await until("it starts again") { item.state == .running && item.received > 0 }
        let partial = try #require(item.file)
        browser.downloads.cancel(item)
        try await until("it stops") { item.state == .cancelled && !FileManager.default.fileExists(atPath: partial.path(percentEncoded: false)) }
        browser.downloads.clearFinished()
        window.hideDownloads()
        #expect(browser.downloads.items.isEmpty)
    }

    @Test func passkeysSignInOnAPage() async throws {
        let window = try await newWindow()
        defer { close(window) }
        for old in browser.passwords.passkeys { await browser.passwords.remove(.passkey, old.id) }
        let tab = window.open(page("passkey.html"), in: .newTab)
        try await loaded(tab, "Passkeys")

        // Another site's passkeys are out of reach.
        _ = try await script(tab, "return wrongSite()")
        try await until("the wrong site is refused") { await answer(tab) == "SecurityError" }

        _ = try await script(tab, "return create()")
        try await until("Pontil asks") { tab.vault.passkey != nil }
        tab.vault.createPasskey()
        try await until("the page gets its passkey") { await answer(tab) == "made" }
        let saved = try #require(browser.passwords.passkeys.first)
        #expect(saved.site == "localhost" && saved.username == "asha@example.com" && browser.passwords.passkeys.count == 1)

        _ = try await script(tab, "return signIn()")
        try await until("Pontil offers it") { tab.vault.passkey?.choices.map(\.id) == [saved.id] }
        tab.vault.usePasskey(saved)
        try await until("the signature is right") { await answer(tab) == "signed in 7,7,7" }

        // Saying no, and having one already.
        _ = try await script(tab, "return signIn()")
        try await until("Pontil asks again") { tab.vault.passkey != nil }
        tab.vault.dismissPasskey()
        try await until("the page hears no") { await answer(tab) == "NotAllowedError" }
        _ = try await script(tab, "return create([made.rawId])")
        try await until("Pontil says so") { if case .known = tab.vault.passkey?.kind { true } else { false } }
        tab.vault.dismissPasskey()
        try await until("the page hears that") { await answer(tab) == "InvalidStateError" }

        // Leaving the page ends its question.
        _ = try await script(tab, "return signIn()")
        try await until("Pontil asks once more") { tab.vault.passkey != nil }
        tab.load(page("notes.html"))
        try await loaded(tab, "Notes")
        #expect(tab.vault.passkey == nil)
        for old in browser.passwords.passkeys { await browser.passwords.remove(.passkey, old.id) }
    }

    @Test func offersLoginsUnderTheField() async throws {
        let window = try await newWindow()
        defer { close(window) }
        #expect(await browser.passwords.save(PendingLogin(site: LoginSite(host: "localhost"), username: "asha", password: "s3cret")))
        let tab = window.open(page("login.html"), in: .newTab)
        try await loaded(tab, "Sign in")
        window.focusPage()
        _ = try await script(tab, "pass.focus()")
        try await until("the menu opens") { tab.vault.menu != nil }
        let menu = try #require(tab.vault.menu)
        #expect(menu.choices.count == 1 && (menu.place?.width ?? 0) > 20)
        tab.vault.choose(try #require(menu.choices.first))
        try await until("it fills in") { await answer(tab, "[user.value, pass.value].join(' ')") == "asha s3cret" }
        #expect(tab.vault.menu == nil)
        for saved in browser.passwords.logins { await browser.passwords.remove(saved) }
    }

    @Test func storesCardsAddressesAndNotes() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let vault = browser.passwords
        #expect(await vault.save(Card(holder: "Asha", number: "4111 1111 1111 1111", month: 4, year: 2_031)))
        #expect(await vault.save(Address(name: "Asha", street: "1 Main St", city: "Rochester", country: "US")))
        #expect(await vault.save(SecureNote(title: "Door", text: "1234")))
        let card = try #require(vault.cards.first), note = try #require(vault.notes.first)
        #expect(card.ending == "1111" && card.brand == .visa && !card.isExpired && vault.addresses.count == 1)
        #expect(await vault.open(card, reason: "test")?.number == "4111111111111111")
        #expect(await vault.open(note, reason: "test")?.text == "1234")
        // A card that is here already isn't offered again.
        #expect(await vault.offerToSave(Card(number: "4111111111111111", month: 4, year: 2_031), on: LoginSite(host: "shop.example")) == nil)
        await vault.remove(.card, card.id)
        await vault.remove(.note, note.id)
        for address in vault.addresses { await vault.remove(.address, address.id) }
        #expect(vault.cards.isEmpty && vault.addresses.isEmpty && vault.notes.isEmpty)
    }

    @Test func theSlimBarReplacesAHiddenSidebar() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.controller?.window?.standardWindowButton($0) }
        #expect(buttons.count == 3)
        if !window.isSidebarVisible { window.toggleSidebar() }
        window.toggleSidebar()
        #expect(!window.isSidebarVisible)
        try await Task.sleep(for: .milliseconds(500))
        let hidden = buttons.filter(\.isHidden)
        #expect(hidden.isEmpty, "The window's buttons always stay")
        window.toggleSidebar()
        #expect(window.isSidebarVisible)
    }
}

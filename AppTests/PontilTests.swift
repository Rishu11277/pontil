import AppKit
import PontilCore
import Testing
import WebKit

@testable import Pontil

/// Drives the real browser, in real windows, against a small local website. Other files extend this suite, so that only one
/// test at a time has the browser.
@Suite(.serialized) struct BrowserTests {
    let browser = Browser.shared
    let site = URL(string: ProcessInfo.processInfo.environment["PONTIL_SITE"] ?? "http://localhost:8080")!

    func page(_ name: String) -> URL { site.appending(path: name) }

    /// Waits until something becomes true, checking often.
    func until(_ what: Comment, seconds: Double = 15, location: SourceLocation = #_sourceLocation, _ check: () async -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline {
            if await check() { return }
            try await Task.sleep(for: .milliseconds(40))
        }
        Issue.record("Timed out waiting: \(what)", sourceLocation: location)
        throw CancellationError()
    }

    func newWindow(isPrivate: Bool = false) async throws -> WindowModel {
        try await until("Pontil has started") { !browser.spaces.isEmpty && browser.windows.count > 0 }
        browser.settings = SharedSettings()
        return browser.openWindow(isPrivate: isPrivate)
    }

    func loaded(_ tab: Tab, _ title: String) async throws {
        try await until("\(title) loads") { tab.title == title && !tab.isLoading }
    }

    func script(_ tab: Tab, _ source: String) async throws -> Any? {
        try await tab.webView?.callAsyncJavaScript(source, contentWorld: .page)
    }

    func close(_ window: WindowModel) { window.controller?.window?.close() }

    @Test func loadsPagesAndGoesBack() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        #expect(tab.host == "localhost")
        #expect(!tab.canGoBack)
        try await until("the icon arrives") { tab.icon != nil }
        try await until("it is recognized as an article") { tab.isReadable }
        _ = try await script(tab, "document.getElementById('next').click()")
        try await loaded(tab, "Notes")
        #expect(tab.canGoBack)
        tab.goBack()
        try await loaded(tab, "How glass learned to hold light")
        #expect(tab.canGoForward)
        try await until("the visit is recorded") { (try? await browser.database.searchHistory("glass learned"))?.isEmpty == false }
    }

    @Test func openedLinksBecomeTabs() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        _ = try await script(tab, "document.getElementById('blank').click()")
        try await until("a second tab opens") { window.tabs.count == 2 }
        let new = window.tabs[1]
        try await loaded(new, "Calendar")
        #expect(window.currentTab === new)
        window.close(new)
        #expect(window.currentTab === tab)
        #expect(window.canReopenTab)
        window.reopenTab()
        try await until("the tab returns") { window.currentTab?.title == "Calendar" }
    }

    @Test func pagesCanOpenAndCloseWindows() async throws {
        let window = try await newWindow()
        defer { close(window) }
        browser.settings.allowsPopUps = true
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        _ = try await script(tab, "window.child = window.open('notes.html', 'x', 'width=400,height=300')")
        try await until("the small window floats") { window.peek != nil }
        try await loaded(#require(window.peek), "Notes")
        _ = try await script(tab, "window.child.close()")
        try await until("it closes itself") { window.peek == nil }
    }

    @Test func sleepingTabsWakeWhereTheyWere() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        _ = try await script(tab, "document.getElementById('next').click()")
        try await loaded(tab, "Notes")
        let other = window.open(page("basic.html"), in: .newTab)
        try await loaded(other, "Basic")
        #expect(tab.canSleep)
        window.sleepOthers()
        try await until("the hidden tab sleeps") { tab.isAsleep }
        #expect(tab.title == "Notes")
        window.select(tab)
        #expect(!tab.isAsleep)
        try await loaded(tab, "Notes")
        try await until("its history is back") { tab.canGoBack }
    }

    @Test func closedTabsReleaseTheirMemory() async throws {
        let window = try await newWindow()
        defer { close(window) }
        window.open(page("basic.html"), in: .newTab)
        let traces = try await openAndClose(in: window)
        for _ in 0..<150 where traces.view != nil { try await Task.sleep(for: .milliseconds(40)) }
        if let view = traces.view { await explain(view) }
        // The page and its processes are what cost memory. SwiftUI may keep the small row model a little longer.
        #expect(traces.view == nil)
        #expect(traces.tab?.isAsleep != false)
    }

    private struct Traces {
        weak var tab: Tab?
        weak var view: WKWebView?
    }

    private func openAndClose(in window: WindowModel) async throws -> Traces {
        let opened = window.open(page("notes.html"), in: .newTab)
        try await loaded(opened, "Notes")
        let traces = Traces(tab: opened, view: opened.webView)
        window.close(opened)
        return traces
    }

    /// Writes down who still holds an object.
    private func explain(_ object: AnyObject) async {
        let tool = Process()
        tool.executableURL = URL(filePath: "/usr/bin/leaks")
        tool.arguments = [String(ProcessInfo.processInfo.processIdentifier), "--trace=\(Unmanaged.passUnretained(object).toOpaque())"]
        FileManager.default.createFile(atPath: "/tmp/trace.txt", contents: nil)
        tool.standardOutput = FileHandle(forWritingAtPath: "/tmp/trace.txt")
        await withCheckedContinuation { done in
            tool.terminationHandler = { _ in done.resume() }
            do { try tool.run() } catch { done.resume() }
        }
    }

    @Test func splitsShowTabsTogether() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let first = window.open(page("notes.html"), in: .newTab), second = window.open(page("music.html"), in: .newTab)
        try await loaded(second, "Music")
        #expect(window.canSplit)
        window.splitWithNeighbor()
        #expect(window.visibleTabs.count == 2)
        try await until("both pages are in the window") { first.webView?.window != nil && second.webView?.window != nil }
        window.close(second)
        #expect(window.currentTab === first)
        #expect(window.visibleTabs.count == 1)
        #expect(window.splits.isEmpty)
    }

    @Test func sessionsSurviveARestart() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let first = window.open(page("notes.html"), in: .newTab)
        try await loaded(first, "Notes")
        let second = window.open(page("music.html"), in: .background)
        try await loaded(second, "Music")
        window.sidebarWidth = 300
        let data = try JSONEncoder().encode(window.snapshot())
        let copy = WindowModel(snapshot: try JSONDecoder().decode(WindowSnapshot.self, from: data), spaces: browser.spaces, pins: browser.pins)
        #expect(copy.tabs.map(\.title) == ["Notes", "Music"])
        #expect(copy.currentTab?.id == first.id)
        #expect(copy.sidebarWidth == 300)
        #expect(copy.tabs[1].isAsleep)
        copy.close()
    }

    @Test func separateSpacesKeepSeparateCookies() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let home = window.open(page("basic.html"), in: .newTab)
        try await loaded(home, "Basic")
        _ = try await script(home, "document.cookie = 'who=home; path=/; max-age=600'")
        let space = browser.addSpace(name: "Separate", symbol: "leaf", tint: .moss, isIsolated: true)
        window.select(space: space.id)
        #expect(window.spaceTabs.isEmpty)
        let other = window.open(page("basic.html"), in: .newTab)
        try await loaded(other, "Basic")
        #expect(try await script(other, "return document.cookie") as? String == "")
        #expect(try await script(home, "return document.cookie") as? String == "who=home")
        browser.remove(space)
        #expect(browser.space(space.id) == nil)
        #expect(window.tabs.count == 1)
    }

    @Test func privateWindowsLeaveNothingBehind() async throws {
        let window = try await newWindow(isPrivate: true)
        let tab = window.open(URL(string: "mail.html?secret", relativeTo: site)!.absoluteURL, in: .newTab)
        try await loaded(tab, "Mail")
        #expect(tab.webView?.configuration.websiteDataStore.isPersistent == false)
        #expect(tab.webView?.configuration.webExtensionController == nil)
        try await Task.sleep(for: .milliseconds(300))
        let remembered = try await browser.database.recentHistory(limit: 500)
        #expect(!remembered.contains { $0.url.absoluteString.contains("secret") })
        close(window)
        #expect(!window.canReopenTab)
    }

    @Test func pinsOpenOnceAndUnpin() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let pin = browser.pin(url: page("mail.html"), title: "Mail", in: window.spaceID)
        window.open(pin)
        try await until("the pin opens") { window.currentTab?.title == "Mail" && window.currentTab?.isLoading == false }
        window.open(pin)
        #expect(window.tabs.count == 1)
        #expect(window.spaceTabs.isEmpty)
        browser.unpin(pin.id)
        #expect(window.spaceTabs.count == 1)
        #expect(window.currentTab?.pinID == nil)
    }

    @Test func blocksAdsAndRespectsExceptions() async throws {
        let window = try await newWindow()
        defer { close(window) }
        try await until("a block list is ready", seconds: 60) {
            switch browser.blocker.status {
            case .basic, .ready: true
            default: false
            }
        }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        let display = "return getComputedStyle(document.getElementById('ad')).display"
        try await until("the ad is hidden") { (try? await script(tab, display)) as? String == "none" }
        tab.toggleBlockingForSite()
        try await until("the ad returns on allowed sites") {
            if tab.isLoading { return false }
            return (try? await script(tab, display)) as? String == "block"
        }
        #expect(browser.settings.allowedSites == ["localhost"])
    }

    private func use(_ rules: String) async throws {
        browser.settings.ownFilters = rules
        let count = rules.split(separator: "\n").count
        try await until("the rules are ready", seconds: 30) { browser.blocker.ownCount == count }
        #expect(browser.blocker.ownProblems.isEmpty)
    }

    @Test func rulesWorkInsidePagesAndFrames() async throws {
        let window = try await newWindow()
        defer { close(window) }
        try await use(
            """
            localhost##.banner
            localhost##.post:has-text(Sponsored)
            localhost##.promo:style(height: 20px !important)
            localhost##+js(set, page.adsBlocked, false)
            127.0.0.1##.ad-in-frame
            ||127.0.0.1:8080/ad.js$script,redirect=noopjs,domain=localhost
            """)
        let tab = window.open(page("blocking.html"), in: .newTab)
        try await loaded(tab, "Blocking")
        let look = "return ['banner', 'sponsored', 'story'].map((id) => getComputedStyle(document.getElementById(id)).display).join(' ')"
        try await until("ads are hidden") { (try? await script(tab, look)) as? String == "none none block" }
        #expect(try await script(tab, "return document.getElementById('promo').offsetHeight") as? Int == 20)
        // This runs before the page's own scripts, or it would come too late.
        #expect(try await script(tab, "return window.sawBlocker") as? Bool == false)
        // The page hears that the blocked file arrived, but it never ran.
        #expect(try await script(tab, "return [window.answered === true, window.missing === true, window.adRan === true].join(' ')") as? String == "true false false")
        let inFrame = "return await new Promise((done) => { addEventListener('message', (event) => done(event.data), { once: true }); document.getElementById('frame').contentWindow.postMessage('', '*'); })"
        #expect(try await script(tab, inFrame) as? String == "none")
        #expect(tab.blocked["127.0.0.1"] == 1)

        // Rules reach pages that are already open, and leave them again.
        browser.settings.ownFilters = "localhost###story"
        try await until("the change shows at once") { (try? await script(tab, "return ['banner', 'story'].map((id) => getComputedStyle(document.getElementById(id)).display).join(' ')")) as? String == "block none" }
    }

    @Test func harmfulPagesStayClosedAndLinksGetCleaned() async throws {
        let window = try await newWindow()
        defer { close(window) }
        try await use("||127.0.0.1:8080/popup.html$doc\n||127.0.0.1:8080/popup.html$popup\n$removeparam=tracker")
        let tab = window.open(page("notes.html").appending(queryItems: [.init(name: "tracker", value: "1"), .init(name: "keep", value: "2")]), in: .newTab)
        try await loaded(tab, "Notes")
        #expect(tab.url?.query() == "keep=2")

        let harmful = URL(string: "http://127.0.0.1:8080/popup.html")!
        tab.load(harmful)
        try await until("the page is stopped") { tab.failure?.kind == .blocked }
        tab.goBack()
        #expect(tab.failure == nil && tab.host == "localhost")
        PageCoordinator.acceptStop(for: "127.0.0.1")
        tab.load(harmful)
        try await loaded(tab, "Pop-up")

        browser.settings.allowsPopUps = true
        let other = window.open(page("blocking.html"), in: .newTab)
        try await loaded(other, "Blocking")
        let count = window.tabs.count
        #expect(try await script(other, "return window.open('http://127.0.0.1:8080/popup.html') === null") as? Bool == true)
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.tabs.count == count && window.peek == nil)
    }

    @Test func hidingByHandLasts() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("blocking.html"), in: .newTab)
        try await loaded(tab, "Blocking")
        tab.startPicking()
        let press = "const node = document.getElementById('promo'), box = node.getBoundingClientRect(); node.dispatchEvent(new PointerEvent('pointerdown', { bubbles: true, cancelable: true, clientX: box.x + 5, clientY: box.y + 5 }))"
        try await until("the banner is chosen") {
            _ = try? await script(tab, press)
            return tab.picking?.selector != nil
        }
        #expect(tab.picking?.selector == "#promo")
        tab.hidePicked()
        #expect(browser.settings.ownFilters == "localhost###promo\n")
        let display = "return getComputedStyle(document.getElementById('promo')).display"
        try await until("it is hidden") { (try? await script(tab, display)) as? String == "none" }
        tab.reload()
        try await until("it stays hidden") {
            let now = (try? await script(tab, display)) as? String
            return !tab.isLoading && now == "none"
        }
        #expect(tab.ownRulesHere.count == 1)
        tab.showHiddenAgain()
        try await until("it comes back") { (try? await script(tab, display)) as? String == "block" }
        #expect(browser.settings.ownFilters.isEmpty)
    }

    @Test func onlyTheEssentialListsStartOn() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let blocker = browser.blocker
        #expect(FilterList.all.filter { $0.group == .essential }.allSatisfy(blocker.isOn))
        #expect(!FilterList.all.filter { $0.group == .annoyances }.contains(where: blocker.isOn))
        let cookies = try #require(FilterList.all.first { $0.id == "easylist-cookies" })
        blocker.set(cookies, isOn: true)
        #expect(blocker.isOn(cookies) && browser.settings.filterLists == ["easylist-cookies": true])
        blocker.set(cookies, isOn: false)
        #expect(browser.settings.filterLists.isEmpty)
    }

    @Test func readerFindsTheArticle() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        tab.toggleReader()
        try await until("the reader opens") { tab.reader != nil }
        let article = try #require(tab.reader)
        #expect(article.title == "How glass learned to hold light")
        #expect(article.byline.contains("Mira Okafor"))
        #expect(article.content.contains("called a pontil"))
        #expect(!article.content.contains("adsbygoogle"))
        #expect(await tab.text(limit: 500).contains("glass studio"))
        tab.toggleReader()
        #expect(tab.reader == nil)
    }

    @Test func fillsSignInForms() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("login.html"), in: .newTab)
        try await loaded(tab, "Sign in")
        #expect(await tab.fill("asha@example.com", "s3cret", in: nil))
        #expect(try await script(tab, "return [user.value, pass.value].join(' ')") as? String == "asha@example.com s3cret")
        #expect(try await script(tab, "return typeof pontil") as? String == "undefined")
    }

    @Test func passwordRulesAreStrict() throws {
        #expect(LoginSite(host: "accounts.example.com").accepts("example.com"))
        #expect(!LoginSite(host: "example.com").accepts("accounts.example.com"))
        #expect(!LoginSite(host: "evilexample.com").accepts("example.com"))
        #expect(!LoginSite(host: "example.com.evil.org").accepts("example.com"))
    }

    @Test func savesAndFindsPasswords() async throws {
        _ = try await newWindow()
        let vault = browser.passwords
        let login = PendingLogin(site: LoginSite(host: "www.Shop.example"), username: "asha", password: "first")
        #expect(await vault.save(login))
        #expect(vault.logins.contains { $0.host == "shop.example" && $0.username == "asha" })
        #expect(await vault.offerToSave(login) == nil)
        var changed = login
        changed.password = "second"
        guard case .save(_, let isUpdate)? = await vault.offerToSave(changed)?.kind else {
            Issue.record("It should offer an update")
            return
        }
        #expect(isUpdate)
        for saved in vault.logins { await vault.remove(saved) }
        #expect(vault.logins.isEmpty)
        close(try #require(browser.activeWindow))
    }

    @Test func downloadsFilesWithoutReplacing() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        for expected in 1...2 {
            _ = try await script(tab, "document.getElementById('file').click()")
            try await until("download \(expected) finishes") { browser.downloads.items.filter { $0.state == .finished }.count == expected }
        }
        #expect(Set(browser.downloads.items.map(\.name)) == ["studio.css", "studio 2.css"])
        let missing = browser.downloads.items.filter { !$0.exists }
        #expect(missing.isEmpty)
        // Without this mark macOS would open a downloaded app without checking it.
        for item in browser.downloads.items {
            let mark = try item.file?.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties
            #expect(mark?[kLSQuarantineAgentNameKey as String] as? String == "Pontil")
        }
        browser.downloads.clearFinished()
    }

    @Test func remembersZoomForEachSite() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("notes.html"), in: .newTab)
        try await loaded(tab, "Notes")
        tab.zoomIn()
        #expect(tab.zoom == 1.1)
        let other = window.open(page("music.html"), in: .newTab)
        try await loaded(other, "Music")
        #expect(other.webView?.pageZoom == 1.1)
        other.setZoom(1)
        #expect(tab.webView?.pageZoom == 1)
        #expect(browser.settings.zoomBySite.isEmpty)
    }

    @Test func explainsPagesThatFail() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(URL(string: "http://localhost:59999/")!, in: .newTab)
        try await until("the failure shows") { tab.failure != nil }
        #expect(tab.failure?.kind == .refused)
        tab.load(page("basic.html"))
        try await loaded(tab, "Basic")
        #expect(tab.failure == nil)
    }

    @Test func findsTextOnThePage() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        #expect(await tab.find("furnace", backwards: false))
        #expect(await !tab.find("submarine", backwards: false))
    }

    @Test func commandBarFindsEverything() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("calendar.html"), in: .newTab)
        try await loaded(tab, "Calendar")
        window.open(page("notes.html"), in: .newTab)
        window.showCommandBar(.newTab)
        let bar = try #require(window.commandBar)
        bar.text = "calen"
        try await until("the open tab is offered") { bar.items.contains { $0.hint == "Switch to Tab" && $0.title == "Calendar" } }
        bar.text = "6*7"
        #expect(bar.items.first?.title == "42" || bar.items.contains { $0.title == "42" })
        bar.text = "example.com"
        #expect(bar.items.first?.detail == "Open address")
        bar.text = "reader"
        #expect(bar.items.contains { $0.detail == "Command" && $0.title == "Reader" })
        bar.text = "why is the sky blue"
        #expect(bar.items.first?.detail == "Brave Search")
        bar.move(-1)
        #expect(bar.selected == bar.items.count - 1)
        #expect(window.dismissTopmost())
        #expect(window.commandBar == nil)
    }

    @Test func everyCommandIsInTheMenuOnce() async throws {
        let window = try await newWindow()
        defer { close(window) }
        func all(_ menu: NSMenu) -> [NSMenuItem] { menu.items.flatMap { [$0] + ($0.submenu.map(all) ?? []) } }
        try await until("the Edit menu is there") { NSApp.mainMenu?.items.contains { $0.title == "Edit" } == true }
        let items = all(try #require(NSApp.mainMenu))
        for command in Command.allCases {
            #expect(items.filter { $0.target is MenuAction && $0.title == command.title }.count == 1, "\(command.title)")
        }
        var seen: [String: String] = [:]
        // macOS adds a few items of its own, such as Emoji & Symbols. Only ours can be checked.
        for item in items where !item.keyEquivalent.isEmpty && !["Emoji & Symbols", "Start Dictation…"].contains(item.title) {
            let combo = KeyCombo(item.keyEquivalent, item.keyEquivalentModifierMask.intersection(KeyCombo.relevant)).text
            #expect(seen[combo] == nil, "\(combo) is used by \(seen[combo] ?? "") and \(item.title)")
            seen[combo] = item.title
        }
        browser.settings.shortcuts[Command.reader.rawValue] = "ctrl+shift+e"
        let changed = all(try #require(NSApp.mainMenu)).first { $0.title == Command.reader.title }
        #expect(changed?.keyEquivalent == "e")
        #expect(changed?.keyEquivalentModifierMask == [.control, .shift])
        for command in Command.allCases { if let combo = command.original { #expect(KeyCombo(text: combo.text) == combo) } }
        browser.settings.shortcuts = [:]
    }

    @Test func extensionsRunAndCanBeRemoved() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let folder = URL.temporaryDirectory.appending(path: "pontil-ext-\(UUID())")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = """
            {"manifest_version":3,"name":"Marker","version":"1.0","permissions":["storage"],
            "content_scripts":[{"matches":["<all_urls>"],"js":["mark.js"]}],"action":{"default_title":"Marker"}}
            """
        try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        try Data("document.documentElement.dataset.marked = 'yes'".utf8).write(to: folder.appending(path: "mark.js"))
        try await browser.extensions.install(from: folder) { _ in true }
        let item = try #require(browser.extensions.installed.first)
        #expect(item.name == "Marker")
        let info: [ExtensionInfo] = try await browser.database.load(.extensionInfo)
        let parts: [ExtensionPart] = try await browser.database.load(.extensionPart)
        let saved = try #require(info.first)
        #expect(ExtensionPart.join(parts, for: saved) != nil)

        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        try await until("its script runs") { (try? await script(tab, "return document.documentElement.dataset.marked")) as? String == "yes" }
        #expect(browser.extensions.buttons.count == 1)
        browser.extensions.remove(item)
        #expect(browser.extensions.installed.isEmpty)
        await #expect(throws: (any Error).self) { try await browser.extensions.install(from: page("nothing")) }
    }

    @Test func missingPartsOfChromeDoNotStopAnExtension() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let folder = URL.temporaryDirectory.appending(path: "pontil-ext-\(UUID())")
        try FileManager.default.createDirectory(at: folder.appending(path: "js"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manifest = """
            {"manifest_version":3,"name":"Gaps","version":"1.0","description":"A test", // Chrome allows comments here
            "permissions":["storage","downloads","sidePanel","tabGroups"],"host_permissions":["<all_urls>"],
            "background":{"service_worker":"js/worker.js"},
            "content_scripts":[{"matches":["<all_urls>"],"js":["ask.js"]}]}
            """
        try Data(manifest.utf8).write(to: folder.appending(path: "manifest.json"))
        // Without stand-ins the first line throws, and the listener below never exists.
        let worker = """
            chrome.downloads.onChanged.addListener(() => {}); chrome.sidePanel.setPanelBehavior({ openPanelOnActionClick: true }).catch(() => {});
            importScripts("helper.js");
            chrome.runtime.onMessage.addListener((message, sender, answer) => { answer("hello " + helper + " " + chrome.tabGroups.TAB_GROUP_ID_NONE); return true; });
            """
        try Data(worker.utf8).write(to: folder.appending(path: "js/worker.js"))
        try Data("self.helper = 'there'".utf8).write(to: folder.appending(path: "js/helper.js"))
        try Data("chrome.runtime.sendMessage('hi').then((text) => { document.documentElement.dataset.answer = text })".utf8).write(to: folder.appending(path: "ask.js"))
        try await browser.extensions.install(from: folder) { _ in true }
        let item = try #require(browser.extensions.installed.first { $0.name == "Gaps" })
        defer { browser.extensions.remove(item) }
        #expect(item.warning?.contains("downloads") == true)
        let problems = item.context.errors.map(\.localizedDescription)
        #expect(problems.isEmpty, "\(problems)")
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        try await until("its worker answers") { (try? await script(tab, "return document.documentElement.dataset.answer")) as? String == "hello there -1" }
    }

    @Test func addsExtensionsFromBothStores() async throws {
        let window = try await newWindow()
        defer { close(window) }
        for store in [StoreItem.chrome("ddkjiahejlhfcafbddmgiahcphecmpfh"), .firefox("darkreader")] {
            try await browser.extensions.installFromStore(store) { _ in true }
            let item = try #require(browser.extensions.installed(from: store))
            #expect(!item.name.isEmpty && item.isEnabled && item.context.isLoaded)
            #expect(item.context.errors.isEmpty, "\(item.name): \(item.context.errors)")
            print("PERF added \(item.name) \(item.version)")
            browser.extensions.remove(item)
        }
    }

    @Test func storePagesOfferPontil() async throws {
        let window = try await newWindow()
        defer { close(window) }
        for (address, words) in [
            ("https://chromewebstore.google.com/detail/ublock-origin-lite/ddkjiahejlhfcafbddmgiahcphecmpfh", "Switch to Chrome"),
            ("https://addons.mozilla.org/en-US/firefox/addon/darkreader/", "Scan the QR code"),
        ] {
            let tab = window.open(URL(string: address)!, in: .newTab)
            try await until("\(address) has a button for Pontil", seconds: 40) {
                (try? await script(tab, "return [...document.querySelectorAll('a, button')].some((node) => node.innerText?.trim() === 'Add to Pontil' && node.offsetHeight > 0)")) as? Bool == true
            }
            #expect((try? await script(tab, "return document.body.innerText.includes(\(String(reflecting: words)))")) as? Bool == false)
        }
    }

    @Test func findsSafariExtensions() async throws {
        // Whatever is on this Mac, each one found has a name and a real place.
        for item in await SafariExtension.find() {
            #expect(!item.name.isEmpty && FileManager.default.fileExists(atPath: item.url.path(percentEncoded: false)))
        }
    }

    @Test func assistantSeesAndUsesPages() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("agent.html"), in: .newTab)
        try await loaded(tab, "Shop")
        func agent(_ call: String) async throws -> Any? {
            try await tab.webView?.callAsyncJavaScript(WebSetup.resource("Agent") + "\nreturn pontilAgent.\(call);", contentWorld: WebSetup.world)
        }
        let view = try #require(try await agent("look(2000, 48)") as? [String: Any]), items = try #require(view["items"] as? [[String: Any]])
        func index(_ name: String) throws -> Int { try #require(items.firstIndex { $0["name"] as? String == name }, "\(name)") }
        func value(_ name: String, _ key: String) throws -> Any? { items[try index(name)][key] }
        // Hidden words never reach the model.
        let text = try #require(view["text"] as? String)
        #expect(text.contains("Glass vase") && !text.contains("SECRET"))
        #expect(!items.contains { ($0["name"] as? String)?.contains("SECRET") == true })
        #expect(try value("Place order", "risk") as? String == "submit")
        #expect(try value("Find products", "isSearch") as? Bool == true)
        #expect(try value("Card number", "isSecret") as? Bool == true)
        #expect(try value("Password", "isSecret") as? Bool == true)
        // A label for machines can't hide what a button says.
        #expect(items.contains { $0["name"] as? String == "Delete account" })
        _ = try await agent("click(\(index("More")))")
        #expect(try await script(tab, "return document.getElementById('more').hidden") as? Bool == false)
        #expect(try await agent("choose(\(index("Size")), 'large')") as? String == "Large")
        _ = try await agent("type(\(index("Find products")), 'blue bowl', true)")
        try await until("the search runs") { tab.url?.query() == "q=blue+bowl" }
        #expect(try await script(tab, "return typeof pontilAgent") as? String == "undefined")
    }

    @Test func assistantAsksFirstAndStops() async throws {
        let window = try await newWindow()
        defer { close(window) }
        var answers: [Assistant.Approval.Answer] = []
        window.toggleAssistant()
        window.assistant.approval = .init(question: "Press “Buy”?", detail: "") { answers.append($0) }
        window.toggleAssistant()
        #expect(answers == [.no] && window.assistant.approval == nil)
    }

    @Test func readsChromePackages() throws {
        let zip = Data([0x50, 0x4B, 3, 4, 9, 9])
        #expect(try ExtensionPackage.archive(from: zip) == zip)
        let version3 = Data("Cr24".utf8) + Data([3, 0, 0, 0, 5, 0, 0, 0]) + Data(repeating: 7, count: 5) + zip
        #expect(try ExtensionPackage.archive(from: version3) == zip)
        let version2 = Data("Cr24".utf8) + Data([2, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0]) + Data(repeating: 7, count: 3) + zip
        #expect(try ExtensionPackage.archive(from: version2) == zip)
        #expect(throws: (any Error).self) { try ExtensionPackage.archive(from: Data("hello, not a package".utf8)) }
    }

    @Test func movesAndReordersTabs() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tabs = ["basic", "notes", "music"].map { window.open(page("\($0).html"), in: .newTab) }
        window.move(tabs[2].id, before: tabs[0].id)
        #expect(window.tabs.map(\.id) == [tabs[2], tabs[0], tabs[1]].map(\.id))
        window.move(tabs[2].id, before: tabs[1].id)
        #expect(window.tabs.map(\.id) == [tabs[0], tabs[1], tabs[2]].map(\.id))
        let space = browser.addSpace(name: "Elsewhere", symbol: "bolt", tint: .rose, isIsolated: false)
        window.move(tabs[1], to: space)
        #expect(window.spaceTabs.map(\.id) == [tabs[0], tabs[2]].map(\.id))
        window.select(space: space.id)
        #expect(window.currentTab === tabs[1])
        browser.remove(space)
    }

    @Test func keepsGroupsTogether() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tabs = ["basic", "notes", "music", "mail"].map { window.open(page("\($0).html"), in: .newTab) }
        let group = try #require(window.makeGroup([tabs[0], tabs[3]], name: "Work"))
        #expect(window.tabs.map(\.id) == [tabs[0], tabs[3], tabs[1], tabs[2]].map(\.id))
        // Dropped among its tabs, a tab joins. Dropped elsewhere, it leaves.
        window.move(tabs[2].id, before: tabs[3].id)
        #expect(tabs[2].groupID == group.id)
        window.move(tabs[2].id, before: tabs[1].id)
        #expect(tabs[2].groupID == nil)
        let saved = window.snapshot()
        #expect(saved.groups?.first?.name == "Work" && saved.tabs.filter { $0.groupID == group.id }.count == 2)
        window.ungroup([tabs[0], tabs[3]])
        #expect(window.groups.isEmpty)
    }

    // MARK: Real input

    private func click(_ window: WindowModel, x: CGFloat, y: CGFloat) throws {
        let host = try #require(window.controller?.window)
        let spot = NSPoint(x: x, y: host.frame.height - y)
        func event(_ type: NSEvent.EventType) throws -> NSEvent {
            try #require(NSEvent.mouseEvent(
                with: type, location: spot, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
        }
        // While another app is in front, the first click on a page would only bring Pontil forward.
        if !NSApp.isActive, let content = host.contentView, let page = content.hitTest(content.superview?.convert(spot, from: nil) ?? spot) as? WKWebView {
            host.makeFirstResponder(page)
            page.mouseDown(with: try event(.leftMouseDown))
            return page.mouseUp(with: try event(.leftMouseUp))
        }
        // AppKit controls wait inside the press for the release, so the release has to be in the queue already.
        NSApp.postEvent(try event(.leftMouseUp), atStart: false)
        NSApp.sendEvent(try event(.leftMouseDown))
    }

    func press(_ window: WindowModel, _ key: String, _ modifiers: NSEvent.ModifierFlags = [], code: UInt16 = 0) throws {
        let host = try #require(window.controller?.window)
        host.makeKeyAndOrderFront(nil)
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            let event = try #require(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: host.windowNumber,
                context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
            NSApp.sendEvent(event)
        }
    }

    @Test func buttonsBesideTheWindowControlsTakeClicks() async throws {
        let window = try await newWindow()
        defer { close(window) }
        try await Task.sleep(for: .milliseconds(500))
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        _ = try await script(tab, "window.isOld = true")
        // Reload is the last button in the row: 4 points from the sidebar's edge and 28 wide.
        try click(window, x: Theme.margin + window.sidebarWidth - 4 - 14, y: Theme.margin + Theme.control / 2)
        try await until("the page reloads") {
            let isOld = (try? await script(tab, "return window.isOld === true")) as? Bool
            return !tab.isLoading && isOld == false
        }
        // Without the sidebar, the bar on top has the same buttons: Show Sidebar comes right after the window's own.
        window.toggleSidebar()
        try await Task.sleep(for: .milliseconds(600))
        let host = try #require(window.controller?.window)
        #expect(host.standardWindowButton(.closeButton)?.isHidden == false)
        try click(window, x: Theme.margin + 74 + 14, y: Theme.margin + Theme.control / 2)
        try await until("the sidebar is back") { window.isSidebarVisible }
        try await Task.sleep(for: .milliseconds(500))
        try click(window, x: 90, y: Theme.margin + Theme.control + Theme.margin + Theme.control / 2)
        try await until("the address can be typed over right where it is") { window.commandBar?.place == .address && window.commandBar?.text == tab.url?.absoluteString }
        window.hideCommandBar()
    }

    @Test func keyboardShortcutsWork() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        try press(window, "t", .command, code: 17)
        try await until("⌘T shows the start page, ready to type in") { window.commandBar?.place == .start && window.currentTab == nil }
        // Nobody is faster than the field needs to appear.
        try await Task.sleep(for: .milliseconds(200))
        try press(window, "\u{1B}", code: 53)
        try await until("Escape goes back to the page") { window.commandBar == nil && window.currentTab === tab }
        try press(window, "t", .command, code: 17)
        try await until("⌘T works again") { window.commandBar?.place == .start }
        try await Task.sleep(for: .milliseconds(200))
        window.commandBar?.text = page("notes.html").absoluteString
        try press(window, "\r", code: 36)
        try await until("Return opens the page") { window.commandBar == nil && window.tabs.count == 2 }
        try await loaded(#require(window.currentTab), "Notes")
        try press(window, "1", .command, code: 18)
        #expect(window.currentTab === tab)
        try press(window, "\t", .control, code: 48)
        #expect(window.currentTab !== tab)
        try press(window, "f", .command, code: 3)
        // The page gets this key first and hands it back, so it takes a moment.
        try await until("⌘F opens the find bar") { window.find != nil }
        #expect(window.dismissTopmost())
        try press(window, "w", .command, code: 13)
        #expect(window.tabs.count == 1)
    }

    /// The whole account path as a person uses it: create, sync, sign in on a second Mac, delete.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["PONTIL_TEST_SERVER"] != nil))
    func accountsSyncEverything() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let server = URL(string: ProcessInfo.processInfo.environment["PONTIL_TEST_SERVER"]!)!
        let username = "app" + UUID().uuidString.prefix(10).lowercased(), password = "correct horse battery"
        let key = try await browser.sync.create(username: username, password: password, server: server, invite: nil)
        #expect(key.count == 39)
        #expect(await browser.passwords.save(PendingLogin(site: LoginSite(host: "bank.example"), username: "asha", password: "s3cret")))
        browser.settings.readerSize = 23
        let bookmark = Bookmark(url: page("mail.html"), title: "Synced")
        browser.add([bookmark])
        try await until("everything is sent") {
            await browser.sync.syncNow()
            let isPending = (try? await browser.database.hasPendingChanges()) ?? true
            return browser.sync.phase == .idle && !isPending
        }

        let account = try await Account.signIn(server: server, username: username, password: password)
        let other = try Database(url: nil)
        await other.unlock(with: Data(repeating: 3, count: 32))
        let engine = try SyncEngine(database: other, account: account)
        _ = try await engine.sync()
        #expect(try await other.load(.login, as: Login.self).first?.password == "s3cret")
        #expect(try await other.load(.settings, as: SharedSettings.self).first?.readerSize == 23)
        let theirs = try await other.load(.bookmark, as: Bookmark.self)
        #expect(theirs.contains(bookmark))

        // A change on the other Mac shows up here without a restart.
        let space = Space(name: "From the other Mac", symbol: "bolt", tint: .rose, order: 9)
        try await other.save(space, kind: .space, id: space.id.uuidString)
        try await other.remove(kind: .bookmark, id: bookmark.id.uuidString)
        _ = try await engine.sync()
        await browser.sync.syncNow()
        #expect(browser.space(space.id)?.name == "From the other Mac")
        #expect(!browser.isBookmarked(bookmark.url))

        browser.remove(space)
        for login in browser.passwords.logins { await browser.passwords.remove(login) }
        await #expect(throws: SyncError.wrongCredentials) { try await browser.sync.deleteAccount(password: "wrong password") }
        try await browser.sync.deleteAccount(password: password)
        #expect(browser.sync.account == nil)
    }

    @Test func behavesLikeAFullBrowser() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        #expect(try await script(tab, "return document.fullscreenEnabled || document.webkitFullscreenEnabled") as? Bool == true)
        let agent = try #require(try await script(tab, "return navigator.userAgent") as? String)
        #expect(agent.contains("Version/") && agent.hasSuffix("Safari/605.1.15"), "\(agent)")
        #expect(try await script(tab, "return Boolean(window.WebGL2RenderingContext && navigator.gpu)") as? Bool == true)
        let pdf = try await tab.webView!.pdf(configuration: WKPDFConfiguration())
        #expect(pdf.starts(with: Data("%PDF".utf8)))
        window.copyLink()
        #expect(NSPasteboard.general.string(forType: .string) == page("article.html").absoluteString)
        #expect(window.toast != nil)
    }

    @Test func videosPopOut() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("video.html"), in: .newTab)
        try await loaded(tab, "Video")
        try await until("the video is ready") { (try? await script(tab, "return document.querySelector('video').readyState") as? Int) ?? 0 >= 2 }
        guard try await script(tab, "return document.querySelector('video').webkitSupportsPresentationMode('picture-in-picture')") as? Bool == true else {
            print("PERF picture in picture is not available on this Mac")
            return
        }
        tab.togglePictureInPicture()
        try await until("the video pops out") {
            (try? await script(tab, "return document.querySelector('video').webkitPresentationMode") as? String) == "picture-in-picture"
        }
        // WebKit ignores the way back until the way out has finished.
        try await Task.sleep(for: .seconds(2))
        tab.togglePictureInPicture()
        try await until("the video comes back") {
            (try? await script(tab, "return document.querySelector('video').webkitPresentationMode") as? String) == "inline"
        }
    }

    @Test func addressWaitsForItsPage() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        // A page heads somewhere that never answers. The address must not claim it has arrived.
        _ = try await script(tab, "setTimeout(() => { location.href = '/slow' }, 50)")
        try await until("the next page starts") { tab.isLoading }
        try await Task.sleep(for: .milliseconds(600))
        #expect(tab.url == page("basic.html"))
        // An address the person chose shows at once, and goes away again if they stop.
        tab.load(page("slow?chosen"))
        #expect(tab.url == page("slow?chosen"))
        try await Task.sleep(for: .milliseconds(300))
        tab.stop()
        try await until("stopping brings the address back") { tab.url == page("basic.html") && !tab.isLoading }

        tab.load(page("untitled"))
        try await until("a page without a title goes by its site") { tab.url == page("untitled") && tab.displayTitle == "localhost" }
    }

    @Test func goingBackFromAFailedPage() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        let dead = URL(string: "http://localhost:8099/")!
        tab.load(dead)
        try await until("the failure shows") { tab.failure != nil }
        #expect(tab.url == dead)
        #expect(tab.canGoBack)
        tab.goBack()
        #expect(tab.failure == nil)
        #expect(tab.url == page("basic.html"))
        #expect(try await script(tab, "return document.title") as? String == "Basic")
    }

    @Test func unsavedWorkIsProtected() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        _ = try await script(tab, """
            document.body.innerHTML = '<textarea id=t style="position:fixed;inset:0;width:100%;height:100%"></textarea>';
            addEventListener('beforeunload', (event) => event.preventDefault());
            """)
        try await Task.sleep(for: .milliseconds(300))
        try click(window, x: 700, y: 400)
        try await until("the text box has the cursor") { (try? await script(tab, "return document.activeElement.id") as? String) == "t" }
        _ = try await script(tab, "document.execCommand('insertText', false, 'a long letter')")

        let other = window.open(page("notes.html"), in: .newTab)
        try await loaded(other, "Notes")
        await tab.sleepIfSafe()
        #expect(!tab.isAsleep)

        let host = try #require(window.controller?.window)
        window.close(tab)
        try await until("it asks before closing") { host.attachedSheet != nil }
        #expect(window.currentTab === tab)
        host.endSheet(try #require(host.attachedSheet), returnCode: .alertSecondButtonReturn)
        try await until("the question goes away") { host.attachedSheet == nil }
        try await Task.sleep(for: .milliseconds(300))
        #expect(window.tabs.contains { $0 === tab })
        window.close(tab)
        try await until("it asks again") { host.attachedSheet != nil }
        host.endSheet(try #require(host.attachedSheet), returnCode: .alertFirstButtonReturn)
        try await until("then it closes") { !window.tabs.contains { $0 === tab } }
    }

    /// WebKit gives a page a twentieth of a second to object to closing, and as long again after the person answers.
    /// A slow page or a busy Mac must not turn "Stay" into a lost letter.
    @Test func stayingWorksOnABusyMac() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("basic.html"), in: .newTab)
        try await loaded(tab, "Basic")
        _ = try await script(tab, """
            document.body.innerHTML = '<textarea id=t style="position:fixed;inset:0;width:100%;height:100%"></textarea>';
            addEventListener('beforeunload', (event) => {
              const end = performance.now() + 400;
              while (performance.now() < end);
              event.preventDefault();
            });
            """)
        try await Task.sleep(for: .milliseconds(300))
        try click(window, x: 700, y: 400)
        try await until("the text box has the cursor") { (try? await script(tab, "return document.activeElement.id") as? String) == "t" }

        let host = try #require(window.controller?.window)
        for _ in 0..<3 {
            window.close(tab)
            try await until("it asks before closing") { host.attachedSheet != nil }
            try #require(window.tabs.contains { $0 === tab }, "it closed before the person answered")
            host.endSheet(try #require(host.attachedSheet), returnCode: .alertSecondButtonReturn)
            for _ in 0..<12 {
                usleep(100_000)
                try await Task.sleep(for: .milliseconds(5))
            }
            try await Task.sleep(for: .milliseconds(1_500))
            try #require(window.tabs.contains { $0 === tab }, "it closed although the person chose to stay")
            #expect(try await script(tab, "return document.title") as? String == "Basic")
        }
        window.close(tab)
        try await until("it asks once more") { host.attachedSheet != nil }
        host.endSheet(try #require(host.attachedSheet), returnCode: .alertFirstButtonReturn)
        try await until("leaving closes it") { !window.tabs.contains { $0 === tab } }
    }

    /// A page that listens for closing without objecting, and one that is stuck, both still close.
    @Test func pagesThatDoNotObjectClose() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let host = try #require(window.controller?.window)
        for work in ["", "setTimeout(() => { for (;;); }, 100);"] {
            let tab = window.open(page("basic.html"), in: .newTab)
            try await loaded(tab, "Basic")
            _ = try await script(tab, "addEventListener('beforeunload', () => {}); addEventListener('unload', () => {}); \(work)")
            try await Task.sleep(for: .milliseconds(400))
            window.close(tab)
            try await until("the tab closes") { !window.tabs.contains { $0 === tab } }
            #expect(host.attachedSheet == nil)
        }
    }

    @Test func middleClickClosesATab() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let first = window.open(page("basic.html"), in: .newTab)
        try await loaded(first, "Basic")
        let second = window.open(page("notes.html"), in: .newTab)
        try await loaded(second, "Notes")
        try await Task.sleep(for: .milliseconds(500))
        let host = try #require(window.controller?.window)
        // Looks down the sidebar for the rows, instead of repeating the layout's numbers here.
        for y in stride(from: 100.0, to: 340, by: 10) where window.tabs.count == 2 {
            for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
                let plain = try #require(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: 100, y: host.frame.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                    windowNumber: host.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                let raw = try #require(plain.cgEvent)
                raw.setIntegerValueField(.mouseEventButtonNumber, value: 2)
                let event = try #require(NSEvent(cgEvent: raw))
                NSApp.postEvent(event, atStart: false)
            }
            try await Task.sleep(for: .milliseconds(120))
        }
        #expect(window.tabs.count == 1)
    }

    @Test func sheetsDoNotBlockQuitting() async throws {
        let window = try await newWindow()
        defer { close(window) }
        window.editingSpace = .init(space: nil)
        let host = try #require(window.controller?.window)
        try await until("the sheet opens") { host.attachedSheet?.preventsApplicationTerminationWhenModal == false }
        window.editingSpace = nil
        try await until("the sheet closes") { host.attachedSheet == nil }
    }

    @Test func appsOnOneSiteKeepTheirOwnIcons() async throws {
        let window = try await newWindow()
        defer { close(window) }
        for (name, title) in [("basic.html", "Basic"), ("mail.html", "Mail"), ("music.html", "Music")] {
            let tab = window.open(page(name), in: .newTab)
            try await loaded(tab, title)
            if name != "basic.html" { try await until("the icon of \(name) arrives") { browser.icons.cached(page(name)) != nil } }
        }
        try await until("each keeps its own") {
            let mail = await browser.icons.stored(page("mail.html"))?.tiffRepresentation
            let music = await browser.icons.stored(page("music.html"))?.tiffRepresentation
            return mail != nil && music != nil && mail != music
        }
    }

    @Test func closedWindowsComeBack() async throws {
        let window = try await newWindow()
        let tab = window.open(page("notes.html"), in: .newTab)
        try await loaded(tab, "Notes")
        close(window)
        #expect(browser.canReopenWindow)
        browser.reopenWindow()
        let back = try #require(browser.activeWindow)
        defer { close(back) }
        #expect(back !== window)
        #expect(back.tabs.map(\.url) == [page("notes.html")])
    }

    @Test func layoutsFitSmallWindows() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let tab = window.open(page("article.html"), in: .newTab)
        try await loaded(tab, "How glass learned to hold light")
        let host = try #require(window.controller?.window)
        host.setContentSize(NSSize(width: 620, height: 420))
        for section in LibrarySection.allCases {
            window.library = section
            try await Task.sleep(for: .milliseconds(120))
        }
        window.library = nil
        for layout in SharedSettings.Layout.allCases {
            for frame in SharedSettings.PageFrame.allCases {
                browser.settings.layout = layout
                browser.settings.pageFrame = frame
                try await Task.sleep(for: .milliseconds(150))
                let view = try #require(tab.webView)
                let shown = view.convert(view.bounds, to: nil)
                #expect(host.contentView!.frame.insetBy(dx: -1, dy: -1).contains(shown), "\(layout) \(frame)")
                #expect(shown.width > 250)
            }
        }
        browser.settings = SharedSettings()
    }

    @Test func opensInterfaceQuickly() async throws {
        let window = try await newWindow()
        defer { close(window) }
        let clock = ContinuousClock()
        let bar = clock.measure { window.showCommandBar(.newTab) }
        window.hideCommandBar()
        let open = clock.measure { _ = window.open(page("basic.html"), in: .newTab) }
        print("PERF command bar \(bar), new tab \(open)")
        #expect(bar < .milliseconds(100))
        #expect(open < .milliseconds(400))
    }
}

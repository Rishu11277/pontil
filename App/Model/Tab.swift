import AppKit
import Observation
import PontilCore
import UniformTypeIdentifiers
import WebKit

struct PageFailure: Equatable {
    enum Kind: Equatable { case offline, dropped, notFound, refused, timedOut, certificate, blocked, crashed, other }
    var kind: Kind
    var url: URL?
    var detail: String
}

struct ReaderArticle: Equatable {
    var title: String
    var byline: String
    var site: String
    var content: String
    var language: String
    var direction: String
    var minutes: Int
    var url: URL
}

/// One page. It keeps its place even while its web view is asleep.
@Observable
final class Tab: NSObject, Identifiable {
    let id: UUID
    private(set) var spaceID: UUID
    @ObservationIgnored weak var window: WindowModel?
    @ObservationIgnored var openerID: UUID?

    var pinID: UUID?
    /// The group it is in, which the window keeps.
    var groupID: UUID?
    private(set) var url: URL?
    var title: String
    var icon: NSImage?
    /// Views show `showsLoading` instead. Drawing the window again for every page would slow down the page itself.
    @ObservationIgnored private(set) var isLoading = false
    /// Whether a page takes long enough that it is worth showing.
    private(set) var showsLoading = false
    private(set) var progress = 0.0
    @ObservationIgnored private var loadingTask: Task<Void, Never>?
    private var hasEarlierPage = false
    private(set) var canGoForward = false
    /// Whether an encrypted page loaded something that isn't.
    private var hasExposedParts = false
    private(set) var isPlaying = false
    private(set) var isCapturing = false
    private(set) var pageColor: NSColor?
    var failure: PageFailure?
    var hoveredLink: URL?
    var isReadable = false { didSet { if isReadable, !oldValue { openReaderIfWanted() } } }
    private(set) var reader: ReaderArticle?
    /// How often each server was blocked on this page.
    private(set) var blocked: [String: Int] = [:]
    var blockedCount: Int { blocked.values.reduce(0, +) }
    @ObservationIgnored private var blockedURLs: Set<URL> = []
    /// Set while the person points at something to hide.
    private(set) var picking: Picking?
    /// Set while the person chooses what a screenshot should show.
    var capturing: Capturing?
    /// The translation of this page, offered or under way.
    var translation: PageTranslation?
    /// The site and language that the person last read in translation here.
    @ObservationIgnored var lastTranslation: (host: String, language: String)?
    /// Whether the page is the copy from the reading list. Its scripts stay off, because they have nobody to talk to.
    private(set) var isSavedCopy = false
    @ObservationIgnored private(set) var opensSavedCopy = false
    /// The rule for what was hidden last, so that it can be undone.
    private(set) var lastHidden: String?
    /// The extension to offer, on a store page whose own button Pontil could not take over.
    var storeOffer: StoreItem?
    var isMuted = false { didSet { applyMute() } }
    private(set) var zoom: CGFloat = 1
    /// Whether the assistant works here. The page then goes on while the person looks at another tab.
    @ObservationIgnored var isInUse = false { didSet { webView?.configuration.preferences.inactiveSchedulingPolicy = isInUse ? .none : .suspend } }
    /// The files that the assistant puts in when the page asks for some. Without any, the page gets none, and nobody has to close a window.
    final class Chooser {
        let files: [URL]
        var wasAsked = false
        init(files: [URL]) { self.files = files }
    }
    @ObservationIgnored var chooser: Chooser?

    private(set) var webView: PontilWebView?
    @ObservationIgnored var lastActive = Date.now
    @ObservationIgnored private var state: Data?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var audioObserver: KeyPathObserver?
    @ObservationIgnored private var crashes: [Date] = []
    @ObservationIgnored private var lastVisit: URL?
    @ObservationIgnored private lazy var coordinator = PageCoordinator(tab: self)
    /// The block lists this page has, by their generation. Zero means none.
    @ObservationIgnored private var appliedLists = 0
    @ObservationIgnored private var fixer: PageFixer?
    /// Whether a list says that the general hiding rules break this page.
    @ObservationIgnored private var showsGeneral = false
    @ObservationIgnored private var snippets: PageSnippets?
    @ObservationIgnored private var isExtensionPage = false
    /// The article whose reader the person closed, so it doesn't open by itself again.
    @ObservationIgnored private var closedReader: URL?
    @ObservationIgnored private var isDozing = false
    /// The page that opened this one could write into it, so it stays nameless until its own address has loaded.
    @ObservationIgnored private var hidesAddressUntilLoaded = false
    /// Fills in and saves passwords, cards and passkeys on this page.
    @ObservationIgnored private(set) lazy var vault = PageVault(tab: self)

    init(url: URL?, spaceID: UUID, window: WindowModel) {
        id = UUID()
        self.url = url
        self.spaceID = spaceID
        self.window = window
        title = ""
        super.init()
        loadIcon()
    }

    init(snapshot: TabSnapshot, window: WindowModel) {
        id = snapshot.id
        url = snapshot.url
        spaceID = snapshot.spaceID
        self.window = window
        title = snapshot.title
        pinID = snapshot.pinID
        groupID = snapshot.groupID
        state = snapshot.state
        super.init()
        loadIcon()
    }

    /// A page that another page opened. WebKit requires the view to use the configuration it hands over.
    init(adopting configuration: WKWebViewConfiguration, opener: Tab, window: WindowModel) {
        id = UUID()
        spaceID = opener.spaceID
        self.window = window
        title = ""
        super.init()
        configuration.userContentController = WebSetup.makeContentController()
        hidesAddressUntilLoaded = true
        attach(PontilWebView(frame: opener.webView?.frame ?? .zero, configuration: configuration))
    }

    /// A page that belongs to an extension, such as its settings.
    init(extensionPage page: URL, configuration: WKWebViewConfiguration, window: WindowModel) {
        id = UUID()
        spaceID = window.spaceID
        self.window = window
        title = ""
        super.init()
        isExtensionPage = true
        attach(PontilWebView(frame: .zero, configuration: configuration))
        webView?.load(URLRequest(url: page))
    }

    var snapshot: TabSnapshot {
        TabSnapshot(id: id, spaceID: spaceID, url: url, title: displayTitle, pinID: pinID, groupID: groupID, state: currentState)
    }

    private var currentState: Data? { (webView?.interactionState as? Data) ?? state }

    var isPrivate: Bool { window?.isPrivate == true }
    var isAsleep: Bool { webView == nil }
    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.displayHost ?? "New Tab"
    }
    var isBookmarked: Bool { Browser.shared.isBookmarked(url) }
    var host: String { url?.displayHost ?? "" }
    var isLocal: Bool { url?.scheme == "http" && (host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".localhost") || host.hasSuffix(".local")) }
    /// Whether others on the network could read or change this page.
    var isExposed: Bool {
        guard let url, url.isWeb, !isLocal, failure == nil else { return false }
        return url.scheme == "http" || PageCoordinator.hasAccepted(url.host()) || hasExposedParts
    }

    // MARK: Life cycle

    /// Called when the tab becomes visible.
    func activate() {
        lastActive = .now
        wake()
    }

    func wake() {
        guard webView == nil, let window else { return }
        let configuration = WebSetup.makeConfiguration(spaceID: spaceID, window: window)
        attach(PontilWebView(frame: .zero, configuration: configuration))
        updateBlocking(for: url)
        if let state {
            webView?.interactionState = state
            self.state = nil
            if webView?.url == nil, let url { load(url) }
        } else if let url {
            load(url)
        }
    }

    var canSleep: Bool { webView != nil && !isInUse && !isPlaying && !isCapturing && !isLoading && !vault.isBusy && url?.isWeb == true }

    /// Sleeps unless that would lose something, such as words typed into a form.
    func sleepIfSafe() async {
        guard canSleep, !isDozing else { return }
        isDozing = true
        defer { isDozing = false }
        guard await call("return pontil.hasTyped()") as? Bool != true, canSleep, window?.visibleTabs.contains(where: { $0 === self }) == false
        else { return }
        sleep()
    }

    func sleep() {
        guard let webView else { return }
        state = webView.interactionState as? Data
        detach()
    }

    func pause() { webView?.pauseAllMediaPlayback(completionHandler: nil) }

    func tearDown() {
        state = currentState
        webView?.closeAllMediaPresentations(completionHandler: nil)
        webView?.stopLoading()
        detach()
    }

    /// Moving to a Space with its own logins needs a new web view with that Space's cookies.
    func move(to space: Space) {
        let changesStore = space.isIsolated || Browser.shared.space(spaceID)?.isIsolated == true
        spaceID = space.id
        if changesStore {
            detach()
            state = nil
        }
    }

    private func attach(_ view: PontilWebView) {
        webView = view
        fixer = PageFixer(view.configuration.userContentController)
        // Extensions share one controller between their pages, and nobody's styles or scripts belong in there.
        if !isExtensionPage { snippets = PageSnippets(view.configuration.userContentController) }
        view.tab = self
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.allowsLinkPreview = true
        applyPreferences()
        applySnippets()
        applyZoom()
        view.pageZoom = zoom
        applyMute()
        observe(view)
        // WebKit starts out white, which flashes in dark mode. The page appears once it has something to show.
        view.alphaValue = 0
        reveal(view, after: .milliseconds(1_500))
    }

    private func reveal(_ view: PontilWebView?, after delay: Duration) {
        guard let view, view.alphaValue < 1 else { return }
        Task {
            try? await Task.sleep(for: delay)
            view.alphaValue = 1
        }
    }

    private func detach() {
        observers.forEach { $0.invalidate() }
        observers = []
        audioObserver = nil
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView?.tab = nil
        webView = nil
        loadingChanged(false)
        hasExposedParts = false
        isPlaying = false
        isCapturing = false
        appliedLists = 0
        fixer = nil
        snippets = nil
        picking = nil
        capturing = nil
        dismissTranslation()
        hoveredLink = nil
        reader = nil
        vault.end()
    }

    private func observe(_ view: WKWebView) {
        // WebKit reports these on the main thread. The checked closures below rely on that.
        func watch<Value>(_ path: KeyPath<WKWebView, Value>, _ update: @escaping @MainActor @Sendable (Tab, WKWebView) -> Void) {
            observers.append(
                view.observe(path, options: [.initial]) { [weak self] view, _ in
                    MainActor.assumeIsolated {
                        if let self, self.webView === view { update(self, view) }
                    }
                })
        }
        watch(\.url) { tab, view in tab.urlChanged(view.url) }
        watch(\.title) { tab, view in tab.titleChanged(view.title ?? "") }
        watch(\.isLoading) { tab, view in
            tab.loadingChanged(view.isLoading)
            tab.checkParts(view)
        }
        watch(\.estimatedProgress) { if $0.showsLoading { $0.progress = $1.estimatedProgress } }
        watch(\.canGoBack) { if $0.hasEarlierPage != $1.canGoBack { $0.hasEarlierPage = $1.canGoBack } }
        watch(\.canGoForward) { if $0.canGoForward != $1.canGoForward { $0.canGoForward = $1.canGoForward } }
        watch(\.hasOnlySecureContent) { $0.checkParts($1) }
        watch(\.themeColor) { $0.pageColor = $1.themeColor }
        watch(\.cameraCaptureState) { $0.isCapturing = $1.cameraCaptureState != .none || $1.microphoneCaptureState != .none }
        watch(\.microphoneCaptureState) { $0.isCapturing = $1.cameraCaptureState != .none || $1.microphoneCaptureState != .none }
        if view.responds(to: Selector(("_isPlayingAudio"))) {
            audioObserver = KeyPathObserver(view, "_isPlayingAudio") { [weak self, weak view] in
                self?.isPlaying = (view?.value(forKey: "_isPlayingAudio") as? Bool) ?? false
            }
        }
    }

    private func loadingChanged(_ new: Bool) {
        guard new != isLoading else { return }
        isLoading = new
        loadingTask?.cancel()
        loadingTask = nil
        guard new else {
            if showsLoading { showsLoading = false }
            return
        }
        loadingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self, isLoading else { return }
            progress = webView?.estimatedProgress ?? 0
            showsLoading = true
        }
    }

    /// While a page loads, WebKit doesn't know yet.
    private func checkParts(_ view: WKWebView) {
        guard !view.isLoading else { return }
        let isExposed = view.url?.scheme == "https" && !view.hasOnlySecureContent
        if hasExposedParts != isExposed { hasExposedParts = isExposed }
    }

    /// The address of the page on screen. WebKit's own `url` already names the next page while that is still loading.
    private var addressOnScreen: URL? {
        guard let webView, webView.responds(to: Selector(("_committedURL"))) else { return webView?.url }
        return webView.value(forKey: "_committedURL") as? URL
    }

    private func urlChanged(_ new: URL?) {
        // WebKit briefly reports nothing between pages. Keep showing the page we are leaving.
        guard let new, new != url || lastVisit == nil else { return }
        // A page can start loading a bank and never finish, so an address shows only once its page is really there.
        let onScreen = addressOnScreen
        guard onScreen == new || (onScreen == nil && !hidesAddressUntilLoaded) else { return }
        arrive(at: new)
    }

    private func arrive(at new: URL) {
        let changedSite = new.host() != url?.host()
        url = new
        if changedSite { loadIcon() }
        if webView?.isLoading == false { recordVisit() }
        Browser.shared.extensions.didChange(tab: self, [.URL])
        Browser.shared.scheduleSave()
    }

    private func titleChanged(_ new: String) {
        guard !new.isEmpty, new != title else { return }
        title = new
        if let url, url == lastVisit, !isPrivate { Browser.shared.updateTitle(new, for: url) }
        Browser.shared.extensions.didChange(tab: self, [.title])
        Browser.shared.scheduleSave()
    }

    // MARK: Events from the page

    func didStart() {
        // Setting a value draws everything that shows it again, even if it stays the same.
        if failure != nil { failure = nil }
        vault.pageStarted()
        if isReadable { isReadable = false }
    }

    func didCommit() {
        vault.pageChanged()
        if !blocked.isEmpty { blocked = [:] }
        if !blockedURLs.isEmpty { blockedURLs = [] }
        if picking != nil { picking = nil }
        if capturing != nil { capturing = nil }
        dismissTranslation()
        if isSavedCopy != opensSavedCopy { isSavedCopy = opensSavedCopy }
        opensSavedCopy = false
        fixer?.didOpenPage()
        if reader != nil { reader = nil }
        if let new = webView?.url { arrive(at: new) }
        if url != closedReader { closedReader = nil }
        allowPopUps(on: url)
        applyZoom()
        reveal(webView, after: .milliseconds(60))
    }

    func didFinish() {
        // A page without a title must not keep the last one's.
        if webView?.title?.isEmpty == true { title = "" }
        recordVisit()
        Browser.shared.extensions.didChange(tab: self, [.loading])
        vault.pageFinished()
        keepCopyIfSaved()
    }

    func didFail(_ new: PageFailure) {
        opensSavedCopy = false
        failure = new
        if new.kind == .offline { Task { await openSavedCopy(isAutomatic: true) } }
        guard let address = new.url, address != url else { return }
        url = address
        loadIcon()
    }

    func didBlock(_ url: URL) {
        // WebKit asks for many files twice: once as it looks ahead, and once when the page gets there.
        if blockedURLs.count < 5_000, !blockedURLs.insert(url).inserted { return }
        blocked[url.displayHost, default: 0] += 1
        Browser.shared.blocker.didBlock(on: url.displayHost, isPrivate: isPrivate)
    }

    func didCrash() {
        crashes = crashes.filter { $0.timeIntervalSinceNow > -30 } + [.now]
        if crashes.count < 3 {
            webView?.reload()
        } else {
            failure = PageFailure(kind: .crashed, url: url, detail: "This page keeps stopping.")
        }
    }

    private func recordVisit() {
        guard let url, url.isWeb, !isPrivate, url != lastVisit, failure == nil else { return }
        lastVisit = url
        Browser.shared.recordVisit(url, title: title)
    }

    // MARK: Reading list

    func toggleSaved() {
        guard let url, url.isWeb else { return }
        if let page = Browser.shared.savedPage(url) {
            Browser.shared.remove(page)
            window?.show(.init(symbol: "book", text: "Removed from the reading list"))
        } else {
            Browser.shared.saveForLater(url: url, title: displayTitle)
            window?.show(.init(symbol: "book.fill", text: "Added to the reading list"))
            keepCopyIfSaved()
        }
    }

    /// Makes the copy for reading offline, now or when a page that another Mac saved is opened here.
    private func keepCopyIfSaved() {
        guard !isPrivate, !isSavedCopy, failure == nil, !isLoading, let webView, let page = Browser.shared.savedPage(url), !Browser.shared.copies.ids.contains(page.id) else { return }
        Task {
            _ = await call("await pontil.loadPictures()")
            guard self.webView === webView, SavedPage.key(page.url) == url.map(SavedPage.key) else { return }
            await Browser.shared.copies.keep(webView, as: page.id)
        }
    }

    /// Shows the copy of this page from the reading list.
    @discardableResult
    func openSavedCopy(isAutomatic: Bool = false) async -> Bool {
        guard let page = Browser.shared.savedPage(failure?.url ?? url), let data = await Browser.shared.copies.read(page.id), !isAutomatic || failure?.kind == .offline else { return false }
        if webView == nil { wake() }
        guard let webView else { return false }
        failure = nil
        opensSavedCopy = true
        url = page.url
        webView.load(data, mimeType: "application/x-webarchive", characterEncodingName: "utf-8", baseURL: page.url)
        window?.show(.init(symbol: "book.fill", text: isAutomatic ? "You're offline. This is your saved copy." : "This is your saved copy"))
        return true
    }

    // MARK: Icon

    private func loadIcon() {
        guard let url, url.isWeb else {
            icon = nil
            return
        }
        icon = Browser.shared.icons.cached(url)
        if icon == nil, !isPrivate {
            Task {
                if let stored = await Browser.shared.icons.stored(url), self.url?.displayHost == url.displayHost { icon = stored }
            }
        }
    }

    func offerIcons(_ candidates: [URL]) {
        guard let url, url.isWeb else { return }
        let host = url.displayHost, isPrivate = isPrivate
        Task {
            let found = await Browser.shared.icons.fetch(candidates, for: url, remember: !isPrivate)
            if let found, self.url?.displayHost == host, icon !== found { icon = found }
        }
    }

    // MARK: Navigation

    func load(_ new: URL) {
        failure = nil
        reader = nil
        url = new
        loadIcon()
        guard webView != nil else {
            state = nil
            // Waking loads the address.
            return wake()
        }
        updateBlocking(for: new)
        if new.isFileURL {
            webView?.loadFileURL(new, allowingReadAccessTo: new.deletingLastPathComponent())
        } else {
            webView?.load(URLRequest(url: new))
        }
    }

    func reload(fromOrigin: Bool = false) {
        if failure != nil, let url { return load(failure?.url ?? url) }
        if webView == nil { return wake() }
        if webView?.url == nil, let url { return load(url) }
        _ = fromOrigin ? webView?.reloadFromOrigin() : webView?.reload()
    }

    func stop() { webView?.stopLoading() }

    /// When a page fails to load, the one before it is still there behind the message.
    private var isPageBehindFailure: Bool { failure != nil && failure?.kind != .crashed && addressOnScreen != nil }
    var canGoBack: Bool { isPageBehindFailure || hasEarlierPage }

    func goBack() {
        if isPageBehindFailure, let address = addressOnScreen {
            failure = nil
            return arrive(at: address)
        }
        failure = nil
        webView?.goBack()
    }
    func goForward() {
        failure = nil
        webView?.goForward()
    }

    // MARK: Zoom

    private static let steps: [CGFloat] = [0.5, 0.67, 0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2, 2.5, 3, 4]
    func zoomIn() { setZoom(Self.steps.first { $0 > zoom + 0.01 } ?? zoom) }
    func zoomOut() { setZoom(Self.steps.last { $0 < zoom - 0.01 } ?? zoom) }

    /// Remembers the size for the whole site, except in private windows.
    func setZoom(_ new: CGFloat) {
        zoom = min(max(new, 0.3), 5)
        webView?.pageZoom = zoom
        guard !isPrivate, !host.isEmpty else { return }
        Browser.shared.settings.zoomBySite[host] = Double(zoom) == Browser.shared.settings.defaultZoom ? nil : Double(zoom)
    }

    /// Uses the size chosen for this site, here or on another Mac.
    func applyZoom() {
        guard !isPrivate || webView?.pageZoom == 1 else { return }
        let settings = Browser.shared.settings
        let new = CGFloat((isPrivate ? nil : settings.zoomBySite[host]) ?? settings.defaultZoom)
        if zoom != new { zoom = new }
        if let webView, webView.pageZoom != zoom { webView.pageZoom = zoom }
    }

    /// Brings an open page in line with the settings that WebKit can change on the fly.
    func applyPreferences() {
        guard let webView else { return }
        let settings = Browser.shared.settings
        webView.allowsBackForwardNavigationGestures = settings.swipeNavigates
        webView.allowsMagnification = settings.pinchZooms
        webView.isInspectable = settings.allowsInspector
        let preferences = webView.configuration.preferences
        if isInUse { preferences.inactiveSchedulingPolicy = .none }
        preferences.minimumFontSize = CGFloat(settings.minimumFontSize)
        preferences.tabFocusesLinks = settings.tabKeyFocusesLinks
        preferences.shouldPrintBackgrounds = settings.printsBackgrounds
        preferences.isFraudulentWebsiteWarningEnabled = settings.warnsAboutFraud
        allowPopUps(on: url)
    }

    // MARK: This site

    /// Changes something for this site only. Most of it takes effect as a page loads, so the page loads again.
    func changeSite(reloads: Bool = true, _ change: (inout SiteSettings) -> Void) {
        guard !isPrivate, let url, url.isWeb else { return }
        var settings = Browser.shared.settings
        settings.changeSite(url.displayHost, change)
        Browser.shared.settings = settings
        if reloads { reload() }
    }

    func resetSite() {
        guard !isPrivate, let url, url.isWeb else { return }
        var settings = Browser.shared.settings
        settings.resetSite(url.displayHost)
        Browser.shared.settings = settings
        reload()
    }

    /// Whether pages may open windows without a click. WebKit keeps this for the whole view, so it follows the site.
    func allowPopUps(on address: URL?) {
        let settings = Browser.shared.settings, allows = settings.site(for: address).allowsPopUps ?? settings.allowsPopUps
        guard let preferences = webView?.configuration.preferences, preferences.javaScriptCanOpenWindowsAutomatically != allows else { return }
        preferences.javaScriptCanOpenWindowsAutomatically = allows
    }

    /// Brings this tab in line with the person's own styles and scripts. Styles also change on the page that is open.
    func applySnippets() {
        guard let webView, let snippets else { return }
        let address = addressOnScreen, changes = snippets.update(Browser.shared.snippets, on: address)
        guard !changes.isEmpty, address?.isWeb == true else { return }
        let source = PageSnippets.source(for: changes)
        Task { _ = try? await webView.evaluateJavaScript(source, in: nil, contentWorld: WebSetup.world) }
    }

    // MARK: Blocking

    var isBlockingAllowed: Bool {
        guard let host = url?.displayHost else { return true }
        return !Browser.shared.settings.allowedSites.contains(host)
    }

    func isBlocking(on url: URL?) -> Bool { Browser.shared.blocker.blocks(on: url?.displayHost ?? "") }

    /// Adds or removes the block lists, depending on the page about to load.
    func updateBlocking(for destination: URL? = nil) {
        guard let controller = webView?.configuration.userContentController else { return }
        let blocker = Browser.shared.blocker
        let wanted = isBlocking(on: destination ?? url) ? blocker.generation : 0
        guard wanted != appliedLists else { return }
        controller.removeAllContentRuleLists()
        if wanted > 0 { blocker.apply(to: controller) } else { fixer?.removeAll() }
        appliedLists = wanted
        // New rules also reach the page that is already open.
        if wanted > 0, destination == nil, let address = addressOnScreen, address.isWeb { Task { await installFixes(for: address, top: nil, isNewPage: false) } }
    }

    /// Prepares the page or frame at `address`. A frame can also need rules that belong to the page around it.
    func installFixes(for address: URL, top: URL?, isNewPage: Bool = true) async {
        guard let host = address.host(), let fixer else { return }
        let fixes = await Browser.shared.blocker.fixes(for: address, inside: top)
        if top == nil {
            if isNewPage { fixer.willOpenPage() }
            showsGeneral = fixes.showsGeneral
            if showsGeneral { fixer.removeGeneral(host) } else { await hideGeneral(on: host, inside: host, isFrame: false) }
        }
        fixer.install(fixes, for: host)
    }

    private func hideGeneral(on host: String, inside top: String, isFrame: Bool) async {
        guard let fixer, !fixer.isComplete(on: host, isFrame: isFrame) else { return }
        fixer.complete(await Browser.shared.blocker.general(for: host, inside: top), on: host, isFrame: isFrame)
    }

    /// Hides what the block lists say about the classes and ids that a page or frame uses.
    func hideKnown(among names: [String], isFrame: Bool, on host: String) {
        guard !host.isEmpty, !showsGeneral, appliedLists > 0, let fixer, let top = (addressOnScreen ?? url)?.host() else { return }
        let new = fixer.unknown(names, on: host)
        Task {
            if !new.isEmpty { fixer.hide(await Browser.shared.blocker.hidden(among: new, on: host, inside: top), on: host) }
            await hideGeneral(on: host, inside: top, isFrame: isFrame)
        }
    }

    func toggleBlockingForSite() {
        guard let host = url?.displayHost else { return }
        var sites = Browser.shared.settings.allowedSites
        if sites.remove(host) == nil { sites.insert(host) }
        Browser.shared.settings.allowedSites = sites
        reload()
    }

    /// Opens the address that a link really leads to, or the same one without its tracking codes.
    func loadInstead(_ address: URL, of request: URLRequest) {
        var clean = request
        clean.url = address
        webView?.load(clean)
    }

    // MARK: Hiding by hand

    struct Picking: Equatable {
        /// Nothing until the person has clicked something.
        var selector: String?
        /// How many things on the page look the same.
        var count = 1
        var coversAll = false
        var isSmallest = true
        var isLargest = true
    }

    /// The person's own rules that hide something on this site.
    var ownRulesHere: [String] {
        guard !host.isEmpty else { return [] }
        return Browser.shared.settings.ownFilters.split(whereSeparator: \.isNewline).map(String.init).filter { $0.hasPrefix(host + "##") }
    }

    /// Tells a page of a store what its button should say.
    func showStore(_ state: String, for item: StoreItem) {
        Task { _ = try? await webView?.callAsyncJavaScript("pontil.showStore(state, id)", arguments: ["state": state, "id": item.name], in: nil, contentWorld: WebSetup.world) }
    }

    func startPicking() {
        guard let webView, url?.isWeb == true else { return }
        reader = nil
        picking = Picking()
        webView.window?.makeFirstResponder(webView)
        Task { _ = try? await webView.evaluateJavaScript(WebSetup.resource("Picker") + "\n;0", in: nil, contentWorld: WebSetup.world) }
    }

    func stopPicking() {
        picking = nil
        Task { _ = await call("pontilPicker.stop()") }
    }

    func pickSize(_ step: Int) { Task { _ = await call("pontilPicker.move(step)", ["step": step]) } }

    func pickAll(_ all: Bool) {
        picking?.coversAll = all
        Task { _ = await call("pontilPicker.matchAll(all)", ["all": all]) }
    }

    func picked(_ body: [String: Any]) {
        guard var current = picking else { return }
        if body["isDone"] as? Bool == true { return picking = nil }
        if body["isAccepted"] as? Bool == true { return hidePicked() }
        current.selector = body["selector"] as? String
        current.count = body["count"] as? Int ?? 1
        current.isSmallest = body["isSmallest"] as? Bool ?? true
        current.isLargest = body["isLargest"] as? Bool ?? true
        if current.count < 2 { current.coversAll = false }
        picking = current
    }

    func hidePicked() {
        guard let selector = picking?.selector, !host.isEmpty else { return }
        let rule = "\(host)##\(selector)"
        Browser.shared.settings.ownFilters = OwnRules.adding(rule, to: Browser.shared.settings.ownFilters)
        lastHidden = rule
        stopPicking()
        window?.show(.init(symbol: "eye.slash", text: "Hidden on \(host)"))
    }

    /// Takes back the last thing that was hidden in this tab.
    func undoHiding() {
        guard let rule = lastHidden else { return }
        lastHidden = nil
        let text = Browser.shared.settings.ownFilters
        Browser.shared.settings.ownFilters = OwnRules.removing(OwnRules.read(text).filter { $0.text == rule }, from: text)
    }

    func showHiddenAgain() {
        let mine = Set(ownRulesHere)
        let lines = Browser.shared.settings.ownFilters.split(separator: "\n", omittingEmptySubsequences: false).filter { !mine.contains(String($0)) }
        Browser.shared.settings.ownFilters = lines.joined(separator: "\n")
    }

    // MARK: Page tools

    func call(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard let webView else { return nil }
        return try? await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: WebSetup.world)
    }

    /// Opens an article by itself where the person asked for that.
    private func openReaderIfWanted() {
        guard isReadable, reader == nil, let url, url != closedReader, Browser.shared.settings.site(for: url).opensReader == true else { return }
        toggleReader(isAutomatic: true)
    }

    func toggleReader(isAutomatic: Bool = false) {
        if reader != nil {
            reader = nil
            closedReader = url
            return
        }
        Task {
            guard let url, let webView else { return }
            _ = try? await webView.evaluateJavaScript(WebSetup.readability + "\n;0", in: nil, contentWorld: WebSetup.world)
            guard let result = await call("return pontil.article()") as? [String: Any], let content = result["content"] as? String,
                self.url == url
            else {
                if !isAutomatic { window?.show(.init(symbol: "doc.plaintext", text: "This page has no article to read")) }
                return
            }
            reader = ReaderArticle(
                title: result["title"] as? String ?? title, byline: result["byline"] as? String ?? "",
                site: result["site"] as? String ?? host, content: content, language: result["language"] as? String ?? "",
                direction: result["direction"] as? String ?? "", minutes: max(1, (result["words"] as? Int ?? 0) / 230), url: url)
        }
    }

    func togglePictureInPicture() {
        Task {
            if await call("return await pontil.pictureInPicture()") as? Bool != true {
                window?.show(.init(symbol: "pip", text: "There's no video on this page"))
            }
        }
    }

    func text(limit: Int) async -> String { await call("return pontil.text(limit)", ["limit": limit]) as? String ?? "" }
    func selectedText() async -> String { await call("return pontil.selection()") as? String ?? "" }

    func fill(_ username: String, _ password: String, in frame: WKFrameInfo?) async -> Bool {
        guard let webView else { return false }
        let result = try? await webView.callAsyncJavaScript(
            "return pontil.fill(username, password)", arguments: ["username": username, "password": password], in: frame,
            contentWorld: WebSetup.world)
        return result as? Bool ?? false
    }

    func find(_ text: String, backwards: Bool) async -> Bool {
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        return (try? await webView?.find(text, configuration: configuration))?.matchFound ?? false
    }

    /// Which match is selected, and how many there are.
    func countMatches(_ text: String) async -> (Int, Int) {
        guard let found = await call("return pontil.matches(words)", ["words": text]) as? [Int], found.count == 2 else { return (0, 0) }
        return (found[0], found[1])
    }

    func clearFind() { Task { _ = await call("getSelection()?.removeAllRanges()") } }

    func printPage() {
        guard let webView, let host = webView.window else { return }
        let info = NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.isVerticallyCentered = false
        let operation = webView.printOperation(with: info)
        operation.jobTitle = displayTitle
        // WebKit lays pages out inside this frame. Left empty, it prints blank paper.
        operation.view?.frame = webView.bounds
        operation.runModal(for: host, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func exportPDF() {
        guard let webView, let host = webView.window else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = displayTitle.replacing("/", with: "-").replacing(":", with: "-")
        Task {
            guard await panel.beginSheetModal(for: host) == .OK, let destination = panel.url else { return }
            do {
                try await webView.pdf(configuration: WKPDFConfiguration()).write(to: destination, options: .atomic)
                window?.show(.init(symbol: "checkmark", text: "PDF saved"))
            } catch {
                window?.show(.init(symbol: "exclamationmark.triangle", text: "The PDF could not be saved"))
            }
        }
    }

    // MARK: WebKit extras
    // These use WebKit methods that Safari relies on but Apple does not document. Each one is checked before use,
    // so a future macOS without them loses the feature and nothing else.

    /// Whether the page can close right away. If not, its coordinator asks it and closes the tab once that is settled.
    func closesQuietly() -> Bool {
        guard let webView, failure == nil else { return true }
        return coordinator.closesQuietly(webView)
    }

    private func applyMute() {
        let selector = Selector(("_setPageMuted:"))
        guard let webView, webView.responds(to: selector), let method = webView.method(for: selector) else { return }
        typealias SetMuted = @convention(c) (AnyObject, Selector, UInt) -> Void
        unsafeBitCast(method, to: SetMuted.self)(webView, selector, isMuted ? 1 : 0)
    }

    func showInspector() {
        guard let webView, webView.responds(to: Selector(("_inspector"))), let inspector = webView.value(forKey: "_inspector") as? NSObject,
            inspector.responds(to: Selector(("show")))
        else { return }
        inspector.perform(Selector(("show")))
    }
}

/// Watches a key that has no Swift key path.
final class KeyPathObserver: NSObject {
    private weak var target: NSObject?
    private let key: String
    private let changed: () -> Void

    init(_ target: NSObject, _ key: String, changed: @escaping () -> Void) {
        self.target = target
        self.key = key
        self.changed = changed
        super.init()
        target.addObserver(self, forKeyPath: key, options: [.initial], context: nil)
    }

    isolated deinit { target?.removeObserver(self, forKeyPath: key) }

    override nonisolated func observeValue(
        forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        MainActor.assumeIsolated { changed() }
    }
}

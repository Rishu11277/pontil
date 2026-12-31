import AppKit
import Observation
import PontilCore
import UniformTypeIdentifiers
import WebKit

struct PageFailure: Equatable {
    enum Kind: Equatable { case offline, notFound, refused, timedOut, certificate, crashed, other }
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
    private(set) var url: URL?
    var title: String
    var icon: NSImage?
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private var hasEarlierPage = false
    private(set) var canGoForward = false
    private(set) var isSecure = false
    private(set) var isPlaying = false
    private(set) var isCapturing = false
    private(set) var pageColor: NSColor?
    var failure: PageFailure?
    var hoveredLink: URL?
    var isReadable = false
    private(set) var reader: ReaderArticle?
    private(set) var blockedCount = 0
    var offeredLogin: LoginOffer?
    var isMuted = false { didSet { applyMute() } }
    private(set) var zoom: CGFloat = 1

    private(set) var webView: PontilWebView?
    @ObservationIgnored var lastActive = Date.now
    @ObservationIgnored private var state: Data?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var audioObserver: KeyPathObserver?
    @ObservationIgnored private var crashes: [Date] = []
    @ObservationIgnored private var lastVisit: URL?
    @ObservationIgnored private lazy var coordinator = PageCoordinator(tab: self)
    @ObservationIgnored private var isBlockingApplied = false
    @ObservationIgnored private var isDozing = false
    /// The page that opened this one could write into it, so it stays nameless until its own address has loaded.
    @ObservationIgnored private var hidesAddressUntilLoaded = false
    /// A sign-in waiting to see whether the page accepted it.
    @ObservationIgnored var pendingLogin: PendingLogin?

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
        attach(PontilWebView(frame: .zero, configuration: configuration))
        webView?.load(URLRequest(url: page))
    }

    var snapshot: TabSnapshot {
        TabSnapshot(id: id, spaceID: spaceID, url: url, title: displayTitle, pinID: pinID, state: currentState)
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
        return url.scheme == "http" || PageCoordinator.hasAccepted(url.host()) || (!isSecure && !isLoading && webView != nil)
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

    var canSleep: Bool { webView != nil && !isPlaying && !isCapturing && !isLoading && pendingLogin == nil && url?.isWeb == true }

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
        view.tab = self
        view.navigationDelegate = coordinator
        view.uiDelegate = coordinator
        view.allowsLinkPreview = true
        applyPreferences()
        applyZoom()
        view.pageZoom = zoom
        applyMute()
        observe(view)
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
        isLoading = false
        isPlaying = false
        isCapturing = false
        isBlockingApplied = false
        hoveredLink = nil
        reader = nil
        offeredLogin = nil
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
        watch(\.isLoading) { $0.isLoading = $1.isLoading }
        watch(\.estimatedProgress) { $0.progress = $1.estimatedProgress }
        watch(\.canGoBack) { $0.hasEarlierPage = $1.canGoBack }
        watch(\.canGoForward) { $0.canGoForward = $1.canGoForward }
        watch(\.hasOnlySecureContent) { $0.isSecure = $1.hasOnlySecureContent }
        watch(\.themeColor) { $0.pageColor = $1.themeColor }
        watch(\.cameraCaptureState) { $0.isCapturing = $1.cameraCaptureState != .none || $1.microphoneCaptureState != .none }
        watch(\.microphoneCaptureState) { $0.isCapturing = $1.cameraCaptureState != .none || $1.microphoneCaptureState != .none }
        if view.responds(to: Selector(("_isPlayingAudio"))) {
            audioObserver = KeyPathObserver(view, "_isPlayingAudio") { [weak self, weak view] in
                self?.isPlaying = (view?.value(forKey: "_isPlayingAudio") as? Bool) ?? false
            }
        }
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
        failure = nil
        offeredLogin = nil
        isReadable = false
    }

    func didCommit() {
        blockedCount = 0
        reader = nil
        if let new = webView?.url { arrive(at: new) }
        applyZoom()
    }

    func didFinish() {
        // A page without a title must not keep the last one's.
        if webView?.title?.isEmpty == true { title = "" }
        recordVisit()
        Browser.shared.extensions.didChange(tab: self, [.loading])
        if let pendingLogin {
            self.pendingLogin = nil
            Task { offeredLogin = await Browser.shared.passwords.offerToSave(pendingLogin) }
        }
    }

    func didFail(_ new: PageFailure) {
        failure = new
        guard let address = new.url, address != url else { return }
        url = address
        loadIcon()
    }

    func didBlock() { blockedCount += 1 }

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

    // MARK: Icon

    private func loadIcon() {
        guard let url, url.isWeb else {
            icon = nil
            return
        }
        icon = Browser.shared.icons.cached(url.displayHost)
        if icon == nil, !isPrivate {
            let host = url.displayHost
            Task {
                if let stored = await Browser.shared.icons.stored(host), self.url?.displayHost == host { icon = stored }
            }
        }
    }

    func offerIcons(_ candidates: [URL]) {
        guard let url, url.isWeb else { return }
        let host = url.displayHost, isPrivate = isPrivate
        Task {
            let found = await Browser.shared.icons.fetch(candidates, for: url, remember: !isPrivate)
            if let found, self.url?.displayHost == host { icon = found }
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
        zoom = CGFloat((isPrivate ? nil : settings.zoomBySite[host]) ?? settings.defaultZoom)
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
        preferences.minimumFontSize = CGFloat(settings.minimumFontSize)
        preferences.tabFocusesLinks = settings.tabKeyFocusesLinks
        preferences.shouldPrintBackgrounds = settings.printsBackgrounds
        preferences.isFraudulentWebsiteWarningEnabled = settings.warnsAboutFraud
        preferences.javaScriptCanOpenWindowsAutomatically = settings.allowsPopUps
    }

    // MARK: Blocking

    var isBlockingAllowed: Bool {
        guard let host = url?.displayHost else { return true }
        return !Browser.shared.settings.allowedSites.contains(host)
    }

    /// Adds or removes the block lists, depending on the page about to load.
    func updateBlocking(for destination: URL? = nil) {
        guard let controller = webView?.configuration.userContentController else { return }
        let blocker = Browser.shared.blocker
        let host = (destination ?? url)?.displayHost ?? ""
        let shouldBlock = blocker.isEnabled && !Browser.shared.settings.allowedSites.contains(host)
        guard shouldBlock != isBlockingApplied || blocker.needsRefresh(controller) else { return }
        controller.removeAllContentRuleLists()
        if shouldBlock { blocker.apply(to: controller) }
        isBlockingApplied = shouldBlock
    }

    func toggleBlockingForSite() {
        guard let host = url?.displayHost else { return }
        var sites = Browser.shared.settings.allowedSites
        if sites.remove(host) == nil { sites.insert(host) }
        Browser.shared.settings.allowedSites = sites
        reload()
    }

    // MARK: Page tools

    private func call(_ body: String, _ arguments: [String: Any] = [:]) async -> Any? {
        guard let webView else { return nil }
        return try? await webView.callAsyncJavaScript(body, arguments: arguments, in: nil, contentWorld: WebSetup.world)
    }

    func toggleReader() {
        if reader != nil {
            reader = nil
            return
        }
        Task {
            guard let url, let webView else { return }
            _ = try? await webView.evaluateJavaScript(WebSetup.readability + "\n;0", in: nil, contentWorld: WebSetup.world)
            guard let result = await call("return pontil.article()") as? [String: Any], let content = result["content"] as? String,
                self.url == url
            else {
                window?.show(.init(symbol: "doc.plaintext", text: "This page has no article to read"))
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
                window?.show(.init(symbol: "pip", text: "No video to pop out"))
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

    /// Whether the page can close right away. A page with unsaved work asks first, then WebKit calls `webViewDidClose`.
    func closesQuietly() -> Bool {
        let selector = Selector(("_tryClose"))
        guard let webView, failure == nil, webView.responds(to: selector), let method = webView.method(for: selector) else { return true }
        typealias TryClose = @convention(c) (AnyObject, Selector) -> Bool
        return unsafeBitCast(method, to: TryClose.self)(webView, selector)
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

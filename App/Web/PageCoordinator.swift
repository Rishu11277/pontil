import AppKit
import PontilCore
import WebKit

/// Answers WebKit's questions about one tab: where it may go, what to download and which dialogs to show.
final class PageCoordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
    private unowned let tab: Tab
    /// Hosts whose broken certificate the person chose to accept, until Pontil quits.
    private static var acceptedCertificates: [String: Data] = [:]
    private static var rejectedCertificates: [String: Data] = [:]

    init(tab: Tab) { self.tab = tab }

    static func hasAccepted(_ host: String?) -> Bool { host.map { acceptedCertificates[$0] != nil } ?? false }
    static func canAccept(_ host: String) -> Bool { rejectedCertificates[host] != nil }
    static func acceptCertificate(for host: String) {
        if let certificate = rejectedCertificates[host] { acceptedCertificates[host] = certificate }
    }

    // MARK: Navigation

    func webView(
        _ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        Opening.mark("first page asks")
        await Browser.shared.prepared()
        guard let url = action.request.url, let window = tab.window else { return (.cancel, preferences) }
        if action.shouldPerformDownload { return (.download, preferences) }
        if tab.opensSavedCopy || tab.isSavedCopy && action.targetFrame?.isMainFrame == false {
            // Everything in the copy is on this Mac already.
            preferences.allowsContentJavaScript = false
            return (.allow, preferences)
        }
        let settings = Browser.shared.settings
        // A frame follows the page around it.
        let isFrame = action.targetFrame?.isMainFrame == false, site = settings.site(for: isFrame ? webView.url : url)
        preferences.allowsContentJavaScript = site.runsJavaScript ?? settings.runsJavaScript
        preferences.apply(site, to: webView)
        if !isFrame, action.targetFrame != nil { tab.allowPopUps(on: url) }
        preferences.preferredHTTPSNavigationPolicy = switch settings.httpsMode {
        case .prefer: .automaticFallbackToHTTP
        case .strict: .errorOnFailure
        case .off: .keepAsRequested
        }

        let scheme = url.scheme?.lowercased() ?? ""
        let internalSchemes: Set<String> = ["http", "https", "about", "blob", "data", "file", "javascript", "webkit-extension", "chrome-extension"]
        guard internalSchemes.contains(scheme) else {
            // Only a real click, or the page itself, may ask to open another app. Frames may not.
            if action.sourceFrame.isMainFrame || action.navigationType == .linkActivated { await openExternally(url) }
            return (.cancel, preferences)
        }
        if scheme == "file", tab.url?.isFileURL != true, action.navigationType != .other { return (.cancel, preferences) }

        if action.navigationType == .linkActivated {
            let keys = action.modifierFlags
            let isMiddle = action.buttonNumber == 2 || action.buttonNumber == 4
            if keys.contains(.command) || isMiddle {
                window.open(url, in: keys.contains(.shift) != settings.opensLinksInFront ? .newTab : .background, after: tab)
                return (.cancel, preferences)
            }
            if keys.contains(.shift), settings.shiftClickPeeks {
                window.open(url, in: .peek)
                return (.cancel, preferences)
            }
            if keys.contains(.option) { return (.download, preferences) }
        }
        guard let target = action.targetFrame, scheme == "http" || scheme == "https" else { return (.allow, preferences) }
        if target.isMainFrame {
            tab.updateBlocking(for: url)
            guard tab.isBlocking(on: url) else { return (.allow, preferences) }
            // Going back, or loading a page again, repeats what the person has already seen.
            let isNew = action.navigationType != .backForward && action.navigationType != .reload && action.navigationType != .formResubmitted
            if isNew, action.request.httpMethod ?? "GET" == "GET", !Self.acceptedStops.contains(url.host() ?? "") {
                switch await Browser.shared.blocker.verdict(for: url) {
                case .open: break
                case .stop:
                    tab.didFail(PageFailure(kind: .blocked, url: url, detail: ""))
                    return (.cancel, preferences)
                case .openInstead(let address):
                    // Some sites add their code again. After one try they get their way.
                    if settings.cleansLinks, lastCleaned?.url != address || -(lastCleaned?.date.timeIntervalSinceNow ?? -60) > 10 {
                        lastCleaned = (address, .now)
                        tab.loadInstead(address, of: action.request)
                        return (.cancel, preferences)
                    }
                }
            }
            await tab.installFixes(for: url, top: nil)
        } else if tab.isBlocking(on: tab.url) {
            await tab.installFixes(for: url, top: webView.url)
        }
        return (.allow, preferences)
    }

    /// Sites on a list of harmful ones that the person chose to visit anyway, until Pontil quits.
    private static var acceptedStops: Set<String> = []
    static func acceptStop(for host: String) { acceptedStops.insert(host) }
    private var lastCleaned: (url: URL, date: Date)?

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if let http = response.response as? HTTPURLResponse,
            http.value(forHTTPHeaderField: "Content-Disposition")?.lowercased().hasPrefix("attachment") == true
        {
            return .download
        }
        return response.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        Browser.shared.downloads.track(download, from: tab)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        Browser.shared.downloads.track(download, from: tab)
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) { tab.didStart() }
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        dialogCount = 0
        isSilenced = false
        tab.didCommit()
        Opening.mark("first page arrives")
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tab.didFinish()
        Opening.mark("first page is done")
    }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { tab.didCrash() }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        let error = error as NSError
        // Not failures: the person stopped the page, went elsewhere, or the link became a download.
        if error.domain == NSURLErrorDomain, error.code == NSURLErrorCancelled { return }
        if error.domain == "WebKitErrorDomain", [102, 204].contains(error.code) { return }
        let failing = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? tab.url
        let kind: PageFailure.Kind = switch error.code {
        case NSURLErrorNotConnectedToInternet, NSURLErrorDataNotAllowed: .offline
        case NSURLErrorNetworkConnectionLost: .dropped
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: .notFound
        case NSURLErrorCannotConnectToHost: .refused
        case NSURLErrorTimedOut: .timedOut
        case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateHasUnknownRoot,
            NSURLErrorServerCertificateNotYetValid: .certificate
        default: .other
        }
        tab.didFail(PageFailure(kind: kind, url: failing, detail: error.localizedDescription))
    }

    func webView(
        _ webView: WKWebView, respondTo challenge: URLAuthenticationChallenge
    ) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        switch space.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = space.serverTrust else { return (.performDefaultHandling, nil) }
            let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first.map { SecCertificateCopyData($0) as Data }
            if let leaf, Self.acceptedCertificates[space.host] == leaf { return (.useCredential, URLCredential(trust: trust)) }
            Self.rejectedCertificates[space.host] = leaf
            return (.performDefaultHandling, nil)
        case NSURLAuthenticationMethodHTTPBasic, NSURLAuthenticationMethodHTTPDigest, NSURLAuthenticationMethodNTLM:
            guard let credential = await askForSignIn(space, isRetry: challenge.previousFailureCount > 0) else {
                return (.cancelAuthenticationChallenge, nil)
            }
            return (.useCredential, credential)
        default:
            return (.performDefaultHandling, nil)
        }
    }

    private func askForSignIn(_ space: URLProtectionSpace, isRetry: Bool) async -> URLCredential? {
        let alert = NSAlert()
        alert.messageText = "\(space.host) asks for a username and password."
        alert.informativeText = isRetry ? "That sign-in was not accepted. Try again."
            : space.receivesCredentialSecurely ? "Your sign-in is sent encrypted." : "This connection is not encrypted. Others on the network could read your sign-in."
        let user = NSTextField(frame: NSRect(x: 0, y: 32, width: 260, height: 24))
        user.placeholderString = "Username"
        let password = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        password.placeholderString = "Password"
        user.nextKeyView = password
        let fields = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 56))
        fields.subviews = [user, password]
        alert.accessoryView = fields
        alert.window.initialFirstResponder = user
        alert.addButton(withTitle: "Sign In")
        alert.addButton(withTitle: "Cancel")
        guard await present(alert) == .alertFirstButtonReturn else { return nil }
        return URLCredential(user: user.stringValue, password: password.stringValue, persistence: .forSession)
    }

    private func openExternally(_ url: URL) async {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            tab.window?.show(.init(symbol: "questionmark.app", text: "No app opens \(url.scheme ?? "this") links"))
            return
        }
        let name = FileManager.default.displayName(atPath: app.path(percentEncoded: false)).replacing(".app", with: "")
        let alert = NSAlert()
        alert.messageText = "Open this link in \(name)?"
        alert.informativeText = "\(tab.host) wants to open another app."
        alert.icon = NSWorkspace.shared.icon(forFile: app.path(percentEncoded: false))
        alert.addButton(withTitle: "Open \(name)")
        alert.addButton(withTitle: "Cancel")
        if await present(alert) == .alertFirstButtonReturn { NSWorkspace.shared.open(url) }
    }

    // MARK: Windows

    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard let window = tab.window else { return nil }
        let new = Tab(adopting: configuration, opener: tab, window: window)
        // A small window with a set size is usually a sign-in or a payment, so it floats over its page.
        if windowFeatures.width != nil, windowFeatures.height != nil, action.modifierFlags.isDisjoint(with: .command) {
            window.show(peek: new)
        } else {
            window.insert(new, after: tab, target: action.modifierFlags.contains(.command) ? .background : .newTab)
        }
        return new.webView
    }

    // MARK: Closing

    // WebKit can ask a page whether it may close, but it gives up after a twentieth of a second, and again that long after
    // the person answers. Then it reports the page as closed, whatever was said. On a busy Mac that would throw away
    // unsaved work, so Pontil keeps track of the answer itself and ignores WebKit's report while a question is open.
    private enum Closing { case no, waiting, asking, staying }
    private var closing = Closing.no
    private var closeAttempt = 0

    func closesQuietly(_ webView: WKWebView) -> Bool {
        guard closing == .no || closing == .staying else { return false }
        let selector = Selector(("_tryClose"))
        guard webView.responds(to: selector), let method = webView.method(for: selector) else { return true }
        typealias TryClose = @convention(c) (AnyObject, Selector) -> Bool
        if unsafeBitCast(method, to: TryClose.self)(webView, selector) { return true }

        closing = .waiting
        closeAttempt += 1
        let attempt = closeAttempt
        // The page handles messages in order. Once it answers this one without having objected, it agrees.
        Task { [weak self, weak webView] in
            _ = try? await webView?.callAsyncJavaScript("return true", in: nil, contentWorld: WebSetup.world)
            self?.closeUnlessAsking(attempt)
        }
        // A page that is stuck does not get to keep its tab.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.closeUnlessAsking(attempt)
        }
        return false
    }

    private func closeUnlessAsking(_ attempt: Int) {
        if closing == .waiting, closeAttempt == attempt { closeTab() }
    }

    private func closeTab() {
        guard let window = tab.window else { return }
        window.peek === tab ? window.closePeek() : window.close(tab, isAgreed: true)
    }

    private func answered(leaves: Bool) {
        if leaves { return closeTab() }
        closing = .staying
        let attempt = closeAttempt
        Task { [weak self] in
            // WebKit's late report can only arrive when the main thread is free, so this waits for that twice.
            for _ in 0..<2 { try? await Task.sleep(for: .milliseconds(500)) }
            if let self, closing == .staying, closeAttempt == attempt { closing = .no }
        }
    }

    /// The page closed itself, unless this is WebKit's report on a question that Pontil is handling.
    func webViewDidClose(_ webView: WKWebView) {
        if closing == .no { closeTab() }
    }

    // MARK: Dialogs

    private func present(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        guard let host = tab.webView?.window else { return await MainActor.run { alert.runModal() } }
        return await alert.beginSheetModal(for: host)
    }

    /// Some pages trap people with one message after another. From the second on, there is a way to stop them.
    private var dialogCount = 0
    private var isSilenced = false

    private func ask(_ alert: NSAlert) async -> NSApplication.ModalResponse {
        if isSilenced { return .cancel }
        dialogCount += 1
        if dialogCount > 1 {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't show more messages from this page"
        }
        let answer = await present(alert)
        if alert.suppressionButton?.state == .on { isSilenced = true }
        return answer
    }

    private func dialog(_ message: String, _ frame: WKFrameInfo) -> NSAlert {
        let host = frame.securityOrigin.host
        let alert = NSAlert()
        alert.messageText = host.isEmpty ? "This page says:" : "\(host) says:"
        // Pages have used endless text to push buttons off screen.
        alert.informativeText = String(message.prefix(2_000))
        alert.icon = tab.icon ?? NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
        return alert
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(dialog(message, frame))
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        let alert = dialog(message, frame)
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return await ask(alert) == .alertFirstButtonReturn
    }

    func webView(
        _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        let alert = dialog(prompt, frame)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = defaultText ?? ""
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        return await ask(alert) == .alertFirstButtonReturn ? field.stringValue : nil
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        if let chooser = tab.chooser {
            chooser.wasAsked = true
            return chooser.files.isEmpty ? nil : parameters.allowsMultipleSelection ? chooser.files : Array(chooser.files.prefix(1))
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let host = webView.window else { return nil }
        return await panel.beginSheetModal(for: host) == .OK ? panel.urls : nil
    }

    func webView(
        _ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .prompt
    }

    // MARK: WebKit extras (see the note in Tab)

    /// The page has unsaved work and is about to go away.
    @objc(_webView:runBeforeUnloadConfirmPanelWithMessage:initiatedByFrame:completionHandler:)
    func confirmLeaving(_ webView: WKWebView, message: String, frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        if let window = tab.window, window.tab(tab.id) != nil { window.select(tab) }
        let isClosing = closing == .waiting, host = tab.host
        if isClosing { closing = .asking }
        Task { [tab] in
            // Gives a tab that was in the background time to appear, so the question sits on its page.
            await Task.yield()
            let alert = NSAlert()
            alert.messageText = "Leave this page?"
            alert.informativeText = "Changes you made on \(host) may not be saved."
            alert.addButton(withTitle: "Leave")
            alert.addButton(withTitle: "Stay")
            let leaves = await present(alert) == .alertFirstButtonReturn
            completionHandler(leaves)
            if isClosing { answered(leaves: leaves) }
            // Keeps the tab in memory until its question has been answered.
            _ = tab
        }
    }

    @objc(_webView:contentRuleListWithIdentifier:performedAction:forURL:)
    func contentRule(_ webView: WKWebView, identifier: String, action: NSObject, url: URL) {
        if action.responds(to: Selector(("blockedLoad"))), action.value(forKey: "blockedLoad") as? Bool == true { tab.didBlock(url) }
    }

    @objc(_webView:requestGeolocationPermissionForOrigin:initiatedByFrame:decisionHandler:)
    func geolocation(
        _ webView: WKWebView, origin: WKSecurityOrigin, frame: WKFrameInfo, decisionHandler: @escaping (WKPermissionDecision) -> Void
    ) {
        Task {
            let alert = NSAlert()
            alert.messageText = "Share your location with \(origin.host)?"
            alert.informativeText = "The site can use it until you close this page."
            alert.icon = NSImage(systemSymbolName: "location.fill", accessibilityDescription: nil)
            alert.addButton(withTitle: "Don't Share")
            alert.addButton(withTitle: "Share")
            decisionHandler(await present(alert) == .alertSecondButtonReturn ? .grant : .deny)
        }
    }
}

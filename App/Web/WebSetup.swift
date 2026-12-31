import AppKit
import PontilCore
import WebKit

/// Builds web views that behave like a full browser.
enum WebSetup {
    /// Pontil's scripts run apart from the page's own, so pages cannot read or interfere with them.
    static let world = WKContentWorld.world(name: "Pontil")
    static let readability = resource("Readability")
    static let agentScript = resource("Agent")
    private static let bridge = ScriptBridge()
    private static let pageScript = WKUserScript(
        source: resource("Page"), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)

    static func resource(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
            let text = try? String(contentsOf: url, encoding: .utf8)
        else { fatalError("\(name).js is missing from the app") }
        return text
    }

    /// Sites decide what to serve by this. Pontil runs Safari's engine, so it says so.
    static let agent: String = {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "Version/\(version.majorVersion).\(version.minorVersion) Safari/605.1.15"
    }()

    static func makeContentController() -> WKUserContentController {
        let controller = WKUserContentController()
        controller.addUserScript(pageScript)
        controller.add(bridge, contentWorld: world, name: "pontil")
        return controller
    }

    static func store(for spaceID: UUID, window: WindowModel) -> WKWebsiteDataStore {
        if window.isPrivate { return window.privateStore }
        if Browser.shared.space(spaceID)?.isIsolated == true { return WKWebsiteDataStore(forIdentifier: spaceID) }
        return .default()
    }

    static func makeConfiguration(spaceID: UUID, window: WindowModel) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store(for: spaceID, window: window)
        configuration.userContentController = makeContentController()
        configuration.applicationNameForUserAgent = agent
        configuration.upgradeKnownHostsToHTTPS = true
        configuration.allowsAirPlayForMediaPlayback = true
        let settings = Browser.shared.settings
        configuration.allowsInlinePredictions = settings.predictsText
        configuration.writingToolsBehavior = .complete
        configuration.mediaTypesRequiringUserActionForPlayback = switch settings.autoplay {
        case .all: []
        case .silent: .audio
        case .never: .all
        }
        if !window.isPrivate { configuration.webExtensionController = Browser.shared.extensions.controller }

        let preferences = configuration.preferences
        preferences.isElementFullscreenEnabled = true
        preferences.inactiveSchedulingPolicy = .suspend
        if preferences.responds(to: Selector(("_setAllowsPictureInPictureMediaPlayback:"))) {
            preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        return configuration
    }
}

/// Receives messages from Page.js and hands them to the right tab.
private final class ScriptBridge: NSObject, WKScriptMessageHandler {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let tab = (message.webView as? PontilWebView)?.tab, let body = message.body as? [String: Any],
            let type = body["type"] as? String
        else { return }
        let frame = message.frameInfo
        switch type {
        case "hover":
            tab.hoveredLink = (body["url"] as? String).flatMap { $0.isEmpty ? nil : URL(string: $0) }
        case "page" where frame.isMainFrame:
            tab.isReadable = body["isReadable"] as? Bool ?? false
            tab.offerIcons((body["icons"] as? [String] ?? []).compactMap { URL(string: $0) })
        case "blocked-file":
            guard let name = body["name"] as? String, let id = body["id"] as? String, let view = message.webView else { return }
            Task {
                _ = try? await view.evaluateJavaScript(PageFixer.standIn(name) + "\n;0", in: frame, contentWorld: .page)
                _ = try? await view.callAsyncJavaScript("pontil.fileAnswered(id)", arguments: ["id": id], in: frame, contentWorld: WebSetup.world)
            }
        case "store" where frame.isMainFrame:
            // The address decides which extension this is, never the page.
            guard let item = StoreItem(page: tab.url), item.name == body["id"] as? String, !tab.isPrivate else { return }
            let isAdded = Browser.shared.extensions.installed(from: item) != nil
            switch body["event"] as? String {
            case "button":
                tab.storeOffer = nil
                tab.showStore(isAdded ? "added" : "add", for: item)
            case "no-button": tab.storeOffer = item
            case "click" where isAdded: SettingsWindow.show(.extensions)
            case "click": tab.window?.addFromStore(item)
            default: break
            }
        case "pick" where frame.isMainFrame:
            tab.picked(body)
        case "login-focus":
            guard let site = LoginSite(frame, page: tab.url) else { return }
            let isNew = body["isNew"] as? Bool ?? false
            Task { tab.offeredLogin = await Browser.shared.passwords.offerToFill(site, frame: frame, isNew: isNew) }
        case "login-blur":
            // Clicking the offer itself moves focus away first, so give the click time to land.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if case .fill = tab.offeredLogin?.kind { tab.offeredLogin = nil }
                if case .suggest = tab.offeredLogin?.kind { tab.offeredLogin = nil }
            }
        case "login-submit":
            guard !tab.isPrivate, let site = LoginSite(frame, page: tab.url), let password = body["password"] as? String,
                !password.isEmpty
            else { return }
            let login = PendingLogin(site: site, username: body["username"] as? String ?? "", password: password)
            tab.pendingLogin = login
            // Many sites sign in without loading a new page, so do not wait for one forever.
            Task {
                try? await Task.sleep(for: .seconds(3))
                guard let pending = tab.pendingLogin, pending.id == login.id, !tab.isLoading else { return }
                tab.pendingLogin = nil
                tab.offeredLogin = await Browser.shared.passwords.offerToSave(pending)
            }
        default: break
        }
    }
}

/// The web view, with a browser's context menu and mouse buttons.
final class PontilWebView: WKWebView {
    weak var tab: Tab?

    override func otherMouseDown(with event: NSEvent) {
        switch event.buttonNumber {
        case 3: tab?.goBack()
        case 4: tab?.goForward()
        default: super.otherMouseDown(with: event)
        }
    }

    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        super.willOpenMenu(menu, with: event)
        guard let tab, let window = tab.window else { return }
        let link = tab.hoveredLink
        func find(_ name: String) -> NSMenuItem? { menu.items.first { $0.identifier?.rawValue == "WKMenuItemIdentifier\(name)" } }

        find("OpenLinkInNewWindow")?.title = "Open Link in New Tab"
        find("OpenImageInNewWindow")?.title = "Open Image in New Tab"
        find("OpenMediaInNewWindow")?.title = "Open Video in New Tab"
        find("OpenFrameInNewWindow")?.title = "Open Frame in New Tab"

        if let item = find("OpenLinkInNewWindow"), let link {
            let index = menu.index(of: item)
            menu.insertItem(MenuAction.item("Open Link in Split") { window.open(link, in: .split, after: tab) }, at: index + 1)
            menu.insertItem(MenuAction.item("Peek at Link") { window.open(link, in: .peek) }, at: index + 2)
            menu.insertItem(MenuAction.item("Open Link in Private Window") { Browser.shared.openWindow(isPrivate: true).open(link, in: .newTab) }, at: index + 3)
        }
        if let item = find("SearchWeb") {
            // The stock item always leaves for Safari. Search here instead, with the chosen engine.
            let index = menu.index(of: item)
            menu.removeItem(item)
            let engine = Browser.shared.settings.searchEngine
            menu.insertItem(MenuAction.item(engine == .custom ? "Search the Web" : "Search with \(engine.name)") {
                Task {
                    let text = await tab.selectedText()
                    if !text.isEmpty { window.open(Browser.shared.settings.searchURL(for: text), in: .newTab, after: tab) }
                }
            }, at: index)
        }
        let additions = Browser.shared.extensions.menuItems(for: tab)
        if !additions.isEmpty {
            menu.addItem(.separator())
            additions.forEach(menu.addItem)
        }
    }
}

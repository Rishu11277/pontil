import PontilCore
import WebKit

/// Searches and reads pages out of sight, so that the assistant can answer without opening a tab. It uses the same engine
/// and ad blocking as a tab, but leaves out pictures, fonts and video, which only cost time.
enum QuietWeb {
    struct Link: Sendable {
        var title: String
        /// Often the search engine's own redirect. `site` is where it leads.
        var url: URL
        var site: String
        var text: String
        var source: Assistant.Source { .init(url: url, site: site) }
    }

    struct Results: Sendable {
        var address: URL
        var links: [Link]
        var text: String
        /// Whether a page tried to talk to the assistant. Those words are already gone from `text`.
        var isSuspicious: Bool

        /// The results an answer most likely comes from.
        func best(for answer: String) -> [Assistant.Source] {
            let ranked = links.enumerated().map { (index: $0.offset, source: $0.element.source, score: Passages.shared(answer, "\($0.element.title) \($0.element.text)")) }
            return ranked.filter { $0.score > 1 }.sorted { $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score }.prefix(3).map(\.source)
        }
    }

    /// Looks something up with the person's own search engine.
    static func search(_ words: String, in window: WindowModel) async -> Results? {
        let address = Browser.shared.settings.searchURL(for: words)
        let page = await QuietPage(address, store: WebSetup.store(for: window.spaceID, window: window))
        var answer: Answer?
        await page.load(address, seconds: 9) {
            guard let latest = await page.run("results(12, 24000)", as: Answer.self) else { return false }
            answer = latest
            return latest.isReady && latest.links.count > 2
        }
        guard let answer, !answer.links.isEmpty else { return nil }
        let text = await AgentRules.cleanedPage(answer.text)
        var isSuspicious = text.isSuspicious
        let links = answer.links.compactMap { link -> Link? in
            let title = AgentRules.cleaned(link.title), detail = AgentRules.cleaned(link.text)
            if title.isSuspicious || detail.isSuspicious { isSuspicious = true }
            guard !title.isSuspicious, let url = URL(string: link.url), url.isWeb else { return nil }
            return Link(title: title.text, url: url, site: link.site, text: detail.text)
        }
        return Results(address: address, links: links, text: text.text, isSuspicious: isSuspicious)
    }

    /// Reads several pages at the same time. Sites don't get the person's cookies, so they see a stranger.
    static func read(_ links: [Link]) async -> [(source: Assistant.Source, text: String)] {
        let store = WKWebsiteDataStore.nonPersistent()
        let jobs = links.map { link in Task { await read(link, store: store) } }
        return await withTaskCancellationHandler {
            var result: [(source: Assistant.Source, text: String)] = []
            for job in jobs {
                if let page = await job.value { result.append(page) }
            }
            return result
        } onCancel: {
            for job in jobs { job.cancel() }
        }
    }

    private static func read(_ link: Link, store: WKWebsiteDataStore) async -> (source: Assistant.Source, text: String)? {
        let page = await QuietPage(link.url, store: store)
        var text = ""
        await page.load(link.url, seconds: 7) {
            guard let latest = await page.run("text(120000)", as: Text.self) else { return false }
            text = latest.text
            return latest.isReady && text.count > 700
        }
        guard text.count > 80 else { return nil }
        return (.init(url: page.address ?? link.url, site: link.site), await AgentRules.cleanedPage(text).text)
    }

    private struct Answer: Decodable {
        struct Entry: Decodable { var title: String, url: String, site: String, text: String }
        var links: [Entry]
        var text: String
        var isReady: Bool
    }

    private struct Text: Decodable {
        var text: String
        var isReady: Bool
    }
}

/// A page without a window.
private final class QuietPage: NSObject, WKNavigationDelegate {
    private let view: WKWebView
    private var isShown = false
    private var isBroken = false
    /// Where it ended up, after any redirect.
    var address: URL? { view.url }

    init(_ address: URL, store: WKWebsiteDataStore) async {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        configuration.applicationNameForUserAgent = WebSetup.agent
        configuration.upgradeKnownHostsToHTTPS = true
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        configuration.preferences.inactiveSchedulingPolicy = .none
        let blocker = Browser.shared.blocker
        if blocker.blocks(on: address.displayHost) { blocker.apply(to: configuration.userContentController) }
        if let list = await Self.wordsOnly() { configuration.userContentController.add(list) }
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 1_100, height: 1_800), configuration: configuration)
        super.init()
        view.navigationDelegate = self
    }

    /// Leaves out everything that isn't words. Made once.
    private static var light: WKContentRuleList?
    private static let rules = #"[{"trigger":{"url-filter":".*","resource-type":["image","media","font","ping"]},"action":{"type":"block"}}]"#

    private static func wordsOnly() async -> WKContentRuleList? {
        if let light { return light }
        light = await withCheckedContinuation { done in
            WKContentRuleListStore.default().compileContentRuleList(forIdentifier: "Pontil.quiet", encodedContentRuleList: rules) { list, _ in done.resume(returning: list) }
        }
        return light
    }

    /// Loads an address and asks again and again whether there is enough, instead of waiting for every last script.
    func load(_ address: URL, seconds: Double, until isEnough: () async -> Bool) async {
        view.load(URLRequest(url: address, timeoutInterval: seconds))
        let deadline = ContinuousClock.now + .seconds(seconds)
        while ContinuousClock.now < deadline, !isBroken, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(80))
            if isShown, await isEnough() { break }
        }
        view.stopLoading()
    }

    func run<Value: Decodable>(_ call: String, as type: Value.Type) async -> Value? {
        let answer = try? await view.callAsyncJavaScript("\(WebSetup.agentScript)\nreturn pontilAgent.\(call);", arguments: [:], in: nil, contentWorld: WebSetup.world)
        guard let answer, JSONSerialization.isValidJSONObject(answer), let data = try? JSONSerialization.data(withJSONObject: answer) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.isWeb == true || action.targetFrame?.isMainFrame == false ? .allow : .cancel
    }

    /// Nothing is ever downloaded from here.
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard response.isForMainFrame else { return response.canShowMIMEType ? .allow : .cancel }
        let isText = response.response.mimeType.map { $0.hasPrefix("text/") || $0.hasSuffix("xhtml+xml") } ?? false
        if !isText { isBroken = true }
        return isText ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) { isShown = true }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) { isBroken = true }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { isBroken = true }
}

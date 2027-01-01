import PontilCore
import WebKit

/// Puts the person's own styles and scripts into one tab's pages.
///
/// Every piece checks the host by itself, so all of them can stay in place while the tab goes from site to site.
final class PageSnippets {
    private struct Installed {
        var snippet: Snippet
        var script: WKUserScript
    }

    /// A style sheet that changed. Without any text it has to go.
    struct StyleChange {
        var id: UUID
        var css: String?
    }

    private static let styles = WebSetup.resource("Snippets")
    private unowned let controller: WKUserContentController
    private var installed: [UUID: Installed] = [:]

    init(_ controller: WKUserContentController) { self.controller = controller }

    /// Installs what is switched on for the next pages. Returns what the page that is already open at `address` needs.
    func update(_ all: [Snippet], on address: URL?) -> [StyleChange] {
        let wanted = all.filter { $0.isOn && !$0.code.isEmpty && !$0.hosts.isEmpty }
        let ids = Set(wanted.map(\.id)), canRemove = controller.responds(to: Self.removal)
        var changes: [StyleChange] = []
        for (id, old) in installed where !ids.contains(id) {
            if old.snippet.kind == .css { changes.append(StyleChange(id: id, css: nil)) }
            remove(id)
        }
        for snippet in wanted where installed[snippet.id]?.snippet != snippet {
            let wasStyle = installed[snippet.id]?.snippet.kind == .css
            if wasStyle || snippet.kind == .css {
                changes.append(StyleChange(id: snippet.id, css: snippet.kind == .css && snippet.matches(address) ? snippet.code : nil))
            }
            // Should WebKit ever stop removing single scripts, a changed one waits for the next tab instead of running twice.
            if installed[snippet.id] != nil, !canRemove { continue }
            remove(snippet.id)
            let script = Self.script(for: snippet)
            controller.addUserScript(script)
            installed[snippet.id] = Installed(snippet: snippet, script: script)
        }
        return changes
    }

    private static let removal = Selector(("_removeUserScript:"))

    private func remove(_ id: UUID) {
        guard controller.responds(to: Self.removal), let old = installed.removeValue(forKey: id) else { return }
        controller.perform(Self.removal, with: old.script)
    }

    private static func script(for snippet: Snippet) -> WKUserScript {
        switch snippet.kind {
        case .css:
            // Styles come after the page's own, so they win where both say something, and they reach frames of the same site too.
            let source = guarded("\(styles)\npontilStyle(\(text(snippet.id.uuidString)), \(text(snippet.code)));", snippet.hosts)
            return WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: WebSetup.world)
        case .js:
            // Scripts run in the page itself, because changing what the page does is what they are for.
            return WKUserScript(source: guarded(snippet.code, snippet.hosts), injectionTime: .atDocumentEnd, forMainFrameOnly: true, in: .page)
        }
    }

    /// The same check as `Snippet.matches`, made by the page. Only websites count, never the pages of extensions.
    private static func guarded(_ source: String, _ hosts: [String]) -> String {
        let list = (try? JSONEncoder().encode(hosts)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return """
            (() => {
            if (!/^https?:$/.test(location.protocol) || !\(list).some((host) => host === "*" || location.hostname === host || location.hostname.endsWith("." + host))) return;
            \(source)
            })();
            """
    }

    /// Brings an open page in line without loading it again.
    static func source(for changes: [StyleChange]) -> String {
        let calls = changes.map { "pontilStyle(\(text($0.id.uuidString)), \($0.css.map(text) ?? "null"));" }
        return "\(styles)\n\(calls.joined(separator: "\n"))\n;0"
    }

    private static func text(_ value: String) -> String { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"" }
}

extension SiteSettings.Agent {
    var name: String {
        switch self {
        case .chrome: "Chrome"
        case .firefox: "Firefox"
        case .edge: "Edge"
        case .iPhone: "iPhone"
        }
    }

    /// What the browser calls itself. The numbers should follow the real browsers with every release of Pontil.
    var text: String {
        let chrome = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/159.0.0.0 Safari/537.36"
        switch self {
        case .chrome: return chrome
        case .firefox: return "Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:162.0) Gecko/20100101 Firefox/162.0"
        case .edge: return "\(chrome) Edg/159.0.0.0"
        case .iPhone:
            let version = ProcessInfo.processInfo.operatingSystemVersion
            return "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/\(version.majorVersion).\(version.minorVersion) Mobile/15E148 Safari/604.1"
        }
    }
}

extension WKWebpagePreferences {
    /// Applies what the person changed for a site to the page that is about to load. WebKit takes two of these in ways that
    /// Apple does not document, so each is checked first.
    func apply(_ site: SiteSettings, to webView: WKWebView) {
        if let autoplay = site.autoplay, responds(to: Selector(("_setAutoplayPolicy:"))) {
            let policy = switch autoplay {
            case .all: 1
            case .silent: 2
            case .never: 3
            }
            setValue(policy, forKey: "autoplayPolicy")
        }
        if responds(to: Selector(("_setCustomUserAgent:"))) {
            if let agent = site.agent { setValue(agent.text, forKey: "customUserAgent") }
        } else if (webView.customUserAgent ?? "") != (site.agent?.text ?? "") {
            // The documented way belongs to the whole view, and the page being asked for may still get the last name.
            webView.customUserAgent = site.agent?.text
        }
    }
}

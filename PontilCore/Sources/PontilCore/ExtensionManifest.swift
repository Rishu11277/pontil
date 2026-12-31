import Foundation

/// What an extension's manifest asks for, compared with what Apple's web engine can do.
public struct ExtensionManifest: Sendable, Equatable {
    public var name = ""
    public var version = ""
    /// Permissions and features that WebKit does not have, by the name Chrome gives them.
    public private(set) var missing: [String] = []
    /// Set when the package is not something a browser other than Chrome can run at all.
    public private(set) var refusal: String?

    /// Everything WebKit has an interface for, or that needs none.
    private static let supported: Set<String> = [
        "activeTab", "alarms", "clipboardRead", "clipboardWrite", "contextMenus", "cookies", "declarativeNetRequest", "declarativeNetRequestFeedback",
        "declarativeNetRequestWithHostAccess", "favicon", "geolocation", "menus", "nativeMessaging", "scripting", "storage", "tabs",
        "unlimitedStorage", "webNavigation", "webRequest", "background",
    ]

    /// What to call the missing parts in a sentence that starts with “It can't use”.
    private static let names: [String: String] = [
        "bookmarks": "your bookmarks", "browserSettings": "browser settings", "browsingData": "clearing browsing data", "contentSettings": "site settings", "contextualIdentities": "container tabs", "debugger": "the page debugger",
        "declarativeContent": "page rules for its button", "desktopCapture": "screen recording", "devtools": "developer tools panels",
        "downloads": "downloads", "enterprise": "company settings", "fontSettings": "font settings", "history": "your history", "identity": "sign-in with Google",
        "idle": "knowing when you're away", "management": "other extensions", "newtab": "the new tab page", "notifications": "notifications", "offscreen": "hidden helper pages",
        "omnibox": "address bar shortcuts", "pageCapture": "saving whole pages", "power": "keeping the screen on", "privacy": "browser privacy settings",
        "proxy": "proxy settings", "search": "your search engine", "sessions": "closed tabs", "sidePanel": "the side panel", "sidebarAction": "the sidebar", "system": "computer details",
        "tabCapture": "tab recording", "tabGroups": "tab groups", "tabHide": "hidden tabs", "theme": "the browser's look", "topSites": "your most visited sites", "tts": "reading aloud", "ttsEngine": "reading aloud",
        "userScripts": "user scripts", "webRequestBlocking": "stopping requests as they happen", "webAuthenticationProxy": "passkey forwarding",
    ]

    public init?(_ data: Data) {
        // Chrome allows comments in this file.
        guard let manifest = try? JSONSerialization.jsonObject(with: data, options: .json5Allowed) as? [String: Any] else { return nil }
        self.init(manifest)
    }

    public init(_ manifest: [String: Any]) {
        name = manifest["name"] as? String ?? ""
        version = manifest["version"] as? String ?? ""
        if manifest["theme"] != nil { refusal = "This is a theme, not an extension. Pontil has its own looks in Settings › Appearance." }
        if manifest["app"] != nil { refusal = "This is an old Chrome app, not an extension. Only ChromeOS can still run it." }
        var found: Set<String> = []
        for permission in manifest["permissions"] as? [Any] ?? [] {
            // Some permissions carry details, as in {"fileSystem": ["write"]}.
            guard let name = permission as? String ?? (permission as? [String: Any])?.keys.first else { continue }
            guard !name.contains("://"), !name.hasPrefix("<"), !name.contains("*") else { continue }
            let area = String(name.prefix { $0 != "." })
            if !Self.supported.contains(area) { found.insert(area) }
        }
        if manifest["devtools_page"] != nil { found.insert("devtools") }
        if manifest["side_panel"] != nil { found.insert("sidePanel") }
        if manifest["sidebar_action"] != nil { found.insert("sidebarAction") }
        if manifest["omnibox"] != nil { found.insert("omnibox") }
        if (manifest["chrome_url_overrides"] as? [String: Any])?["newtab"] != nil { found.insert("newtab") }
        missing = found.sorted()
    }

    /// The missing parts in plain words, each of them once.
    public var missingNames: [String] {
        var seen: Set<String> = []
        return missing.compactMap { Self.names[$0] ?? $0 }.filter { seen.insert($0).inserted }
    }

    /// One sentence for the person, or nothing when all is well.
    public var warning: String? {
        guard !missing.isEmpty else { return nil }
        return "It can't use \(missingNames.formatted(.list(type: .or).locale(Locale(identifier: "en_US")))) here, because Apple's web engine has no such feature for extensions. The rest should work."
    }
}

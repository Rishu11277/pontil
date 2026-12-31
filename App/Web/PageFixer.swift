import PontilCore
import WebKit

/// Puts the ad blocker's fixes into one tab's pages: styles that hide, scripts that repair.
///
/// Every piece is tied to its host, so the fixes for the next page can go in while the last one is still on screen.
final class PageFixer {
    private struct Installed {
        var fixes: SiteFixes
        var scripts: [WKUserScript]
        var styles: NSObject?
    }

    private static let shield = WebSetup.resource("Shield")
    private static let hider = WebSetup.resource("Hider")
    private unowned let controller: WKUserContentController
    private var installed: [String: Installed] = [:]
    /// Hosts that belong to the page before this one.
    private var leftovers: Set<String> = []

    init(_ controller: WKUserContentController) { self.controller = controller }

    /// The main page is about to change. What it no longer needs goes once the new one is there.
    func willOpenPage() { leftovers = Set(installed.keys) }

    func didOpenPage() {
        for host in leftovers { remove(host) }
        leftovers = []
    }

    func removeAll() {
        for host in Array(installed.keys) { remove(host) }
        leftovers = []
    }

    func install(_ fixes: SiteFixes, for host: String) {
        leftovers.remove(host)
        guard installed[host]?.fixes != fixes else { return }
        remove(host)
        guard !fixes.isEmpty else { return }
        var scripts: [WKUserScript] = []
        if !fixes.calls.isEmpty { scripts.append(script(Self.shield, "pontilShield", fixes.calls, host, in: .page)) }
        if !fixes.smart.isEmpty { scripts.append(script(Self.hider, "pontilHide", fixes.smart, host, in: WebSetup.world)) }
        scripts.forEach(controller.addUserScript)
        let styles = fixes.styles.isEmpty ? nil : UserStyles.add(fixes.styles, host: host, to: controller)
        if !fixes.styles.isEmpty, styles == nil {
            // Without WebKit's own way to add styles, a script does it.
            let source = "const sheet = new CSSStyleSheet(); sheet.replaceSync(\(Self.text(fixes.styles))); document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];"
            let fallback = WKUserScript(source: guarded(source, host), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: WebSetup.world)
            controller.addUserScript(fallback)
            scripts.append(fallback)
        }
        installed[host] = Installed(fixes: fixes, scripts: scripts, styles: styles)
    }

    private func remove(_ host: String) {
        guard let old = installed.removeValue(forKey: host) else { return }
        let selector = Selector(("_removeUserScript:"))
        if controller.responds(to: selector) { for script in old.scripts { controller.perform(selector, with: script) } }
        if let styles = old.styles { UserStyles.remove(styles, from: controller) }
    }

    private func guarded(_ source: String, _ host: String) -> String { "(() => { if (location.hostname !== \(Self.text(host))) return;\n\(source)\n})();" }

    private func script(_ source: String, _ function: String, _ arguments: some Encodable, _ host: String, in world: WKContentWorld) -> WKUserScript {
        let data = (try? JSONEncoder().encode(arguments)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
        return WKUserScript(source: guarded("\(source)\n\(function)(\(data));", host), injectionTime: .atDocumentStart, forMainFrameOnly: false, in: world)
    }

    private static func text(_ value: String) -> String { (try? JSONEncoder().encode(value)).map { String(decoding: $0, as: UTF8.self) } ?? "\"\"" }

    /// Answers for a file that was blocked, so a page that waits for it can go on.
    static func standIn(_ name: String) -> String { "(() => {\n\(shield)\npontilShield([[\"pontil-stand-in\", \(text(name))]]);\n})();" }
}

/// Styles that rank above a page's own and that the page cannot see. Safari hides ads this way too, but Apple does not
/// document it, so each step is checked first.
private enum UserStyles {
    private typealias Make = @convention(c) (Unmanaged<AnyObject>, Selector, NSString, AnyObject?, Bool, NSArray, NSArray, NSURL?, Int, WKContentWorld) -> Unmanaged<AnyObject>?

    static func add(_ source: String, host: String, to controller: WKUserContentController) -> NSObject? {
        let make = Selector(("initWithSource:forWKWebView:forMainFrameOnly:includeMatchPatternStrings:excludeMatchPatternStrings:baseURL:level:contentWorld:"))
        let add = Selector(("_addUserStyleSheet:"))
        guard let type = NSClassFromString("_WKUserStyleSheet") as? NSObject.Type, controller.responds(to: add), type.instancesRespond(to: make),
            let method = class_getMethodImplementation(type, make), let empty = type.perform(NSSelectorFromString("alloc"))
        else { return nil }
        let pattern = host.contains(":") ? "*://[\(host)]/*" : "*://\(host)/*"
        let made = unsafeBitCast(method, to: Make.self)(empty, make, source as NSString, nil, false, [pattern] as NSArray, [] as NSArray, nil, 0, WebSetup.world)
        guard let sheet = made?.takeRetainedValue() as? NSObject else { return nil }
        controller.perform(add, with: sheet)
        return sheet
    }

    static func remove(_ sheet: NSObject, from controller: WKUserContentController) {
        let selector = Selector(("_removeUserStyleSheet:"))
        if controller.responds(to: selector) { controller.perform(selector, with: sheet) }
    }
}

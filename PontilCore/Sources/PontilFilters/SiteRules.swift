import Foundation

/// A rule for certain sites that Pontil carries out itself, because WebKit's content rules cannot.
public struct SiteRule: Sendable, Equatable {
    public enum Kind: Int, Sendable {
        /// Hides what a selector finds. The text is the selector.
        case hide = 1
        /// A finished piece of CSS.
        case style
        /// A selector with steps that CSS does not have, such as `:has-text(Sponsored)`.
        case smart
        /// A page fix. The text is a list with its name and arguments.
        case fix
        /// A content security policy that turns off part of a page.
        case policy
        /// What to answer when a request is blocked, for pages that check.
        case standIn
        /// Pages that must not open. The text narrows it down to some addresses.
        case stop
        /// Pages that a list trusts completely.
        case trust
        /// Pages where nothing is hidden.
        case show
        /// Leaves out a `hide`, `style` or `smart` rule.
        case showOne
        /// Leaves out a page fix, or all of them.
        case fixNothing
        /// A link that only passes people on. The text says where the real address is.
        case skip
        /// A tracking code in an address.
        case parameter
        case keepParameter
        /// A hiding rule for any page. It is stored under a class or id that it needs, such as `.ad`, or under `everyPage`.
        case general
        /// Pages where the general hiding rules are off.
        case showGeneral
    }

    public var kind: Kind
    public var text: String
    /// Hosts, families such as `example.*`, `>example.com` for everything inside that page, or `*`.
    public var hosts: [String]
    public var excluded: [String]
}

/// One place where a rule applies, or does not.
public struct SiteMatch: Sendable {
    public var rule: Int
    public var kind: SiteRule.Kind
    public var text: String
    public var isExcluded: Bool
    public init(rule: Int, kind: SiteRule.Kind, text: String, isExcluded: Bool) {
        self.rule = rule
        self.kind = kind
        self.text = text
        self.isExcluded = isExcluded
    }
}

/// Everything Pontil does inside one page.
public struct SiteFixes: Sendable, Equatable {
    public var styles = ""
    public var smart: [String] = []
    public var calls: [[String]] = []
    /// Whether the general hiding rules are off here.
    public var showsGeneral = false
    public init() {}
    public var isEmpty: Bool { styles.isEmpty && smart.isEmpty && calls.isEmpty }
}

public enum SiteLookup {
    /// The key for hiding rules that any page can need.
    public static let everyPage = "+"

    /// The names under which rules for a page can be stored, for its own address and for the page around it.
    public static func keys(host: String, top: String? = nil) -> [String] {
        var keys = names(host)
        keys += names(top ?? host).map { ">" + $0 }
        return keys
    }

    private static func names(_ host: String) -> [String] {
        let labels = host.lowercased().split(separator: ".")
        guard !labels.isEmpty else { return [] }
        if labels.count == 4, labels.allSatisfy({ Int($0) != nil }) { return [labels.joined(separator: ".")] }
        var result: [String] = []
        for start in labels.indices {
            result.append(labels[start...].joined(separator: "."))
            // The ending can have one part, as in `.com`, or two, as in `.co.uk`.
            if labels.count - start >= 2 { result.append(labels[start...].dropLast().joined(separator: ".") + ".*") }
            if labels.count - start >= 3, labels.last!.count == 2, labels[labels.count - 2].count <= 3 {
                result.append(labels[start...].dropLast(2).joined(separator: ".") + ".*")
            }
        }
        return result
    }

    /// Keeps the rules that apply here, without those that exclude this host.
    private static func applying(_ matches: [SiteMatch]) -> [SiteMatch] {
        let excluded = Set(matches.lazy.filter(\.isExcluded).map(\.rule))
        var seen: Set<Int> = []
        return matches.filter { !$0.isExcluded && !excluded.contains($0.rule) && seen.insert($0.rule).inserted }
    }

    private static let elsewhere: Set<SiteRule.Kind> = [.stop, .skip, .parameter, .keepParameter, .general]

    public static func fixes(from matches: [SiteMatch], url: String) -> SiteFixes {
        // Most of what is found is about addresses, and this runs for every frame.
        let rules = applying(matches.filter { !elsewhere.contains($0.kind) })
        var result = SiteFixes()
        if rules.contains(where: { $0.kind == .trust && matchesAddress($0.text, url) }) {
            result.showsGeneral = true
            return result
        }
        result.showsGeneral = rules.contains { $0.kind == .showGeneral && matchesAddress($0.text, url) }
        let showsAll = rules.contains { $0.kind == .show && matchesAddress($0.text, url) }
        let shown = Set(rules.lazy.filter { $0.kind == .showOne }.map(\.text))
        let unfixed = Set(rules.lazy.filter { $0.kind == .fixNothing }.map(\.text))
        var hidden: [String] = [], styles: [String] = [], seen: Set<String> = [], standIns: [String] = []
        for rule in rules where seen.insert("\(rule.kind.rawValue)\(rule.text)").inserted {
            switch rule.kind {
            case .hide where !showsAll && !shown.contains(rule.text): hidden.append(rule.text)
            case .style where !showsAll && !shown.contains(rule.text): styles.append(rule.text)
            case .smart where !showsAll && !shown.contains(rule.text): result.smart.append(rule.text)
            case .fix where !unfixed.contains(rule.text) && !unfixed.contains("[]"):
                if let call = try? JSONDecoder().decode([String].self, from: Data(rule.text.utf8)) { result.calls.append(call) }
            case .policy: result.calls.append(["pontil-policy", rule.text])
            case .standIn: standIns.append(rule.text)
            default: break
            }
        }
        if !standIns.isEmpty { result.calls.append(["pontil-stand-ins", "[" + standIns.joined(separator: ",") + "]"]) }
        result.styles = ((hidden.isEmpty ? [] : [Self.styles(hiding: hidden)]) + styles).joined(separator: "\n")
        return result
    }

    /// The selectors of the general hiding rules among these.
    public static func general(from matches: [SiteMatch]) -> [String] { applying(matches).filter { $0.kind == .general }.map(\.text) }

    /// Each selector gets its own rule, so one that WebKit cannot read does not take the others with it.
    public static func styles(hiding selectors: [String]) -> String { selectors.map { $0 + "{display:none!important}" }.joined(separator: "\n") }

    /// A few hundred expressions are checked for every page, so they are only read once. `NSCache` is safe to share.
    nonisolated(unsafe) private static let expressions = NSCache<NSString, NSRegularExpression>()

    static func matchesAddress(_ expression: String, _ url: String) -> Bool {
        guard !expression.isEmpty else { return true }
        let key = expression as NSString
        guard let regex = expressions.object(forKey: key) ?? (try? NSRegularExpression(pattern: expression, options: [.caseInsensitive])) else { return false }
        expressions.setObject(regex, forKey: key)
        return regex.firstMatch(in: url, range: NSRange(url.startIndex..., in: url)) != nil
    }

    public enum Verdict: Sendable, Equatable { case open, stop, openInstead(URL) }

    /// Decides about a page before it opens.
    public static func verdict(from matches: [SiteMatch], url: URL) -> Verdict {
        let rules = applying(matches), address = url.absoluteString
        if rules.contains(where: { $0.kind == .trust && matchesAddress($0.text, address) }) { return .open }
        if rules.contains(where: { $0.kind == .stop && matchesAddress($0.text, address) }) { return .stop }
        for rule in rules where rule.kind == .skip {
            let parts = rule.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, matchesAddress(String(parts[1]), address) else { continue }
            if let target = destination(of: url, steps: parts[0]), target != url { return .openInstead(target) }
        }
        let clean = removingParameters(from: url, rules)
        return clean == url ? .open : .openInstead(clean)
    }

    /// Follows steps such as `?url -base64` to the address that a link really leads to.
    static func destination(of url: URL, steps: Substring) -> URL? {
        var value = url.absoluteString
        for step in steps.split(separator: " ") {
            if step.hasPrefix("?") {
                guard let items = URLComponents(string: value)?.queryItems, let found = items.first(where: { $0.name == step.dropFirst() })?.value else { return nil }
                value = found
            } else if step.hasPrefix("&"), let position = Int(step.dropFirst()) {
                guard let items = URLComponents(string: value)?.queryItems, items.indices.contains(position - 1) else { return nil }
                value = items[position - 1].name
            } else if step == "#" {
                guard let hash = value.firstIndex(of: "#") else { return nil }
                value = String(value[value.index(after: hash)...])
            } else if step.hasPrefix("/"), step.hasSuffix("/"), step.count > 2 {
                guard let regex = try? NSRegularExpression(pattern: String(step.dropFirst().dropLast())),
                    let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)), match.numberOfRanges > 1,
                    let range = Range(match.range(at: 1), in: value)
                else { return nil }
                value = String(value[range])
            } else if step == "-base64" || step == "-safebase64" {
                var text = value.replacing("-", with: "+").replacing("_", with: "/")
                text += String(repeating: "=", count: (4 - text.count % 4) % 4)
                guard let data = Data(base64Encoded: text), let decoded = String(data: data, encoding: .utf8) else { return nil }
                value = decoded
            } else if step == "-uricomponent" {
                guard let decoded = value.removingPercentEncoding else { return nil }
                value = decoded
            } else if step == "+https" {
                if value.hasPrefix("http://") { value = "https://" + value.dropFirst(7) } else if !value.hasPrefix("https://") { value = "https://" + value }
            } else if step != "-blocked" {
                return nil
            }
        }
        guard let result = URL(string: value), result.scheme == "https" || result.scheme == "http", result.host() != nil else { return nil }
        return result
    }

    static func removingParameters(from url: URL, _ rules: [SiteMatch]) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false), let items = parts.percentEncodedQueryItems, !items.isEmpty else { return url }
        let address = url.absoluteString
        func split(_ rule: SiteMatch) -> (name: String, pattern: String) {
            let pieces = rule.text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false)
            return (String(pieces[0]), pieces.count > 1 ? String(pieces[1]) : "")
        }
        let kept = rules.filter { $0.kind == .keepParameter }.map(split).filter { matchesAddress($0.pattern, address) }.map(\.name)
        if kept.contains("") { return url }
        var names: Set<String> = [], expressions: [NSRegularExpression] = []
        for rule in rules where rule.kind == .parameter {
            let (name, pattern) = split(rule)
            guard !kept.contains(name), matchesAddress(pattern, address) else { continue }
            if name.hasPrefix("/"), let end = name.lastIndex(of: "/"), end > name.startIndex {
                let body = String(name[name.index(after: name.startIndex)..<end])
                if let regex = try? NSRegularExpression(pattern: body, options: name.hasSuffix("i") ? [.caseInsensitive] : []) { expressions.append(regex) }
            } else {
                names.insert(name)
            }
        }
        let left = items.filter { item in
            if names.contains(item.name) { return false }
            guard !expressions.isEmpty else { return true }
            let text = "\(item.name)=\(item.value ?? "")"
            return !expressions.contains { $0.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil }
        }
        guard left.count < items.count else { return url }
        parts.percentEncodedQueryItems = left.isEmpty ? nil : left
        return parts.url ?? url
    }
}

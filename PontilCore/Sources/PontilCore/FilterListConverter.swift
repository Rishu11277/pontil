import Foundation

/// Turns Adblock Plus style filter lists into WebKit content rules.
///
/// WebKit compiles these rules to a state machine and applies them outside the page, so blocking costs almost
/// nothing while browsing. Syntax WebKit cannot express is skipped rather than approximated.
public struct FilterListConverter: Sendable {
    public struct Output: Sendable {
        /// Ready-to-compile JSON documents, each within WebKit's per-list limit.
        public var documents: [String] = []
        public var ruleCount = 0
        public var skippedCount = 0
    }

    private static let allTypes = [
        "image", "style-sheet", "script", "font", "media", "svg-document", "fetch", "websocket", "ping", "other",
        "child-document",
    ]
    private static let typeNames: [Substring: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "css": "style-sheet", "font": "font",
        "media": "media", "xmlhttprequest": "fetch", "xhr": "fetch", "websocket": "websocket", "ping": "ping",
        "beacon": "ping", "other": "other", "subdocument": "child-document", "frame": "child-document",
    ]
    private static let unsupportedSelectorParts = [
        ":-abp-", ":has-text", ":contains(", ":matches-", ":xpath", ":upward", ":remove", ":style(", ":nth-ancestor",
        ":min-text-length", ":watch-attr", ":others", ":if(", ":if-not(", "+js(", "[-ext-", "[-abp-", "{",
    ]

    private let rulesPerDocument: Int

    public init(rulesPerDocument: Int = 45_000) {
        self.rulesPerDocument = rulesPerDocument
    }

    public func convert(_ lists: [String]) -> Output {
        var output = Output()
        var blocks: [String] = []
        var exceptions: [String] = []
        var hidingExceptions: [String] = []
        var genericSelectors: [String] = []
        var scopedHiding: [String] = []
        var selectorExceptions: [String: [String]] = [:]
        var genericSeen: Set<String> = []

        func skip() { output.skippedCount += 1 }

        for list in lists {
            for raw in list.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
                guard let line = String(raw)?.trimmingCharacters(in: .whitespaces), !line.isEmpty else { continue }
                if line.hasPrefix("!") || line.hasPrefix("[") { continue }

                if let marker = line.range(of: "#@#") {
                    let selector = String(line[marker.upperBound...])
                    let domains = Self.domains(line[..<marker.lowerBound], separator: ",").included
                    if !domains.isEmpty { selectorExceptions[selector, default: []] += domains }
                    continue
                }
                if line.contains("#?#") || line.contains("#$#") || line.contains("#%#") || line.contains("##^") {
                    skip()
                    continue
                }
                if let marker = line.range(of: "##") {
                    let selector = String(line[marker.upperBound...])
                    guard Self.isPlainSelector(selector) else { skip(); continue }
                    let scope = line[..<marker.lowerBound]
                    if scope.isEmpty {
                        if genericSeen.insert(selector).inserted { genericSelectors.append(selector) }
                        continue
                    }
                    let domains = Self.domains(scope, separator: ",")
                    if !domains.included.isEmpty {
                        scopedHiding.append(Self.hide(selector, condition: Self.condition("if-domain", domains.included)))
                    } else if !domains.excluded.isEmpty {
                        scopedHiding.append(Self.hide(selector, condition: Self.condition("unless-domain", domains.excluded)))
                    } else {
                        skip()
                    }
                    continue
                }

                switch Self.networkRule(line) {
                case .block(let rule): blocks.append(rule)
                case .allow(let rule): exceptions.append(rule)
                case .allowHidden(let rule): hidingExceptions.append(rule)
                case .unsupported: skip()
                }
            }
        }

        // Selectors with per-site exceptions need their own rule. The rest are grouped to keep the list small.
        var hiding: [String] = []
        var group: [String] = []
        func flush() {
            guard !group.isEmpty else { return }
            hiding.append(Self.hide(group.joined(separator: ", "), condition: ""))
            group.removeAll(keepingCapacity: true)
        }
        for selector in genericSelectors {
            if let domains = selectorExceptions[selector] {
                hiding.append(Self.hide(selector, condition: Self.condition("unless-domain", domains)))
            } else {
                group.append(selector)
                if group.count == 200 { flush() }
            }
        }
        flush()
        hiding += scopedHiding

        output.ruleCount = blocks.count + exceptions.count + hiding.count + hidingExceptions.count
        // An exception only affects rules in the same document, so every document carries all of them.
        output.documents = documents(blocks, exceptions) + documents(hiding, hidingExceptions)
        return output
    }

    private func documents(_ rules: [String], _ exceptions: [String]) -> [String] {
        guard !rules.isEmpty else { return [] }
        return stride(from: 0, to: rules.count, by: rulesPerDocument).map { start in
            let slice = rules[start..<min(start + rulesPerDocument, rules.count)]
            return "[" + (Array(slice) + exceptions).joined(separator: ",") + "]"
        }
    }

    // MARK: Network rules

    private enum NetworkRule { case block(String), allow(String), allowHidden(String), unsupported }

    private static func networkRule(_ line: String) -> NetworkRule {
        var body = Substring(line)
        let isException = body.hasPrefix("@@")
        if isException { body = body.dropFirst(2) }

        var options = Substring()
        let isRegex = body.hasPrefix("/") && (body.hasSuffix("/") || body.contains("/$")) && body.count > 2
        if let dollar = body.lastIndex(of: "$"), !isRegex || body[..<dollar].hasSuffix("/"),
            body.index(after: dollar) < body.endIndex
        {
            options = body[body.index(after: dollar)...]
            body = body[..<dollar]
        }

        var types: Set<String> = []
        var excludedTypes: Set<String> = []
        var party: String?
        var domains: (included: [String], excluded: [String]) = ([], [])
        var hadDomains = false
        var caseSensitive = false
        var isPageException = false
        var isHidingException = false

        for option in options.split(separator: ",") {
            let negated = option.hasPrefix("~")
            let name = negated ? option.dropFirst() : option
            if let type = typeNames[name] {
                if negated { excludedTypes.insert(type) } else { types.insert(type) }
                continue
            }
            switch name {
            case "third-party", "3p": party = negated ? "first-party" : "third-party"
            case "first-party", "1p": party = negated ? "third-party" : "first-party"
            case "match-case": caseSensitive = true
            case "popup": if negated { continue } else { types.insert("popup") }
            case "all": continue
            case "document", "doc":
                if isException, !negated { isPageException = true } else { return .unsupported }
            case "elemhide", "generichide", "ehide", "ghide", "specifichide", "shide":
                if isException, !negated { isHidingException = true } else { return .unsupported }
            case "genericblock", "important": if isException { return .unsupported }
            default:
                guard name.hasPrefix("domain=") || name.hasPrefix("from=") else { return .unsupported }
                hadDomains = true
                domains = Self.domains(name[name.index(after: name.firstIndex(of: "=")!)...], separator: "|")
            }
        }
        if hadDomains, domains.included.isEmpty, domains.excluded.isEmpty { return .unsupported }

        if isPageException || isHidingException {
            // `@@||example.com^$document` trusts whole pages, so it is keyed on the page and not on the request.
            guard body.hasPrefix("||") else { return .unsupported }
            let host = body.dropFirst(2).prefix { $0 != "^" && $0 != "/" }
            let rest = body.dropFirst(2 + host.count)
            guard rest.isEmpty || rest == "^", isDomain(host) else { return .unsupported }
            let rule = "{\"trigger\":{\"url-filter\":\".*\"\(condition("if-domain", ["*" + host.lowercased()]))},"
                + "\"action\":{\"type\":\"ignore-previous-rules\"}}"
            return isPageException ? .allow(rule) : .allowHidden(rule)
        }

        guard let pattern = isRegex ? passthrough(body) : regex(for: body) else { return .unsupported }
        if pattern == ".*", domains.included.isEmpty { return .unsupported }

        var trigger = "\"url-filter\":\(quoted(pattern))"
        if caseSensitive { trigger += ",\"url-filter-is-case-sensitive\":true" }
        let resources = types.isEmpty ? allTypes.filter { !excludedTypes.contains($0) } : types.sorted()
        guard !resources.isEmpty else { return .unsupported }
        trigger += ",\"resource-type\":[\(resources.map(quoted).joined(separator: ","))]"
        if let party { trigger += ",\"load-type\":[\"\(party)\"]" }
        // WebKit accepts one condition per rule. The positive list is the narrower and safer of the two.
        if !domains.included.isEmpty {
            trigger += condition("if-domain", domains.included)
        } else if !domains.excluded.isEmpty {
            trigger += condition("unless-domain", domains.excluded)
        }
        let action = isException ? "ignore-previous-rules" : "block"
        let rule = "{\"trigger\":{\(trigger)},\"action\":{\"type\":\"\(action)\"}}"
        return isException ? .allow(rule) : .block(rule)
    }

    /// Translates `||`, `|`, `^` and `*` into the regular expression subset WebKit understands.
    static func regex(for pattern: Substring) -> String? {
        var body = pattern
        guard body.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { return nil }
        var prefix = "", suffix = ""
        if body.hasPrefix("||") {
            prefix = "^[^:]+://+([^:/]+\\.)?"
            body = body.dropFirst(2)
        } else if body.hasPrefix("|") {
            prefix = "^"
            body = body.dropFirst()
        }
        if body.hasSuffix("|") {
            suffix = "$"
            body = body.dropLast()
        }
        while suffix.isEmpty, body.hasSuffix("*") { body = body.dropLast() }
        while prefix.isEmpty, body.hasPrefix("*") { body = body.dropFirst() }
        guard !body.isEmpty else { return prefix.isEmpty && suffix.isEmpty ? ".*" : nil }

        var result = prefix
        result.reserveCapacity(prefix.count + body.count * 2)
        for character in body {
            switch character {
            case "*": result += ".*"
            case "^": result += prefix.hasSuffix("?") && !body.contains("/") ? "[/:?]" : "[^a-zA-Z0-9_.%-]"
            case ".", "+", "?", "$", "(", ")", "[", "]", "{", "}", "\\", "|": result += "\\\(character)"
            default: result.append(character)
            }
        }
        return result + suffix
    }

    private static func passthrough(_ body: Substring) -> String? {
        let expression = body.dropFirst().dropLast()
        guard expression.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), !expression.isEmpty else { return nil }
        let unsupported = ["|", "{", "\\d", "\\w", "\\s", "\\b", "\\D", "\\W", "\\S", "(?", "*?", "+?", "??"]
        guard !unsupported.contains(where: expression.contains) else { return nil }
        return String(expression).replacing("\\/", with: "/")
    }

    // MARK: Pieces

    private static func domains(_ text: Substring, separator: Character) -> (included: [String], excluded: [String]) {
        var included: [String] = [], excluded: [String] = []
        for part in text.split(separator: separator) {
            let negated = part.hasPrefix("~")
            let domain = (negated ? part.dropFirst() : part)
            guard isDomain(domain) else { continue }
            if negated { excluded.append("*" + domain.lowercased()) } else { included.append("*" + domain.lowercased()) }
        }
        return (included, excluded)
    }

    private static func isDomain(_ text: Substring) -> Bool {
        !text.isEmpty && !text.hasSuffix(".") && !text.hasPrefix(".") && text.utf8.allSatisfy {
            ($0 >= 97 && $0 <= 122) || ($0 >= 65 && $0 <= 90) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 46
        }
    }

    private static func isPlainSelector(_ selector: String) -> Bool {
        !selector.isEmpty && selector.utf8.allSatisfy { $0 >= 32 && $0 < 127 }
            && !unsupportedSelectorParts.contains(where: selector.contains)
    }

    private static func hide(_ selector: String, condition: String) -> String {
        "{\"trigger\":{\"url-filter\":\".*\"\(condition)},"
            + "\"action\":{\"type\":\"css-display-none\",\"selector\":\(quoted(selector))}}"
    }

    private static func condition(_ key: String, _ domains: [String]) -> String {
        ",\"\(key)\":[\(domains.map(quoted).joined(separator: ","))]"
    }

    private static func quoted(_ text: String) -> String {
        "\"" + text.replacing("\\", with: "\\\\").replacing("\"", with: "\\\"") + "\""
    }
}

extension Bundle {
    /// A short list that ships with the app, so the first launch is protected before any download.
    public static var baselineFilters: URL { Bundle.module.url(forResource: "baseline", withExtension: "txt")! }
}

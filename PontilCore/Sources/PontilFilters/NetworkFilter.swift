import Foundation

/// One line of a filter list that is about requests: an address pattern and its options.
struct NetworkFilter {
    static let types: [Substring: String] = [
        "script": "script", "image": "image", "stylesheet": "style-sheet", "css": "style-sheet", "font": "font",
        "media": "media", "xmlhttprequest": "fetch", "xhr": "fetch", "websocket": "websocket", "ping": "ping",
        "beacon": "ping", "other": "other", "subdocument": "child-document", "frame": "child-document",
    ]
    /// Everything a page can ask for, except the page itself and pop-ups.
    static let allTypes = [
        "image", "style-sheet", "script", "font", "media", "svg-document", "fetch", "websocket", "ping", "other", "child-document",
    ]
    private static let names: Set<Substring> = Set(types.keys).union([
        "third-party", "3p", "first-party", "1p", "strict1p", "strict3p", "match-case", "popup", "popunder", "all", "document", "doc",
        "elemhide", "ehide", "generichide", "ghide", "specifichide", "shide", "genericblock", "important", "domain", "from", "to",
        "denyallow", "method", "header", "csp", "permissions", "redirect", "redirect-rule", "rewrite", "removeparam", "queryprune",
        "badfilter", "inline-script", "inline-font", "object", "webrtc", "cname", "reason", "ipaddress", "replace", "uritransform",
        "urlskip", "mp4", "empty", "app", "network", "jsonprune", "hls", "cookie", "stealth", "content", "jsinject", "urlblock",
    ])

    struct Hosts {
        var included: [String] = [], excluded: [String] = []
        var isEmpty: Bool { included.isEmpty && excluded.isEmpty }
    }

    var pattern: Substring
    var isException = false
    var isPlainExpression = false
    var types: Set<String> = []
    var excludedTypes: Set<String> = []
    var party: String?
    var pages = Hosts()
    var destinations = Hosts()
    var isCaseSensitive = false
    var isImportant = false
    var isDocument = false
    var isEverything = false
    var isBad = false
    var hidesNothingGeneric = false
    var hidesNothingSpecific = false
    var standIn: String?
    /// The filter only says what to answer if another filter blocks the request.
    var onlyStandsIn = false
    var policy: String?
    var parameter: String?
    var skip: String?

    /// Nil for filters that WebKit has no way to carry out.
    init?(_ line: Substring) {
        var body = line
        if body.hasPrefix("@@") {
            isException = true
            body = body.dropFirst(2)
        }
        let (pattern, options) = Self.divide(body)
        self.pattern = pattern
        isPlainExpression = pattern.utf8.count > 2 && pattern.hasPrefix("/") && pattern.hasSuffix("/")
        guard !options.isEmpty else {
            // An option that Pontil does not know is not part of the address.
            if !isPlainExpression, let dollar = pattern.lastIndex(of: "$") {
                let name = pattern[pattern.index(after: dollar)...].prefix { $0 != "," && $0 != "=" }
                if !name.isEmpty, name.allSatisfy({ $0.isLowercase || $0.isNumber || "~-_".contains($0) }) { return nil }
            }
            return
        }
        for option in FilterText.split(options, at: ",") {
            guard read(FilterText.trimmed(option)) else { return nil }
        }
    }

    /// Finds the `$` that starts the options. Addresses and expressions may contain others.
    static func divide(_ body: Substring) -> (Substring, Substring) {
        var from = body.startIndex
        while let dollar = body[from...].firstIndex(of: "$") {
            let tail = body[body.index(after: dollar)...]
            let name = (tail.hasPrefix("~") ? tail.dropFirst() : tail).prefix { $0 != "," && $0 != "=" }
            if names.contains(name) || (!name.isEmpty && name.allSatisfy { $0 == "_" }) { return (body[..<dollar], tail) }
            from = body.index(after: dollar)
        }
        return (body, Substring())
    }

    private mutating func read(_ option: Substring) -> Bool {
        let isNegated = option.hasPrefix("~")
        let bare = isNegated ? option.dropFirst() : option
        if let type = Self.types[bare] {
            if isNegated { excludedTypes.insert(type) } else { types.insert(type) }
            return true
        }
        let name = bare.prefix { $0 != "=" }
        let value = name.endIndex < bare.endIndex ? bare[bare.index(after: name.endIndex)...] : Substring()
        switch name {
        case "third-party", "3p", "strict3p": party = isNegated ? "first-party" : "third-party"
        case "first-party", "1p": party = isNegated ? "third-party" : "first-party"
        case "match-case": isCaseSensitive = true
        case "popup": if !isNegated { types.insert("popup") }
        case "all": isEverything = true
        case "important": isImportant = true
        case "badfilter": isBad = true
        case "document", "doc":
            if isNegated { return true }
            isDocument = true
        case "elemhide", "ehide":
            guard isException else { return false }
            hidesNothingGeneric = true
            hidesNothingSpecific = true
        case "generichide", "ghide":
            guard isException else { return false }
            hidesNothingGeneric = true
        case "specifichide", "shide":
            guard isException else { return false }
            hidesNothingSpecific = true
        case "domain", "from":
            guard let hosts = Self.hosts(value) else { return false }
            pages = hosts
        case "to":
            guard let hosts = Self.hosts(value) else { return false }
            destinations.included += hosts.included
            destinations.excluded += hosts.excluded
        case "denyallow":
            guard let hosts = Self.hosts(value), hosts.excluded.isEmpty else { return false }
            destinations.excluded += hosts.included
        case "redirect", "redirect-rule", "rewrite":
            standIn = String(value.replacing("abp-resource:", with: "").prefix { $0 != ":" })
            onlyStandsIn = name == "redirect-rule"
        case "empty": standIn = "nooptext"
        case "mp4":
            standIn = "noopmp4-1s"
            types.insert("media")
        case "csp": policy = String(value)
        case "inline-script": policy = "script-src 'self' 'unsafe-eval' * blob: data:"
        case "inline-font": policy = "font-src *"
        case "removeparam", "queryprune": parameter = String(value)
        case "urlskip": skip = String(value)
        case "reason": break
        case _ where name.allSatisfy { $0 == "_" }: break
        default: return false
        }
        return true
    }

    /// Nil when nothing usable is left, since a filter without its limits would block far too much.
    static func hosts(_ text: Substring) -> Hosts? {
        var result = Hosts()
        for part in text.split(separator: "|") {
            let isNegated = part.hasPrefix("~")
            let host = isNegated ? part.dropFirst() : part
            guard FilterText.isHostOrFamily(host) else {
                // Leaving out an exclusion could break the site that it protects.
                if isNegated, !host.hasPrefix("[") { return nil }
                continue
            }
            if isNegated { result.excluded.append(host.lowercased()) } else { result.included.append(host.lowercased()) }
        }
        return result.isEmpty ? nil : result
    }

    /// The host in `||example.com^`, `||example.com/path` or `||example.*^`, and whether the pattern says nothing else.
    var host: (name: String, isWhole: Bool)? {
        guard pattern.hasPrefix("||") else { return nil }
        let body = pattern.dropFirst(2)
        let name = body.prefix { $0 != "^" && $0 != "/" && $0 != ":" && $0 != "?" }
        let rest = body.dropFirst(name.count)
        guard FilterText.isHostOrFamily(name), name.contains(".") else { return nil }
        return (name.lowercased(), rest.isEmpty || rest == "^" || rest == "/" || rest == "^*")
    }

    /// The same filter always gives the same key, however its options are ordered.
    static func key(_ line: Substring) -> String {
        let (pattern, options) = divide(line)
        let aliases: [String: String] = [
            "third-party": "3p", "first-party": "1p", "document": "doc", "xmlhttprequest": "xhr", "stylesheet": "css", "subdocument": "frame",
            "generichide": "ghide", "elemhide": "ehide", "specifichide": "shide", "queryprune": "removeparam",
        ]
        let parts = FilterText.split(options, at: ",").map { FilterText.trimmed($0) }.filter { $0 != "badfilter" }.map { part -> String in
            let text = String(part).replacing("domain=", with: "from=")
            return aliases[text] ?? text
        }
        return pattern + "$" + parts.sorted().joined(separator: ",")
    }
}

/// Turns address patterns into the expressions that WebKit and JavaScript use.
enum AddressPattern {
    private static let anyHost = "^[^:]+://+([^:/]+\\.)?"
    private static let separator = "[^a-zA-Z0-9_.%-]"

    /// `||`, `|`, `^` and `*` in WebKit's syntax. Empty when the pattern matches every address.
    static func webKit(_ filter: NetworkFilter) -> [String]? {
        if filter.isPlainExpression { return PatternRegex.patterns(for: filter.pattern.dropFirst().dropLast()) }
        return webKit(filter.pattern)
    }

    static func webKit(_ pattern: Substring) -> [String]? {
        var body = pattern
        guard body.utf8.allSatisfy({ $0 > 32 && $0 < 127 }) else { return nil }
        var prefix = "", suffix = ""
        if body.hasPrefix("||") {
            prefix = anyHost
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
        guard !body.isEmpty else { return prefix.isEmpty && suffix.isEmpty ? [] : nil }

        var result = prefix, isInHost = prefix == anyHost
        result.reserveCapacity(prefix.count + body.count * 2)
        // A closing `^` also means the end of the address. Hosts are always followed by something.
        let endsOpen = body.hasSuffix("^") && !(isInHost && !body.dropLast().contains { "/^?*".contains($0) })
        if endsOpen { body = body.dropLast() }
        for character in body {
            switch character {
            case "*": result += ".*"
            case "^":
                result += isInHost ? "[/:?]" : separator
                isInHost = false
            case ".", "+", "?", "$", "(", ")", "[", "]", "{", "}", "\\", "|": result += "\\\(character)"
            default:
                if character == "/" { isInHost = false }
                result.append(character)
            }
        }
        return endsOpen ? [result + separator, result + "$"] : [result + suffix]
    }

    /// Matches any address on a host, or on a family such as `example.*`.
    static func webKit(host: String) -> String {
        host.hasSuffix(".*") ? anyHost + escaped(host.dropLast(2)) + "\\.[a-z.]+[/:?]" : anyHost + escaped(host) + "[/:?]"
    }

    static func escaped(_ text: some StringProtocol) -> String {
        var result = ""
        for character in text {
            if ".+?$()[]{}\\|^*/".contains(character) { result += "\\" }
            result.append(character)
        }
        return result
    }

    /// The same pattern for JavaScript and Foundation, which understand full expressions. Empty matches everything.
    static func full(_ filter: NetworkFilter) -> String {
        if filter.isPlainExpression { return String(filter.pattern.dropFirst().dropLast()) }
        var body = filter.pattern, result = "", suffix = ""
        if body.hasPrefix("||") {
            result = "^[a-z-]+:\\/\\/(?:[^\\/?#]+\\.)?"
            body = body.dropFirst(2)
        } else if body.hasPrefix("|") {
            result = "^"
            body = body.dropFirst()
        }
        if body.hasSuffix("|") {
            suffix = "$"
            body = body.dropLast()
        }
        while suffix.isEmpty, body.hasSuffix("*") { body = body.dropLast() }
        while result.isEmpty, body.hasPrefix("*") { body = body.dropFirst() }
        for character in body {
            switch character {
            case "*": result += ".*?"
            case "^": result += "(?:[^%.0-9a-zA-Z_-]|$)"
            default: result += escaped(String(character))
            }
        }
        return result + suffix
    }
}

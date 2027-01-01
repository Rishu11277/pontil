import Foundation

/// One of the person's own blocking rules.
public struct OwnRule: Identifiable, Sendable, Hashable {
    /// The rule itself, and which copy of it this is.
    public let id: String
    /// Where it stands in the text.
    public let line: Int
    public let text: String
    public let isOn: Bool
    /// The sites it is for. Empty for every site.
    public let sites: [String]
    /// What it does, in plain words.
    public let summary: String

    init(text: String, isOn: Bool, line: Int, copy: Int) {
        id = "\(copy)|\(text)"
        self.line = line
        self.text = text
        self.isOn = isOn
        let meaning = RuleReader.read(text)
        sites = meaning.sites
        summary = meaning.summary
    }

    /// Whether the rule names this host or a site it belongs to.
    public func concerns(_ host: String) -> Bool {
        sites.contains { site in
            // `example.*` is example.com, example.de and so on.
            if site.hasSuffix(".*") { return ".\(host).".contains(".\(site.dropLast(2)).") }
            return host == site || host.hasSuffix("." + site)
        }
    }

    public func mentions(_ words: String) -> Bool {
        text.localizedCaseInsensitiveContains(words) || summary.localizedCaseInsensitiveContains(words) || sites.contains { $0.localizedCaseInsensitiveContains(words) }
    }
}

/// Works on the person's own rules, which are kept as one text in uBlock Origin's format. A rule that is switched off
/// stays in the text behind `!off`. Every blocker takes that for a comment.
public enum OwnRules {
    /// Settings sync as one record, so the rules have to leave room for everything else in it.
    public static let longest = 40_000
    static let mark = "!off "

    public struct Group: Identifiable, Sendable, Equatable {
        public var sites: [String]
        public var rules: [OwnRule]
        public var id: String { sites.joined(separator: ", ") }
        public var title: String { sites.isEmpty ? "Every site" : id }
    }

    // MARK: Reading

    private static func lines(_ text: String) -> [String] { text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init) }

    public static func read(_ text: String) -> [OwnRule] {
        var copies: [String: Int] = [:], rules: [OwnRule] = []
        for (number, line) in lines(text).enumerated() {
            guard let found = rule(in: line) else { continue }
            let copy = copies[found.text, default: 0]
            copies[found.text] = copy + 1
            rules.append(OwnRule(text: found.text, isOn: found.isOn, line: number, copy: copy))
        }
        return rules
    }

    /// Nil for comments and empty lines.
    private static func rule(in line: String) -> (text: String, isOn: Bool)? {
        let text = line.trimmingCharacters(in: .whitespaces)
        if text.hasPrefix(mark) {
            let rest = String(text.dropFirst(mark.count))
            guard !rest.hasPrefix(mark), let inner = rule(in: rest) else { return nil }
            return (inner.text, false)
        }
        guard !text.isEmpty, !text.hasPrefix("!"), !text.hasPrefix("["), !text.hasPrefix("#") || RuleReader.divide(text) != nil else { return nil }
        return (text, true)
    }

    /// By site in alphabetical order, with the rules for every site at the end.
    public static func groups(_ rules: [OwnRule]) -> [Group] {
        let groups = Dictionary(grouping: rules, by: \.sites).map { Group(sites: $0.key, rules: $0.value.sorted { $0.line < $1.line }) }
        return groups.sorted { first, second in first.sites.isEmpty == second.sites.isEmpty ? first.id < second.id : second.sites.isEmpty }
    }

    // MARK: Changing

    private static func changing(_ rules: [OwnRule], in text: String, _ change: (String) -> String?) -> String {
        let ids = Set(rules.map(\.id))
        var places: [Int: String] = [:]
        for rule in read(text) where ids.contains(rule.id) { places[rule.line] = rule.text }
        var result: [String] = []
        for (number, line) in lines(text).enumerated() {
            if let rule = places[number] {
                if let new = change(rule) { result.append(new) }
            } else {
                result.append(line)
            }
        }
        return result.joined(separator: "\n")
    }

    public static func setting(_ rules: [OwnRule], isOn: Bool, in text: String) -> String { changing(rules, in: text) { isOn ? $0 : mark + $0 } }
    public static func removing(_ rules: [OwnRule], from text: String) -> String { changing(rules, in: text) { _ in nil } }

    /// Puts removed rules back where they were.
    public static func restoring(_ rules: [OwnRule], to text: String) -> String {
        var result = lines(text)
        for rule in rules.sorted(by: { $0.line < $1.line }) { result.insert(rule.isOn ? rule.text : mark + rule.text, at: min(rule.line, result.count)) }
        return result.joined(separator: "\n")
    }

    /// Adds a rule at the end. One that is there already is switched on instead.
    public static func adding(_ rule: String, to text: String) -> String {
        let known = read(text).filter { $0.text == rule }
        if known.contains(where: \.isOn) { return text }
        if !known.isEmpty { return setting(known, isOn: true, in: text) }
        return ending(text) + rule + "\n"
    }

    private static func ending(_ text: String) -> String { text.isEmpty || text.last?.isNewline == true ? text : text + "\n" }

    // MARK: Files

    private static let titles = ["! Title:", "! Exported:", "! Switched off:", "! Expires:", "! Version:", "! Homepage:", "! Last modified:", "! Description:", "! License:", "! Licence:"]

    /// The rules as a file that uBlock Origin and other blockers can read too.
    public static func exported(_ text: String, on date: Date = .now) -> String {
        let day = date.formatted(.iso8601.year().month().day())
        let header = ["! Title: My Pontil rules", "! Exported: \(day)"] + (read(text).allSatisfy(\.isOn) ? [] : ["! Switched off: lines that start with !off"])
        return ending(header.joined(separator: "\n")) + ending(text)
    }

    /// Adds the rules and comments that are not here yet. Nil if that would be more than one record can hold.
    public static func merging(_ file: String, into text: String) -> (text: String, added: Int)? {
        var known = Set(read(text).map(\.text)), comments = Set(lines(text))
        var fresh: [String] = [], block: [String] = [], added = 0, depth = 0
        for line in lines(file) {
            let plain = line.trimmingCharacters(in: .whitespaces)
            if depth > 0 || plain.hasPrefix("!#if") {
                // Rules inside a condition only make sense together with it, so the whole block stays in one piece.
                block.append(plain)
                if plain.hasPrefix("!#if") { depth += 1 } else if plain.hasPrefix("!#endif") { depth -= 1 }
                guard depth == 0 else { continue }
                let whole = block.joined(separator: "\n")
                block = []
                guard !text.contains(whole) else { continue }
                fresh.append(whole)
                added += read(whole).count
            } else if let found = rule(in: plain) {
                guard known.insert(found.text).inserted else { continue }
                fresh.append(plain)
                added += 1
            } else if plain.hasPrefix("!"), !plain.hasPrefix("!#"), !titles.contains(where: { plain.hasPrefix($0) }), comments.insert(plain).inserted {
                fresh.append(plain)
            }
        }
        if !block.isEmpty {
            // The file ended in the middle of a condition.
            fresh.append(block.joined(separator: "\n") + "\n!#endif")
            added += read(block.joined(separator: "\n")).count
        }
        guard added > 0 else { return (text, 0) }
        let result = ending(text) + fresh.joined(separator: "\n") + "\n"
        return result.utf8.count > longest ? nil : (result, added)
    }
}

/// Says in plain words what a rule does. This is only for people: the filter engine reads rules by itself.
enum RuleReader {
    struct Meaning {
        var sites: [String] = []
        var summary = ""
    }

    static func read(_ text: String) -> Meaning {
        if let (scope, marker, body) = divide(text) {
            let sites = scope.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.hasPrefix("~") && $0 != "*" && !$0.isEmpty }
            return Meaning(sites: sites, summary: page(String(body), isException: marker.contains("@")))
        }
        return request(text)
    }

    /// Splits `example.com##.ad` into its parts. Nil for rules about requests.
    static func divide(_ text: String) -> (Substring, String, Substring)? {
        guard let hash = text.firstIndex(of: "#") else { return nil }
        let scope = text[..<hash], tail = text[hash...]
        for marker in ["##", "#@#", "#?#", "#@?#", "#$#", "#$?#", "#@$#", "#%#"] where tail.hasPrefix(marker) {
            let body = tail.dropFirst(marker.count)
            guard !body.isEmpty, !scope.contains(" "), !scope.contains("$"), !scope.hasPrefix("|"), !scope.hasPrefix("@@") else { return nil }
            return (scope, marker, body)
        }
        return nil
    }

    private static func quoted(_ text: some StringProtocol) -> String {
        let plain = text.trimmingCharacters(in: .whitespaces)
        return plain.count > 60 ? "“\(plain.prefix(57))…”" : "“\(plain)”"
    }

    // MARK: Pages

    private static func page(_ body: String, isException: Bool) -> String {
        if body.hasPrefix("+js(") {
            let name = body.dropFirst(4).prefix { $0 != "," && $0 != ")" }
            if isException { return name.isEmpty ? "Runs no repairs" : "Leaves out the repair \(quoted(name))" }
            return "Repairs the page with \(quoted(name))"
        }
        if isException { return "Never hides \(quoted(body))" }
        if body.hasPrefix("^") { return "Takes code out of the page" }
        func before(_ word: String) -> Substring? { body.range(of: word).map { body[..<$0.lowerBound] } }
        if let selector = before(":remove()") { return "Removes \(quoted(selector))" }
        if let selector = before(":style(") { return "Changes the look of \(quoted(selector))" }
        if body.hasSuffix("}"), let selector = before("{") { return body.contains("remove:") ? "Removes \(quoted(selector))" : "Changes the look of \(quoted(selector))" }
        if let selector = before(":remove-attr(") ?? before(":remove-class(") { return "Changes \(quoted(selector))" }
        for word in [":has-text(", ":-abp-contains(", ":contains("] {
            guard let start = body.range(of: word) else { continue }
            let words = body[start.upperBound...].prefix { $0 != ")" }, selector = body[..<start.lowerBound]
            return "Hides \(selector.isEmpty ? "anything" : quoted(selector)) with the words \(quoted(words))"
        }
        return "Hides \(quoted(body))"
    }

    // MARK: Requests

    private static let kinds: [String: String] = [
        "script": "scripts", "image": "pictures", "stylesheet": "style sheets", "css": "style sheets", "font": "fonts", "media": "video and sound", "xmlhttprequest": "background requests",
        "xhr": "background requests", "subdocument": "embedded pages", "frame": "embedded pages", "websocket": "live connections", "popup": "pop-ups", "ping": "pings", "beacon": "pings",
    ]

    private static func request(_ text: String) -> Meaning {
        let isException = text.hasPrefix("@@"), body = isException ? String(text.dropFirst(2)) : text
        // A line from a hosts file.
        if let space = body.firstIndex(where: \.isWhitespace) { return Meaning(summary: "Blocks everything from \(body[space...].trimmingCharacters(in: .whitespaces))") }
        let (pattern, options) = split(body)
        let sites = (options.value(["domain", "from"]) ?? "").split(separator: "|").filter { !$0.hasPrefix("~") }.map { $0.lowercased() }
        return Meaning(sites: sites, summary: summary(target(pattern), options, isException: isException))
    }

    private struct Options {
        var list: [String] = []

        /// What one of these options says. Empty if it is there without a value.
        func value(_ names: [String]) -> String? {
            for option in list {
                let parts = option.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
                if let name = parts.first, names.contains(String(name)) { return parts.count > 1 ? String(parts[1]) : "" }
            }
            return nil
        }
    }

    private static func summary(_ target: String?, _ options: Options, isException: Bool) -> String {
        let source = target ?? "anywhere", kinds = options.list.compactMap { Self.kinds[$0] }
        func value(_ names: String...) -> String? { options.value(names) }
        if value("badfilter") != nil { return "Switches off another rule" }
        if isException {
            if value("elemhide", "ehide", "generichide", "ghide", "specifichide", "shide") != nil { return "Hides nothing on \(source)" }
            if value("document", "doc") != nil { return "Blocks nothing on \(source)" }
            return kinds.isEmpty ? "Always allows \(source)" : "Always allows \(kinds.formatted(.list(type: .and))) from \(source)"
        }
        if let name = value("removeparam", "queryprune") {
            let place = target.map { " to \($0)" } ?? ""
            return name.isEmpty ? "Removes everything after the ? in links\(place)" : "Removes \(quoted(name)) from links\(place)"
        }
        if value("urlskip") != nil { return "Skips the detour through \(source)" }
        if value("csp", "permissions", "inline-script", "inline-font") != nil { return "Limits what \(target ?? "pages") may do" }
        if value("redirect", "redirect-rule", "rewrite") != nil { return "Swaps files from \(source) for harmless ones" }
        if value("document", "doc") != nil { return "Stops \(source) from opening" }
        return "Blocks \(kinds.isEmpty ? "everything" : kinds.formatted(.list(type: .and))) from \(source)"
    }

    /// Finds the `$` that starts the options. Addresses can contain others.
    private static func split(_ body: String) -> (Substring, Options) {
        guard let dollar = body.lastIndex(of: "$") else { return (body[...], Options()) }
        let tail = body[body.index(after: dollar)...]
        let name = tail.prefix { $0 != "," && $0 != "=" }
        guard !name.isEmpty, name.allSatisfy({ $0.isLowercase || $0.isNumber || $0 == "-" || $0 == "_" || $0 == "~" }) else { return (body[...], Options()) }
        return (body[..<dollar], Options(list: tail.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }))
    }

    /// Nil when the pattern fits every address.
    private static func target(_ pattern: Substring) -> String? {
        let plain = pattern.trimmingCharacters(in: CharacterSet(charactersIn: "|^*"))
        guard !plain.isEmpty else { return nil }
        guard pattern.hasPrefix("||") else { return "addresses with \(quoted(plain))" }
        return plain.hasSuffix("/") ? String(plain.dropLast()) : plain
    }
}

import Foundation

public struct FilterSource: Sendable {
    public var text: String
    /// Whether this list may use page fixes that can change anything on a page.
    public var isTrusted: Bool
    public init(text: String, isTrusted: Bool = false) {
        self.text = text
        self.isTrusted = isTrusted
    }
}

public struct CompiledFilters: Sendable {
    public struct Document: Sendable {
        public var name: String
        /// Rules for WebKit, ready to compile.
        public var json: String
        public var rules: Int
    }
    public var documents: [Document] = []
    public var siteRules: [SiteRule] = []
    /// Classes and ids that hide their element on any page, such as `.ad-banner`. Only filled if they are kept separate.
    public var names: [String] = []
    /// How many filters Pontil can carry out, and how many it had to leave out.
    public var used = 0
    public var skipped = 0
    /// The same count for each source, in the order they came.
    public var usedBySource: [Int] = []
    /// Examples of what was left out, by reason.
    public var skippedLines: [String] = []
}

/// Turns filter lists into rules.
///
/// Requests and general hiding become WebKit content rules. WebKit runs those outside the page as one state machine, so
/// they cost almost nothing while browsing. Everything else becomes a rule for certain sites, looked up as a page opens.
public struct FilterCompiler {
    private let rulesPerDocument: Int
    private let keepsSkippedLines: Bool
    /// WebKit goes through all general hiding rules for every page and every frame. With thirteen thousand of them, that
    /// takes longer than the page itself. Nearly all need a certain class or id, so they can be looked up as pages use those.
    private let separatesNames: Bool

    public init(rulesPerDocument: Int = 40_000, keepsSkippedLines: Bool = false, separatesNames: Bool = false) {
        self.rulesPerDocument = rulesPerDocument
        self.keepsSkippedLines = keepsSkippedLines
        self.separatesNames = separatesNames
    }

    // MARK: State

    private var output = CompiledFilters()
    private var seen: Set<String> = []
    private var cancelled: Set<String> = []
    private var cancelledPatterns: Set<Substring> = []

    private var blocks: [String] = []
    /// Blocks with exceptions of their own. These come first in a document, so the exceptions affect nothing else.
    private var narrowBlocks: [String] = []
    private var importantBlocks: [String] = []
    private var exceptions: [String] = []
    private var pageExceptions: [String] = []
    private var hidingExceptions: [String] = []
    /// Whole hosts, kept apart so that a host inside another one needs no rule.
    private var blockedHosts: Set<String> = []
    private var blockedAsThirdParty: Set<String> = []

    private var generalSelectors: [String] = []
    private var generalExclusions: [String: [String]] = [:]
    private var shownEverywhere: Set<String> = []

    public static func compile(_ sources: [FilterSource], rulesPerDocument: Int = 40_000, keepsSkippedLines: Bool = false, separatesNames: Bool = false) -> CompiledFilters {
        var compiler = FilterCompiler(rulesPerDocument: rulesPerDocument, keepsSkippedLines: keepsSkippedLines, separatesNames: separatesNames)
        for source in sources where source.text.contains("badfilter") {
            FilterText.lines(source.text) { line in
                guard line.contains("badfilter"), let filter = NetworkFilter(line), filter.isBad else { return }
                compiler.cancelled.insert(NetworkFilter.key(line))
                compiler.cancelledPatterns.insert(NetworkFilter.divide(line).0)
            }
        }
        for source in sources {
            let before = compiler.output.used
            FilterText.lines(source.text) { line in
                if compiler.read(line, isTrusted: source.isTrusted) {
                    compiler.output.used += 1
                } else {
                    compiler.output.skipped += 1
                    if keepsSkippedLines { compiler.output.skippedLines.append(String(line)) }
                }
            }
            compiler.output.usedBySource.append(compiler.output.used - before)
        }
        return compiler.finish()
    }

    private mutating func read(_ line: Substring, isTrusted: Bool) -> Bool {
        if line.hasPrefix("[") { return true }
        if let (scope, marker, body) = Self.pageRule(line) { return readPageRule(scope, marker, body, isTrusted: isTrusted) }
        if line.hasPrefix("#") { return true }
        // Lists of servers come in the format of a hosts file.
        if let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            let address = line[..<space]
            guard address == "127.0.0.1" || address == "0.0.0.0" || address == "::1" || address == "::" else { return readRequest(line) }
            let host = FilterText.trimmed(line[space...]).prefix { $0 != " " && $0 != "#" && $0 != "\t" }
            guard FilterText.isHost(host), host.contains("."), host != "0.0.0.0" else { return true }
            return readRequest("||\(host)^$all")
        }
        return readRequest(line)
    }

    // MARK: Rules about pages

    /// Splits `example.com##.ad` into its parts.
    private static func pageRule(_ line: Substring) -> (Substring, Substring, Substring)? {
        guard let hash = line.utf8.firstIndex(of: 35) else { return nil }
        let tail = line[hash...]
        for marker in ["##", "#@#", "#?#", "#@?#", "#$#", "#$?#", "#@$#", "#%#"] as [Substring] where tail.hasPrefix(marker) {
            let scope = line[..<hash], body = tail.dropFirst(marker.count)
            guard !body.isEmpty, !scope.contains(" "), !scope.contains("$"), !scope.hasPrefix("|"), !scope.hasPrefix("@@") else { return nil }
            return (scope, marker, body)
        }
        return nil
    }

    private mutating func readPageRule(_ scope: Substring, _ marker: Substring, _ body: Substring, isTrusted: Bool) -> Bool {
        guard marker != "#%#", let hosts = Self.pageHosts(scope) else { return false }
        let isException = marker.contains("@")

        if body.hasPrefix("+js("), body.hasSuffix(")") {
            let arguments = Self.arguments(body.dropFirst(4).dropLast())
            guard let name = arguments.first else {
                guard isException, !hosts.included.isEmpty else { return false }
                return add(.fixNothing, "[]", hosts)
            }
            if !isException, !isTrusted, name.hasPrefix("trusted-") || ["rpnt", "replace-node-text"].contains(name) { return false }
            guard !hosts.included.isEmpty else { return false }
            return add(isException ? .fixNothing : .fix, FilterText.array(arguments), hosts)
        }
        if body.hasPrefix("^") {
            // Emptying a script as it arrives has the same effect as taking it out of the page's code.
            let opening = "^script:has-text("
            guard body.hasPrefix(opening), body.hasSuffix(")"), !hosts.included.isEmpty else { return false }
            return add(isException ? .fixNothing : .fix, FilterText.array(["remove-node-text", "script", String(body.dropFirst(opening.count).dropLast())]), hosts)
        }

        var text = String(body)
        if text.contains(":-abp-") { text = text.replacing(":-abp-has(", with: ":has(").replacing(":-abp-contains(", with: ":has-text(") }
        if text.contains(":contains(") { text = text.replacing(":contains(", with: ":has-text(") }
        guard !text.contains(":-abp-"), !text.contains("[-ext-"), !text.contains("[-abp-") else { return false }

        // `selector { declarations }`, as other blockers write it.
        if text.hasSuffix("}"), let brace = text.lastIndex(of: "{") {
            let selector = String(FilterText.trimmed(text[..<brace]))
            let declarations = FilterText.trimmed(text[text.index(after: brace)...].dropLast())
            if declarations.replacing(" ", with: "").hasPrefix("remove:true") { text = selector + ":remove()" }
            else { text = "\(selector):style(\(declarations))" }
        } else if marker.contains("$") {
            return false
        }

        guard Self.isSafe(text) else { return false }
        if !Self.isSmart(text) {
            if hosts.included.isEmpty { return hideEverywhere(text, except: hosts.excluded, isException: isException) }
            if isException { generalExclusions[text, default: []] += hosts.included }
            return add(isException ? .showOne : .hide, text, hosts)
        }
        guard !hosts.included.isEmpty else { return false }
        if text.hasSuffix(")"), let style = text.range(of: ":style("), !Self.isSmart(String(text[..<style.lowerBound])) {
            let declarations = text[style.upperBound...].dropLast(), lower = declarations.lowercased()
            guard !["url(", "image-set", "\\", "/*", "{", "}", "expression"].contains(where: lower.contains) else { return false }
            return add(isException ? .showOne : .style, "\(text[..<style.lowerBound]){\(declarations)}", hosts)
        }
        return add(isException ? .showOne : .smart, text, hosts)
    }

    private mutating func hideEverywhere(_ selector: String, except hosts: [String], isException: Bool) -> Bool {
        if isException {
            shownEverywhere.insert(selector)
            return true
        }
        if !hosts.isEmpty { generalExclusions[selector, default: []] += hosts }
        if seen.insert("##" + selector).inserted { generalSelectors.append(selector) }
        return true
    }

    private static func pageHosts(_ scope: Substring) -> NetworkFilter.Hosts? {
        var result = NetworkFilter.Hosts()
        for part in scope.split(separator: ",") {
            var host = FilterText.trimmed(part)
            if host == "*" { continue }
            let isExcluded = host.hasPrefix("~")
            if isExcluded { host = host.dropFirst() }
            let coversFrames = host.hasSuffix(">>")
            if coversFrames { host = host.dropLast(2) }
            guard FilterText.isHostOrFamily(host) else {
                if isExcluded { return nil }
                continue
            }
            let name = (coversFrames ? ">" : "") + host.lowercased()
            if isExcluded { result.excluded.append(name) } else { result.included.append(name) }
        }
        // Rules for hosts that cannot be read must not turn into rules for every page.
        return result.isEmpty && !scope.isEmpty && scope != "*" ? nil : result
    }

    private static let smartParts = [
        ":has-text(", ":matches-css", ":matches-attr(", ":matches-path(", ":matches-prop(", ":matches-media(", ":min-text-length(",
        ":others(", ":remove(", ":remove-attr(", ":remove-class(", ":style(", ":upward(", ":nth-ancestor(", ":watch-attr", ":xpath(",
        ":shadow(", ":if(", ":if-not(",
    ]
    private static func isSmart(_ text: String) -> Bool {
        text.contains(":") && (smartParts.contains(where: text.contains) || hasNestedHas(text))
    }

    /// CSS does not allow `:has()` inside `:has()`.
    private static func hasNestedHas(_ text: String) -> Bool {
        var rest = Substring(text)
        while let outer = rest.range(of: ":has(") {
            var depth = 1
            var index = outer.upperBound
            while index < rest.endIndex, depth > 0 {
                if rest[index] == "(" { depth += 1 } else if rest[index] == ")" { depth -= 1 }
                else if rest[index] == ":", rest[index...].hasPrefix(":has(") { return true }
                index = rest.index(after: index)
            }
            rest = rest[outer.upperBound...]
        }
        return false
    }

    /// A selector must not be able to end its own rule and start another.
    private static func isSafe(_ text: String) -> Bool {
        var depth = 0, quote: UInt8 = 0, isEscaped = false
        for byte in text.utf8 {
            if isEscaped {
                isEscaped = false
                continue
            }
            if byte == UInt8(ascii: "\\") { isEscaped = true }
            else if quote != 0 { if byte == quote { quote = 0 } }
            else {
                switch byte {
                case UInt8(ascii: "\""), UInt8(ascii: "'"): quote = byte
                case UInt8(ascii: "("), UInt8(ascii: "["): depth += 1
                case UInt8(ascii: ")"), UInt8(ascii: "]"):
                    depth -= 1
                    if depth < 0 { return false }
                case UInt8(ascii: "{"), UInt8(ascii: "}"), UInt8(ascii: "\n"): if !isSmart(text) { return false }
                default: break
                }
            }
        }
        // Expressions inside `:has-text(/…/)` may hold an unpaired quote.
        return (depth == 0 && quote == 0 && !isEscaped) || isSmart(text)
    }

    /// Reads `set, ads.shown, "a, b"`. Commas can be escaped or quoted.
    static func arguments(_ text: Substring) -> [String] {
        var result: [String] = [], rest = FilterText.trimmed(text)
        if rest.isEmpty { return [] }
        while true {
            if let quote = rest.first, "\"'`".contains(quote) {
                // A quoted argument ends at the same quote, followed by a comma or the end.
                var index = rest.index(after: rest.startIndex), end: Substring.Index?
                while index < rest.endIndex {
                    if rest[index] == "\\", rest.index(after: index) < rest.endIndex { index = rest.index(after: index) }
                    else if rest[index] == quote {
                        let after = FilterText.trimmed(rest[rest.index(after: index)...])
                        if after.isEmpty || after.hasPrefix(",") {
                            end = index
                            break
                        }
                    }
                    index = rest.index(after: index)
                }
                if let end {
                    result.append(String(rest[rest.index(after: rest.startIndex)..<end]).replacing("\\\(quote)", with: "\(quote)"))
                    let after = FilterText.trimmed(rest[rest.index(after: end)...])
                    if after.isEmpty { return result }
                    rest = FilterText.trimmed(after.dropFirst())
                    continue
                }
            }
            let pieces = FilterText.split(rest, at: ",")
            result.append(String(FilterText.trimmed(pieces[0])).replacing("\\,", with: ","))
            guard pieces.count > 1 else { return result }
            rest = FilterText.trimmed(rest[pieces[1].startIndex...])
        }
    }

    private mutating func add(_ kind: SiteRule.Kind, _ text: String, _ hosts: NetworkFilter.Hosts) -> Bool {
        output.siteRules.append(SiteRule(kind: kind, text: text, hosts: hosts.included, excluded: hosts.excluded))
        return true
    }

    // MARK: Rules about requests

    private mutating func readRequest(_ line: Substring) -> Bool {
        guard let filter = NetworkFilter(line) else { return false }
        if filter.isBad { return true }
        if !cancelledPatterns.isEmpty, cancelledPatterns.contains((filter.isException ? "@@" : "") + filter.pattern), cancelled.contains(NetworkFilter.key(line)) { return true }

        if filter.parameter != nil || filter.skip != nil { return addAddressRule(filter) }
        if filter.hidesNothingGeneric || filter.hidesNothingSpecific { return addHidingException(filter) }
        if let policy = filter.policy {
            guard !filter.isException, let hosts = pageHosts(for: filter) else { return false }
            return add(.policy, policy, hosts)
        }
        if filter.isException, filter.isDocument { return addTrust(filter) }

        var isUsed = false
        if !filter.isException, filter.isDocument || filter.isEverything { isUsed = addStop(filter) }
        if let standIn = filter.standIn {
            if !filter.isException, standIn != "none" { isUsed = addStandIn(standIn, filter) || isUsed }
            // An exception to a stand-in is not an exception to the block.
            if filter.onlyStandsIn || filter.isException { return true }
        }
        if filter.isDocument, filter.types.isEmpty, !filter.isEverything { return isUsed }
        return addBlock(filter) || isUsed
    }

    /// Where a rule about pages applies: the host in the pattern, or the ones in the options.
    private func pageHosts(for filter: NetworkFilter) -> NetworkFilter.Hosts? {
        var excluded = filter.pages.excluded + filter.destinations.excluded
        excluded = Array(Set(excluded))
        if let host = filter.host { return .init(included: [host.name], excluded: excluded) }
        if !filter.destinations.included.isEmpty { return .init(included: filter.destinations.included, excluded: excluded) }
        if !filter.pages.included.isEmpty { return .init(included: filter.pages.included, excluded: excluded) }
        return nil
    }

    /// The rest of the pattern, when the host alone does not say it all.
    private func address(_ filter: NetworkFilter) -> String { filter.host?.isWhole == true ? "" : AddressPattern.full(filter) }

    private mutating func addStop(_ filter: NetworkFilter) -> Bool {
        if let hosts = pageHosts(for: filter) { return add(.stop, address(filter), hosts) }
        // Such as `||fake-bank-*.example^`. These are few, and checked for every page.
        guard filter.pattern.hasPrefix("||"), filter.pattern.count > 8, !filter.isEverything else { return false }
        return add(.stop, AddressPattern.full(filter), .init(included: ["*"], excluded: filter.destinations.excluded))
    }

    private mutating func addAddressRule(_ filter: NetworkFilter) -> Bool {
        // Only the page's own address can be changed, so rules for other requests have no use.
        guard filter.types.isEmpty || filter.isDocument else { return false }
        let hosts = pageHosts(for: filter) ?? .init(included: ["*"], excluded: filter.destinations.excluded + filter.pages.excluded)
        if let steps = filter.skip {
            guard !filter.isException else { return false }
            return add(.skip, steps + "\n" + address(filter), hosts)
        }
        guard let name = filter.parameter, !name.hasPrefix("~") else { return false }
        return add(filter.isException ? .keepParameter : .parameter, name + "\n" + address(filter), hosts)
    }

    private mutating func addTrust(_ filter: NetworkFilter) -> Bool {
        guard let hosts = pageHosts(for: filter), let conditions = topConditions(filter) else { return false }
        for condition in conditions { pageExceptions.append(Self.rule("\"url-filter\":\".*\"\(condition)", "ignore-previous-rules")) }
        return add(.trust, address(filter), hosts)
    }

    private mutating func addHidingException(_ filter: NetworkFilter) -> Bool {
        guard let hosts = pageHosts(for: filter) else { return false }
        if filter.hidesNothingGeneric {
            guard let conditions = topConditions(filter) else { return false }
            for condition in conditions { hidingExceptions.append(Self.rule("\"url-filter\":\".*\"\(condition)", "ignore-previous-rules")) }
            _ = add(.showGeneral, address(filter), hosts)
        }
        return filter.hidesNothingSpecific ? add(.show, address(filter), hosts) : true
    }

    /// Conditions on the page that a filter names by its own address.
    private func topConditions(_ filter: NetworkFilter) -> [String]? {
        if let host = filter.host, host.isWhole { return Self.conditions([host.name]) }
        if filter.pattern.isEmpty || filter.pattern == "*" {
            let hosts = filter.pages.included + filter.destinations.included
            return hosts.isEmpty ? nil : Self.conditions(hosts)
        }
        guard let patterns = AddressPattern.webKit(filter), !patterns.isEmpty else { return nil }
        return [",\"if-top-url\":\(FilterText.array(patterns))"]
    }

    private mutating func addStandIn(_ name: String, _ filter: NetworkFilter) -> Bool {
        guard !filter.pages.included.isEmpty else { return true }
        let types = filter.types.isEmpty ? "[]" : FilterText.array(filter.types.sorted())
        let text = "{\"address\":\(FilterText.quoted(AddressPattern.full(filter))),\"types\":\(types),\"answer\":\(FilterText.quoted(name))}"
        return add(.standIn, text, filter.pages)
    }

    private mutating func addBlock(_ filter: NetworkFilter) -> Bool {
        var types = filter.types
        if filter.isEverything { types = Set(NetworkFilter.allTypes).union(["popup"]) }
        if types.isEmpty { types = Set(NetworkFilter.allTypes).subtracting(filter.excludedTypes) }
        guard !types.isEmpty else { return false }

        // Whole hosts are the most common rule by far.
        let isPlain = !filter.isException && !filter.isImportant && filter.pages.isEmpty && filter.destinations.isEmpty && !filter.isCaseSensitive
        if isPlain, types.count >= NetworkFilter.allTypes.count, let host = filter.host, host.isWhole, !host.name.hasSuffix(".*") {
            if types.contains("popup") {
                blocks.append(Self.rule("\"url-filter\":\(FilterText.quoted(AddressPattern.webKit(host: host.name))),\"resource-type\":[\"popup\"]", "block"))
            }
            if filter.party == nil { blockedHosts.insert(host.name) } else if filter.party == "third-party" { blockedAsThirdParty.insert(host.name) }
            if filter.party != "first-party" { return true }
        }

        guard var patterns = AddressPattern.webKit(filter) else { return false }
        if !filter.destinations.included.isEmpty {
            let hosts = filter.destinations.included
            if patterns.isEmpty {
                patterns = hosts.map(AddressPattern.webKit(host:))
            } else if filter.isPlainExpression {
                // Expressions for whole addresses already name the endings that `to=` repeats.
                guard hosts.allSatisfy({ !$0.contains(".") && filter.pattern.contains($0) }) else { return false }
            } else if filter.pattern.hasPrefix("|") {
                return false
            } else {
                patterns = hosts.flatMap { host in patterns.map { AddressPattern.webKit(host: host) + ".*" + $0 } }
            }
        }
        if patterns.isEmpty {
            guard !filter.pages.included.isEmpty else { return false }
            patterns = [".*"]
        }

        var limits = filter.isCaseSensitive ? ",\"url-filter-is-case-sensitive\":true" : ""
        let ordered = types.count == NetworkFilter.allTypes.count ? NetworkFilter.allTypes : types.sorted()
        limits += ",\"resource-type\":\(FilterText.array(ordered))"
        if let party = filter.party { limits += ",\"load-type\":[\"\(party)\"]" }

        let included = filter.pages.included, excluded = filter.pages.excluded
        var conditions = included.isEmpty ? [""] : Self.conditions(included)
        var needsOwnExceptions = !filter.destinations.excluded.isEmpty
        if included.isEmpty, !excluded.isEmpty, excluded.allSatisfy({ !$0.hasSuffix(".*") }) {
            conditions = [",\"unless-domain\":\(FilterText.array(excluded.map { "*" + $0 }))"]
        } else if !excluded.isEmpty {
            needsOwnExceptions = true
        }

        let action = filter.isException ? "ignore-previous-rules" : "block"
        let rules = patterns.flatMap { pattern in conditions.map { Self.rule("\"url-filter\":\(FilterText.quoted(pattern))\(limits)\($0)", action) } }
        if filter.isException {
            // Exceptions to an exception have no equivalent. Leaving the exception out would break sites, so it stays whole.
            exceptions += rules
            return true
        }
        if needsOwnExceptions {
            narrowBlocks += rules
            for host in filter.destinations.excluded {
                for condition in conditions {
                    narrowBlocks.append(Self.rule("\"url-filter\":\(FilterText.quoted(AddressPattern.webKit(host: host)))\(limits)\(condition)", "ignore-previous-rules"))
                }
            }
            if !(included.isEmpty && conditions != [""]), !excluded.isEmpty {
                for pattern in patterns {
                    for condition in Self.conditions(excluded) {
                        narrowBlocks.append(Self.rule("\"url-filter\":\(FilterText.quoted(pattern))\(limits)\(condition)", "ignore-previous-rules"))
                    }
                }
            }
            return true
        }
        if filter.isImportant { importantBlocks += rules } else { blocks += rules }
        return true
    }

    // MARK: Writing

    private static func rule(_ trigger: String, _ action: String) -> String {
        "{\"trigger\":{\(trigger)},\"action\":{\"type\":\"\(action)\"}}"
    }

    /// WebKit takes one condition per rule: plain hosts as a list, families such as `example.*` as patterns.
    private static func conditions(_ hosts: [String]) -> [String] {
        var result: [String] = []
        let plain = hosts.filter { !$0.hasSuffix(".*") }, families = hosts.filter { $0.hasSuffix(".*") }
        if !plain.isEmpty { result.append(",\"if-domain\":\(FilterText.array(plain.map { "*" + $0 }))") }
        if !families.isEmpty { result.append(",\"if-top-url\":\(FilterText.array(families.map(AddressPattern.webKit(host:))))") }
        return result
    }

    /// `.ad-banner` or `#ad-banner`, and nothing else.
    static func isName(_ selector: String) -> Bool {
        guard let first = selector.utf8.first, first == UInt8(ascii: ".") || first == UInt8(ascii: "#"), selector.utf8.count > 1 else { return false }
        return selector.utf8.dropFirst().allSatisfy(isNameByte)
    }

    /// A class or id without which a selector can't find anything. `nil` if it has none, or is too unusual to tell.
    static func name(in selector: String) -> String? {
        let bytes = Array(selector.utf8)
        var index = 0, depth = 0, quote: UInt8 = 0, found: String?
        while index < bytes.count {
            let byte = bytes[index]
            if byte == UInt8(ascii: "\\") { return nil }
            if quote != 0 {
                if byte == quote { quote = 0 }
            } else if byte == UInt8(ascii: "\"") || byte == UInt8(ascii: "'") {
                quote = byte
            } else if byte == UInt8(ascii: "[") || byte == UInt8(ascii: "(") {
                depth += 1
            } else if byte == UInt8(ascii: "]") || byte == UInt8(ascii: ")") {
                depth -= 1
            } else if depth == 0, byte == UInt8(ascii: ",") {
                return nil
            } else if depth == 0, byte == UInt8(ascii: ".") || byte == UInt8(ascii: "#") {
                var end = index + 1
                while end < bytes.count, isNameByte(bytes[end]) { end += 1 }
                // Letters beyond the plain ones are fine for a page, but not worth the trouble here.
                if end == index + 1 || (end < bytes.count && bytes[end] >= 0x80) { return nil }
                if found == nil { found = String(decoding: bytes[index..<end], as: UTF8.self) }
                index = end
                continue
            }
            index += 1
        }
        return found
    }

    private static func isNameByte(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a")...UInt8(ascii: "z"), UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "_"): true
        default: false
        }
    }

    private static func hide(_ selector: String, _ condition: String = "") -> String {
        "{\"trigger\":{\"url-filter\":\".*\"\(condition)},\"action\":{\"type\":\"css-display-none\",\"selector\":\(FilterText.quoted(selector))}}"
    }

    private static func isInside(_ host: String, _ hosts: Set<String>) -> Bool {
        var rest = Substring(host)
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if hosts.contains(String(rest)) { return true }
        }
        return false
    }

    private mutating func finish() -> CompiledFilters {
        let types = ",\"resource-type\":\(FilterText.array(NetworkFilter.allTypes))"
        var wholeHosts: [String] = []
        for host in blockedHosts.sorted() where !Self.isInside(host, blockedHosts) {
            wholeHosts.append(Self.rule("\"url-filter\":\(FilterText.quoted(AddressPattern.webKit(host: host)))\(types)", "block"))
        }
        for host in blockedAsThirdParty.sorted()
        where !blockedHosts.contains(host) && !Self.isInside(host, blockedHosts) && !Self.isInside(host, blockedAsThirdParty) {
            wholeHosts.append(Self.rule("\"url-filter\":\(FilterText.quoted(AddressPattern.webKit(host: host)))\(types),\"load-type\":[\"third-party\"]", "block"))
        }

        var hiding: [String] = [], group: [String] = []
        func flush() {
            guard !group.isEmpty else { return }
            hiding.append(Self.hide(group.joined(separator: ", ")))
            group.removeAll(keepingCapacity: true)
        }
        for selector in generalSelectors where !shownEverywhere.contains(selector) {
            let exclusions = generalExclusions[selector]
            if separatesNames {
                if exclusions == nil, Self.isName(selector) {
                    output.names.append(selector)
                } else {
                    output.siteRules.append(SiteRule(kind: .general, text: selector, hosts: [Self.name(in: selector) ?? SiteLookup.everyPage], excluded: exclusions ?? []))
                }
                continue
            }
            guard let hosts = exclusions else {
                group.append(selector)
                if group.count == 100 { flush() }
                continue
            }
            let plain = hosts.filter { !$0.hasSuffix(".*") && !$0.hasPrefix(">") }
            if plain.count == hosts.count {
                hiding.append(Self.hide(selector, ",\"unless-domain\":\(FilterText.array(plain.map { "*" + $0 }))"))
            } else {
                let patterns = hosts.map { AddressPattern.webKit(host: $0.hasPrefix(">") ? String($0.dropFirst()) : $0) }
                hiding.append(Self.hide(selector, ",\"unless-top-url\":\(FilterText.array(patterns))"))
            }
        }
        flush()

        let allowed = Self.unique(exceptions) + Self.unique(pageExceptions)
        output.documents = documents("narrow", narrowBlocks, allowed)
            + documents("block", Self.unique(wholeHosts + blocks), allowed)
            + documents("important", Self.unique(importantBlocks), Self.unique(pageExceptions))
            + documents("hide", hiding, Self.unique(hidingExceptions) + Self.unique(pageExceptions))
        return output
    }

    private static func unique(_ rules: [String]) -> [String] {
        var seen: Set<String> = []
        return rules.filter { seen.insert($0).inserted }
    }

    /// An exception only affects rules in the same document, so every document carries all of them.
    private func documents(_ name: String, _ rules: [String], _ exceptions: [String]) -> [CompiledFilters.Document] {
        guard !rules.isEmpty else { return [] }
        let size = max(rulesPerDocument - exceptions.count, rulesPerDocument / 4)
        return stride(from: 0, to: rules.count, by: size).enumerated().map { index, start in
            let slice = Array(rules[start..<min(start + size, rules.count)]) + exceptions
            return .init(name: "\(name)-\(index)", json: "[" + slice.joined(separator: ",") + "]", rules: slice.count)
        }
    }
}

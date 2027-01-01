import Foundation

extension LinkRule {
    /// What a pattern means. Hosts are compared as names, never letter by letter, so `github.com` covers
    /// `gist.github.com` but not `evilgithub.com` or `github.com.evil.org`.
    struct Target: Equatable {
        /// Empty for every site.
        var host = ""
        var port: Int?
        /// Empty for every page. Without a `*`, everything below it counts too.
        var path = ""
    }

    /// Nil for text that says nothing about a site. Whether a link uses http or https makes no difference.
    static func read(_ pattern: String) -> Target? {
        var rest = Substring(pattern.trimmingCharacters(in: .whitespacesAndNewlines)), hasScheme = false
        guard !rest.isEmpty, !rest.contains(where: \.isWhitespace) else { return nil }
        if let mark = rest.range(of: "://") {
            let scheme = rest[..<mark.lowerBound].lowercased()
            if !scheme.contains("/"), !scheme.contains("?") {
                guard ["http", "https", "http*", "*"].contains(scheme) else { return nil }
                rest = rest[mark.upperBound...]
                hasScheme = true
            }
        }
        let name = rest.prefix { $0 != "/" && $0 != "?" && $0 != "#" }
        let path = String(rest.dropFirst(name.count).prefix { $0 != "#" })
        var target = Target(), host = name.lowercased()
        if path != "/", path != "/*" { target.path = (path.removingPercentEncoding ?? path).lowercased() }
        if host == "*" { return target }
        if host.hasPrefix("*.") { host.removeFirst(2) }
        if host.hasSuffix("*") {
            // `github.com*` means the whole site. Taken literally, it would also cover github.com.evil.org.
            guard path.isEmpty else { return nil }
            host.removeLast()
            guard !host.hasSuffix(".") else { return nil }
        }
        if let colon = host.lastIndex(of: ":") {
            guard let port = UInt16(host[host.index(after: colon)...]), port > 0 else { return nil }
            target.port = Int(port)
            host = String(host[..<colon])
        }
        guard let plain = plainHost(host), plain.contains(".") || plain == "localhost" || target.port != nil || hasScheme else { return nil }
        target.host = plain
        return target
    }

    private static func plainHost(_ typed: String) -> String? {
        var host = typed.hasSuffix(".") ? String(typed.dropLast()) : typed
        if host.hasPrefix("www."), host.dropFirst(4).contains(".") { host.removeFirst(4) }
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.allSatisfy({ label in !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" } }) else { return nil }
        // Links spell names such as münchen.de in plain letters.
        return host.allSatisfy(\.isASCII) ? host : URL(string: "https://\(host)")?.host()?.lowercased()
    }

    public func matches(_ url: URL) -> Bool {
        guard url.isWeb, let target = Self.read(pattern), var host = url.host()?.lowercased(), !host.isEmpty else { return false }
        if host.hasSuffix(".") { host.removeLast() }
        if !target.host.isEmpty, host != target.host {
            // A name on the local network, such as `wiki`, is also an ending that anyone can register under.
            let coversMore = target.host.contains(".") || target.host == "localhost"
            guard coversMore, host.hasSuffix("." + target.host) else { return false }
        }
        if let port = target.port, port != url.port ?? (url.scheme == "https" ? 443 : 80) { return false }
        guard !target.path.isEmpty else { return true }
        var place = url.path(percentEncoded: false)
        if place.isEmpty { place = "/" }
        if let query = url.query(percentEncoded: false) { place += "?" + query }
        return Self.covers(target.path, place.lowercased())
    }

    private static func covers(_ path: String, _ place: String) -> Bool {
        if path.contains("*") {
            if fits(path, place) { return true }
            // `/work/*` is about everything in there, and that includes the page at `/work` itself.
            return path.count > 2 && path.hasSuffix("/*") && covers(String(path.dropLast(2)), place)
        }
        let folder = path.hasSuffix("/") ? path : path + "/"
        return place == path || place.hasPrefix(folder) || place + "/" == path || place.hasPrefix(path + (path.contains("?") ? "&" : "?"))
    }

    /// Whether the whole text fits a pattern in which `*` stands for anything.
    private static func fits(_ pattern: String, _ text: String) -> Bool {
        let parts = pattern.split(separator: "*", omittingEmptySubsequences: false)
        guard let first = parts.first, let last = parts.last, parts.count > 1 else { return pattern == text }
        guard text.hasPrefix(first) else { return false }
        var rest = text.dropFirst(first.count)
        for part in parts.dropFirst().dropLast() where !part.isEmpty {
            guard let found = rest.range(of: part) else { return false }
            rest = rest[found.upperBound...]
        }
        return rest.hasSuffix(last)
    }

    /// The shortest way to write the same rule, such as `github.com` for `https://GitHub.com*`. Nil if there is no site in it.
    public static func normalized(_ text: String) -> String? {
        guard let target = read(text) else { return nil }
        let typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Shortened, these would turn into something nobody typed, or lose what makes them a site.
        guard typed.allSatisfy(\.isASCII), target.host.isEmpty || target.host.contains(".") || target.host == "localhost" || target.port != nil else { return typed }
        let host = target.host.isEmpty ? "*" : target.host, port = target.port.map { ":\($0)" } ?? ""
        return host + port + target.path
    }
}

extension Sequence where Element == LinkRule {
    /// The first rule that is on and matches decides.
    public func first(for url: URL) -> LinkRule? { first(where: { $0.isOn && $0.matches(url) }) }
}

extension Array where Element == LinkRule {
    /// The rule about a whole site, if there is one.
    public func rule(forSite host: String) -> LinkRule? { first(where: { LinkRule.normalized($0.pattern) == host }) }

    /// Chooses the Space for a whole site, or none.
    public mutating func setSpace(_ space: UUID?, forSite host: String) {
        if let index = firstIndex(where: { LinkRule.normalized($0.pattern) == host }) {
            guard let space else {
                remove(at: index)
                return
            }
            self[index].spaceID = space
            self[index].isOn = true
        } else if let space {
            // Rules about a part of the site still have to come first, or they would never get a turn.
            let narrower = lastIndex(where: { rule in
                guard let other = LinkRule.read(rule.pattern)?.host else { return false }
                return other == host || other.hasSuffix("." + host)
            })
            insert(LinkRule(pattern: host, spaceID: space), at: narrower.map { $0 + 1 } ?? 0)
        }
    }
}

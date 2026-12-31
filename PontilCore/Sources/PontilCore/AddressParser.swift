import Foundation

/// Decides whether typed text is an address or a search.
public enum AddressParser {
    public enum Destination: Equatable, Sendable {
        case address(URL)
        case search(String)
    }

    private static let directSchemes: Set<String> = ["http", "https", "file", "about", "webkit-extension", "chrome-extension", "data", "blob"]
    private static let fileExtensions: Set<String> = [
        "js", "ts", "py", "rb", "rs", "swift", "md", "txt", "json", "html", "css", "cpp", "java", "kt", "pdf", "png",
        "jpg", "exe", "dmg", "zip", "csv", "xml", "yml", "yaml", "toml", "log",
    ]

    public static func parse(_ input: String) -> Destination? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // "? weather" always searches, even when the rest looks like an address.
        if text.hasPrefix("?") {
            let query = text.dropFirst().trimmingCharacters(in: .whitespaces)
            return query.isEmpty ? nil : .search(query)
        }
        if let colon = text.firstIndex(of: ":") {
            let scheme = text[..<colon].lowercased()
            if directSchemes.contains(scheme), let url = URL(string: text), url.scheme != nil {
                let isWeb = scheme == "http" || scheme == "https"
                return !isWeb || url.host()?.isEmpty == false ? .address(url) : .search(text)
            }
        }
        guard !text.contains(where: \.isWhitespace) else { return .search(text) }
        guard !text.contains("@") || text.contains("/") else { return .search(text) }

        let hostAndPort = text.prefix { !"/?#".contains($0) }
        let pieces = hostAndPort.split(separator: ":", omittingEmptySubsequences: false)
        let isIPv6 = hostAndPort.hasPrefix("[") && hostAndPort.contains("]")
        guard isIPv6 || pieces.count <= 2 else { return .search(text) }
        let host = isIPv6 ? String(hostAndPort) : String(pieces[0]).lowercased()
        let port = !isIPv6 && pieces.count == 2 ? String(pieces[1]) : nil
        if let port, UInt16(port) == nil { return .search(text) }

        let isLocal = host == "localhost" || host.hasSuffix(".localhost") || host.hasSuffix(".local")
            || isIPv6 || isIPv4(host) || (port != nil && !host.contains("."))
        if isLocal { return URL(string: "http://\(text)").map(Destination.address) ?? .search(text) }
        guard looksLikeDomain(host, isBare: text.count == host.count) else {
            return .search(text)
        }
        return URL(string: "https://\(text)").map(Destination.address) ?? .search(text)
    }

    /// The site in typed text, for lists of sites. Nil if there is none.
    public static func host(in input: String) -> String? {
        guard case .address(let url) = parse(input), url.isWeb, url.host()?.isEmpty == false else { return nil }
        return url.displayHost
    }

    private static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        return parts.count == 4 && parts.allSatisfy { UInt8($0) != nil }
    }

    private static func looksLikeDomain(_ host: String, isBare: Bool) -> Bool {
        let labels = host.split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2 else { return false }
        for label in labels {
            guard !label.isEmpty, label.count <= 63, !label.hasPrefix("-"), !label.hasSuffix("-"),
                label.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" })
            else { return false }
        }
        let last = String(labels.last!)
        guard last.count >= 2, last.contains(where: \.isLetter) else { return false }
        // "main.py" is far more often a question than a website in Paraguay.
        if labels.count == 2, isBare, fileExtensions.contains(last) { return false }
        return true
    }
}

extension URL {
    /// The host without a leading "www.", for display and per-site choices.
    public var displayHost: String {
        guard let host = host()?.lowercased() else { return scheme == "file" ? lastPathComponent : absoluteString }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    public var isWeb: Bool { scheme == "http" || scheme == "https" }
}

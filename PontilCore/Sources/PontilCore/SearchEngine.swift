import Foundation

public enum SearchEngine: String, Codable, Sendable, CaseIterable, Identifiable {
    case duckDuckGo, google, brave, bing, ecosia, kagi

    public var id: Self { self }

    public var name: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .brave: "Brave Search"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        case .kagi: "Kagi"
        }
    }

    public func searchURL(for query: String) -> URL {
        let base = switch self {
        case .duckDuckGo: "https://duckduckgo.com/"
        case .google: "https://www.google.com/search"
        case .brave: "https://search.brave.com/search"
        case .bing: "https://www.bing.com/search"
        case .ecosia: "https://www.ecosia.org/search"
        case .kagi: "https://kagi.com/search"
        }
        return Self.url(base, query)
    }

    /// Endpoints that answer in the OpenSearch suggestion format: `["query", ["one", "two"]]`.
    public func suggestionURL(for query: String) -> URL {
        switch self {
        case .google:
            Self.url("https://suggestqueries.google.com/complete/search", query, extra: ["client": "firefox"])
        case .brave: Self.url("https://search.brave.com/api/suggest", query)
        case .bing: Self.url("https://api.bing.com/osjson.aspx", query, name: "query")
        case .ecosia: Self.url("https://ac.ecosia.org/autocomplete", query, extra: ["type": "list"])
        case .kagi: Self.url("https://kagi.com/api/autosuggest", query)
        case .duckDuckGo: Self.url("https://duckduckgo.com/ac/", query, extra: ["type": "list"])
        }
    }

    public static func parseSuggestions(_ data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [Any], root.count > 1 else { return [] }
        return root[1] as? [String] ?? []
    }

    private static func url(
        _ base: String, _ query: String, name: String = "q", extra: [String: String] = [:]
    ) -> URL {
        var components = URLComponents(string: base)!
        components.queryItems = [URLQueryItem(name: name, value: query)]
            + extra.map { URLQueryItem(name: $0.key, value: $0.value) }
        // URLComponents leaves "+" alone, but servers read it as a space ("c++" would become "c  ").
        components.percentEncodedQuery = components.percentEncodedQuery?.replacing("+", with: "%2B")
        return components.url!
    }
}

import Foundation

public enum SearchEngine: String, Codable, Sendable, CaseIterable, Identifiable {
    case brave, google, duckDuckGo, bing, ecosia, kagi, startpage, custom

    public var id: Self { self }

    public var name: String {
        switch self {
        case .duckDuckGo: "DuckDuckGo"
        case .google: "Google"
        case .brave: "Brave Search"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        case .kagi: "Kagi"
        case .startpage: "Startpage"
        case .custom: "Your own"
        }
    }

    public func searchURL(for query: String) -> URL {
        let base: String
        switch self {
        case .duckDuckGo: base = "https://duckduckgo.com/"
        case .google: base = "https://www.google.com/search"
        case .brave: base = "https://search.brave.com/search"
        case .bing: base = "https://www.bing.com/search"
        case .ecosia: base = "https://www.ecosia.org/search"
        case .kagi: base = "https://kagi.com/search"
        case .startpage: return Self.url("https://www.startpage.com/sp/search", query, name: "query")
        // Used only while the person's own address is missing or broken.
        case .custom: base = "https://search.brave.com/search"
        }
        return Self.url(base, query)
    }

    /// Fills `%s` in an address such as `https://example.com/?q=%s`.
    public static func customURL(_ template: String, for query: String) -> URL? {
        guard template.contains("%s"), let text = query.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
            let url = URL(string: template.trimmingCharacters(in: .whitespaces).replacing("%s", with: text)), url.isWeb, url.host() != nil
        else { return nil }
        return url
    }

    /// Endpoints that answer in the OpenSearch suggestion format: `["query", ["one", "two"]]`.
    public func suggestionURL(for query: String) -> URL {
        switch self {
        case .google:
            Self.url("https://suggestqueries.google.com/complete/search", query, extra: ["client": "firefox"])
        case .brave, .custom: Self.url("https://search.brave.com/api/suggest", query)
        case .startpage: Self.url("https://www.startpage.com/osuggestions", query)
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

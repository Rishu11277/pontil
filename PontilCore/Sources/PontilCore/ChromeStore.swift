import Foundation

/// Gets extensions from the Chrome Web Store, from the same address Chrome itself uses.
public enum ChromeStore {
    public static let page = URL(string: "https://chromewebstore.google.com/category/extensions")!
    private static let service = "https://clients2.google.com/service/update2/crx"
    /// The store leaves out extensions that need a newer Chrome than the one asking. Pontil checks what they need by itself.
    private static let version = "9999.0.9999.0"

    public struct Missing: LocalizedError {
        public var errorDescription: String? { "The Chrome Web Store has no download for this extension." }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    /// The extension that a page of the store is about.
    public static func id(in url: URL?) -> String? {
        guard let url, url.scheme == "https" else { return nil }
        let parts = url.pathComponents
        guard url.host() == "chromewebstore.google.com" && parts.contains("detail") || url.host() == "chrome.google.com" && parts.starts(with: ["/", "webstore", "detail"])
        else { return nil }
        return parts.last(where: ExtensionPackage.isID)
    }

    static func address(_ answer: String, _ items: [(id: String, version: String?)]) -> URL {
        // The value of each `x` is a small query of its own, so it is encoded a second time.
        let list = items.map { "&x=id%3D\($0.id)" + ($0.version.map { "%26v%3D\($0.filter { $0.isNumber || $0 == "." })" } ?? "%26installsource%3Dondemand") + "%26uc" }
        return URL(string: "\(service)?response=\(answer)&os=mac&arch=arm64&os_arch=arm64&prod=chromecrx&prodversion=\(version)&lang=en-US&acceptformat=crx3\(list.joined())")!
    }

    /// Downloads an extension and checks its maker's signature.
    public static func archive(of id: String) async throws -> Data {
        guard ExtensionPackage.isID(id) else { throw Missing() }
        let (data, response) = try await session.data(from: address("redirect", [(id, nil)]))
        guard (response as? HTTPURLResponse)?.statusCode == 200, !data.isEmpty else { throw Missing() }
        return try ExtensionPackage.verifiedArchive(from: data, id: id)
    }

    /// The versions the store has now, for extensions that have an update.
    public static func updates(for items: [(id: String, version: String)]) async -> [String: String] {
        guard !items.isEmpty, let (data, _) = try? await session.data(from: address("updatecheck", items.map { ($0.id, $0.version) })) else { return [:] }
        return updates(in: String(decoding: data, as: UTF8.self), for: items)
    }

    static func updates(in answer: String, for items: [(id: String, version: String)]) -> [String: String] {
        var result: [String: String] = [:]
        for app in answer.matches(of: /<app\s([^>]*)>(.*?)<\/app>/.dotMatchesNewlines()) {
            guard let id = app.1.firstMatch(of: /appid="([a-p]{32})"/)?.1, let known = items.first(where: { $0.id == id }),
                let check = app.2.firstMatch(of: /<updatecheck\s([^>]*)>/)?.1, let version = check.firstMatch(of: /(?:^|\s)version="([0-9.]+)"/)?.1
            else { continue }
            if String(version).compare(known.version, options: .numeric) == .orderedDescending { result[String(id)] = String(version) }
        }
        return result
    }
}

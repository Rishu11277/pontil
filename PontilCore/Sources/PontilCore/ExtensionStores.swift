import CryptoKit
import Foundation

/// An extension in one of the stores that Pontil can add from.
public enum StoreItem: Hashable, Sendable {
    case chrome(String), firefox(String)

    /// The extension that a page of a store is about.
    public init?(page url: URL?) {
        guard let url, url.scheme == "https" else { return nil }
        let parts = url.pathComponents
        switch url.host() {
        case "chromewebstore.google.com":
            guard parts.contains("detail"), let id = parts.last(where: ExtensionPackage.isID) else { return nil }
            self = .chrome(id)
        case "addons.mozilla.org":
            guard let index = parts.firstIndex(of: "addon"), parts.indices.contains(index + 1) else { return nil }
            self = .firefox(parts[index + 1])
        default: return nil
        }
    }

    /// What the store calls it.
    public var name: String {
        switch self {
        case .chrome(let name), .firefox(let name): name
        }
    }

    /// Downloads the extension and checks that nothing changed on the way. `maker` is the name its maker gave it, in Firefox's store.
    public func download() async throws -> (archive: Data, maker: String?) {
        switch self {
        case .chrome(let id): (try await ChromeStore.archive(of: id), nil)
        case .firefox(let name): try await FirefoxStore.archive(of: name)
        }
    }
}

private let session: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpShouldSetCookies = false
    configuration.httpCookieAcceptPolicy = .never
    configuration.timeoutIntervalForRequest = 30
    return URLSession(configuration: configuration)
}()

/// Gets extensions from Firefox Add-ons, through the interface that Mozilla offers for this.
public enum FirefoxStore {
    public static let page = URL(string: "https://addons.mozilla.org/firefox/extensions/")!
    private static let service = "https://addons.mozilla.org/api/v5/addons/"

    public enum Problem: LocalizedError {
        case missing, notAnExtension, damaged
        public var errorDescription: String? {
            switch self {
            case .missing: "Firefox Add-ons has no download for this extension."
            case .notAnExtension: "This is a Firefox theme, dictionary or language, not an extension."
            case .damaged: "The download is damaged, so Pontil didn't add it."
            }
        }
    }

    struct Addon: Decodable {
        struct Version: Decodable {
            struct File: Decodable {
                var url: URL
                var hash: String
            }
            var version: String
            var file: File
        }
        var guid: String
        var type: String
        var current_version: Version?
    }

    static func archive(of name: String) async throws -> (archive: Data, maker: String?) {
        guard let place = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_.@"))),
            let (data, _) = try? await session.data(from: URL(string: "\(service)addon/\(place)/")!), let addon = try? JSONDecoder().decode(Addon.self, from: data)
        else { throw Problem.missing }
        guard addon.type == "extension" else { throw Problem.notAnExtension }
        guard let file = addon.current_version?.file, file.url.host() == page.host(), file.url.scheme == "https" else { throw Problem.missing }
        let (archive, response) = try await session.data(from: file.url)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw Problem.missing }
        guard file.hash == "sha256:" + SHA256.hash(data: archive).map({ String(format: "%02x", $0) }).joined() else { throw Problem.damaged }
        return (try ExtensionPackage.archive(from: archive), addon.guid)
    }

    /// The versions the store has now, for extensions that have an update.
    public static func updates(for items: [(id: String, version: String)]) async -> [String: String] {
        struct Answer: Decodable { var results: [Addon] }
        let list = items.map(\.id).joined(separator: ",").addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_."))) ?? ""
        guard !items.isEmpty, let (data, _) = try? await session.data(from: URL(string: "\(service)search/?page_size=50&guid=\(list)")!),
            let answer = try? JSONDecoder().decode(Answer.self, from: data)
        else { return [:] }
        var result: [String: String] = [:]
        for addon in answer.results {
            guard let known = items.first(where: { $0.id == addon.guid }), let version = addon.current_version?.version else { continue }
            if version.compare(known.version, options: .numeric) == .orderedDescending { result[addon.guid] = version }
        }
        return result
    }
}

/// Gets extensions from the Chrome Web Store, from the same address Chrome itself uses.
public enum ChromeStore {
    public static let page = URL(string: "https://chromewebstore.google.com/category/extensions")!
    private static let service = "https://clients2.google.com/service/update2/crx"
    /// The store leaves out extensions that need a newer Chrome than the one asking. Pontil checks what they need by itself.
    private static let version = "9999.0.9999.0"

    public struct Missing: LocalizedError {
        public var errorDescription: String? { "The Chrome Web Store has no download for this extension." }
    }

    static func address(_ answer: String, _ items: [(id: String, version: String?)]) -> URL {
        // The value of each `x` is a small query of its own, so it is encoded a second time.
        let list = items.map { "&x=id%3D\($0.id)" + ($0.version.map { "%26v%3D\($0.filter { $0.isNumber || $0 == "." })" } ?? "%26installsource%3Dondemand") + "%26uc" }
        return URL(string: "\(service)?response=\(answer)&os=mac&arch=arm64&os_arch=arm64&prod=chromecrx&prodversion=\(version)&lang=en-US&acceptformat=crx3\(list.joined())")!
    }

    /// Downloads an extension and checks its maker's signature.
    static func archive(of id: String) async throws -> Data {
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

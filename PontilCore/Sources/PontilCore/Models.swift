import CryptoKit
import Foundation

/// The kinds of data that live in the local store and travel through encrypted sync.
public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case space, pin, bookmark, history, settings, deviceTabs, login, extensionInfo, extensionPart

    /// Kinds that are also encrypted inside the local database.
    var isSensitive: Bool { self == .login }
}

/// A named context for tabs. An isolated Space keeps its own cookies and logins.
public struct Space: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var name: String
    public var symbol: String
    public var tint: Tint
    public var order: Double
    public var isIsolated: Bool

    public init(
        id: UUID = UUID(), name: String, symbol: String, tint: Tint,
        order: Double = 0, isIsolated: Bool = false
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.tint = tint
        self.order = order
        self.isIsolated = isIsolated
    }

    public enum Tint: String, Codable, Sendable, CaseIterable {
        case ember, amber, moss, lagoon, cobalt, iris, rose, smoke
    }
}

/// A page kept permanently at the top of a Space.
public struct Pin: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var spaceID: UUID
    public var url: URL
    public var title: String
    public var order: Double

    public init(id: UUID = UUID(), spaceID: UUID, url: URL, title: String, order: Double) {
        self.id = id
        self.spaceID = spaceID
        self.url = url
        self.title = title
        self.order = order
    }
}

public struct Bookmark: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var url: URL
    public var title: String
    public var folder: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), url: URL, title: String, folder: String? = nil, createdAt: Date = .now) {
        self.id = id
        self.url = url
        self.title = title
        self.folder = folder
        self.createdAt = createdAt
    }
}

public struct HistoryEntry: Codable, Identifiable, Sendable, Hashable {
    public var url: URL
    public var title: String
    public var visits: Int
    public var lastVisit: Date
    public var id: URL { url }

    public init(url: URL, title: String, visits: Int, lastVisit: Date) {
        self.url = url
        self.title = title
        self.visits = visits
        self.lastVisit = lastVisit
    }
}

/// The tabs that are open on one Mac, so another Mac can pick them up.
public struct DeviceTabs: Codable, Identifiable, Sendable, Hashable {
    public struct Item: Codable, Sendable, Hashable {
        public var url: URL
        public var title: String
        public init(url: URL, title: String) {
            self.url = url
            self.title = title
        }
    }

    public var id: String
    public var name: String
    public var tabs: [Item]

    public init(id: String, name: String, tabs: [Item]) {
        self.id = id
        self.name = name
        self.tabs = tabs
    }
}

/// A saved username and password.
public struct Login: Codable, Identifiable, Sendable, Hashable {
    public var host: String
    public var username: String
    public var password: String

    public init(host: String, username: String, password: String) {
        self.host = host
        self.username = username
        self.password = password
    }

    /// The same on every Mac, without spelling out the site or the username.
    public var id: String { Self.id(host: host, username: username) }

    public static func id(host: String, username: String) -> String {
        SHA256.hash(data: Data("\(host)\n\(username)".utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

/// An installed extension. Its package travels separately, in parts small enough to sync.
public struct ExtensionInfo: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var isEnabled: Bool
    public var partCount: Int
    public var checksum: String

    public init(id: String, name: String, isEnabled: Bool, partCount: Int, checksum: String) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.partCount = partCount
        self.checksum = checksum
    }
}

public struct ExtensionPart: Codable, Sendable, Hashable {
    public var extensionID: String
    public var index: Int
    public var data: Data

    public var id: String { "\(extensionID)/\(index)" }

    /// Leaves room for encoding and encryption within the server's limit for one item.
    public static let size = 24_000

    public static func split(_ package: Data, id: String) -> [ExtensionPart] {
        stride(from: 0, to: package.count, by: size).enumerated().map { index, start in
            ExtensionPart(extensionID: id, index: index, data: package.subdata(in: start..<min(start + size, package.count)))
        }
    }

    /// Returns `nil` until every part has arrived intact.
    public static func join(_ parts: [ExtensionPart], for info: ExtensionInfo) -> Data? {
        let sorted = parts.filter { $0.extensionID == info.id && $0.index < info.partCount }.sorted { $0.index < $1.index }
        guard sorted.map(\.index) == Array(0..<info.partCount) else { return nil }
        let package = sorted.reduce(into: Data()) { $0.append($1.data) }
        return checksum(package) == info.checksum ? package : nil
    }

    public static func checksum(_ package: Data) -> String {
        SHA256.hash(data: package).map { String(format: "%02x", $0) }.joined()
    }
}

/// Preferences that follow the person from Mac to Mac.
public struct SharedSettings: Codable, Sendable, Equatable {
    public var searchEngine: SearchEngine = .brave
    public var showsSuggestions = true
    public var blocksAds = true
    public var allowedSites: Set<String> = []
    public var sleepAfterMinutes = 30
    public var layout: Layout = .sidebar
    public var savesPasswords = true
    public var neverSaveSites: Set<String> = []
    public var zoomBySite: [String: Double] = [:]
    public var globalShortcut = "off"
    public var checksForUpdates = true

    public enum Layout: String, Codable, Sendable, CaseIterable { case sidebar, top }

    public init() {}

    private enum CodingKeys: CodingKey {
        case searchEngine, showsSuggestions, blocksAds, allowedSites, sleepAfterMinutes, layout, savesPasswords
        case neverSaveSites, zoomBySite, globalShortcut, checksForUpdates
    }

    // Decoding stays lenient so an older Mac can read settings written by a newer one.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys, into value: inout T) {
            if let stored = try? values.decode(T.self, forKey: key) { value = stored }
        }
        read(.searchEngine, into: &searchEngine)
        read(.showsSuggestions, into: &showsSuggestions)
        read(.blocksAds, into: &blocksAds)
        read(.allowedSites, into: &allowedSites)
        read(.sleepAfterMinutes, into: &sleepAfterMinutes)
        read(.layout, into: &layout)
        read(.savesPasswords, into: &savesPasswords)
        read(.neverSaveSites, into: &neverSaveSites)
        read(.zoomBySite, into: &zoomBySite)
        read(.globalShortcut, into: &globalShortcut)
        read(.checksForUpdates, into: &checksForUpdates)
    }

    // Sets have no fixed order. Writing them sorted keeps equal settings equal on disk.
    public func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(searchEngine, forKey: .searchEngine)
        try values.encode(showsSuggestions, forKey: .showsSuggestions)
        try values.encode(blocksAds, forKey: .blocksAds)
        try values.encode(allowedSites.sorted(), forKey: .allowedSites)
        try values.encode(sleepAfterMinutes, forKey: .sleepAfterMinutes)
        try values.encode(layout, forKey: .layout)
        try values.encode(savesPasswords, forKey: .savesPasswords)
        try values.encode(neverSaveSites.sorted(), forKey: .neverSaveSites)
        try values.encode(zoomBySite, forKey: .zoomBySite)
        try values.encode(globalShortcut, forKey: .globalShortcut)
        try values.encode(checksForUpdates, forKey: .checksForUpdates)
    }
}

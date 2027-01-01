import CryptoKit
import Foundation

/// The kinds of data that live in the local store and travel through encrypted sync.
public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case space, pin, bookmark, history, settings, deviceTabs, login, extensionInfo, extensionPart, passkey, card, address, note, snippet, reading

    /// Kinds that are also encrypted inside the local database.
    public var isSensitive: Bool { [.login, .passkey, .card, .address, .note].contains(self) }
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

/// A page to read later. The copy for reading it offline stays on the Mac that made it.
public struct SavedPage: Codable, Identifiable, Sendable, Hashable {
    public var id: UUID
    public var url: URL
    public var title: String
    public var savedAt: Date
    public var isRead: Bool

    public init(id: UUID = UUID(), url: URL, title: String, savedAt: Date = .now, isRead: Bool = false) {
        self.id = id
        self.url = url
        self.title = title
        self.savedAt = savedAt
        self.isRead = isRead
    }

    /// The same page, whatever part of it the address points at.
    public static func key(_ url: URL) -> String { String(url.absoluteString.prefix { $0 != "#" }) }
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
    public var note: String?
    /// The setup key for its one-time codes.
    public var codeKey: String?

    public init(host: String, username: String, password: String, note: String? = nil, codeKey: String? = nil) {
        self.host = host
        self.username = username
        self.password = password
        self.note = note
        self.codeKey = codeKey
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
    /// Its name in the Chrome Web Store. Every Mac gets it from there, so its package does not have to sync.
    public var chromeID: String?
    /// The name its maker gave it and its name in Firefox Add-ons.
    public var firefoxID: String?
    public var firefoxName: String?
    /// The Safari extension it stands for. It lives inside an app from the App Store.
    public var safariID: String?

    public init(
        id: String, name: String, isEnabled: Bool, partCount: Int = 0, checksum: String = "", chromeID: String? = nil, firefoxID: String? = nil, firefoxName: String? = nil,
        safariID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.partCount = partCount
        self.checksum = checksum
        self.chromeID = chromeID
        self.firefoxID = firefoxID
        self.firefoxName = firefoxName
        self.safariID = safariID
    }
}

extension ExtensionInfo {
    /// Where it came from, if that was a store.
    public var store: StoreItem? { chromeID.map(StoreItem.chrome) ?? firefoxName.map(StoreItem.firefox) }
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

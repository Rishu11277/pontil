import Foundation

/// The kinds of data that live in the local store and travel through encrypted sync.
public enum RecordKind: String, Codable, Sendable, CaseIterable {
    case space, pin, bookmark, history, settings, deviceTabs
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

/// Preferences that follow the person from Mac to Mac.
public struct SharedSettings: Codable, Sendable, Equatable {
    public var searchEngine: SearchEngine = .duckDuckGo
    public var showsSuggestions = true
    public var blocksAds = true
    public var allowedSites: Set<String> = []
    public var sleepAfterMinutes = 30
    public var layout: Layout = .sidebar

    public enum Layout: String, Codable, Sendable, CaseIterable { case sidebar, top }

    public init() {}

    // Decoding stays lenient so an older Mac can read settings written by a newer one.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let base = SharedSettings()
        searchEngine = (try? values.decode(SearchEngine.self, forKey: .searchEngine)) ?? base.searchEngine
        showsSuggestions = (try? values.decode(Bool.self, forKey: .showsSuggestions)) ?? base.showsSuggestions
        blocksAds = (try? values.decode(Bool.self, forKey: .blocksAds)) ?? base.blocksAds
        allowedSites = (try? values.decode(Set<String>.self, forKey: .allowedSites)) ?? base.allowedSites
        sleepAfterMinutes = (try? values.decode(Int.self, forKey: .sleepAfterMinutes)) ?? base.sleepAfterMinutes
        layout = (try? values.decode(Layout.self, forKey: .layout)) ?? base.layout
    }
}

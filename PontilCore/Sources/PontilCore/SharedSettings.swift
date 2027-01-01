import Foundation

/// Every preference. They follow the person from Mac to Mac, and each default is chosen to need no attention.
public struct SharedSettings: Codable, Sendable, Equatable {
    // General
    public var searchEngine: SearchEngine = .brave
    public var customSearch = ""
    public var showsSuggestions = true
    public var startup: Startup = .restore
    public var newTab: NewTab = .startPage
    public var asksWhereToSave = false
    public var downloadFolder = ""
    public var confirmsQuit = false
    public var checksForUpdates = true
    public var globalShortcut = "off"

    // Appearance
    public var theme: Theme = .system
    public var layout: Layout = .sidebar
    public var pageFrame: PageFrame = .floating
    public var glass: Glass = .frosted
    public var density: Density = .regular
    public var roundness = 0.7
    public var tintStrength = 0.0
    public var showsFullAddress = false
    public var showsLinkAddresses = true
    public var hiddenButtons: Set<String> = []
    /// Extensions whose buttons stay in view.
    public var pinnedExtensions: Set<String> = []
    public var startShowsOrb = true
    public var startShowsPins = true
    public var startShowsOtherMacs = true

    // Tabs
    public var newTabPosition: NewTabPosition = .afterCurrent
    public var opensLinksInFront = false
    public var switchesTabsByRecency = false
    public var closesWindowWithLastTab = false
    public var alwaysShowsCloseButtons = false
    public var shiftClickPeeks = true
    public var sleepAfterMinutes = 30

    // Privacy
    public var blocksAds = true
    public var allowedSites: Set<String> = []
    /// Filter lists turned on or off by hand. All others follow their defaults.
    public var filterLists: [String: Bool] = [:]
    /// The person's own rules, one per line, in uBlock Origin's format.
    public var ownFilters = ""
    public var httpsMode: HTTPSMode = .prefer
    public var warnsAboutFraud = true
    public var allowsPopUps = false
    public var cleansLinks = true
    public var remembersHistory = true
    public var clearsOnQuit = false
    public var savesPasswords = true
    public var offersPasskeys = true
    public var fillsCards = true
    public var fillsAddresses = true
    /// Whether filling in a password asks for Touch ID. Cards and passkeys always do.
    public var asksBeforeFilling = true
    public var neverSaveSites: Set<String> = []

    // Sites and links
    /// Changes for single sites, by host.
    public var sites: [String: SiteSettings] = [:]
    /// Which Space a link opens in. The first rule that matches counts.
    public var linkRules: [LinkRule] = []

    // Pages
    public var defaultZoom = 1.0
    public var zoomBySite: [String: Double] = [:]
    public var minimumFontSize = 0
    public var autoplay: Autoplay = .silent
    public var runsJavaScript = true
    public var predictsText = true
    public var tabKeyFocusesLinks = false
    public var printsBackgrounds = false
    public var allowsInspector = true
    public var readerFont: ReaderFont = .serif
    public var readerSize = 19
    public var readerWidth: ReaderWidth = .regular
    public var readerPaper: ReaderPaper = .automatic
    public var offersTranslation = true
    /// A language such as `de`. Empty means the language of the Mac.
    public var translatesInto = ""
    /// Languages that are never offered for translation.
    public var keptLanguages: Set<String> = []

    // Input
    public var swipeNavigates = true
    public var swipeSwitchesSpaces = true
    public var pinchZooms = true
    /// Changed shortcuts by command, such as `"cmd+shift+k"`. An empty string means none.
    public var shortcuts: [String: String] = [:]

    public enum Startup: String, Codable, Sendable, CaseIterable { case restore, fresh }
    public enum NewTab: String, Codable, Sendable, CaseIterable { case startPage, currentPage }
    public enum Theme: String, Codable, Sendable, CaseIterable { case system, light, dark }
    public enum Layout: String, Codable, Sendable, CaseIterable { case sidebar, top }
    public enum PageFrame: String, Codable, Sendable, CaseIterable { case floating, edgeToEdge }
    public enum Glass: String, Codable, Sendable, CaseIterable { case frosted, clear }
    public enum Density: String, Codable, Sendable, CaseIterable { case compact, regular, roomy }
    public enum NewTabPosition: String, Codable, Sendable, CaseIterable { case afterCurrent, end }
    public enum HTTPSMode: String, Codable, Sendable, CaseIterable { case prefer, strict, off }
    public enum Autoplay: String, Codable, Sendable, CaseIterable { case all, silent, never }
    public enum ReaderFont: String, Codable, Sendable, CaseIterable { case serif, sans, rounded, mono }
    public enum ReaderWidth: String, Codable, Sendable, CaseIterable { case narrow, regular, wide }
    public enum ReaderPaper: String, Codable, Sendable, CaseIterable { case automatic, white, sepia, black }

    public init() {}

    /// Builds a search address with the chosen engine, or with the person's own.
    public func searchURL(for query: String) -> URL {
        if searchEngine == .custom, let url = SearchEngine.customURL(customSearch, for: query) { return url }
        return searchEngine.searchURL(for: query)
    }

    public func url(for input: String) -> URL? {
        switch AddressParser.parse(input) {
        case .address(let url): url
        case .search(let query): searchURL(for: query)
        case nil: nil
        }
    }

    // MARK: Storage

    /// One line per setting. Reading is lenient: a value from a newer version, or a missing one, falls back to the
    /// default without affecting the others.
    private struct Field: Sendable {
        let read: @Sendable (KeyedDecodingContainer<Key>, inout SharedSettings) -> Void
        let write: @Sendable (SharedSettings, inout KeyedEncodingContainer<Key>) throws -> Void

        init<T: Codable & SendableMetatype>(_ name: String, _ path: WritableKeyPath<SharedSettings, T> & Sendable) {
            let key = Key(stringValue: name)
            read = { container, settings in
                if let value = try? container.decode(T.self, forKey: key) { settings[keyPath: path] = value }
            }
            write = { settings, container in try container.encode(settings[keyPath: path], forKey: key) }
        }

        /// Sets have no fixed order. Writing them sorted keeps equal settings equal on disk.
        init(set name: String, _ path: WritableKeyPath<SharedSettings, Set<String>> & Sendable) {
            let key = Key(stringValue: name)
            read = { container, settings in
                if let value = try? container.decode(Set<String>.self, forKey: key) { settings[keyPath: path] = value }
            }
            write = { settings, container in try container.encode(settings[keyPath: path].sorted(), forKey: key) }
        }
    }

    private struct Key: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    private static let fields: [Field] = [
        Field("searchEngine", \.searchEngine), Field("customSearch", \.customSearch),
        Field("showsSuggestions", \.showsSuggestions), Field("startup", \.startup), Field("newTab", \.newTab),
        Field("asksWhereToSave", \.asksWhereToSave), Field("downloadFolder", \.downloadFolder),
        Field("confirmsQuit", \.confirmsQuit), Field("checksForUpdates", \.checksForUpdates),
        Field("globalShortcut", \.globalShortcut),
        Field("theme", \.theme), Field("layout", \.layout), Field("pageFrame", \.pageFrame), Field("glass", \.glass),
        Field("density", \.density), Field("roundness", \.roundness), Field("tintStrength", \.tintStrength),
        Field("showsFullAddress", \.showsFullAddress), Field("showsLinkAddresses", \.showsLinkAddresses),
        Field(set: "hiddenButtons", \.hiddenButtons), Field(set: "pinnedExtensions", \.pinnedExtensions), Field("startShowsOrb", \.startShowsOrb),
        Field("startShowsPins", \.startShowsPins), Field("startShowsOtherMacs", \.startShowsOtherMacs),
        Field("newTabPosition", \.newTabPosition), Field("opensLinksInFront", \.opensLinksInFront),
        Field("switchesTabsByRecency", \.switchesTabsByRecency),
        Field("closesWindowWithLastTab", \.closesWindowWithLastTab),
        Field("alwaysShowsCloseButtons", \.alwaysShowsCloseButtons), Field("shiftClickPeeks", \.shiftClickPeeks),
        Field("sleepAfterMinutes", \.sleepAfterMinutes),
        Field("blocksAds", \.blocksAds), Field(set: "allowedSites", \.allowedSites), Field("filterLists", \.filterLists),
        Field("ownFilters", \.ownFilters), Field("httpsMode", \.httpsMode),
        Field("warnsAboutFraud", \.warnsAboutFraud), Field("allowsPopUps", \.allowsPopUps),
        Field("cleansLinks", \.cleansLinks), Field("remembersHistory", \.remembersHistory),
        Field("clearsOnQuit", \.clearsOnQuit), Field("savesPasswords", \.savesPasswords),
        Field("offersPasskeys", \.offersPasskeys), Field("fillsCards", \.fillsCards), Field("fillsAddresses", \.fillsAddresses),
        Field("asksBeforeFilling", \.asksBeforeFilling),
        Field(set: "neverSaveSites", \.neverSaveSites),
        Field("sites", \.sites), Field("linkRules", \.linkRules),
        Field("defaultZoom", \.defaultZoom), Field("zoomBySite", \.zoomBySite),
        Field("minimumFontSize", \.minimumFontSize), Field("autoplay", \.autoplay),
        Field("runsJavaScript", \.runsJavaScript), Field("predictsText", \.predictsText),
        Field("tabKeyFocusesLinks", \.tabKeyFocusesLinks), Field("printsBackgrounds", \.printsBackgrounds),
        Field("allowsInspector", \.allowsInspector), Field("readerFont", \.readerFont), Field("readerSize", \.readerSize),
        Field("readerWidth", \.readerWidth), Field("readerPaper", \.readerPaper),
        Field("offersTranslation", \.offersTranslation), Field("translatesInto", \.translatesInto), Field(set: "keptLanguages", \.keptLanguages),
        Field("swipeNavigates", \.swipeNavigates), Field("swipeSwitchesSpaces", \.swipeSwitchesSpaces),
        Field("pinchZooms", \.pinchZooms), Field("shortcuts", \.shortcuts),
    ]

    static var fieldCount: Int { fields.count }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: Key.self)
        for field in Self.fields { field.read(container, &self) }
        roundness = min(max(roundness, 0), 1)
        tintStrength = min(max(tintStrength, 0), 1)
        defaultZoom = min(max(defaultZoom, 0.5), 3)
        readerSize = min(max(readerSize, 14), 32)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: Key.self)
        for field in Self.fields { try field.write(self, &container) }
    }
}

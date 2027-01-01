import Foundation

/// What the person changed for one site. Anything left empty follows the general settings.
/// Zoom and ad blocking for a site live in `zoomBySite` and `allowedSites`.
public struct SiteSettings: Codable, Sendable, Equatable, Hashable {
    public var runsJavaScript: Bool?
    /// Opens articles in the reader by itself.
    public var opensReader: Bool?
    public var autoplay: SharedSettings.Autoplay?
    public var allowsPopUps: Bool?
    public var agent: Agent?

    public init() {}
    public var isEmpty: Bool { self == SiteSettings() }

    /// Which browser the site is told it is talking to.
    public enum Agent: String, Codable, Sendable, CaseIterable { case chrome, firefox, edge, iPhone }
}

/// Opens links that match a pattern in a Space.
public struct LinkRule: Codable, Identifiable, Sendable, Equatable, Hashable {
    public var id: UUID
    /// A host such as `github.com`, or an address with `*`, such as `https://github.com/work/*`.
    public var pattern: String
    public var spaceID: UUID
    public var isOn: Bool

    public init(id: UUID = UUID(), pattern: String, spaceID: UUID, isOn: Bool = true) {
        self.id = id
        self.pattern = pattern
        self.spaceID = spaceID
        self.isOn = isOn
    }
}

/// The person's own style sheet or script for some sites. Each is a record of its own, so that long ones still sync.
public struct Snippet: Codable, Identifiable, Sendable, Equatable, Hashable {
    public enum Kind: String, Codable, Sendable, CaseIterable { case css, js }

    public var id: UUID
    public var name: String
    public var kind: Kind
    /// Hosts separated by spaces or commas, such as `example.com, *.example.org`. A lone `*` means every site.
    public var sites: String
    public var code: String
    public var isOn: Bool

    /// Leaves room for encryption within what the server takes for one item.
    public static let longest = 40_000

    public init(id: UUID = UUID(), name: String = "", kind: Kind = .css, sites: String = "", code: String = "", isOn: Bool = true) {
        self.id = id
        self.name = name
        self.kind = kind
        self.sites = sites
        self.code = code
        self.isOn = isOn
    }
}

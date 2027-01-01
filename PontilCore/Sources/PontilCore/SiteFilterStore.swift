import Foundation
@_exported import PontilFilters

/// Keeps the rules for certain sites on disk. A page needs a handful out of forty thousand, so none stay in memory.
public actor SiteFilterStore {
    private let connection: SQLiteConnection
    /// Rules about links on any site. Every page asks for these.
    private let general: [SiteMatch]
    /// Hiding rules for any page that need no certain class or id.
    private let everyPage: [SiteMatch]
    private var everyPageStyles: String?

    private init(connection: SQLiteConnection) throws {
        general = try Self.find("*", in: connection)
        everyPage = try Self.find(SiteLookup.everyPage, in: connection)
        self.connection = connection
    }

    public static func open(_ file: URL) async throws -> SiteFilterStore {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { throw CocoaError(.fileNoSuchFile) }
        return try SiteFilterStore(connection: SQLiteConnection(path: file.path(percentEncoded: false)))
    }

    /// `names` are classes and ids that hide their element on any page.
    @concurrent
    public static func write(_ rules: [SiteRule], names: [String] = [], to file: URL) async throws {
        try? FileManager.default.removeItem(at: file)
        let connection = try SQLiteConnection(path: file.path(percentEncoded: false))
        // The file is only used once it is complete, and can always be made again.
        try connection.execute(
            """
            PRAGMA journal_mode = OFF;
            PRAGMA synchronous = OFF;
            CREATE TABLE rule (id INTEGER PRIMARY KEY, kind INTEGER NOT NULL, text TEXT NOT NULL);
            CREATE TABLE place (host TEXT NOT NULL, rule INTEGER NOT NULL, excluded INTEGER NOT NULL, PRIMARY KEY (host, rule)) WITHOUT ROWID;
            CREATE TABLE name (text TEXT PRIMARY KEY) WITHOUT ROWID;
            BEGIN;
            """)
        for (index, rule) in rules.enumerated() {
            let id = Int64(index)
            try connection.run("INSERT INTO rule VALUES (?, ?, ?)", .integer(id), .integer(Int64(rule.kind.rawValue)), .text(rule.text))
            for host in rule.hosts { try connection.run("INSERT OR REPLACE INTO place VALUES (?, ?, 0)", .text(host), .integer(id)) }
            for host in rule.excluded { try connection.run("INSERT OR REPLACE INTO place VALUES (?, ?, 1)", .text(host), .integer(id)) }
        }
        for name in names { try connection.run("INSERT OR IGNORE INTO name VALUES (?)", .text(name)) }
        try connection.execute("COMMIT")
    }

    private static func find(_ host: String, in connection: SQLiteConnection) throws -> [SiteMatch] {
        try connection.query(
            "SELECT place.rule, rule.kind, rule.text, place.excluded FROM place JOIN rule ON rule.id = place.rule WHERE place.host = ?", .text(host)
        ) { row in
            SiteRule.Kind(rawValue: row.integer(1)).map { SiteMatch(rule: row.integer(0), kind: $0, text: row.string(2), isExcluded: row.integer(3) == 1) }
        }.compactMap(\.self)
    }

    public func matches(_ keys: [String]) -> [SiteMatch] {
        keys.flatMap { (try? Self.find($0, in: connection)) ?? [] } + general
    }

    /// What the general rules hide on a page that uses these classes and ids. `keys` are the page's own.
    public func hidden(among names: [String], keys: [String]) -> [String] {
        guard let data = try? JSONEncoder().encode(names) else { return [] }
        let list = SQLValue.text(String(decoding: data, as: UTF8.self))
        let simple = (try? connection.query("SELECT text FROM name WHERE text IN (SELECT value FROM json_each(?))", list) { $0.string(0) }) ?? []
        let rules = (try? connection.query(
            "SELECT place.rule, rule.text FROM place JOIN rule ON rule.id = place.rule WHERE place.host IN (SELECT value FROM json_each(?)) AND place.excluded = 0", list
        ) { SiteMatch(rule: $0.integer(0), kind: .general, text: $0.string(1), isExcluded: false) }) ?? []
        return rules.isEmpty ? simple : simple + SiteLookup.general(from: rules + exclusions(keys))
    }

    /// What the general rules that need no certain class or id hide, as styles.
    public func general(keys: [String]) -> String {
        let excluded = exclusions(keys)
        guard excluded.isEmpty else { return SiteLookup.styles(hiding: SiteLookup.general(from: everyPage + excluded)) }
        if let everyPageStyles { return everyPageStyles }
        let styles = SiteLookup.styles(hiding: everyPage.map(\.text))
        everyPageStyles = styles
        return styles
    }

    private func exclusions(_ keys: [String]) -> [SiteMatch] { keys.flatMap { (try? Self.find($0, in: connection)) ?? [] }.filter { $0.isExcluded && $0.kind == .general } }
}

/// The person's own rules. There are few of them, and changes have to show at once, so these do stay in memory.
public struct OwnFilters: Sendable {
    public let documents: [CompiledFilters.Document]
    public let used: Int
    public let skippedLines: [String]
    /// Exceptions work against rules from other lists, so those have to be prepared again with these lines among them.
    public let exceptions: String
    private var places: [String: [SiteMatch]] = [:]

    public init(_ text: String) {
        let output = FilterCompiler.compile([FilterSource(text: text, isTrusted: true)], keepsSkippedLines: true)
        documents = output.documents
        used = output.used
        skippedLines = output.skippedLines
        exceptions = text.split(whereSeparator: \.isNewline)
            .filter { !$0.hasPrefix("!") && ($0.hasPrefix("@@") || $0.contains("#@") || $0.contains("badfilter")) }.joined(separator: "\n")
        for (index, rule) in output.siteRules.enumerated() {
            // Kept apart from the numbers in the store.
            let id = -1 - index
            for host in rule.hosts { places[host, default: []].append(SiteMatch(rule: id, kind: rule.kind, text: rule.text, isExcluded: false)) }
            for host in rule.excluded { places[host, default: []].append(SiteMatch(rule: id, kind: rule.kind, text: rule.text, isExcluded: true)) }
        }
    }

    public func matches(_ keys: [String]) -> [SiteMatch] { (keys + ["*"]).flatMap { places[$0] ?? [] } }
}

extension Bundle {
    /// A short list that ships with the app, so the first launch is protected before any download.
    public static var baselineFilters: URL {
        Bundle.main.url(forResource: "baseline", withExtension: "txt") ?? Bundle.module.url(forResource: "baseline", withExtension: "txt")!
    }
}

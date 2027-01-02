import Foundation

/// Another browser's profile on this Mac.
public struct BrowserProfile: Identifiable, Sendable, Hashable {
    public enum Family: Sendable { case chromium, firefox, safari }
    public var name: String
    public var family: Family
    public var folder: URL
    /// macOS lets no other app read it until the person allows that.
    public var isProtected = false
    public var id: URL { folder }
}

public struct ImportedData: Sendable {
    public var bookmarks: [Bookmark] = []
    public var history: [HistoryEntry] = []
}

/// Finds other browsers on this Mac and reads their bookmarks and history. Their files are never changed.
public enum BrowserImport {
    private static let chromium = [
        ("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"), ("Arc", "Arc/User Data"),
        ("Edge", "Microsoft Edge"), ("Vivaldi", "Vivaldi"), ("Comet", "Comet"), ("Dia", "Dia/User Data"),
        ("Opera", "com.operasoftware.Opera"), ("Chromium", "Chromium"),
    ]
    private static let firefox = [("Firefox", "Firefox/Profiles"), ("Zen", "zen/Profiles")]

    public static func profiles(
        applicationSupport: URL = .applicationSupportDirectory, library: URL = .libraryDirectory
    ) -> [BrowserProfile] {
        let files = FileManager.default
        func exists(_ url: URL) -> Bool { files.fileExists(atPath: url.path(percentEncoded: false)) }
        func folders(in url: URL) -> [URL] {
            ((try? files.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        }
        var found: [BrowserProfile] = []
        for (name, path) in chromium {
            let root = applicationSupport.appending(path: path)
            do {
                _ = try files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            } catch CocoaError.fileReadNoPermission {
                found.append(BrowserProfile(name: name, family: .chromium, folder: root, isProtected: true))
                continue
            } catch {
                continue
            }
            // Profiles are usually called Default and Profile 1, but they don't have to be.
            let candidates = [root] + folders(in: root).filter { !["System Profile", "Guest Profile"].contains($0.lastPathComponent) }
            let real = candidates.filter { exists($0.appending(path: "Bookmarks")) || exists($0.appending(path: "History")) }
            for (index, folder) in real.enumerated() {
                let owner = real.count > 1 ? profileName(in: folder) : nil
                found.append(BrowserProfile(name: owner.map { "\(name) (\($0))" } ?? (index == 0 ? name : "\(name) \(index + 1)"), family: .chromium, folder: folder))
            }
        }
        for (name, path) in firefox {
            let real = folders(in: applicationSupport.appending(path: path)).filter { exists($0.appending(path: "places.sqlite")) }
            for (index, folder) in real.enumerated() {
                found.append(BrowserProfile(name: index == 0 ? name : "\(name) \(index + 1)", family: .firefox, folder: folder))
            }
        }
        found.append(BrowserProfile(name: "Safari", family: .safari, folder: library.appending(path: "Safari")))
        return found
    }

    /// What the person called a profile, to tell several of them apart.
    private static func profileName(in folder: URL) -> String? {
        struct Preferences: Decodable {
            struct Profile: Decodable { var name: String? }
            var profile: Profile?
        }
        guard let data = try? Data(contentsOf: folder.appending(path: "Preferences")), let name = (try? JSONDecoder().decode(Preferences.self, from: data))?.profile?.name else { return nil }
        return name.isEmpty ? nil : name
    }

    public static func read(_ profile: BrowserProfile, limit: Int = 10_000) throws -> ImportedData {
        var result = ImportedData()
        let folder = profile.folder
        switch profile.family {
        case .chromium:
            if let data = try? Data(contentsOf: folder.appending(path: "Bookmarks")) {
                result.bookmarks = try BookmarkImport.chromium(data)
            }
            // Chromium counts microseconds from 1601.
            result.history = try history(
                in: folder.appending(path: "History"),
                "SELECT url, title, visit_count, last_visit_time / 1000000.0 - 11644473600.0 FROM urls WHERE hidden = 0 AND visit_count > 0 ORDER BY last_visit_time DESC LIMIT \(limit)")
        case .firefox:
            let file = folder.appending(path: "places.sqlite")
            result.history = try history(
                in: file,
                "SELECT url, coalesce(title, ''), visit_count, last_visit_date / 1000000.0 FROM moz_places WHERE hidden = 0 AND visit_count > 0 ORDER BY last_visit_date DESC LIMIT \(limit)")
            result.bookmarks = try withCopy(of: file) { database in
                try database.query(
                    """
                    SELECT p.url, coalesce(b.title, p.title, ''), coalesce(f.title, ''), b.dateAdded / 1000000.0
                    FROM moz_bookmarks b JOIN moz_places p ON p.id = b.fk LEFT JOIN moz_bookmarks f ON f.id = b.parent
                    WHERE b.type = 1
                    """
                ) { row -> Bookmark? in
                    guard let url = URL(string: row.string(0)), url.isWeb else { return nil }
                    let title = row.string(1), parent = row.string(2)
                    let isShelf = ["", "toolbar", "menu", "unfiled", "mobile"].contains(parent)
                    return Bookmark(
                        url: url, title: title.isEmpty ? url.displayHost : title, folder: isShelf ? nil : parent,
                        createdAt: Date(timeIntervalSince1970: row.real(3)))
                }.compactMap(\.self)
            }
        case .safari:
            result.bookmarks = try BookmarkImport.safari(Data(contentsOf: folder.appending(path: "Bookmarks.plist")))
            // Safari counts seconds from 2001.
            result.history = (try? history(
                in: folder.appending(path: "History.db"),
                "SELECT i.url, coalesce(max(v.title), ''), i.visit_count, max(v.visit_time) + 978307200.0 FROM history_items i JOIN history_visits v ON v.history_item = i.id GROUP BY i.id ORDER BY 4 DESC LIMIT \(limit)")) ?? []
        }
        return result
    }

    private static func history(in file: URL, _ sql: String) throws -> [HistoryEntry] {
        guard FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) else { return [] }
        return try withCopy(of: file) { database in
            try database.query(sql) { row -> HistoryEntry? in
                guard let url = URL(string: row.string(0)), url.isWeb else { return nil }
                return HistoryEntry(
                    url: url, title: row.string(1), visits: max(1, row.integer(2)),
                    lastVisit: Date(timeIntervalSince1970: row.real(3)))
            }.compactMap(\.self)
        }
    }

    /// Browsers lock their databases while running, so this reads a private copy.
    private static func withCopy<T>(of file: URL, _ body: (SQLiteConnection) throws -> T) throws -> T {
        let files = FileManager.default
        let folder = URL.temporaryDirectory.appending(path: "Pontil-import-\(UUID())", directoryHint: .isDirectory)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let copy = folder.appending(path: file.lastPathComponent)
        try files.copyItem(at: file, to: copy)
        let journal = file.path(percentEncoded: false) + "-wal"
        if files.fileExists(atPath: journal) { try files.copyItem(atPath: journal, toPath: copy.path(percentEncoded: false) + "-wal") }
        return try body(SQLiteConnection(path: copy.path(percentEncoded: false)))
    }
}

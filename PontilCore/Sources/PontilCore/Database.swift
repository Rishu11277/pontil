import CryptoKit
import Foundation

/// One stored item, as sync sees it.
public struct StoredRecord: Sendable, Equatable {
    public var kind: RecordKind
    public var id: String
    public var payload: Data
    public var updated: Double
    public var isDeleted: Bool
    /// The server's version number for this item. Zero means the server has never seen it.
    public var sequence: Int

    public init(kind: RecordKind, id: String, payload: Data, updated: Double, isDeleted: Bool, sequence: Int) {
        self.kind = kind
        self.id = id
        self.payload = payload
        self.updated = updated
        self.isDeleted = isDeleted
        self.sequence = sequence
    }
}

/// Everything Pontil remembers, in one SQLite file. All work happens off the main thread.
public actor Database {
    private let connection: SQLiteConnection
    private let encoder: JSONEncoder
    private let decoder = JSONDecoder()
    /// Encrypts sensitive kinds on disk. It comes from the Keychain and is missing until the app provides it.
    private var localKey: SymmetricKey?

    /// Reading or writing passwords before the key is available.
    public struct Locked: Error {}

    /// Pass `nil` for a database that lives only in memory.
    public init(url: URL?) throws {
        connection = try SQLiteConnection(path: url?.path(percentEncoded: false) ?? ":memory:")
        encoder = JSONEncoder()
        // Equal values must encode to equal bytes, or every save would look like a change and sync again.
        encoder.outputFormatting = .sortedKeys
        try connection.execute(
            """
            PRAGMA journal_mode = WAL;
            PRAGMA synchronous = NORMAL;
            PRAGMA temp_store = MEMORY;
            CREATE TABLE IF NOT EXISTS records(
                kind TEXT NOT NULL, id TEXT NOT NULL, payload BLOB NOT NULL, updated REAL NOT NULL,
                deleted INTEGER NOT NULL DEFAULT 0, dirty INTEGER NOT NULL DEFAULT 1, seq INTEGER NOT NULL DEFAULT 0,
                PRIMARY KEY(kind, id)) WITHOUT ROWID;
            CREATE INDEX IF NOT EXISTS records_dirty ON records(updated) WHERE dirty = 1;
            CREATE TABLE IF NOT EXISTS history(
                key INTEGER PRIMARY KEY, url TEXT NOT NULL UNIQUE, title TEXT NOT NULL,
                visits INTEGER NOT NULL, last REAL NOT NULL);
            CREATE INDEX IF NOT EXISTS history_last ON history(last DESC);
            CREATE VIRTUAL TABLE IF NOT EXISTS history_text USING fts5(
                url, title, content='history', content_rowid='key',
                tokenize="unicode61 remove_diacritics 2", prefix='2 3');
            CREATE TRIGGER IF NOT EXISTS history_added AFTER INSERT ON history BEGIN
                INSERT INTO history_text(rowid, url, title) VALUES (new.key, new.url, new.title);
            END;
            CREATE TRIGGER IF NOT EXISTS history_removed AFTER DELETE ON history BEGIN
                INSERT INTO history_text(history_text, rowid, url, title) VALUES ('delete', old.key, old.url, old.title);
            END;
            CREATE TRIGGER IF NOT EXISTS history_renamed AFTER UPDATE OF title ON history
            WHEN old.title <> new.title BEGIN
                INSERT INTO history_text(history_text, rowid, url, title) VALUES ('delete', old.key, old.url, old.title);
                INSERT INTO history_text(rowid, url, title) VALUES (new.key, new.url, new.title);
            END;
            CREATE TABLE IF NOT EXISTS meta(key TEXT PRIMARY KEY, value BLOB NOT NULL) WITHOUT ROWID;
            """)
        // An older version skips kinds it does not know. After an update, fetch everything once to pick them up.
        let kinds = RecordKind.allCases.map(\.rawValue).joined(separator: " ")
        let known = try connection.query("SELECT value FROM meta WHERE key = 'kinds'") { $0.string(0) }.first
        if known != kinds {
            try connection.run("DELETE FROM meta WHERE key = 'cursor'")
            try connection.run(
                "INSERT INTO meta(key, value) VALUES ('kinds', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
                .text(kinds))
        }
    }

    // MARK: Local encryption

    public func unlock(with key: Data) { localKey = SymmetricKey(data: key) }

    private func protect(_ payload: Data, _ kind: RecordKind, _ id: String) throws -> Data {
        guard kind.isSensitive, !payload.isEmpty else { return payload }
        guard let localKey, let box = try AES.GCM.seal(payload, using: localKey, authenticating: Data(id.utf8)).combined
        else { throw Locked() }
        return box
    }

    private func reveal(_ payload: Data, _ kind: RecordKind, _ id: String) throws -> Data {
        guard kind.isSensitive, !payload.isEmpty else { return payload }
        guard let localKey else { throw Locked() }
        return try AES.GCM.open(AES.GCM.SealedBox(combined: payload), using: localKey, authenticating: Data(id.utf8))
    }

    // MARK: Records

    public func save(_ value: some Encodable & Sendable, kind: RecordKind, id: String, at date: Date = .now) throws {
        let payload = try encoder.encode(value)
        // Encrypting the same value twice gives different bytes, so compare before encrypting.
        if kind.isSensitive, try existing(kind, id) == payload { return }
        try write(
            kind: kind, id: id, payload: protect(payload, kind, id), updated: date.timeIntervalSince1970, deleted: false)
    }

    public func remove(kind: RecordKind, id: String, at date: Date = .now) throws {
        try write(kind: kind, id: id, payload: Data(), updated: date.timeIntervalSince1970, deleted: true)
    }

    public func load<T: Decodable & Sendable>(_ kind: RecordKind, as type: T.Type = T.self) throws -> [T] {
        if kind.isSensitive, localKey == nil { throw Locked() }
        return try connection.query(
            "SELECT id, payload FROM records WHERE kind = ?1 AND deleted = 0", .text(kind.rawValue)
        ) { ($0.string(0), $0.data(1)) }.compactMap { id, payload in
            (try? reveal(payload, kind, id)).flatMap { try? decoder.decode(T.self, from: $0) }
        }
    }

    public func value<T: Decodable & Sendable>(_ kind: RecordKind, id: String, as type: T.Type = T.self) throws -> T? {
        try existing(kind, id).flatMap { try? decoder.decode(T.self, from: $0) }
    }

    private func existing(_ kind: RecordKind, _ id: String) throws -> Data? {
        try connection.query(
            "SELECT payload FROM records WHERE kind = ?1 AND id = ?2 AND deleted = 0", .text(kind.rawValue), .text(id)
        ) { $0.data(0) }.first.map { try reveal($0, kind, id) }
    }

    private func write(kind: RecordKind, id: String, payload: Data, updated: Double, deleted: Bool) throws {
        try connection.run(
            """
            INSERT INTO records(kind, id, payload, updated, deleted, dirty) VALUES (?1, ?2, ?3, ?4, ?5, 1)
            ON CONFLICT(kind, id) DO UPDATE SET
                payload = excluded.payload, updated = max(excluded.updated, records.updated + 0.000001),
                deleted = excluded.deleted, dirty = 1
            WHERE records.payload <> excluded.payload OR records.deleted <> excluded.deleted
            """,
            .text(kind.rawValue), .text(id), .blob(payload), .real(updated), .integer(deleted ? 1 : 0))
    }

    // MARK: History

    public func recordVisit(url: URL, title: String, at date: Date = .now) throws {
        let key = url.absoluteString
        try connection.transaction {
            try connection.run(
                """
                INSERT INTO history(url, title, visits, last) VALUES (?1, ?2, 1, ?3)
                ON CONFLICT(url) DO UPDATE SET visits = visits + 1, last = max(last, excluded.last),
                    title = CASE WHEN excluded.title = '' THEN title ELSE excluded.title END
                """,
                .text(key), .text(title), .real(date.timeIntervalSince1970))
            try mirrorHistory(key)
        }
    }

    public func updateTitle(_ title: String, for url: URL) throws {
        let key = url.absoluteString
        try connection.transaction {
            let changed = try connection.run(
                "UPDATE history SET title = ?2 WHERE url = ?1 AND title <> ?2", .text(key), .text(title))
            if changed > 0 { try mirrorHistory(key) }
        }
    }

    /// Finds pages by any words in the title or address, favoring pages visited often and recently.
    public func searchHistory(_ text: String, limit: Int = 20) throws -> [HistoryEntry] {
        let words = text.split { !$0.isLetter && !$0.isNumber }.map { "\"\($0)\"*" }
        guard !words.isEmpty else { return [] }
        return try connection.query(
            """
            SELECT h.url, h.title, h.visits, h.last FROM history_text t JOIN history h ON h.key = t.rowid
            WHERE history_text MATCH ?1
            ORDER BY (min(h.visits, 50) + 1.0) / (1.0 + max(0.0, ?2 - h.last) / 604800.0) DESC LIMIT ?3
            """,
            .text(words.joined(separator: " ")), .real(Date.now.timeIntervalSince1970), .integer(Int64(limit)),
            map: Self.entry
        ).compactMap(\.self)
    }

    public func recentHistory(limit: Int = 200, before date: Date = .distantFuture) throws -> [HistoryEntry] {
        try connection.query(
            "SELECT url, title, visits, last FROM history WHERE last < ?1 ORDER BY last DESC LIMIT ?2",
            .real(date.timeIntervalSince1970), .integer(Int64(limit)), map: Self.entry
        ).compactMap(\.self)
    }

    public func removeHistory(_ url: URL) throws {
        try connection.transaction {
            try connection.run("DELETE FROM history WHERE url = ?1", .text(url.absoluteString))
            try remove(kind: .history, id: url.absoluteString)
        }
    }

    /// Clears visits newer than `date`, or everything when `date` is `nil`.
    public func clearHistory(since date: Date? = nil) throws {
        let start = date?.timeIntervalSince1970 ?? 0
        try connection.transaction {
            try connection.run(
                """
                UPDATE records SET deleted = 1, dirty = 1, payload = x'', updated = max(?2, updated + 0.000001)
                WHERE kind = 'history' AND deleted = 0 AND id IN (SELECT url FROM history WHERE last >= ?1)
                """, .real(start), .real(Date.now.timeIntervalSince1970))
            try connection.run("DELETE FROM history WHERE last >= ?1", .real(start))
        }
    }

    public func importHistory(_ entries: [HistoryEntry]) throws {
        try connection.transaction {
            for entry in entries {
                try upsertHistory(entry)
                try mirrorHistory(entry.url.absoluteString)
            }
        }
    }

    private func upsertHistory(_ entry: HistoryEntry) throws {
        try connection.run(
            """
            INSERT INTO history(url, title, visits, last) VALUES (?1, ?2, ?3, ?4)
            ON CONFLICT(url) DO UPDATE SET visits = max(visits, excluded.visits), last = max(last, excluded.last),
                title = CASE WHEN excluded.title = '' THEN title ELSE excluded.title END
            """,
            .text(entry.url.absoluteString), .text(entry.title), .integer(Int64(entry.visits)),
            .real(entry.lastVisit.timeIntervalSince1970))
    }

    private func mirrorHistory(_ key: String) throws {
        let entries = try connection.query(
            "SELECT url, title, visits, last FROM history WHERE url = ?1", .text(key), map: Self.entry)
        if let entry = entries.first ?? nil { try save(entry, kind: .history, id: key, at: entry.lastVisit) }
    }

    private static func entry(_ row: SQLRow) -> HistoryEntry? {
        guard let url = URL(string: row.string(0)) else { return nil }
        return HistoryEntry(
            url: url, title: row.string(1), visits: row.integer(2),
            lastVisit: Date(timeIntervalSince1970: row.real(3)))
    }

    // MARK: Sync

    /// Changes this Mac has made that the server does not have yet, newest first.
    public func pendingChanges(limit: Int) throws -> [StoredRecord] {
        let stored = try connection.query(
            """
            SELECT kind, id, payload, updated, deleted, seq FROM records
            WHERE dirty = 1 ORDER BY updated DESC LIMIT ?1
            """, .integer(Int64(limit))
        ) { row in
            RecordKind(rawValue: row.string(0)).map {
                StoredRecord(
                    kind: $0, id: row.string(1), payload: row.data(2), updated: row.real(3),
                    isDeleted: row.integer(4) == 1, sequence: row.integer(5))
            }
        }.compactMap(\.self)
        return try stored.map { record in
            var copy = record
            copy.payload = try reveal(record.payload, record.kind, record.id)
            return copy
        }
    }

    public func hasPendingChanges() throws -> Bool {
        try !connection.query("SELECT 1 FROM records WHERE dirty = 1 LIMIT 1") { $0.integer(0) }.isEmpty
    }

    /// Marks a change as delivered, unless the item was edited again while it was on its way.
    public func acknowledge(_ record: StoredRecord, sequence: Int) throws {
        try connection.run(
            """
            UPDATE records SET seq = ?3, dirty = CASE WHEN updated = ?4 THEN 0 ELSE 1 END
            WHERE kind = ?1 AND id = ?2
            """,
            .text(record.kind.rawValue), .text(record.id), .integer(Int64(sequence)), .real(record.updated))
    }

    /// Applies changes from other Macs. The most recent edit of an item wins. Returns the kinds that changed.
    public func merge(_ incoming: [StoredRecord]) throws -> Set<RecordKind> {
        try connection.transaction {
            var changed: Set<RecordKind> = []
            for record in incoming {
                let local = try connection.query(
                    "SELECT updated, dirty FROM records WHERE kind = ?1 AND id = ?2",
                    .text(record.kind.rawValue), .text(record.id)
                ) { (updated: $0.real(0), isDirty: $0.integer(1) == 1) }.first

                if let local, local.isDirty, local.updated > record.updated {
                    // Ours is newer. Remember the server's version so the next push replaces it.
                    try connection.run(
                        "UPDATE records SET seq = ?3 WHERE kind = ?1 AND id = ?2",
                        .text(record.kind.rawValue), .text(record.id), .integer(Int64(record.sequence)))
                    continue
                }
                try connection.run(
                    """
                    INSERT INTO records(kind, id, payload, updated, deleted, dirty, seq)
                    VALUES (?1, ?2, ?3, ?4, ?5, 0, ?6)
                    ON CONFLICT(kind, id) DO UPDATE SET payload = excluded.payload, updated = excluded.updated,
                        deleted = excluded.deleted, dirty = 0, seq = excluded.seq
                    """,
                    .text(record.kind.rawValue), .text(record.id), .blob(try protect(record.payload, record.kind, record.id)),
                    .real(record.updated),
                    .integer(record.isDeleted ? 1 : 0), .integer(Int64(record.sequence)))
                if record.kind == .history {
                    if record.isDeleted {
                        try connection.run("DELETE FROM history WHERE url = ?1", .text(record.id))
                    } else if let entry = try? decoder.decode(HistoryEntry.self, from: record.payload) {
                        try upsertHistory(entry)
                    }
                }
                changed.insert(record.kind)
            }
            return changed
        }
    }

    /// Forgets what the server has, so signing in to another account uploads everything afresh.
    public func resetSync() throws {
        try connection.transaction {
            try connection.run("DELETE FROM records WHERE deleted = 1")
            try connection.run("UPDATE records SET dirty = 1, seq = 0")
            try connection.run("DELETE FROM meta WHERE key = 'cursor'")
        }
    }

    public var cursor: Int {
        get throws { try connection.query("SELECT value FROM meta WHERE key = 'cursor'") { $0.integer(0) }.first ?? 0 }
    }

    public func setCursor(_ value: Int) throws {
        try connection.run(
            "INSERT INTO meta(key, value) VALUES ('cursor', ?1) ON CONFLICT(key) DO UPDATE SET value = excluded.value",
            .integer(Int64(value)))
    }
}

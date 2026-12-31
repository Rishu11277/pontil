import Foundation

/// Exchanges encrypted changes with the server until both sides agree.
public actor SyncEngine {
    private let database: Database
    private let client: SyncClient
    private let vault: Vault
    private let token: String
    private var isRunning = false

    private static let batchSize = 200
    private static let maximumBatchBytes = 900_000
    private static let maximumRecordBytes = 60_000

    public init(database: Database, account: Account) throws {
        self.database = database
        client = try SyncClient(server: account.server)
        vault = account.vault
        token = account.token
    }

    /// Runs one full exchange. Returns the kinds of data that other Macs changed.
    public func sync() async throws -> Set<RecordKind> {
        guard !isRunning else { return [] }
        isRunning = true
        defer { isRunning = false }

        var changed: Set<RecordKind> = []
        var cursor = try await database.cursor
        var isCatchingUp = false
        // Each pass either delivers something or pulls something, so this ends well before the limit.
        for _ in 0..<500 {
            let pending = isCatchingUp ? [] : try await database.pendingChanges(limit: Self.batchSize)
            var outgoing: [SyncClient.Outgoing] = []
            var sent: [String: StoredRecord] = [:]
            var bytes = 0
            for record in pending {
                let name = vault.name(of: record)
                let data = try vault.seal(record).base64EncodedString()
                guard data.utf8.count <= Self.maximumRecordBytes else {
                    // Too large to sync. Keep it on this Mac and stop retrying it.
                    try await database.acknowledge(record, sequence: record.sequence)
                    continue
                }
                if bytes + data.utf8.count > Self.maximumBatchBytes { break }
                bytes += data.utf8.count
                outgoing.append(.init(id: name, base: record.sequence, data: data))
                sent[name] = record
            }

            let reply = try await client.sync(cursor: cursor, push: outgoing, token: token)
            for item in reply.applied {
                if let record = sent[item.id] { try await database.acknowledge(record, sequence: item.seq) }
            }
            // A record this version cannot read is skipped, never treated as a deletion.
            let incoming = reply.changes.compactMap { try? vault.open($0.data, name: $0.id, sequence: $0.seq) }
            if !incoming.isEmpty { changed.formUnion(try await database.merge(incoming)) }
            try await database.setCursor(reply.cursor)

            let madeProgress = !reply.applied.isEmpty || reply.cursor > cursor
            cursor = reply.cursor
            isCatchingUp = reply.more
            if reply.more { continue }
            if try await database.pendingChanges(limit: 1).isEmpty || !madeProgress { break }
        }
        return changed
    }
}

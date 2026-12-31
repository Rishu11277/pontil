import AppKit
import Observation
import PontilCore

/// Keeps this Mac in step with the account, quietly and only when there is something to do.
@Observable
final class SyncService {
    enum Phase: Equatable { case idle, syncing, offline, signedOutElsewhere, failed(String) }

    private(set) var account: Account?
    private(set) var phase = Phase.idle
    private(set) var lastSync: Date?
    @ObservationIgnored private let database: Database
    @ObservationIgnored private var engine: SyncEngine?
    @ObservationIgnored private var apply: (Set<RecordKind>) async -> Void = { _ in }
    @ObservationIgnored private var scheduled: Task<Void, Never>?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var isSyncing = false
    @ObservationIgnored private var needsAnother = false

    @ObservationIgnored private let keeper: SafeKeeper

    init(database: Database, keeper: SafeKeeper) {
        self.database = database
        self.keeper = keeper
    }

    func start(apply: @escaping (Set<RecordKind>) async -> Void) {
        self.apply = apply
        Task {
            // Opening the Keychain at every launch would ask people who never made an account.
            guard UserDefaults.standard.bool(forKey: Self.flag) else { return }
            do {
                if let saved = try await keeper.open().account { use(saved) }
            } catch {
                phase = .failed("macOS did not let Pontil open its Keychain item, so sync is paused. Quit and reopen Pontil to try again.")
            }
        }
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(10))
                if NSApp.isActive { self?.schedule(after: 0) }
            }
        }
    }

    private static let flag = Demo.dataFolder == nil ? "hasAccount" : "hasAccount.test"
    private static let lastAccount = Demo.dataFolder == nil ? "syncedAccount" : "syncedAccount.test"

    private func use(_ new: Account?) {
        account = new
        engine = new.flatMap { try? SyncEngine(database: database, account: $0) }
        phase = .idle
        UserDefaults.standard.set(new != nil, forKey: Self.flag)
        if new != nil { schedule(after: 0) }
    }

    /// Something changed on this Mac. Bursts of changes travel together, at most once every 15 seconds, which is kind to
    /// the battery and to the server.
    func changed() { schedule(after: max(1.5, 15 + (lastSync?.timeIntervalSinceNow ?? -.infinity))) }
    func wake() { schedule(after: 0) }

    private func schedule(after delay: Double) {
        guard engine != nil, scheduled == nil || delay == 0 else { return }
        scheduled?.cancel()
        scheduled = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            self?.scheduled = nil
            await self?.syncNow()
        }
    }

    /// Sends what is left before quitting, without holding up the quit for long.
    func flush() async {
        guard engine != nil else { return }
        scheduled?.cancel()
        await withTaskGroup { group in
            group.addTask { await self.syncNow() }
            group.addTask { try? await Task.sleep(for: .seconds(2)) }
            await group.next()
            group.cancelAll()
        }
    }

    func syncNow() async {
        guard let engine else { return }
        guard !isSyncing else {
            needsAnother = true
            return
        }
        isSyncing = true
        phase = .syncing
        do {
            let changed = try await engine.sync()
            if !changed.isEmpty { await apply(changed) }
            lastSync = .now
            phase = .idle
        } catch SyncError.offline {
            phase = .offline
        } catch SyncError.signedOut {
            phase = .signedOutElsewhere
        } catch is CancellationError {
            phase = .idle
        } catch {
            phase = .failed(Self.describe(error))
        }
        isSyncing = false
        if needsAnother {
            needsAnother = false
            schedule(after: 0.5)
        }
    }

    // MARK: Account

    /// Creates an account and returns the recovery key to show once.
    func create(username: String, password: String, server: URL, invite: String?) async throws -> String {
        let created = try await Account.create(server: server, username: username, password: password, invite: invite)
        try await database.resetSync()
        try await remember(created.account)
        use(created.account)
        return created.recoveryKey.text
    }

    func signIn(username: String, password: String, server: URL) async throws {
        try await adopt(Account.signIn(server: server, username: username, password: password))
    }

    func recover(username: String, recoveryKey: String, newPassword: String, server: URL) async throws {
        let key = try RecoveryKey(text: recoveryKey)
        try await adopt(Account.recover(server: server, username: username, recoveryKey: key, newPassword: newPassword))
    }

    private func adopt(_ account: Account) async throws {
        // Coming back to the same account keeps its place. A different one starts from the beginning.
        let previous = UserDefaults.standard.string(forKey: Self.lastAccount)
        if previous != account.server.absoluteString + account.username { try await database.resetSync() }
        try await remember(account)
        use(account)
    }

    func changePassword(to password: String) async throws {
        guard let account else { return }
        let updated = try await account.changingPassword(to: password)
        try await remember(updated)
        use(updated)
    }

    func signOut() async {
        let old = account
        use(nil)
        try? await keeper.setAccount(nil)
        try? await old?.signOut()
    }

    func deleteAccount(password: String) async throws {
        try await account?.delete(password: password)
        use(nil)
        try? await keeper.setAccount(nil)
        try await database.resetSync()
    }

    private func remember(_ account: Account) async throws {
        try await keeper.setAccount(account)
        UserDefaults.standard.set(account.server.absoluteString + account.username, forKey: Self.lastAccount)
    }

    static func describe(_ error: any Error) -> String {
        switch error {
        case SyncError.offline: "The sync server can't be reached. Check your connection."
        case SyncError.usernameTaken: "That username is taken. Try another."
        case SyncError.wrongCredentials, VaultError.wrongPassword: "The username or password is wrong."
        case SyncError.tooManyAttempts: "Too many tries. Wait 15 minutes, then try again."
        case SyncError.inviteRequired: "This server needs an invite code."
        case SyncError.insecureServer: "The server address must start with https."
        case SyncError.notAPontilServer: "That address isn't a Pontil Sync server."
        case SyncError.signedOut: "This Mac was signed out. Sign in again."
        case SyncError.server(413, _): "This account is full. Clear some history to make room."
        case VaultError.malformedRecoveryKey: "A recovery key has 32 letters and numbers. Check for a missing part."
        case VaultError.weakServerParameters: "This server asked for unsafe settings, so Pontil stopped."
        case is Keychain.Failure: "macOS did not let Pontil use the Keychain."
        default: "Something went wrong. Try again in a moment."
        }
    }
}

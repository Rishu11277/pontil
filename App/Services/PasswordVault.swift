import AppKit
import LocalAuthentication
import Observation
import PontilCore
import WebKit

/// The exact place a sign-in form lives. Passwords are only offered to encrypted pages.
nonisolated struct LoginSite: Equatable, Sendable {
    var host: String

    @MainActor init?(_ frame: WKFrameInfo, page: URL?) {
        let origin = frame.securityOrigin
        let isLocal = ["localhost", "127.0.0.1"].contains(origin.host)
        guard origin.protocol == "https" || isLocal, !origin.host.isEmpty else { return nil }
        self.init(host: origin.host)
    }

    init(host: String) {
        let name = host.lowercased()
        self.host = name.hasPrefix("www.") ? String(name.dropFirst(4)) : name
    }

    /// A login saved for example.com also works on accounts.example.com, but never the other way around.
    func accepts(_ saved: String) -> Bool { host == saved || (saved.contains(".") && host.hasSuffix("." + saved)) }
}

struct PendingLogin: Identifiable, Equatable {
    let id = UUID()
    var site: LoginSite
    var username: String
    var password: String
}

/// What the interface needs to list a login. The password stays in the database until it is asked for.
struct SavedLogin: Identifiable, Hashable {
    var host: String
    var username: String
    var id: String { Login.id(host: host, username: username) }
}

struct LoginOffer: Identifiable {
    enum Kind { case fill([SavedLogin]), suggest(String), save(PendingLogin, isUpdate: Bool) }
    let id = UUID()
    var kind: Kind
    var site: LoginSite
    var frame: WKFrameInfo?
}

/// Saved passwords. On disk they are encrypted with a key from the Keychain, and sync encrypts them again end to end.
@Observable
final class PasswordVault {
    private(set) var logins: [SavedLogin] = []
    /// Set when macOS did not let Pontil read its key, so the interface can say why the list is empty.
    private(set) var isLocked = false
    @ObservationIgnored private var hasLoaded = false
    @ObservationIgnored private var unlockedUntil = Date.distantPast
    @ObservationIgnored private let database: Database
    @ObservationIgnored private let keeper: SafeKeeper
    @ObservationIgnored private let changed: () -> Void

    init(database: Database, keeper: SafeKeeper, changed: @escaping () -> Void) {
        self.database = database
        self.keeper = keeper
        self.changed = changed
    }

    private var settings: SharedSettings {
        get { Browser.shared.settings }
        set { Browser.shared.settings = newValue }
    }

    func load() async {
        do {
            _ = try await keeper.open()
            let all = try await database.load(.login, as: Login.self)
            logins = all.map { SavedLogin(host: $0.host, username: $0.username) }.sorted { ($0.host, $0.username) < ($1.host, $1.username) }
            isLocked = false
            hasLoaded = true
        } catch {
            isLocked = true
        }
    }

    /// Sync brought changes.
    func refresh() async { if hasLoaded { await load() } }

    private func password(for login: SavedLogin) async -> String? {
        try? await database.value(.login, id: login.id, as: Login.self)?.password
    }

    // MARK: Offers

    func offerToFill(_ site: LoginSite, frame: WKFrameInfo, isNew: Bool) async -> LoginOffer? {
        guard settings.savesPasswords else { return nil }
        if isNew { return LoginOffer(kind: .suggest(Self.strongPassword()), site: site, frame: frame) }
        // Someone who never saved a password should not meet a Keychain question on their first sign-in page.
        guard hasLoaded || keeper.hasSafe else { return nil }
        if !hasLoaded { await load() }
        let matches = logins.filter { site.accepts($0.host) }
        return matches.isEmpty ? nil : LoginOffer(kind: .fill(matches), site: site, frame: frame)
    }

    func offerToSave(_ login: PendingLogin) async -> LoginOffer? {
        guard settings.savesPasswords, !settings.neverSaveSites.contains(login.site.host) else { return nil }
        if !hasLoaded, keeper.hasSafe { await load() }
        if let known = logins.first(where: { login.site.accepts($0.host) && $0.username == login.username }) {
            if await password(for: known) == login.password { return nil }
            var update = login
            update.site = LoginSite(host: known.host)
            return LoginOffer(kind: .save(update, isUpdate: true), site: login.site)
        }
        return LoginOffer(kind: .save(login, isUpdate: false), site: login.site)
    }

    func save(_ login: PendingLogin) async -> Bool {
        await save([Login(host: login.site.host, username: login.username, password: login.password)]) == 1
    }

    private func save(_ entries: [Login]) async -> Int {
        guard (try? await keeper.open()) != nil else {
            isLocked = true
            return 0
        }
        var count = 0
        for login in entries where (try? await database.save(login, kind: .login, id: login.id)) != nil { count += 1 }
        await load()
        changed()
        return count
    }

    func neverSave(for site: LoginSite) { settings.neverSaveSites.insert(site.host) }

    func importCSV(_ file: URL) async throws -> Int {
        let text = try String(contentsOf: file, encoding: .utf8)
        return await save(PasswordCSV.parse(text).map {
            Login(host: LoginSite(host: $0.host).host, username: $0.username, password: $0.password)
        })
    }

    func remove(_ login: SavedLogin) async {
        try? await database.remove(kind: .login, id: login.id)
        await load()
        changed()
    }

    /// Asks for Touch ID or the Mac's password, then returns the saved password.
    func reveal(_ login: SavedLogin, reason: String) async -> String? {
        guard await unlock(reason) else { return nil }
        return await password(for: login)
    }

    private func unlock(_ reason: String) async -> Bool {
        if unlockedUntil > .now { return true }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // A Mac without any password has nothing to check against.
            return error?.code == LAError.passcodeNotSet.rawValue
        }
        guard (try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)) == true else { return false }
        unlockedUntil = .now.addingTimeInterval(300)
        return true
    }

    /// Twenty characters in three groups, about 100 bits. Easy to read aloud and accepted by nearly every site.
    static func strongPassword() -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789")
        while true {
            let groups = (0..<3).map { _ in String((0..<6).map { _ in letters.randomElement()! }) }
            let password = groups.joined(separator: "-")
            if password.contains(where: \.isUppercase), password.contains(where: \.isLowercase), password.contains(where: \.isNumber) {
                return password
            }
        }
    }
}

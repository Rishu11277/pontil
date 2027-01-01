import AppKit
import LocalAuthentication
import Observation
import PontilCore
import WebKit

/// The exact place a form lives. The vault only opens for encrypted pages.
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
    var hasCode = false
    var id: String { Login.id(host: host, username: username) }
    var title: String { username.isEmpty ? host : username }
}

/// A passkey without its key.
struct SavedPasskey: Identifiable, Hashable {
    var id: String
    var site: String
    var username: String
    var displayName: String
    var created: Date
    var title: String { username.isEmpty ? (displayName.isEmpty ? site : displayName) : username }
}

/// A card without its number.
struct SavedCard: Identifiable, Hashable {
    var id: String
    var title: String
    var brand: Card.Brand
    var ending: String
    var expiry: String
    var isExpired: Bool
}

struct SavedNote: Identifiable, Hashable {
    var id: String
    var title: String
}

/// Something Pontil asks or offers in a card at the top of the page.
struct LoginOffer: Identifiable {
    enum Kind { case save(PendingLogin, isUpdate: Bool), saveCard(Card) }
    let id = UUID()
    var kind: Kind
    var site: LoginSite
}

/// What can go into the field that the person is in.
struct FillMenu: Identifiable {
    enum Choice: Identifiable {
        case login(SavedLogin), passkey(SavedPasskey), strongPassword(String), code(SavedLogin), card(SavedCard), address(Address)
        var id: String {
            switch self {
            case .login(let item): "login-\(item.id)"
            case .passkey(let item): "passkey-\(item.id)"
            case .strongPassword: "new"
            case .code(let item): "code-\(item.id)"
            case .card(let item): "card-\(item.id)"
            case .address(let item): "address-\(item.id)"
            }
        }
    }

    let id = UUID()
    var choices: [Choice]
    var site: LoginSite
    var frame: WKFrameInfo
    /// Where the field is, in the page's own points. Unknown inside frames of other sites.
    var place: CGRect?
}

/// Passwords, passkeys, cards, addresses and notes. On disk they are encrypted with a key from the Keychain, and sync
/// encrypts them again end to end.
@Observable
final class PasswordVault {
    private(set) var logins: [SavedLogin] = []
    private(set) var passkeys: [SavedPasskey] = []
    private(set) var cards: [SavedCard] = []
    private(set) var addresses: [Address] = []
    private(set) var notes: [SavedNote] = []
    /// What is wrong with which passwords. Filled by a check, which needs Touch ID.
    private(set) var concerns: [String: [PasswordCheck.Concern]]?
    private(set) var isChecking = false
    /// Whether the last check also asked about leaks, so that finding none can be said out loud.
    private(set) var hasCheckedLeaks = false
    /// How often leaked passwords were seen, by their fingerprint. Kept only while Pontil runs.
    @ObservationIgnored private var leaks: [String: Int] = [:]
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
        // Walking away from the Mac locks the vault again.
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(lock), name: NSWorkspace.willSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(lock), name: NSWorkspace.screensDidSleepNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(lock), name: NSWorkspace.sessionDidResignActiveNotification, object: nil)
        DistributedNotificationCenter.default().addObserver(self, selector: #selector(lock), name: .init("com.apple.screenIsLocked"), object: nil)
    }

    private var settings: SharedSettings {
        get { Browser.shared.settings }
        set { Browser.shared.settings = newValue }
    }

    func load() async {
        do {
            _ = try await keeper.open()
            let all = try await database.load(.login, as: Login.self)
            logins = all.map { SavedLogin(host: $0.host, username: $0.username, hasCode: $0.codeKey?.isEmpty == false) }.sorted { ($0.host, $0.username) < ($1.host, $1.username) }
            let keys = try await database.load(.passkey, as: Passkey.self)
            passkeys = keys.map { SavedPasskey(id: $0.id, site: $0.site, username: $0.username, displayName: $0.displayName, created: $0.created) }.sorted { ($0.site, $0.title) < ($1.site, $1.title) }
            let payment = try await database.load(.card, as: Card.self)
            cards = payment.map { SavedCard(id: $0.id, title: $0.title, brand: $0.brand, ending: $0.ending, expiry: $0.expiry, isExpired: $0.isExpired()) }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            addresses = try await database.load(.address, as: Address.self).sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            notes = try await database.load(.note, as: SecureNote.self).map { SavedNote(id: $0.id, title: $0.title.isEmpty ? "Note" : $0.title) }.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
            // A changed password may have solved a problem, or made one.
            if concerns != nil { concerns = judge(all) }
            isLocked = false
            hasLoaded = true
        } catch {
            isLocked = true
        }
    }

    /// Sync brought changes.
    func refresh() async { if hasLoaded { await load() } }

    /// Someone who never saved anything should not meet a Keychain question on their first sign-in page.
    private func loadIfThereIsAnything() async -> Bool {
        guard hasLoaded || keeper.hasSafe else { return false }
        if !hasLoaded { await load() }
        return hasLoaded
    }

    // MARK: Offers

    /// Everything that fits the field the person is in.
    func menu(for purpose: FieldPurpose, site: LoginSite, frame: WKFrameInfo, place: CGRect?, passkeys offered: [SavedPasskey]) async -> FillMenu? {
        var choices: [FillMenu.Choice] = []
        let isReady = await loadIfThereIsAnything()
        switch purpose {
        case .login(let isNew, let isPassword, let longest):
            choices += offered.map { FillMenu.Choice.passkey($0) }
            if isNew, isPassword {
                if settings.savesPasswords { choices.append(.strongPassword(PasswordCheck.strongPassword(longest: longest))) }
            } else if settings.savesPasswords, isReady {
                choices += logins.filter { site.accepts($0.host) }.map { FillMenu.Choice.login($0) }
            }
        case .code where isReady && settings.savesPasswords:
            choices = logins.filter { $0.hasCode && site.accepts($0.host) }.map { FillMenu.Choice.code($0) }
        case .card where isReady && settings.fillsCards:
            choices = cards.map { FillMenu.Choice.card($0) }
        case .address where isReady && settings.fillsAddresses:
            choices = addresses.map { FillMenu.Choice.address($0) }
        default: break
        }
        return choices.isEmpty ? nil : FillMenu(choices: choices, site: site, frame: frame, place: place)
    }

    func offerToSave(_ login: PendingLogin) async -> LoginOffer? {
        guard settings.savesPasswords, !settings.neverSaveSites.contains(login.site.host) else { return nil }
        _ = await loadIfThereIsAnything()
        if let known = logins.first(where: { login.site.accepts($0.host) && $0.username == login.username }) {
            if await full(known)?.password == login.password { return nil }
            var update = login
            update.site = LoginSite(host: known.host)
            return LoginOffer(kind: .save(update, isUpdate: true), site: login.site)
        }
        return LoginOffer(kind: .save(login, isUpdate: false), site: login.site)
    }

    /// Nothing to ask for a card that is here already.
    func offerToSave(_ card: Card, on site: LoginSite) async -> LoginOffer? {
        guard settings.fillsCards, Card.isValid(card.number), !card.isExpired() else { return nil }
        if await loadIfThereIsAnything(), let saved = try? await database.load(.card, as: Card.self), saved.contains(where: { $0.number == card.number && $0.expiry == card.expiry }) { return nil }
        return LoginOffer(kind: .saveCard(card), site: site)
    }

    func neverSave(for site: LoginSite) { settings.neverSaveSites.insert(site.host) }

    // MARK: Changing

    /// Saves a login from a page. Its note and its codes stay when only the password changes.
    @discardableResult func save(_ login: PendingLogin) async -> Bool {
        var entry = Login(host: login.site.host, username: login.username, password: login.password)
        if (try? await keeper.open()) != nil, let old = try? await database.value(.login, id: entry.id, as: Login.self) { (entry.note, entry.codeKey) = (old.note, old.codeKey) }
        return await store([Entry(kind: .login, id: entry.id, value: entry)])
    }

    /// Saves a login from the editor. Another site or username makes it another entry, so the old one goes.
    func save(_ login: Login, replacing old: SavedLogin?) async -> Bool {
        guard await store([Entry(kind: .login, id: login.id, value: login)]) else { return false }
        if let old, old.id != login.id { await remove(.login, old.id) }
        return true
    }

    func save(_ passkey: Passkey) async -> Bool {
        // A site has one passkey for each account. A new one takes the place of the old one.
        let older = (try? await database.load(.passkey, as: Passkey.self)) ?? []
        guard await store([Entry(kind: .passkey, id: passkey.id, value: passkey)]) else { return false }
        for old in older where old.site == passkey.site && old.userHandle == passkey.userHandle { await remove(.passkey, old.id) }
        return true
    }
    func save(_ card: Card) async -> Bool { await store([Entry(kind: .card, id: card.id, value: card)]) }
    func save(_ address: Address) async -> Bool { await store([Entry(kind: .address, id: address.id, value: address)]) }
    func save(_ note: SecureNote) async -> Bool { await store([Entry(kind: .note, id: note.id, value: note)]) }

    private struct Entry {
        var kind: RecordKind
        var id: String
        var value: any Encodable & Sendable
    }

    private func store(_ entries: [Entry]) async -> Bool {
        guard (try? await keeper.open()) != nil else {
            isLocked = true
            return false
        }
        var isComplete = true
        for entry in entries {
            do { try await database.save(entry.value, kind: entry.kind, id: entry.id) } catch { isComplete = false }
        }
        await load()
        changed()
        return isComplete
    }

    func remove(_ kind: RecordKind, _ id: String) async {
        try? await database.remove(kind: kind, id: id)
        await load()
        changed()
    }
    func remove(_ login: SavedLogin) async { await remove(.login, login.id) }

    // MARK: Files

    func importCSV(_ file: URL) async throws -> Int {
        let text = try String(contentsOf: file, encoding: .utf8)
        let found = PasswordCSV.parse(text).map { Login(host: LoginSite(host: $0.host).host, username: $0.username, password: $0.password, note: $0.note, codeKey: $0.codeKey) }
        let entries: [Entry] = found.map { Entry(kind: .login, id: $0.id, value: $0) }
        let isSaved = await store(entries)
        return isSaved ? found.count : 0
    }

    func exportCSV() async -> String? {
        guard await unlock("export your passwords", isFresh: true), let all = try? await database.load(.login, as: Login.self) else { return nil }
        return PasswordCSV.write(all.sorted { ($0.host, $0.username) < ($1.host, $1.username) })
    }

    // MARK: Reading

    private func full(_ login: SavedLogin) async -> Login? { try? await database.value(.login, id: login.id, as: Login.self) }

    /// Asks for Touch ID or the Mac's password, then returns the whole entry.
    func open(_ login: SavedLogin, reason: String) async -> Login? {
        guard await unlock(reason) else { return nil }
        return await full(login)
    }
    func reveal(_ login: SavedLogin, reason: String) async -> String? { await open(login, reason: reason)?.password }
    func open(_ card: SavedCard, reason: String) async -> Card? {
        guard await unlock(reason) else { return nil }
        return try? await database.value(.card, id: card.id, as: Card.self)
    }
    func open(_ note: SavedNote, reason: String) async -> SecureNote? {
        guard await unlock(reason) else { return nil }
        return try? await database.value(.note, id: note.id, as: SecureNote.self)
    }

    /// For filling. Logins can skip the question if the person turned it off.
    func openToFill(_ login: SavedLogin, reason: String) async -> Login? {
        if settings.asksBeforeFilling { return await open(login, reason: reason) }
        return await full(login)
    }

    /// The logins for a site, so that the person can choose one for the assistant.
    func logins(for site: LoginSite) async -> [SavedLogin] {
        guard await loadIfThereIsAnything() else { return [] }
        return logins.filter { site.accepts($0.host) }
    }

    /// The assistant can't touch the sensor, so this asks every single time, whatever the settings say.
    func openForAssistant(_ login: SavedLogin) async -> Login? {
        guard await unlock("let the assistant sign in to \(login.host)", isFresh: true) else { return nil }
        return await full(login)
    }

    /// The passkeys that answer a site's question.
    func passkeys(for site: String, among allowed: [String]?) async -> [SavedPasskey] {
        guard await loadIfThereIsAnything() else { return [] }
        let names = allowed.flatMap { $0.isEmpty ? nil : Set($0) }
        return passkeys.filter { $0.site == site && names?.contains($0.id) != false }
    }

    /// Sites are told that the person proved who they are, so a passkey asks every single time.
    func openPasskey(_ id: String, reason: String) async -> Passkey? {
        guard await unlock(reason, isFresh: true) else { return nil }
        return try? await database.value(.passkey, id: id, as: Passkey.self)
    }

    @objc private func lock() { unlockedUntil = .distantPast }

    func unlock(_ reason: String, isFresh: Bool = false) async -> Bool {
        // Tests have nobody to touch the sensor. The release never contains this.
        if Demo.dataFolder != nil { return true }
        if !isFresh, unlockedUntil > .now { return true }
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

    // MARK: Checking

    private func judge(_ all: [Login]) -> [String: [PasswordCheck.Concern]] {
        var found = PasswordCheck.concerns(all)
        guard !leaks.isEmpty else { return found }
        for login in all where !login.password.isEmpty {
            let question = PasswordCheck.question(for: login.password)
            if let count = leaks[question.start + question.rest] { found[login.id, default: []].insert(.leaked(count), at: 0) }
        }
        return found
    }

    /// Looks for reused and weak passwords here, and for leaked ones with Have I Been Pwned if the person asked for that.
    /// Returns what went wrong, if anything did.
    func check(forLeaks: Bool) async -> String? {
        guard !isChecking, await unlock("check your passwords"), let all = try? await database.load(.login, as: Login.self) else { return nil }
        isChecking = true
        defer { isChecking = false }
        var problem: String?
        if forLeaks {
            let passwords = Array(Set(all.map(\.password)).filter { !$0.isEmpty })
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            var start = 0
            // A few at a time: quick for hundreds of passwords, and polite to a free service.
            while start < passwords.count, problem == nil {
                let batch = passwords[start..<min(start + 8, passwords.count)]
                start += 8
                let answers = await withTaskGroup(of: (String, Int?).self) { group -> [(String, Int?)] in
                    for password in batch { group.addTask { await PasswordVault.countLeaks(of: password, with: session) } }
                    var answers: [(String, Int?)] = []
                    for await answer in group { answers.append(answer) }
                    return answers
                }
                for (fingerprint, count) in answers {
                    guard let count else {
                        problem = "Have I Been Pwned can't be reached right now. Try again later."
                        continue
                    }
                    leaks[fingerprint] = count > 0 ? count : nil
                }
            }
            hasCheckedLeaks = problem == nil
        }
        concerns = judge(all)
        return problem
    }

    /// Returns the password's fingerprint and how often it leaked, or no count if the service did not answer.
    @concurrent private static func countLeaks(of password: String, with session: URLSession) async -> (String, Int?) {
        let question = PasswordCheck.question(for: password), fingerprint = question.start + question.rest
        guard let address = URL(string: "https://api.pwnedpasswords.com/range/\(question.start)") else { return (fingerprint, nil) }
        var request = URLRequest(url: address)
        // Makes every answer about the same size, so its length gives nothing away either.
        request.setValue("true", forHTTPHeaderField: "Add-Padding")
        guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return (fingerprint, nil) }
        return (fingerprint, PasswordCheck.count(of: question.rest, in: String(decoding: data, as: UTF8.self)))
    }

    // MARK: Copying

    /// Copies a secret so that clipboard managers don't record it, and clears it after a minute.
    static func copy(_ secret: String) {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(secret, forType: .string)
        // Clipboard managers that respect this mark will not record it.
        board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
        let change = board.changeCount
        Task {
            try? await Task.sleep(for: .seconds(60))
            if board.changeCount == change { board.clearContents() }
        }
    }
}

/// What a field on a page is for, as Vault.js sees it.
enum FieldPurpose: Equatable {
    case login(isNew: Bool, isPassword: Bool, longest: Int), code, card, address

    init?(_ body: [String: Any]) {
        switch body["kind"] as? String {
        case "login": self = .login(isNew: body["isNew"] as? Bool ?? false, isPassword: body["isPassword"] as? Bool ?? false, longest: body["longest"] as? Int ?? 0)
        case "code": self = .code
        case "card": self = .card
        case "address": self = .address
        default: return nil
        }
    }
}

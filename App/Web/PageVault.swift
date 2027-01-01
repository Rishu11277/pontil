import AppKit
import Observation
import PontilCore
import WebKit

/// Everything between one page and the vault: what its fields can be filled with, what was typed that is worth keeping,
/// and the passkeys that it asks for.
@Observable
final class PageVault {
    /// Opens under the field the person is in.
    private(set) var menu: FillMenu?
    /// The choice that the arrow keys are on.
    private(set) var highlighted: Int?
    var offer: LoginOffer?
    /// The page is waiting for an answer about a passkey.
    private(set) var passkey: PasskeyRequest?
    @ObservationIgnored var isPointerOverMenu = false

    private struct Field {
        var purpose: FieldPurpose
        var site: LoginSite
        var frame: WKFrameInfo
        var place: CGRect?
    }

    /// Weak, because asking for Touch ID can take longer than the tab lives.
    @ObservationIgnored private weak var tab: Tab?
    @ObservationIgnored private var field: Field?
    @ObservationIgnored private var turn = 0
    /// Passkeys that the page would take from the menu of its sign-in field.
    @ObservationIgnored private var passkeyOffer: PasskeyRequest?
    /// A sign-in waiting to see whether the page accepted it.
    @ObservationIgnored private var pendingLogin: PendingLogin?
    @ObservationIgnored private var pendingCard: (card: Card, site: LoginSite)?
    /// Typed on the first page of a sign-in that asks for the password on the next.
    @ObservationIgnored private var lastName: (name: String, host: String)?
    /// A strong password that was filled in and saved before the page knew the username.
    @ObservationIgnored private var made: PendingLogin?
    /// A page may ask once by itself. After that it takes a click, so it can't keep asking.
    @ObservationIgnored private var hasAskedByItself = false

    init(tab: Tab) { self.tab = tab }

    private var passwords: PasswordVault { Browser.shared.passwords }
    /// Whether the page has to stay awake for something here.
    var isBusy: Bool { pendingLogin != nil || passkey != nil }

    // MARK: Messages from Vault.js

    func receive(_ type: String, _ body: [String: Any], from frame: WKFrameInfo) {
        switch type {
        case "field":
            guard let purpose = FieldPurpose(body), let site = LoginSite(frame, page: tab?.url) else { return }
            field = Field(purpose: purpose, site: site, frame: frame, place: Self.rect(body["place"]))
            openMenu()
        case "field-moved":
            guard let place = Self.rect(body["place"]) else { return }
            field?.place = place
            menu?.place = place
        case "field-typed": closeMenu()
        case "field-key": press(body["key"] as? String ?? "")
        case "field-left":
            field = nil
            turn += 1
            // Clicking the menu moves the cursor out of the field first, so give the click time to land.
            Task {
                try? await Task.sleep(for: .milliseconds(350))
                if field == nil, !isPointerOverMenu { closeMenu() }
            }
        case "login-name":
            guard let site = LoginSite(frame, page: tab?.url), let name = body["username"] as? String else { return }
            lastName = (name, site.host)
        case "login-submit": noticeLogin(body, frame)
        case "card-typed": noticeCard(body, frame)
        default: break
        }
    }

    private static func rect(_ value: Any?) -> CGRect? {
        guard let numbers = value as? [Double], numbers.count == 4 else { return nil }
        return CGRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3])
    }

    private func noticeLogin(_ body: [String: Any], _ frame: WKFrameInfo) {
        guard tab?.isPrivate == false, let site = LoginSite(frame, page: tab?.url), let password = body["password"] as? String, !password.isEmpty else { return }
        var name = body["username"] as? String ?? ""
        if name.isEmpty, let lastName, Self.areRelated(lastName.host, site.host) { name = lastName.name }
        let login = PendingLogin(site: site, username: name, password: password)
        if let made, made.password == password, Self.areRelated(made.site.host, site.host) {
            // Saved already, but maybe before the username was known.
            self.made = nil
            guard made.username != name else { return }
            Task {
                guard await passwords.save(login) else { return }
                await passwords.remove(SavedLogin(host: made.site.host, username: made.username))
            }
            return
        }
        pendingLogin = login
        // Many sites sign in without loading a new page, so do not wait for one forever.
        Task {
            try? await Task.sleep(for: .seconds(3))
            guard pendingLogin?.id == login.id, tab?.isLoading == false else { return }
            await offerPending()
        }
    }

    private func noticeCard(_ body: [String: Any], _ frame: WKFrameInfo) {
        guard tab?.isPrivate == false, let site = LoginSite(frame, page: tab?.url), let number = body["number"] as? String, let text = body["expiry"] as? String, let expiry = Card.expiry(from: text) else { return }
        // The security code is never read, let alone kept.
        let card = Card(holder: body["holder"] as? String ?? "", number: number, month: expiry.month, year: expiry.year)
        pendingCard = (card, site)
        Task {
            try? await Task.sleep(for: .seconds(4))
            if pendingCard?.card.id == card.id, tab?.isLoading == false { await offerPending() }
        }
    }

    private func offerPending() async {
        if let login = pendingLogin {
            pendingLogin = nil
            if let new = await passwords.offerToSave(login) { return offer = new }
        }
        if let (card, site) = pendingCard, offer == nil { offer = await passwords.offerToSave(card, on: site) }
    }

    /// Answers the card that offers to save something.
    func closeOffer() {
        if case .saveCard = offer?.kind { pendingCard = nil }
        offer = nil
    }

    private static func areRelated(_ one: String, _ other: String) -> Bool { one == other || PublicSuffixes.owner(of: one).map { $0 == PublicSuffixes.owner(of: other) } == true }

    // MARK: The page's life

    func pageStarted() {
        closeMenu()
        field = nil
        offer = nil
    }

    func pageChanged() {
        hasAskedByItself = false
        endPasskeys()
    }

    func pageFinished() {
        if pendingLogin != nil || pendingCard != nil { Task { await offerPending() } }
    }

    func close() {
        closeMenu()
        offer = nil
    }

    func end() {
        pageStarted()
        pendingLogin = nil
        pendingCard = nil
        endPasskeys()
    }

    // MARK: The menu

    private func openMenu() {
        guard let field else { return }
        turn += 1
        let now = turn, offered = passkeyOffer?.choices ?? []
        Task {
            let new = await passwords.menu(for: field.purpose, site: field.site, frame: field.frame, place: field.place, passkeys: offered)
            guard now == turn else { return }
            highlighted = nil
            menu = new
            if new != nil { tellPage(1) }
        }
    }

    func closeMenu() {
        isPointerOverMenu = false
        guard menu != nil else { return }
        tellPage(0)
        menu = nil
        highlighted = nil
    }

    /// Lets the page's script pass the arrow keys on while the menu is open.
    private func tellPage(_ state: Int) {
        guard let menu else { return }
        Task { _ = await run("pontil.menuChanged(state)", ["state": state], in: menu.frame) }
    }

    private func press(_ key: String) {
        guard let menu else { return }
        switch key {
        case "ArrowDown": highlighted = min((highlighted ?? -1) + 1, menu.choices.count - 1)
        case "ArrowUp": highlighted = max((highlighted ?? menu.choices.count) - 1, 0)
        case "Enter": if let highlighted, menu.choices.indices.contains(highlighted) { choose(menu.choices[highlighted]) }
        default: return closeMenu()
        }
        if key.hasPrefix("Arrow") { tellPage(2) }
    }

    func choose(_ choice: FillMenu.Choice) {
        guard let menu else { return }
        let frame = menu.frame, site = menu.site
        // Typing in the page goes on in the field, not in the menu.
        defer { tab?.window?.focusPage() }
        closeMenu()
        Task {
            switch choice {
            case .login(let item):
                guard let login = await passwords.openToFill(item, reason: "fill in your password for \(item.host)") else { return }
                _ = await fill("fill(username, password)", ["username": login.username, "password": login.password], in: frame)
            case .strongPassword(let password): await useStrong(password, site: site, frame: frame)
            case .code(let item):
                guard let key = await passwords.openToFill(item, reason: "fill in your code for \(item.host)")?.codeKey, let code = OneTimeCode(key) else { return }
                _ = await fill("fillCode(code)", ["code": code.code()], in: frame)
            case .card(let item):
                guard let card = await passwords.open(item, reason: "fill in your card") else { return }
                let values: [String: Any] = ["number": card.number, "holder": card.holder, "month": card.month, "year": card.year, "code": card.code]
                _ = await fill("fillCard(card)", ["card": values], in: frame)
            case .address(let address): _ = await fill("fillAddress(address)", ["address": Self.values(address)], in: frame)
            case .passkey(let item): if let request = passkeyOffer { await sign(request, with: item) }
            }
        }
    }

    private static func values(_ address: Address) -> [String: Any] {
        [
            "name": address.name, "company": address.company, "email": address.email, "phone": address.phone, "street": address.street, "street2": address.street2, "city": address.city,
            "region": address.region, "regionName": address.region, "postalCode": address.postalCode, "country": address.country,
            "countryName": Locale(identifier: "en_US").localizedString(forRegionCode: address.country) ?? address.country,
        ]
    }

    private func useStrong(_ password: String, site: LoginSite, frame: WKFrameInfo) async {
        guard await fill("fillNewPassword(password)", ["password": password], in: frame) else { return }
        let found = try? await tab?.webView?.callAsyncJavaScript("return pontil.username()", arguments: [:], in: frame, contentWorld: WebSetup.world) as? String
        var login = PendingLogin(site: site, username: found ?? "", password: password)
        if login.username.isEmpty, let lastName, Self.areRelated(lastName.host, site.host) { login.username = lastName.name }
        // Saved at once: a password that nobody has seen must not get lost if the page does something unexpected.
        let isSaved = await passwords.save(login)
        made = isSaved ? login : nil
        tab?.window?.show(.init(symbol: isSaved ? "checkmark" : "exclamationmark.triangle", text: isSaved ? "Password saved" : "The password could not be saved"))
    }

    // MARK: Filling

    /// The frame could have moved on to another site since the person clicked into it, so the script checks where it is.
    private func fill(_ call: String, _ arguments: [String: Any], in frame: WKFrameInfo) async -> Bool {
        var arguments = arguments
        arguments["expectedHost"] = frame.securityOrigin.host
        return await run("if (location.hostname !== expectedHost) return false; return pontil.\(call)", arguments, in: frame) as? Bool ?? false
    }

    private func run(_ code: String, _ arguments: [String: Any], in frame: WKFrameInfo?) async -> Any? {
        guard let view = tab?.webView else { return nil }
        return try? await view.callAsyncJavaScript(code, arguments: arguments, in: frame, contentWorld: WebSetup.world)
    }

    // MARK: Passkeys

    /// A page that wants a passkey from the menu waits quietly. Everything else asks right away.
    func ask(_ request: PasskeyRequest, isEager: Bool) {
        if request.isQuiet {
            passkeyOffer?.fail()
            passkeyOffer = request
            // The cursor may already be in the field.
            if case .login = field?.purpose { openMenu() }
            return
        }
        guard isEager || !hasAskedByItself else { return request.fail() }
        if !isEager { hasAskedByItself = true }
        passkey?.fail()
        closeMenu()
        passkey = request
    }

    func cancelPasskey(_ id: String) {
        if passkey?.id == id { dismissPasskey() }
        if passkeyOffer?.id == id {
            passkeyOffer?.fail("AbortError")
            passkeyOffer = nil
        }
    }

    func dismissPasskey() {
        // A site learns that the passkey exists only once the person has answered.
        if case .known = passkey?.kind { passkey?.fail("InvalidStateError") } else { passkey?.fail() }
        passkey = nil
    }

    private func endPasskeys() {
        passkey?.fail()
        passkey = nil
        passkeyOffer?.fail()
        passkeyOffer = nil
    }

    func createPasskey() {
        guard let request = passkey, case .create(let creation) = request.kind else { return }
        Task {
            guard await passwords.unlock("create a passkey for \(request.site)", isFresh: true), passkey === request else { return }
            let isSynced = Browser.shared.sync.account != nil
            guard let new = try? WebAuthn.make(creation, site: request.site, origin: request.origin, isSynced: isSynced), await passwords.save(new.passkey) else {
                tab?.window?.show(.init(symbol: "exclamationmark.triangle", text: "The passkey could not be saved"))
                return dismissPasskey()
            }
            request.finish(new.reply)
            if passkey === request { passkey = nil }
            tab?.window?.show(.init(symbol: "checkmark", text: "Passkey saved"))
        }
    }

    func usePasskey(_ item: SavedPasskey) {
        guard let request = passkey else { return }
        Task {
            await sign(request, with: item)
            if passkey === request, request.isDone { passkey = nil }
        }
    }

    private func sign(_ request: PasskeyRequest, with item: SavedPasskey) async {
        guard case .get(let question, _) = request.kind, let key = await passwords.openPasskey(item.id, reason: "sign in to \(request.site)"), !request.isDone else { return }
        guard let answer = try? WebAuthn.sign(question, with: key, origin: request.origin, isSynced: Browser.shared.sync.account != nil) else { return request.fail() }
        request.finish(answer)
        if passkeyOffer === request { passkeyOffer = nil }
    }
}

/// One question from a page. It gets exactly one answer, whatever happens to the page.
final class PasskeyRequest: Identifiable {
    enum Kind {
        case create(WebAuthn.Creation), get(WebAuthn.Request, [SavedPasskey])
        /// The person has one for this account already.
        case known
    }

    let id: String
    let kind: Kind
    let site: String
    let origin: WebAuthn.Origin
    /// Waits in the menu of the sign-in field instead of asking.
    let isQuiet: Bool
    private var reply: ((String) -> Void)?

    init(id: String, kind: Kind, site: String, origin: WebAuthn.Origin, isQuiet: Bool, reply: @escaping (String) -> Void) {
        self.id = id
        self.kind = kind
        self.site = site
        self.origin = origin
        self.isQuiet = isQuiet
        self.reply = reply
    }

    isolated deinit { fail() }

    var isDone: Bool { reply == nil }
    var choices: [SavedPasskey] { if case .get(_, let keys) = kind { keys } else { [] } }

    func finish(_ values: [String: String]) {
        guard let reply else { return }
        self.reply = nil
        reply(Self.text(values))
    }

    func fail(_ name: String = "NotAllowedError") { finish(["error": name]) }

    static func text(_ values: [String: String]) -> String { (try? JSONEncoder().encode(values)).map { String(decoding: $0, as: UTF8.self) } ?? #"{"error":"UnknownError"}"# }
}

/// Answers the questions that Passkeys.js passes on through Vault.js.
final class PasskeyBridge: NSObject, WKScriptMessageHandlerWithReply {
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) { (await Self.answer(message), nil) }

    private static func refuse(_ name: String) -> String { PasskeyRequest.text(["error": name]) }

    private static func answer(_ message: WKScriptMessage) async -> String {
        guard let tab = (message.webView as? PontilWebView)?.tab, let body = message.body as? [String: Any], let id = body["id"] as? String, let action = body["action"] as? String else { return refuse("NotAllowedError") }
        if action == "cancel" {
            tab.vault.cancelPasskey(id)
            return "{}"
        }
        let browser = Browser.shared, frame = message.frameInfo, security = frame.securityOrigin
        // WebKit says where the question comes from. What the page says about itself doesn't count.
        let origin = WebAuthn.Origin(scheme: security.protocol, host: security.host, port: security.port)
        let isOwnPage = frame.isMainFrame || tab.webView?.url.map { $0.scheme == origin.scheme && $0.host()?.lowercased() == origin.host && ($0.port ?? 0) == origin.port } == true
        guard browser.settings.offersPasskeys, isOwnPage else { return refuse("NotAllowedError") }
        let options = Data((body["options"] as? String ?? "").utf8), isEager = body["isEager"] as? Bool ?? false
        switch action {
        case "create":
            guard let creation = try? JSONDecoder().decode(WebAuthn.Creation.self, from: options) else { return refuse("TypeError") }
            guard let site = WebAuthn.site(creation.site, for: origin) else { return refuse("SecurityError") }
            guard creation.algorithms?.contains(WebAuthn.algorithm) != false else { return refuse("NotSupportedError") }
            var isKnown = false
            if let excluded = creation.excluded, !excluded.isEmpty { isKnown = await !browser.passwords.passkeys(for: site, among: excluded).isEmpty }
            return await ask(tab, id: id, kind: isKnown ? .known : .create(creation), site: site, origin: origin, isQuiet: false, isEager: isEager)
        case "get", "offer":
            guard let question = try? JSONDecoder().decode(WebAuthn.Request.self, from: options) else { return refuse("TypeError") }
            guard let site = WebAuthn.site(question.site, for: origin) else { return refuse("SecurityError") }
            let keys = await browser.passwords.passkeys(for: site, among: question.allowed)
            return await ask(tab, id: id, kind: .get(question, keys), site: site, origin: origin, isQuiet: action == "offer", isEager: isEager)
        default: return refuse("NotAllowedError")
        }
    }

    private static func ask(_ tab: Tab, id: String, kind: PasskeyRequest.Kind, site: String, origin: WebAuthn.Origin, isQuiet: Bool, isEager: Bool) async -> String {
        await withCheckedContinuation { (done: CheckedContinuation<String, Never>) in
            tab.vault.ask(PasskeyRequest(id: id, kind: kind, site: site, origin: origin, isQuiet: isQuiet) { done.resume(returning: $0) }, isEager: isEager)
        }
    }
}

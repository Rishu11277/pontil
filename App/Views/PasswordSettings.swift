import AppKit
import PontilCore
import SwiftUI
import UniformTypeIdentifiers
import Vision
import WebKit

/// Everything in the vault: to look at, change, check and take along.
struct PasswordSettings: View {
    @Environment(Browser.self) private var browser
    @State private var desk = VaultDesk()

    var body: some View {
        let vault = browser.passwords
        VStack(alignment: .leading, spacing: 24) {
            VStack(spacing: Theme.margin) {
                HStack(spacing: Theme.margin) {
                    Segments("Show", $desk.kind, VaultDesk.Kind.allCases) { $0.title }
                    Spacer(minLength: 0)
                    if desk.kind != .passkeys { Button("Add") { add() }.buttonStyle(.main).disabled(vault.isLocked) }
                }
                SearchField(prompt: "Search \(desk.kind.title.lowercased())", text: $desk.query)
            }
            if vault.isLocked {
                Groups { Section { Caption("Pontil can't open its Keychain item", "Quit and reopen Pontil, then allow access when macOS asks") } }
            } else {
                list
            }
            VaultOptions()
        }
        .task { await vault.load() }
        .onChange(of: desk.kind) { desk.startOver() }
        .sheet(item: $desk.editing) { edit in VaultEditor(item: edit.item).tint(browser.accent) }
        .confirmationDialog(desk.deleting?.title ?? "", isPresented: isDeleting, presenting: desk.deleting) { deletion in
            Button("Delete", role: .destructive) { Task { await deletion.run() } }
        } message: { deletion in
            Text(deletion.text)
        }
    }

    @ViewBuilder private var list: some View {
        switch desk.kind {
        case .passwords: LoginList(desk: desk)
        case .passkeys: PasskeyList(desk: desk)
        case .cards: CardList(desk: desk)
        case .addresses: AddressList(desk: desk)
        case .notes: NoteList(desk: desk)
        }
    }

    private var isDeleting: Binding<Bool> { Binding(get: { desk.deleting != nil }, set: { if !$0 { desk.deleting = nil } }) }

    private func add() {
        switch desk.kind {
        case .passwords: desk.edit(.login(Login(host: "", username: "", password: ""), old: nil))
        case .passkeys: break
        case .cards: desk.edit(.card(Card(), isNew: true))
        case .addresses: desk.edit(.address(Address(country: Locale.current.region?.identifier ?? ""), isNew: true))
        case .notes: desk.edit(.note(SecureNote(), isNew: true))
        }
    }
}

/// What is on screen, and what the person is changing or deleting.
@Observable
private final class VaultDesk {
    enum Kind: String, CaseIterable {
        case passwords, passkeys, cards, addresses, notes
        var title: String { rawValue.capitalized }
    }

    enum Filter: String, CaseIterable {
        case leaked, reused, weak
        var title: String { rawValue.capitalized }
        var color: Color { self == .leaked ? Palette.ember : Palette.amber }
        func matches(_ concern: PasswordCheck.Concern) -> Bool {
            switch concern {
            case .leaked: self == .leaked
            case .reused: self == .reused
            case .weak: self == .weak
            }
        }
    }

    enum Item { case login(Login, old: SavedLogin?), card(Card, isNew: Bool), address(Address, isNew: Bool), note(SecureNote, isNew: Bool) }

    struct Edit: Identifiable {
        let id = UUID()
        let item: Item
    }

    struct Deletion {
        let title: String
        let text: String
        let run: @MainActor () async -> Void
    }

    var kind = Kind.passwords
    var query = ""
    var filter: Filter?
    /// Drawing hundreds of rows that nobody scrolls to would only make typing slow.
    var limit = 60
    var editing: Edit?
    var deleting: Deletion?

    func edit(_ item: Item) { editing = Edit(item: item) }
    func showMore() { limit += 200 }
    func startOver() { (query, filter, limit) = ("", nil, 60) }
    func finds(_ texts: String...) -> Bool { query.isEmpty || texts.contains { $0.localizedCaseInsensitiveContains(query) } }

    func delete(_ title: String, _ text: String, _ run: @escaping @MainActor () async -> Void) {
        let end = Browser.shared.sync.account == nil ? "This can't be undone." : "It disappears from your other Macs too. This can't be undone."
        deleting = Deletion(title: title, text: "\(text) \(end)", run: run)
    }
}

// MARK: Rows

/// An icon, two lines of text, buttons at the end, and room below for what the person asked to see.
private struct VaultRow<Icon: View, Buttons: View, Extra: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let icon: Icon
    @ViewBuilder let buttons: Buttons
    @ViewBuilder let extra: Extra

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: Theme.inset) {
                icon
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    if !detail.isEmpty { Text(detail).font(Theme.small).foregroundStyle(.secondary) }
                }
                .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                HStack(spacing: 0) { buttons }.buttonStyle(QuietButtonStyle())
            }
            extra.padding(.leading, 24 + Theme.inset)
        }
    }
}

private struct Badge: View {
    let text: String
    let color: Color

    var body: some View {
        Text(text).font(Theme.label).foregroundStyle(.white).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).frame(height: 20).background(color, in: .rect(cornerRadius: Theme.tileRadius))
    }
}

/// Shows a check mark for a moment, so it is clear that something was copied.
private struct CopyButton: View {
    let title: String
    let copy: @MainActor () async -> Bool
    @State private var isDone = false

    var body: some View {
        Button(title, systemImage: isDone ? "checkmark" : "doc.on.doc") {
            Task {
                guard await copy() else { return }
                isDone = true
                try? await Task.sleep(for: .seconds(2))
                isDone = false
            }
        }
        .help("\(title). The clipboard clears after one minute.")
    }
}

private struct MoreMenu<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        Menu("More", systemImage: "ellipsis") { content }
            .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().help("More")
    }
}

/// A secret that the person asked to see. Everything shown goes away again by itself after a minute.
private struct Secret: View {
    let text: String
    var body: some View { Text(text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
}

private struct HidesAfterMinute: ViewModifier {
    let isShown: Bool
    let hide: () -> Void

    func body(content: Content) -> some View {
        content.task(id: isShown) {
            guard isShown else { return }
            try? await Task.sleep(for: .seconds(60))
            if !Task.isCancelled { hide() }
        }
    }
}

/// The code of the moment, with a ring that runs out as it does.
private struct LiveCode: View {
    let code: OneTimeCode

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = code.secondsLeft(at: context.date)
            HStack(spacing: 8) {
                Text(OneTimeCode.spaced(code.code(at: context.date))).font(.system(size: 15, weight: .medium, design: .monospaced)).textSelection(.enabled)
                ZStack {
                    Circle().stroke(.primary.opacity(Theme.pressed), lineWidth: 2)
                    Circle().trim(from: 0, to: Double(left) / Double(code.period)).stroke(.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round)).rotationEffect(.degrees(-90))
                }
                .frame(width: 14, height: 14).accessibilityLabel("\(left) seconds left")
            }
        }
    }
}

private func copyPlainly(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

// MARK: Passwords

private struct LoginList: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    private var found: [SavedLogin] {
        let vault = browser.passwords
        return vault.logins.filter { login in
            guard desk.finds(login.host, login.username) else { return false }
            guard let filter = desk.filter else { return true }
            return vault.concerns?[login.id]?.contains(where: filter.matches) == true
        }
    }

    var body: some View {
        let logins = found
        if !browser.passwords.logins.isEmpty { PasswordCheckCard(desk: desk) }
        Groups {
            Section(desk.filter.map { "\($0.title) passwords" } ?? "Saved passwords") {
                if browser.passwords.logins.isEmpty {
                    Caption("No saved passwords yet", "Pontil offers to save them when you sign in. You can also import them below.")
                } else if logins.isEmpty {
                    Text(desk.filter == nil ? "No password matches" : "None left").foregroundStyle(.secondary)
                }
                ForEach(logins.prefix(desk.limit)) { LoginRow(login: $0, desk: desk) }
                if logins.count > desk.limit { Button("Show More") { desk.showMore() }.buttonStyle(.wideStandard) }
            }
        }
    }
}

private struct LoginRow: View {
    let login: SavedLogin
    let desk: VaultDesk
    @Environment(Browser.self) private var browser
    @State private var shown: Login?

    var body: some View {
        VaultRow(title: login.host, detail: login.username.isEmpty ? "No username" : login.username) {
            SiteTile(host: login.host)
        } buttons: {
            Button(shown == nil ? "Show" : "Hide", systemImage: shown == nil ? "eye" : "eye.slash") { toggle() }.help(shown == nil ? "Show" : "Hide")
            CopyButton(title: "Copy password") {
                guard let password = await browser.passwords.reveal(login, reason: "copy a saved password") else { return false }
                PasswordVault.copy(password)
                return true
            }
            MoreMenu { actions }
        } extra: {
            badges
            if let shown { ShownLogin(login: shown) }
        }
        .modifier(HidesAfterMinute(isShown: shown != nil) { shown = nil })
    }

    @ViewBuilder private var badges: some View {
        let concerns = (browser.passwords.concerns?[login.id] ?? []).sorted { $0.order < $1.order }
        if !concerns.isEmpty {
            HStack(spacing: 4) {
                ForEach(concerns, id: \.self) { concern in Badge(text: concern.text, color: concern.order == 0 ? Palette.ember : Palette.amber) }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Edit…") { edit() }
        if !login.username.isEmpty { Button("Copy Username") { copyPlainly(login.username) } }
        if login.hasCode { Button("Copy One-Time Code") { copyCode() } }
        Button("Open \(login.host)") { openSite() }
        Divider()
        Button("Delete…", role: .destructive) {
            let vault = browser.passwords
            let account = login.username.isEmpty ? login.host : "\(login.username) on \(login.host)"
            desk.delete("Delete this password?", "The password for \(account) is deleted.") { await vault.remove(login) }
        }
    }

    private func toggle() {
        guard shown == nil else { return shown = nil }
        Task { shown = await browser.passwords.open(login, reason: "show a saved password") }
    }

    private func edit() {
        shown = nil
        Task { if let full = await browser.passwords.open(login, reason: "edit a saved password") { desk.edit(.login(full, old: login)) } }
    }

    private func copyCode() {
        Task {
            guard let key = await browser.passwords.open(login, reason: "copy a one-time code")?.codeKey, let code = OneTimeCode(key) else { return }
            PasswordVault.copy(code.code())
        }
    }

    private func openSite() {
        guard let url = URL(string: "https://\(login.host)") else { return }
        (browser.activeWindow ?? browser.openWindow()).open(url, in: .newTab)
    }
}

private struct ShownLogin: View {
    let login: Login

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Secret(text: login.password)
            if let key = login.codeKey, let code = OneTimeCode(key) { LiveCode(code: code) }
            if let note = login.note, !note.isEmpty { Text(note).textSelection(.enabled).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

private struct SiteTile: View {
    let host: String
    var body: some View {
        if let url = URL(string: "https://\(host)") { AddressIcon(url: url, title: host, size: 24) } else { ColorTile(symbol: "globe", color: Palette.gray) }
    }
}

// MARK: Checking

/// Counts what is wrong with the saved passwords. A click on a number shows only those.
private struct PasswordCheckCard: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser
    @State private var problem: String?

    var body: some View {
        let vault = browser.passwords
        Groups {
            Section("Password check") {
                if let concerns = vault.concerns {
                    if concerns.isEmpty { allGood(vault.hasCheckedLeaks) } else { numbers(concerns) }
                }
                SettingRow("Weak and reused passwords", "Found on your Mac. Nothing is sent anywhere.") {
                    if vault.isChecking { ProgressView().controlSize(.small) }
                    Button(vault.concerns == nil ? "Check Passwords" : "Check Again") { check(forLeaks: false) }.buttonStyle(.standard).disabled(vault.isChecking)
                }
                SettingRow("Leaked passwords", problem ?? "Asks Have I Been Pwned. Only five letters of each password's fingerprint leave your Mac, never the password.") {
                    Button("Check for Leaks") { check(forLeaks: true) }.buttonStyle(.standard).disabled(vault.isChecking)
                }
            }
        }
    }

    private func allGood(_ hasCheckedLeaks: Bool) -> some View {
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: "checkmark", color: Palette.green)
            Caption("Every password is strong and used only once", hasCheckedLeaks ? "None of them was found in a data leak" : nil)
        }
    }

    private func numbers(_ concerns: [String: [PasswordCheck.Concern]]) -> some View {
        HStack(spacing: Theme.margin) {
            ForEach(VaultDesk.Filter.allCases, id: \.self) { filter in
                let count = concerns.values.count(where: { $0.contains(where: filter.matches) }), isKnown = filter != .leaked || browser.passwords.hasCheckedLeaks || count > 0
                Button { withAnimation(Theme.quick) { desk.filter = desk.filter == filter ? nil : filter } } label: {
                    VStack(spacing: 2) {
                        Text(isKnown ? count.formatted() : "–").font(Theme.title).monospacedDigit().foregroundStyle(count > 0 ? AnyShapeStyle(filter.color) : AnyShapeStyle(.secondary))
                        Text(filter.title).font(Theme.small).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).frame(height: 56)
                }
                .buttonStyle(RowButtonStyle(isChosen: desk.filter == filter, rest: Theme.rest)).disabled(count == 0)
                .help(count > 0 ? "Show only these" : "").accessibilityAddTraits(desk.filter == filter ? .isSelected : [])
            }
        }
        .padding(.vertical, 2)
    }

    private func check(forLeaks: Bool) {
        Task { problem = await browser.passwords.check(forLeaks: forLeaks) }
    }
}

// MARK: Passkeys

private struct PasskeyList: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        let vault = browser.passwords, found = vault.passkeys.filter { desk.finds($0.site, $0.username, $0.displayName) }
        Groups {
            Section {
                if vault.passkeys.isEmpty {
                    Caption("No passkeys yet", "When you make one in a site's security settings, Pontil offers to keep it here")
                } else if found.isEmpty {
                    Text("No passkey matches").foregroundStyle(.secondary)
                }
                ForEach(found) { PasskeyRow(passkey: $0, desk: desk) }
            } header: {
                Text("Passkeys")
            } footer: {
                Text("A passkey signs you in with Touch ID instead of a password. There is nothing to remember, and a fake site can't steal it.")
            }
        }
    }
}

private struct PasskeyRow: View {
    let passkey: SavedPasskey
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        VaultRow(title: passkey.site, detail: "\(passkey.title) · Made on \(passkey.created.formatted(date: .abbreviated, time: .omitted))") {
            SiteTile(host: passkey.site)
        } buttons: {
            Button("Delete", systemImage: "trash") {
                let vault = browser.passwords
                let warning = "If this passkey is your only way into \(passkey.site), you lose access to that account. Remove it in the site's settings first, and make sure another way to sign in works."
                desk.delete("Delete the passkey for \(passkey.site)?", warning) { await vault.remove(.passkey, passkey.id) }
            }
            .help("Delete")
        } extra: {
            EmptyView()
        }
    }
}

// MARK: Cards

private struct CardList: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        let vault = browser.passwords, found = vault.cards.filter { desk.finds($0.title, $0.brand.rawValue, $0.ending) }
        Groups {
            Section("Cards") {
                if vault.cards.isEmpty {
                    Caption("No cards yet", "Add one here, or pay with one on a site and Pontil offers to keep it")
                } else if found.isEmpty {
                    Text("No card matches").foregroundStyle(.secondary)
                }
                ForEach(found) { CardRow(card: $0, desk: desk) }
            }
        }
    }
}

private struct CardRow: View {
    let card: SavedCard
    let desk: VaultDesk
    @Environment(Browser.self) private var browser
    @State private var shown: Card?

    private var detail: String {
        let plain = "\(card.brand.rawValue) •••• \(card.ending)"
        return [card.title == plain ? nil : plain, card.expiry.isEmpty ? nil : "Expires \(card.expiry)"].compactMap(\.self).joined(separator: " · ")
    }

    var body: some View {
        VaultRow(title: card.title, detail: detail) {
            ColorTile(symbol: "creditcard", color: card.isExpired ? Palette.gray : Palette.indigo)
        } buttons: {
            Button(shown == nil ? "Show" : "Hide", systemImage: shown == nil ? "eye" : "eye.slash") { toggle() }.help(shown == nil ? "Show" : "Hide")
            CopyButton(title: "Copy card number") {
                guard let full = await browser.passwords.open(card, reason: "copy a card number") else { return false }
                PasswordVault.copy(full.number)
                return true
            }
            MoreMenu {
                Button("Edit…") { edit() }
                Divider()
                Button("Delete…", role: .destructive) {
                    let vault = browser.passwords
                    desk.delete("Delete this card?", "\(card.title) is deleted from Pontil. The card itself keeps working.") { await vault.remove(.card, card.id) }
                }
            }
        } extra: {
            if card.isExpired { Badge(text: "Expired", color: Palette.ember) }
            if let shown { ShownCard(card: shown) }
        }
        .modifier(HidesAfterMinute(isShown: shown != nil) { shown = nil })
    }

    private func toggle() {
        guard shown == nil else { return shown = nil }
        Task { shown = await browser.passwords.open(card, reason: "show a saved card") }
    }

    private func edit() {
        shown = nil
        Task { if let full = await browser.passwords.open(card, reason: "edit a saved card") { desk.edit(.card(full, isNew: false)) } }
    }
}

private struct ShownCard: View {
    let card: Card

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Secret(text: Card.spaced(card.number))
            if !card.holder.isEmpty { Text(card.holder).foregroundStyle(.secondary).textSelection(.enabled) }
            if !card.code.isEmpty { Secret(text: "Security code \(card.code)") }
        }
    }
}

// MARK: Addresses

private struct AddressList: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        let vault = browser.passwords, found = vault.addresses.filter { desk.finds($0.title, $0.summary, $0.email, $0.phone) }
        Groups {
            Section("Addresses") {
                if vault.addresses.isEmpty {
                    Caption("No addresses yet", "Add one, and Pontil can fill in forms with your name, address, email and phone number")
                } else if found.isEmpty {
                    Text("No address matches").foregroundStyle(.secondary)
                }
                ForEach(found) { AddressRow(address: $0, desk: desk) }
            }
        }
    }
}

private struct AddressRow: View {
    let address: Address
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        VaultRow(title: address.title, detail: address.summary.isEmpty ? address.email : address.summary) {
            ColorTile(symbol: "house", color: Palette.teal)
        } buttons: {
            Button("Copy", systemImage: "doc.on.doc") { copyPlainly(address.lines) }.help("Copy")
            Button("Edit", systemImage: "pencil") { desk.edit(.address(address, isNew: false)) }.help("Edit")
            Button("Delete", systemImage: "trash") {
                let vault = browser.passwords
                desk.delete("Delete this address?", "\(address.title) is deleted.") { await vault.remove(.address, address.id) }
            }
            .help("Delete")
        } extra: {
            EmptyView()
        }
    }
}

extension Address {
    /// The way it goes on an envelope.
    fileprivate var lines: String {
        let place = [city, region, postalCode].filter { !$0.isEmpty }.joined(separator: " ")
        let land = Countries.name(of: country)
        return [name, company, street, street2, place, land].filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

private enum Countries {
    static func name(of code: String) -> String { code.isEmpty ? "" : Locale.current.localizedString(forRegionCode: code) ?? code }

    /// Every country by its two letters, in the order of their names.
    static let codes: [String] = {
        let all = Locale.Region.isoRegions.map(\.identifier).filter { $0.count == 2 && $0.allSatisfy(\.isLetter) && Locale.current.localizedString(forRegionCode: $0) != nil }
        return Set(all).sorted { name(of: $0).localizedStandardCompare(name(of: $1)) == .orderedAscending }
    }()
}

// MARK: Notes

private struct NoteList: View {
    let desk: VaultDesk
    @Environment(Browser.self) private var browser

    var body: some View {
        let vault = browser.passwords, found = vault.notes.filter { desk.finds($0.title) }
        Groups {
            Section("Notes") {
                if vault.notes.isEmpty {
                    Caption("No notes yet", "A safe place for recovery codes, license keys and door codes")
                } else if found.isEmpty {
                    Text("No note matches").foregroundStyle(.secondary)
                }
                ForEach(found) { NoteRow(note: $0, desk: desk) }
            }
        }
    }
}

private struct NoteRow: View {
    let note: SavedNote
    let desk: VaultDesk
    @Environment(Browser.self) private var browser
    @State private var shown: SecureNote?

    var body: some View {
        VaultRow(title: note.title, detail: "") {
            ColorTile(symbol: "lock.doc", color: Palette.purple)
        } buttons: {
            Button(shown == nil ? "Show" : "Hide", systemImage: shown == nil ? "eye" : "eye.slash") { toggle() }.help(shown == nil ? "Show" : "Hide")
            CopyButton(title: "Copy note") {
                guard let full = await browser.passwords.open(note, reason: "copy a note") else { return false }
                PasswordVault.copy(full.text)
                return true
            }
            MoreMenu {
                Button("Edit…") { edit() }
                Divider()
                Button("Delete…", role: .destructive) {
                    let vault = browser.passwords
                    desk.delete("Delete this note?", "“\(note.title)” is deleted.") { await vault.remove(.note, note.id) }
                }
            }
        } extra: {
            if let shown { Text(shown.text.isEmpty ? "This note is empty" : shown.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
        .modifier(HidesAfterMinute(isShown: shown != nil) { shown = nil })
    }

    private func toggle() {
        guard shown == nil else { return shown = nil }
        Task { shown = await browser.passwords.open(note, reason: "show a note") }
    }

    private func edit() {
        shown = nil
        Task { if let full = await browser.passwords.open(note, reason: "edit a note") { desk.edit(.note(full, isNew: false)) } }
    }
}

// MARK: Options

private struct VaultOptions: View {
    @Environment(Browser.self) private var browser
    @State private var imported: String?
    @State private var exported: String?
    @State private var asksToExport = false

    var body: some View {
        @Bindable var browser = browser
        Groups {
            Section("Options") {
                SwitchRow("Save and fill passwords", "Encrypted on this Mac, and again before syncing", isOn: $browser.settings.savesPasswords)
                SwitchRow("Ask before filling a password", "With Touch ID or your Mac's password, at most every five minutes. Cards ask even with this off, and passkeys ask every time.", isOn: $browser.settings.asksBeforeFilling)
                SwitchRow("Offer passkeys", "Signs you in with Touch ID on sites that support it", isOn: $browser.settings.offersPasskeys)
                SwitchRow("Save and fill cards", isOn: $browser.settings.fillsCards)
                SwitchRow("Fill in addresses", isOn: $browser.settings.fillsAddresses)
            }
            Section("Files") {
                SettingRow("Import passwords", imported ?? "Reads the CSV file that other browsers and password managers export") { Button("Choose File…") { importFile() }.buttonStyle(.standard) }
                SettingRow("Export passwords", exported ?? "Writes a CSV file that every password manager can read") {
                    Button("Export…") { asksToExport = true }.buttonStyle(.standard).disabled(browser.passwords.logins.isEmpty)
                }
            }
            if !browser.settings.neverSaveSites.isEmpty {
                Section("Never saved") {
                    ForEach(browser.settings.neverSaveSites.sorted(), id: \.self) { site in
                        SettingRow(site) { Button("Remove") { browser.settings.neverSaveSites.remove(site) }.buttonStyle(.standard) }
                    }
                }
            }
        }
        .confirmationDialog("Export your passwords to a file?", isPresented: $asksToExport) {
            // The question has to be gone before the save panel opens.
            Button("Export Passwords") { Task { exportFile() } }
        } message: {
            Text("The file isn't encrypted: anyone who opens it can read every password. Delete it as soon as you have used it. Passkeys, cards, addresses and notes stay in Pontil.")
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            let count = (try? await browser.passwords.importCSV(file)) ?? 0
            imported = count == 0 ? "No passwords found in that file." : "Imported \(count) passwords. Delete the file now: anyone can read it."
        }
    }

    private func exportFile() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Pontil passwords.csv"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            guard let text = await browser.passwords.exportCSV() else { return }
            // Other people who use this Mac can't open it.
            let isWritten = FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: Data(text.utf8), attributes: [.posixPermissions: 0o600])
            exported = isWritten ? "Exported. Delete the file when you have used it: anyone can read it." : "The file couldn't be saved there."
        }
    }
}

// MARK: Editing

private struct VaultEditor: View {
    let item: VaultDesk.Item

    var body: some View {
        switch item {
        case .login(let login, let old): LoginEditor(login: login, old: old)
        case .card(let card, let isNew): CardEditor(card: card, isNew: isNew)
        case .address(let address, let isNew): AddressForm(address: address, isNew: isNew)
        case .note(let note, let isNew): NoteEditor(note: note, isNew: isNew)
        }
    }
}

/// The frame of every editor: a title, the fields, and what is still missing next to the buttons.
struct EditorSheet<Content: View>: View {
    let symbol: String
    let color: Color
    let title: String
    let problem: String?
    let isReady: Bool
    /// What to say if saving doesn't work.
    var failure = "Pontil couldn't save this. Try again."
    let save: @MainActor () async -> Bool
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss
    @State private var hasFailed = false
    @State private var isSaving = false

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 12) {
                ColorTile(symbol: symbol, color: color, size: 32)
                Text(title).font(Theme.title)
            }
            ScrollView { Groups { content }.padding(4) }
                .scrollBounceBehavior(.basedOnSize).frame(maxHeight: 440).fixedSize(horizontal: false, vertical: true).padding(-4)
            HStack(spacing: Theme.margin) {
                if let text = hasFailed ? failure : problem {
                    Text(text).font(Theme.small).foregroundStyle(Careful()).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 16)
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.standard).keyboardShortcut(.cancelAction)
                Button("Save", action: run).buttonStyle(.main).keyboardShortcut(.defaultAction).disabled(!isReady || isSaving)
            }
        }
        .padding(24).frame(width: 496)
    }

    private func run() {
        (isSaving, hasFailed) = (true, false)
        Task {
            if await save() { dismiss() } else { hasFailed = true }
            isSaving = false
        }
    }
}

/// One line of an editor.
struct FieldRow: View {
    let title: String
    let prompt: String
    @Binding var text: String
    init(_ title: String, _ prompt: String = "", text: Binding<String>) {
        self.title = title
        self.prompt = prompt
        _text = text
    }

    var body: some View {
        SettingRow(title) { TextField(title, text: $text, prompt: Text(prompt)).labelsHidden().autocorrectionDisabled().field().frame(width: 264) }
    }
}

/// Several lines of text.
private struct LongField: View {
    let title: String
    @Binding var text: String
    var height: CGFloat = 88

    var body: some View {
        TextEditor(text: $text)
            .font(.system(size: 13)).scrollContentBackground(.hidden).padding(.horizontal, 6).padding(.vertical, Theme.margin).frame(height: height)
            .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius)).accessibilityLabel(title)
    }
}

private struct LoginEditor: View {
    let old: SavedLogin?
    @Environment(Browser.self) private var browser
    @State private var site: String
    @State private var username: String
    @State private var password: String
    @State private var key: String
    @State private var note: String
    @State private var isShown = false
    @State private var scanResult: String?

    init(login: Login, old: SavedLogin?) {
        self.old = old
        _site = State(initialValue: login.host)
        _username = State(initialValue: login.username)
        _password = State(initialValue: login.password)
        _key = State(initialValue: login.codeKey ?? "")
        _note = State(initialValue: login.note ?? "")
    }

    /// Takes “example.com” as well as a whole address.
    private var host: String? {
        let text = site.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URL(string: text.contains("://") ? text : "https://\(text)")?.host(), host.contains(".") || host == "localhost" else { return nil }
        return LoginSite(host: host).host
    }

    private var login: Login {
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines), code = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return Login(host: host ?? "", username: name, password: password, note: note.isEmpty ? nil : note, codeKey: code.isEmpty ? nil : code)
    }

    private var problem: String? {
        if !site.isEmpty, host == nil { return "Enter the site's address, such as example.com." }
        let login = self.login
        if login.id != old?.id, browser.passwords.logins.contains(where: { $0.id == login.id }) { return "This account is already saved. Edit that one instead." }
        if let code = login.codeKey, OneTimeCode(code) == nil { return "That setup key isn't complete. Copy it from the site again." }
        return note.utf8.count > SecureNote.longest ? "The note is too long." : nil
    }

    var body: some View {
        EditorSheet(
            symbol: "key", color: Palette.amber, title: old == nil ? "New Password" : "Edit Password", problem: problem, isReady: host != nil && !password.isEmpty && problem == nil,
            save: { await browser.passwords.save(login, replacing: old) }
        ) {
            Section {
                FieldRow("Website", "example.com", text: $site)
                FieldRow("Username", "Name or email", text: $username)
                passwordRow
                if !password.isEmpty { StrengthLine(login: login) }
            }
            Section("One-time codes") {
                FieldRow("Setup key", "From the site's two-step settings", text: $key)
                if let code = OneTimeCode(key) { SettingRow("Code now") { LiveCode(code: code) } }
                SettingRow("QR code", scanResult ?? "Open the site's QR code in Pontil, then read it from the page") {
                    Button("Scan Page") { scan() }.buttonStyle(.standard).disabled(page == nil)
                }
            }
            Section("Note") { LongField(title: "Note", text: $note) }
        }
    }

    private var passwordRow: some View {
        SettingRow("Password") {
            HStack(spacing: 4) {
                Group {
                    if isShown { TextField("Password", text: $password).font(.system(size: 13, design: .monospaced)) } else { SecureField("Password", text: $password) }
                }
                .labelsHidden().field()
                Button(isShown ? "Hide" : "Show", systemImage: isShown ? "eye.slash" : "eye") { isShown.toggle() }.help(isShown ? "Hide" : "Show")
                Button("Make a Strong Password", systemImage: "wand.and.stars") {
                    password = PasswordCheck.strongPassword()
                    isShown = true
                }
                .help("Make a strong password")
            }
            .buttonStyle(QuietButtonStyle()).frame(width: 264)
        }
    }

    // MARK: Reading a QR code

    private var page: WKWebView? { browser.activeWindow?.currentTab?.webView }

    private func scan() {
        guard let page else { return }
        Task {
            let found = await QRReader.read(page)
            guard let link = found.first(where: { OneTimeCode($0) != nil }) else {
                scanResult = found.isEmpty ? "No QR code found on the page in front. Scroll until all of it is in view." : "That QR code isn't for one-time codes."
                return
            }
            key = link
            if username.isEmpty, let code = OneTimeCode(link) { username = code.account }
            scanResult = "Done. Enter the code above on the site to finish."
        }
    }
}

/// Reads the QR codes on the part of a page that is in view. The picture never leaves the Mac.
private enum QRReader {
    static func read(_ page: WKWebView) async -> [String] {
        await withCheckedContinuation { (continuation: CheckedContinuation<[String], Never>) in
            page.takeSnapshot(with: nil) { image, _ in
                let picture = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                continuation.resume(returning: picture.map(codes) ?? [])
            }
        }
    }

    private static func codes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        request.symbologies = [.qr]
        try? VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
        return (request.results ?? []).compactMap(\.payloadStringValue)
    }
}

/// How long a password would hold, in words and as a bar.
private struct StrengthLine: View {
    let login: Login

    var body: some View {
        let bits = PasswordCheck.strength(login.password), isWeak = PasswordCheck.isWeak(login)
        let color = isWeak ? Palette.ember : bits < 70 ? Palette.amber : Palette.green
        HStack(spacing: Theme.inset) {
            Text(isWeak ? "Easy to guess" : bits < 70 ? "Good" : "Strong").font(Theme.small).foregroundStyle(.secondary)
            Spacer(minLength: 16)
            Capsule().fill(.primary.opacity(Theme.pressed)).frame(width: 264, height: 4)
                .overlay(alignment: .leading) { Capsule().fill(color).frame(width: 264 * min(1, max(0.06, bits / 100)), height: 4) }
        }
        .animation(Theme.quick, value: bits)
    }
}

private struct CardEditor: View {
    let isNew: Bool
    private let id: String
    @Environment(Browser.self) private var browser
    @State private var label: String
    @State private var holder: String
    @State private var number: String
    @State private var expiry: String
    @State private var code: String

    init(card: Card, isNew: Bool) {
        self.isNew = isNew
        id = card.id
        _label = State(initialValue: card.label)
        _holder = State(initialValue: card.holder)
        _number = State(initialValue: Card.spaced(card.number))
        _expiry = State(initialValue: card.expiry)
        _code = State(initialValue: card.code)
    }

    private var card: Card {
        let date = Card.expiry(from: expiry)
        return Card(id: id, label: label, holder: holder, number: number, month: date?.month ?? 0, year: date?.year ?? 0, code: code.filter(\.isNumber))
    }

    private var problem: String? {
        // While someone is still typing, an unfinished number is not a mistake.
        if number.count(where: \.isNumber) >= 15, !Card.isValid(number) { return "Check the number. One of the digits doesn't fit." }
        if expiry.count > 4, Card.expiry(from: expiry) == nil { return "Write the month and the year, such as 04/28." }
        return card.isExpired() ? "This card has expired." : nil
    }

    var body: some View {
        let brand = Card.brand(of: number)
        EditorSheet(
            symbol: "creditcard", color: Palette.indigo, title: isNew ? "New Card" : "Edit Card", problem: problem, isReady: Card.isValid(number) && Card.expiry(from: expiry) != nil,
            save: { await browser.passwords.save(card) }
        ) {
            Section {
                FieldRow(brand == .other ? "Number" : brand.rawValue, "1234 5678 9012 3456", text: $number)
                FieldRow("Expires", "MM/YY", text: $expiry)
                FieldRow("Name on card", text: $holder)
                FieldRow("Nickname", "Optional, such as Groceries", text: $label)
            }
            Section {
                FieldRow("Security code", "Optional", text: $code)
            } footer: {
                Text("Pontil never saves this code by itself. It proves that you hold the card, so it's safer to leave it out and type it when you pay. If you add it, it's encrypted like the rest.")
            }
        }
        .onChange(of: number) { before, now in
            // Only tidies up what is added at the end, so the cursor never jumps away from a correction.
            if now.count > before.count, now.hasPrefix(before) { number = Card.spaced(now) }
        }
        .onChange(of: expiry) { before, now in
            if now.count > before.count, now.count == 2, now.allSatisfy(\.isNumber) { expiry = "\(now)/" }
        }
    }
}

private struct AddressForm: View {
    let isNew: Bool
    @Environment(Browser.self) private var browser
    @State private var address: Address

    init(address: Address, isNew: Bool) {
        self.isNew = isNew
        _address = State(initialValue: address)
    }

    var body: some View {
        EditorSheet(
            symbol: "house", color: Palette.teal, title: isNew ? "New Address" : "Edit Address", problem: nil, isReady: !address.isEmpty,
            save: { await browser.passwords.save(address) }
        ) {
            Section {
                FieldRow("Name", "First and last name", text: $address.name)
                FieldRow("Company", "Optional", text: $address.company)
                FieldRow("Email", text: $address.email)
                FieldRow("Phone", text: $address.phone)
            }
            Section {
                FieldRow("Street", "Street and number", text: $address.street)
                FieldRow("Apartment", "Optional", text: $address.street2)
                FieldRow("City", text: $address.city)
                FieldRow("State or region", text: $address.region)
                FieldRow("Postal code", text: $address.postalCode)
                SettingRow("Country") { Choice("Country", $address.country, [""] + Countries.codes) { $0.isEmpty ? "None" : Countries.name(of: $0) } }
            }
        }
    }
}

private struct NoteEditor: View {
    let isNew: Bool
    @Environment(Browser.self) private var browser
    @State private var note: SecureNote

    init(note: SecureNote, isNew: Bool) {
        self.isNew = isNew
        _note = State(initialValue: note)
    }

    var body: some View {
        let isTooLong = note.text.utf8.count > SecureNote.longest
        EditorSheet(
            symbol: "lock.doc", color: Palette.purple, title: isNew ? "New Note" : "Edit Note", problem: isTooLong ? "This note is too long. Split it into two." : nil,
            isReady: !isTooLong && !(note.title.isEmpty && note.text.isEmpty), save: { await browser.passwords.save(note) }
        ) {
            Section {
                FieldRow("Title", text: $note.title)
                LongField(title: "Text", text: $note.text, height: 240)
            }
        }
    }
}

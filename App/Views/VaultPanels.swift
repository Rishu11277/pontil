import PontilCore
import SwiftUI

/// Everything the vault shows on top of a page.
struct VaultOverlay: View {
    let window: WindowModel
    let tab: Tab

    var body: some View {
        if let menu = tab.vault.menu {
            GeometryReader { proxy in
                let field = place(of: menu)
                FillMenuView(vault: tab.vault, menu: menu, pageHost: tab.host)
                    .modifier(UnderField(field: field, area: proxy.size, count: menu.choices.count))
            }
            .id(menu.id).transition(.opacity)
        }
    }

    /// The field in the window's own points. Nothing if it can't be known, such as inside frames of other sites.
    private func place(of menu: FillMenu) -> CGRect? {
        guard let rect = menu.place, let view = tab.webView, let host = view.window?.contentView, host.isFlipped, view.magnification == 1 else { return nil }
        let page = view.convert(view.bounds, to: host), inset = view.obscuredContentInsets, zoom = view.pageZoom
        let field = CGRect(x: page.minX + inset.left + rect.minX * zoom, y: page.minY + inset.top + rect.minY * zoom, width: rect.width * zoom, height: rect.height * zoom)
        let visible = CGRect(x: page.minX + inset.left, y: page.minY + inset.top, width: page.width - inset.left - inset.right, height: page.height - inset.top - inset.bottom)
        return visible.intersects(field) ? field : nil
    }
}

/// Puts the menu right below its field, or above it where there is no room, or in the corner if the field's place is unknown.
private struct UnderField: ViewModifier {
    let field: CGRect?
    let area: CGSize
    let count: Int

    func body(content: Content) -> some View {
        if let field {
            let width = min(max(field.width, 280), 360)
            let x = min(max(field.minX, 8), max(8, area.width - width - 8))
            let height = CGFloat(min(count, 5)) * 48 + 56, isAbove = field.maxY + height + 8 > area.height && field.minY > height
            content.frame(width: width)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isAbove ? .bottomLeading : .topLeading)
                .padding(isAbove ? .bottom : .top, isAbove ? area.height - field.minY + 6 : field.maxY + 6).padding(.leading, x)
        } else {
            content.frame(width: 320).padding(24).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
    }
}

private struct FillMenuView: View {
    let vault: PageVault
    let menu: FillMenu
    let pageHost: String

    var body: some View {
        VStack(spacing: 4) {
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(menu.choices.enumerated()), id: \.element.id) { index, choice in
                        Button { vault.choose(choice) } label: { FillRow(choice: choice) }
                            .buttonStyle(RowButtonStyle(rest: vault.highlighted == index ? Theme.pressed : Theme.rest))
                    }
                }
            }
            .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 5 * 48).fixedSize(horizontal: false, vertical: true)
            HStack {
                // A form can sit in a frame of another site. Then it has to be clear who gets the data.
                Text(menu.site.host == LoginSite(host: pageHost).host ? "Pontil" : "For \(menu.site.host)").lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Manage…") {
                    vault.closeMenu()
                    SettingsWindow.show(.passwords)
                }
                .buttonStyle(.plain)
            }
            .font(Theme.small).foregroundStyle(.secondary).padding(.horizontal, Theme.inset).frame(height: 24)
        }
        .padding(8).floating()
        .onPointer { vault.isPointerOverMenu = $0 }
        .accessibilityElement(children: .contain).accessibilityLabel("Fill in from Pontil")
    }
}

private struct FillRow: View {
    let choice: FillMenu.Choice

    var body: some View {
        let look = self.look
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: look.symbol, color: look.color)
            VStack(alignment: .leading, spacing: 1) {
                Text(look.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(look.detail).font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8).frame(height: 44)
    }

    private struct Look {
        var symbol: String
        var color: Color
        var title: String
        var detail: String
    }

    private var look: Look {
        switch choice {
        case .login(let item): Look(symbol: "key.fill", color: Palette.amber, title: item.title, detail: "Password for \(item.host)")
        case .passkey(let item): Look(symbol: "person.badge.key.fill", color: Palette.indigo, title: item.title, detail: "Passkey for \(item.site)")
        case .strongPassword(let password): Look(symbol: "wand.and.sparkles", color: Palette.green, title: password, detail: "Use and save this strong password")
        case .code(let item): Look(symbol: "number", color: Palette.teal, title: "Fill in code", detail: item.title)
        case .card(let item): Look(symbol: "creditcard.fill", color: item.isExpired ? Palette.gray : Palette.blue, title: item.title, detail: item.isExpired ? "•••• \(item.ending), expired \(item.expiry)" : "•••• \(item.ending), until \(item.expiry)")
        case .address(let item): Look(symbol: "house.fill", color: Palette.rose, title: item.title, detail: item.summary.isEmpty ? item.email : item.summary)
        }
    }
}

/// Asks whether to keep what was just typed.
struct LoginOfferView: View {
    let tab: Tab
    let offer: LoginOffer
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch offer.kind {
            case .save(let login, let isUpdate):
                PanelTitle(symbol: "key.fill", color: Palette.amber, text: isUpdate ? "Update the password for \(login.site.host)?" : "Save the password for \(login.site.host)?")
                if !login.username.isEmpty { Text(login.username).foregroundStyle(.secondary).lineLimit(1) }
                HStack {
                    Button(isUpdate ? "Update" : "Save") { finish("Password saved") { await browser.passwords.save(login) } }.buttonStyle(.main)
                    Button("Not Now") { tab.vault.closeOffer() }.buttonStyle(.standard)
                    if !isUpdate {
                        Spacer()
                        Button("Never") {
                            browser.passwords.neverSave(for: login.site)
                            tab.vault.closeOffer()
                        }
                        .buttonStyle(.standard)
                    }
                }
            case .saveCard(let card):
                PanelTitle(symbol: "creditcard.fill", color: Palette.blue, text: "Save this card?")
                Text("\(card.title), until \(card.expiry). Pontil doesn't keep the security code.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("Save") { finish("Card saved") { await browser.passwords.save(card) } }.buttonStyle(.main)
                    Button("Not Now") { tab.vault.closeOffer() }.buttonStyle(.standard)
                }
            }
        }
        .padding(16).frame(width: 336, alignment: .leading).floating()
    }

    private func finish(_ text: String, _ save: @escaping () async -> Bool) {
        Task {
            let isSaved = await save()
            tab.vault.closeOffer()
            tab.window?.show(.init(symbol: isSaved ? "checkmark" : "exclamationmark.triangle", text: isSaved ? text : "It could not be saved"))
        }
    }
}

/// A page asks for a passkey.
struct PasskeyCard: View {
    let vault: PageVault
    let request: PasskeyRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch request.kind {
            case .create(let creation):
                PanelTitle(symbol: "person.badge.key.fill", color: Palette.indigo, text: "Create a passkey for \(request.site)?")
                if let name = [creation.username, creation.displayName].compactMap(\.self).first(where: { !$0.isEmpty }) { Text(name).fontWeight(.medium).lineLimit(1) }
                detail("Next time you sign in with Touch ID instead of a password. The passkey stays in Pontil, encrypted.")
                HStack {
                    Button("Create Passkey") { vault.createPasskey() }.buttonStyle(.main)
                    Button("Cancel") { vault.dismissPasskey() }.buttonStyle(.standard)
                }
            case .get(_, let keys) where keys.isEmpty:
                PanelTitle(symbol: "person.badge.key.fill", color: Palette.gray, text: "No passkey for \(request.site)")
                detail("Pontil has none for this account. Passkeys in iCloud Keychain or on your phone can't be used here, so sign in another way, then add a passkey in the site's settings.")
                Button("OK") { vault.dismissPasskey() }.buttonStyle(.standard)
            case .get(_, let keys):
                PanelTitle(symbol: "person.badge.key.fill", color: Palette.indigo, text: "Sign in to \(request.site)")
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(keys) { key in
                            Button { vault.usePasskey(key) } label: { FillRow(choice: .passkey(key)) }.buttonStyle(RowButtonStyle(rest: Theme.rest))
                        }
                    }
                }
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 5 * 48).fixedSize(horizontal: false, vertical: true)
                Button("Cancel") { vault.dismissPasskey() }.buttonStyle(.standard)
            case .known:
                PanelTitle(symbol: "person.badge.key.fill", color: Palette.indigo, text: "You already have a passkey for \(request.site)")
                detail("Use it the next time you sign in.")
                Button("OK") { vault.dismissPasskey() }.buttonStyle(.standard)
            }
        }
        .padding(16).frame(width: 336, alignment: .leading).floating()
    }

    private func detail(_ text: String) -> some View { Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct PanelTitle: View {
    let symbol: String
    let color: Color
    let text: String

    var body: some View {
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: symbol, color: color)
            Text(text).font(Theme.heading).lineLimit(3).fixedSize(horizontal: false, vertical: true)
        }
    }
}

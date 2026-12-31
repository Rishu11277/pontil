import PontilCore
import SwiftUI
import WebKit

struct FindBar: View {
    let window: WindowModel
    @FocusState private var isFocused: Bool

    var body: some View {
        let state = window.find ?? .init()
        HStack(spacing: 0) {
            Image(systemName: "magnifyingglass").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon).padding(.trailing, Theme.inset)
            TextField("Find on page", text: Binding(get: { state.text }, set: { window.find?.text = $0; window.findNext() }))
                .textFieldStyle(.plain).focused($isFocused).frame(width: 190)
                .onSubmit { window.findNext(backwards: NSEvent.modifierFlags.contains(.shift)); isFocused = true }
                .onExitCommand { window.hideFind() }
            if !state.text.isEmpty, !state.found { Text("Not found").foregroundStyle(.secondary).padding(.trailing, 8) }
            Button("Previous", systemImage: "chevron.up") { window.findNext(backwards: true) }.disabled(state.text.isEmpty)
            Button("Next", systemImage: "chevron.down") { window.findNext() }.disabled(state.text.isEmpty)
            Button("Done", systemImage: "xmark") { window.hideFind() }
        }
        .buttonStyle(QuietButtonStyle())
        .padding(.leading, 16).padding(.trailing, Theme.inset).frame(height: 48)
        .floating()
        .onAppear { isFocused = true }
    }
}

/// Zoom, sharing and extensions for the page in front.
struct PageControls: View {
    let window: WindowModel
    @Bindable var tab: Tab
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: Theme.inset) {
                SiteIcon(image: tab.icon, title: tab.host, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(tab.host).font(Theme.heading).lineLimit(1)
                    Text(connection).font(Theme.small).foregroundStyle(.secondary)
                }
            }
            AmountRow(title: "Zoom", amount: Double(tab.zoom).formatted(.percent.precision(.fractionLength(0)))) { tab.zoomOut() } more: { tab.zoomIn() }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.margin), count: 4), spacing: Theme.margin) {
                action(tab.isBookmarked ? "Saved" : "Bookmark", tab.isBookmarked ? "bookmark.fill" : "bookmark") { window.toggleBookmark() }
                action("Copy Link", "link") { window.copyLink() }
                action("Share", "square.and.arrow.up") { window.share() }
                action("Reader", "text.page") { tab.toggleReader() }
                action("Pop Out", "pip.enter") { tab.togglePictureInPicture() }
                action("Ask", "sparkles") { if !window.isAssistantVisible { window.toggleAssistant() } }
                action("PDF", "arrow.down.doc") { tab.exportPDF() }
                action("Print", "printer") { tab.printPage() }
            }
        }
        .padding(16).frame(width: 320).tint(window.tint)
    }

    private var connection: String {
        guard tab.url?.isWeb == true else { return "Not a website" }
        if tab.failure != nil { return "This page didn't load" }
        if tab.isLocal { return "On this Mac or your network" }
        return tab.isExposed ? "Not encrypted. Don't enter passwords here." : "Encrypted connection"
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            // Let the popover close first, so sheets and the share menu have a window to attach to.
            Task { run() }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(Theme.symbol).frame(height: Theme.icon)
                Text(title).font(Theme.small).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 56)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest))
    }
}

/// The extensions the person pinned, always in reach.
struct ExtensionBar: View {
    let window: WindowModel
    var isLine = false
    @Environment(Browser.self) private var browser

    var body: some View {
        let buttons = window.isPrivate ? [] : browser.extensions.buttons.filter { browser.settings.pinnedExtensions.contains($0.id) }
        if !buttons.isEmpty {
            Group {
                if isLine {
                    HStack(spacing: 4) { ForEach(buttons) { ExtensionButton(window: window, item: $0) } }
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 28, maximum: 28), spacing: 4)], alignment: .leading, spacing: 4) {
                        ForEach(buttons) { ExtensionButton(window: window, item: $0) }
                    }
                    .padding(.horizontal, 4)
                }
            }
            .accessibilityElement(children: .contain).accessibilityLabel("Pinned extensions")
        }
    }
}

/// An extension's icon, with the little label it can put on it.
private struct ExtensionIcon: View {
    let item: ExtensionManager.Installed
    let tab: Tab?

    var body: some View {
        let action = item.context.action(for: tab), badge = action?.badgeText ?? "", size = CGSize(width: 18, height: 18)
        Image(nsImage: action?.icon(for: size) ?? item.context.webExtension.icon(for: size) ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)!)
            .resizable().aspectRatio(contentMode: .fit).frame(width: 18, height: 18)
            .overlay(alignment: .bottomTrailing) {
                if !badge.isEmpty {
                    Text(badge).font(.system(size: 8, weight: .bold)).lineLimit(1).fixedSize().padding(.horizontal, 3).frame(height: 11)
                        .background(Palette.gray, in: .capsule).foregroundStyle(.white).offset(x: 6, y: 4)
                }
            }
    }
}

private struct ExtensionButton: View {
    let window: WindowModel
    let item: ExtensionManager.Installed
    @Environment(Browser.self) private var browser
    @State private var anchor: NSView?

    var body: some View {
        let tab = window.currentTab
        Button { browser.extensions.perform(item, in: tab, from: anchor) } label: { ExtensionIcon(item: item, tab: tab) }
            .buttonStyle(QuietButtonStyle()).disabled(item.context.action(for: tab)?.isEnabled == false)
            .background(AnchorReader { anchor = $0 }).help(item.name).accessibilityLabel(item.name)
            .contextMenu { ExtensionMenu(item: item) }
    }
}

private struct ExtensionMenu: View {
    let item: ExtensionManager.Installed
    @Environment(Browser.self) private var browser

    var body: some View {
        let isPinned = browser.settings.pinnedExtensions.contains(item.id)
        Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.slash" : "pin") {
            if isPinned { browser.settings.pinnedExtensions.remove(item.id) } else { browser.settings.pinnedExtensions.insert(item.id) }
        }
        if item.context.optionsPageURL != nil { Button("Options", systemImage: "gearshape") { browser.extensions.openOptions(for: item) } }
        Divider()
        Button("Remove from Pontil", systemImage: "trash") { browser.extensions.remove(item) }
    }
}

/// What the puzzle piece opens: every extension, and where to get more.
struct ExtensionPanel: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let items = browser.extensions.buttons
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: "puzzlepiece.extension.fill", color: Palette.purple)
                Text(items.isEmpty ? "No extensions yet" : "Extensions").font(Theme.heading)
                Spacer()
                if !items.isEmpty { Button("Manage", systemImage: "gearshape") { leave { SettingsWindow.show(.extensions) } }.buttonStyle(QuietButtonStyle()).help("Manage extensions") }
            }
            if !items.isEmpty {
                ScrollView {
                    VStack(spacing: 4) { ForEach(items) { row($0) } }
                }
                .scrollIndicators(.never).frame(maxHeight: 320).fixedSize(horizontal: false, vertical: true)
            }
            VStack(spacing: 4) {
                store("Chrome Web Store", ChromeStore.page)
                store("Firefox Add-ons", FirefoxStore.page)
                Button { leave { SettingsWindow.show(.extensions) } } label: { label("safari", "Safari extensions") }.buttonStyle(RowButtonStyle(rest: Theme.rest))
            }
        }
        .padding(16).frame(width: 300).tint(window.tint)
    }

    private func row(_ item: ExtensionManager.Installed) -> some View {
        let tab = window.currentTab, isPinned = browser.settings.pinnedExtensions.contains(item.id)
        return HStack(spacing: 0) {
            Button { leave { browser.extensions.perform(item, in: tab, from: window.extensionAnchor) } } label: {
                HStack(spacing: Theme.inset) {
                    ExtensionIcon(item: item, tab: tab)
                    Text(item.name).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.leading, Theme.inset).frame(height: Theme.control).contentShape(.rect)
            }
            .buttonStyle(.plain).disabled(item.context.action(for: tab)?.isEnabled == false)
            Button(isPinned ? "Unpin" : "Pin", systemImage: isPinned ? "pin.fill" : "pin") {
                if isPinned { browser.settings.pinnedExtensions.remove(item.id) } else { browser.settings.pinnedExtensions.insert(item.id) }
            }
            .buttonStyle(QuietButtonStyle(size: 24, isActive: isPinned)).padding(.trailing, 4).help(isPinned ? "Take it out of view" : "Keep it in view")
        }
        .rowBackground(isChosen: false, rest: Theme.rest)
        .contextMenu { ExtensionMenu(item: item) }
    }

    private func store(_ name: String, _ page: URL) -> some View {
        Button { leave { (browser.regularWindow ?? window).open(page, in: .newTab) } } label: { label("plus", name) }.buttonStyle(RowButtonStyle(rest: Theme.rest))
    }

    private func label(_ symbol: String, _ title: String) -> some View {
        HStack(spacing: Theme.inset) {
            Image(systemName: symbol).font(Theme.symbol).foregroundStyle(.secondary).frame(width: 18)
            Text(title)
            Spacer()
        }
        .padding(.horizontal, Theme.inset).frame(height: Theme.control)
    }

    /// Lets this panel close before the next thing opens in its place.
    private func leave(_ next: @escaping () -> Void) {
        dismiss()
        window.openPanel = nil
        Task {
            try? await Task.sleep(for: .milliseconds(250))
            next()
        }
    }
}

/// What the ad blocker did on this page, and its switch for this site.
struct ShieldPanel: View {
    let window: WindowModel
    let tab: Tab
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let isOn = tab.isBlockingAllowed && browser.settings.blocksAds, count = tab.blockedCount
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: isOn ? "shield" : "shield.slash", color: isOn ? Palette.green : Palette.gray, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title(isOn, count)).font(Theme.heading).contentTransition(.numericText())
                    Text(browser.settings.blocksAds ? tab.host : "Ad blocking is off in Settings").font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("Block ads and trackers on \(tab.host)", isOn: Binding(get: { isOn }, set: { _ in tab.toggleBlockingForSite() }))
                    .labelsHidden().toggleStyle(.switch).disabled(!browser.settings.blocksAds)
            }
            if isOn, count > 0 {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(tab.blocked.sorted { ($1.value, $0.key) < ($0.value, $1.key) }, id: \.key) { server, times in
                            HStack {
                                Text(server).lineLimit(1).truncationMode(.head)
                                Spacer()
                                Text(times.formatted()).monospacedDigit().foregroundStyle(.secondary)
                            }
                            .font(Theme.small).padding(.horizontal, Theme.inset).frame(height: 26)
                        }
                    }
                    .padding(.vertical, 5)
                }
                // Half a row at the end shows that there is more.
                .scrollIndicators(.never).scrollBounceBehavior(.basedOnSize).frame(maxHeight: 178).fixedSize(horizontal: false, vertical: true)
                .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
            }
            VStack(spacing: 4) {
                if isOn { row("eye.slash", "Hide something on this page") { tab.startPicking() } }
                let hidden = tab.ownRulesHere.count
                if isOn, hidden > 0 { row("eye", hidden == 1 ? "Show what you hid here" : "Show the \(hidden) things you hid here") { tab.showHiddenAgain() } }
                row("gearshape", "Block lists and rules") { SettingsWindow.show(.blocking) }
            }
        }
        .padding(16).frame(width: 320).tint(window.tint)
        .animation(Theme.quick, value: count)
    }

    private func title(_ isOn: Bool, _ count: Int) -> String {
        if !isOn { return "Blocking is off here" }
        return count == 0 ? "Nothing to block here" : "\(count.formatted()) blocked on this page"
    }

    private func row(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            Task { action() }
        } label: {
            HStack(spacing: Theme.inset) {
                Image(systemName: symbol).font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
                Text(title)
                Spacer()
            }
            .padding(.horizontal, Theme.inset).frame(height: Theme.control)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest))
    }
}

/// Shown while the person points at something to hide.
struct PickerBar: View {
    let tab: Tab
    let picking: Tab.Picking

    var body: some View {
        HStack(spacing: 12) {
            if picking.selector == nil {
                Image(systemName: "eye.slash").font(Theme.symbol).foregroundStyle(.secondary)
                Text("Click what you want to hide").fontWeight(.medium)
                Button("Cancel") { tab.stopPicking() }.buttonStyle(.standard)
            } else {
                HStack(spacing: 2) {
                    Button("Smaller", systemImage: "minus") { tab.pickSize(-1) }.disabled(picking.isSmallest).help("Choose a smaller part")
                    Text("Size").fontWeight(.medium).frame(minWidth: 36)
                    Button("Bigger", systemImage: "plus") { tab.pickSize(1) }.disabled(picking.isLargest).help("Choose a bigger part")
                }
                .buttonStyle(QuietButtonStyle()).padding(2).background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                if picking.count > 1 {
                    Segments("How much to hide", Binding(get: { picking.coversAll }, set: { tab.pickAll($0) }), [false: "Only this", true: "All \(picking.count) like it"])
                }
                Button("Cancel") { tab.stopPicking() }.buttonStyle(.standard)
                Button("Hide") { tab.hidePicked() }.buttonStyle(.main)
            }
        }
        .padding(.leading, picking.selector == nil ? 16 : 8).padding(.trailing, 8).frame(height: 48)
        .floating()
        .accessibilityElement(children: .contain).accessibilityLabel("Hide something on this page")
    }
}

/// Offers to fill, create or save a password. Nothing happens without a click.
/// Shown on a page of an extension store when its own button can't be used.
struct StoreOffer: View {
    let window: WindowModel
    let item: StoreItem
    @Environment(Browser.self) private var browser

    var body: some View {
        let isAdded = browser.extensions.installed(from: item) != nil, isArriving = browser.extensions.arriving.contains(item)
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: "puzzlepiece.extension.fill", color: Palette.purple)
            Text(isAdded ? "Added to Pontil" : "Use this in Pontil").font(Theme.heading)
            Spacer(minLength: 8)
            if isArriving {
                ProgressView().controlSize(.small)
            } else if isAdded {
                Button("Manage") { SettingsWindow.show(.extensions) }.buttonStyle(.standard)
            } else {
                Button("Add to Pontil") { window.addFromStore(item) }.buttonStyle(.main)
            }
        }
        .padding(16).frame(width: 320).floating()
    }
}

struct LoginOfferView: View {
    let tab: Tab
    let offer: LoginOffer
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch offer.kind {
            case .fill(let logins):
                header("key.fill", "Sign in to \(offer.site.host)")
                ForEach(logins.prefix(4)) { login in
                    Button { fill(login) } label: {
                        HStack(spacing: Theme.inset) {
                            Image(systemName: "person").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
                            Text(login.username.isEmpty ? login.host : login.username).lineLimit(1)
                            Spacer()
                            Image(systemName: "touchid").font(Theme.symbol).foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, Theme.inset).frame(height: Theme.control)
                    }
                    .buttonStyle(RowButtonStyle(rest: Theme.rest))
                }
            case .suggest(let password):
                header("key.fill", "Use a strong password?")
                Text(password).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Use Password") { use(password) }.buttonStyle(.main)
                    Button("Not Now") { tab.offeredLogin = nil }.buttonStyle(.standard)
                }
            case .save(let login, let isUpdate):
                header("key.fill", isUpdate ? "Update the password for \(login.site.host)?" : "Save the password for \(login.site.host)?")
                if !login.username.isEmpty { Text(login.username).foregroundStyle(.secondary).lineLimit(1) }
                HStack {
                    Button(isUpdate ? "Update" : "Save") { save(login) }.buttonStyle(.main)
                    Button("Not Now") { tab.offeredLogin = nil }.buttonStyle(.standard)
                    if !isUpdate {
                        Spacer()
                        Button("Never") {
                            browser.passwords.neverSave(for: login.site)
                            tab.offeredLogin = nil
                        }
                        .buttonStyle(.standard)
                    }
                }
            }
        }
        .padding(16).frame(width: 320, alignment: .leading)
        .floating()
    }

    private func header(_ symbol: String, _ text: String) -> some View {
        HStack(spacing: Theme.inset) {
            ColorTile(symbol: symbol, color: Palette.amber)
            Text(text).font(Theme.heading).lineLimit(2)
        }
    }

    private func fill(_ login: SavedLogin) {
        Task {
            if let password = await browser.passwords.reveal(login, reason: "fill in your password for \(login.host)") {
                _ = await tab.fill(login.username, password, in: offer.frame)
            }
            tab.offeredLogin = nil
        }
    }

    private func use(_ password: String) {
        Task {
            _ = await tab.fill("", password, in: offer.frame)
            tab.offeredLogin = nil
        }
    }

    private func save(_ login: PendingLogin) {
        Task {
            let saved = await browser.passwords.save(login)
            tab.offeredLogin = nil
            tab.window?.show(.init(symbol: saved ? "checkmark" : "exclamationmark.triangle", text: saved ? "Password saved" : "The password could not be saved"))
        }
    }
}

/// Questions about the page, answered on this Mac.
struct AssistantPanel: View {
    static let width: CGFloat = 320
    let window: WindowModel
    let tab: Tab?
    @State private var text = ""
    @State private var position = ScrollPosition(edge: .bottom)
    @FocusState private var isFocused: Bool

    private static let ideas = [
        "Explain how rainbows form", "What's in the news today?", "Ask my team on Teams when they're free, wait for their replies, then email everyone a summary",
    ]

    var body: some View {
        let assistant = window.assistant, isBusy = assistant.isAnswering && assistant.question == nil
        VStack(spacing: 12) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: "sparkles", color: Palette.indigo)
                Text("Assistant").font(Theme.heading)
                Spacer()
                HStack(spacing: 0) {
                    if !assistant.messages.isEmpty { Button("Start Over", systemImage: "arrow.counterclockwise") { assistant.reset() }.help("Start over") }
                    Button("Close", systemImage: "xmark") { window.toggleAssistant() }.help("Close")
                }
                .buttonStyle(QuietButtonStyle())
            }
            if let reason = Assistant.unavailableReason {
                Notice(symbol: "sparkles", title: "Not available", text: reason)
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if assistant.messages.isEmpty { welcome }
                        ForEach(assistant.messages) { message in bubble(message) }
                        if let approval = assistant.approval {
                            ApprovalCard(approval: approval) { assistant.decide($0) }.id(approval.id)
                        } else if isBusy, assistant.messages.last?.role != .model || assistant.messages.last?.text.isEmpty == true {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollPosition($position).scrollIndicators(.never)
                // The newest words, and above all a question with its buttons, are never cut off.
                .onChange(of: assistant.messages) { position.scrollTo(edge: .bottom) }
                .onChange(of: assistant.approval?.id) { position.scrollTo(edge: .bottom) }
                HStack(spacing: Theme.margin) {
                    if !isBusy {
                        TextField(assistant.question == nil ? "Ask, or say what to do" : "Your answer", text: $text).focused($isFocused).field().onSubmit(send)
                    }
                    if assistant.isAnswering { Button("Stop", systemImage: "stop.fill") { assistant.stop() }.buttonStyle(.wideStandard).fixedSize(horizontal: !isBusy, vertical: false) }
                }
            }
        }
        .padding(16).frame(width: Self.width).frame(maxHeight: .infinity)
        .floating()
        .environment(\.openURL, OpenURLAction { url in
            window.open(url, in: .newTab)
            return .handled
        })
        .onAppear { isFocused = true }
        .onChange(of: isBusy) { _, isBusy in if !isBusy { isFocused = true } }
    }

    private func send() {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        text = ""
        isFocused = true
        window.assistant.take(words, in: window)
    }

    @ViewBuilder private var welcome: some View {
        Text("Ask me anything. When it takes a website or one of your accounts, I use the browser for you. I run on your Mac with Apple Intelligence, and I ask before I send, buy, change or delete anything.")
            .foregroundStyle(.secondary)
        VStack(spacing: 4) {
            if tab?.url?.isWeb == true { idea("Summarize this page") }
            ForEach(Self.ideas, id: \.self) { idea($0) }
        }
    }

    private func idea(_ words: String) -> some View {
        Button { window.assistant.take(words, in: window) } label: {
            Text(words).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, Theme.inset).padding(.vertical, 8)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest))
    }

    @ViewBuilder private func bubble(_ message: Assistant.Message) -> some View {
        switch message.role {
        case .person:
            Text(message.text).padding(.horizontal, 12).padding(.vertical, 8).background(.tint.opacity(0.14), in: .rect(cornerRadius: Theme.controlRadius))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .model:
            let text = (try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.text)
            VStack(alignment: .leading, spacing: 8) {
                Text(text).textSelection(.enabled).lineSpacing(3)
                ForEach(message.sources, id: \.self) { source in
                    Button { window.open(source.url, in: .newTab) } label: {
                        HStack(spacing: Theme.inset) {
                            AddressIcon(url: URL(string: "https://\(source.site)") ?? source.url)
                            Text(source.site).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, Theme.inset).frame(height: Theme.control)
                    }
                    .buttonStyle(RowButtonStyle(rest: Theme.rest)).help(source.site)
                }
                if let request = message.unchecked, message.id == window.assistant.messages.last?.id, !window.assistant.isAnswering {
                    Button("Look It Up", systemImage: "magnifyingglass") { window.assistant.lookUp(request, in: window) }.buttonStyle(.standard)
                        .help("This answer comes from Apple's model alone. Check it on the web.")
                }
            }
        case .step:
            HStack(alignment: .firstTextBaseline, spacing: Theme.inset) {
                Image(systemName: message.symbol).font(Theme.small).frame(width: Theme.icon)
                Text(message.text)
            }
            .foregroundStyle(.secondary)
        case .note: Text(message.text).foregroundStyle(.secondary)
        }
    }
}

/// What the assistant may not do without the person. Pontil writes this from what the page really has, not from what the model says.
private struct ApprovalCard: View {
    let approval: Assistant.Approval
    let decide: (Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: Theme.inset) {
                ColorTile(symbol: "hand.raised.fill", color: Palette.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text(approval.question).font(Theme.heading)
                    ScrollView { Text(approval.detail).foregroundStyle(.secondary).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                        .frame(maxHeight: 280).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                Button(approval.yes) { decide(true) }.buttonStyle(.main)
                Button(approval.no) { decide(false) }.buttonStyle(.standard)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading).card()
    }
}

/// An article without the clutter, set in the person's chosen type.
struct ReaderView: View {
    let tab: Tab
    let article: ReaderArticle
    let insets: EdgeInsets
    @Environment(Browser.self) private var browser
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ReaderHost(html: html, article: article, insets: insets) { [weak tab] url in tab?.load(url) }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 0) {
                    Button("Smaller Text", systemImage: "textformat.size.smaller") { browser.settings.readerSize = max(14, browser.settings.readerSize - 1) }
                    Button("Larger Text", systemImage: "textformat.size.larger") { browser.settings.readerSize = min(32, browser.settings.readerSize + 1) }
                    Menu {
                        Picker("Font", selection: Bindable(browser).settings.readerFont) { ForEach(SharedSettings.ReaderFont.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Page", selection: Bindable(browser).settings.readerPaper) { ForEach(SharedSettings.ReaderPaper.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Width", selection: Bindable(browser).settings.readerWidth) { ForEach(SharedSettings.ReaderWidth.allCases, id: \.self) { Text($0.name).tag($0) } }
                    } label: { Image(systemName: "textformat") }
                    .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().accessibilityLabel("Reader style")
                    Button("Close Reader", systemImage: "xmark") { tab.toggleReader() }
                }
                .buttonStyle(QuietButtonStyle()).padding(.horizontal, Theme.inset).frame(height: 48).floating()
                .padding(16).padding(insets)
            }
    }

    private var html: String {
        let settings = browser.settings
        let font = switch settings.readerFont {
        case .serif: "ui-serif, 'New York', Georgia, serif"
        case .sans: "-apple-system, sans-serif"
        case .rounded: "ui-rounded, -apple-system, sans-serif"
        case .mono: "ui-monospace, Menlo, monospace"
        }
        let width = switch settings.readerWidth {
        case .narrow: 32
        case .regular: 38
        case .wide: 50
        }
        let (paper, ink, soft) = switch settings.readerPaper {
        case .automatic: scheme == .dark ? ("#1c1c1e", "#e6e6e8", "#98989f") : ("#fdfdfc", "#1d1d1f", "#6e6e73")
        case .white: ("#ffffff", "#1d1d1f", "#6e6e73")
        case .sepia: ("#f6efe0", "#3d3327", "#8a7a63")
        case .black: ("#000000", "#d6d6d8", "#8e8e93")
        }
        func escape(_ text: String) -> String {
            text.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;").replacing("\"", with: "&quot;")
        }
        let details = [article.byline, article.site, "\(article.minutes) min read"].filter { !$0.isEmpty }.map(escape).joined(separator: " · ")
        // Scripts are off in this view, and this policy also stops the page from loading anything but pictures and media.
        return """
            <!doctype html><html lang="\(escape(article.language))" dir="\(article.direction == "rtl" ? "rtl" : "auto")"><head><meta charset="utf-8">
            <meta http-equiv="Content-Security-Policy" content="default-src 'none'; img-src https: http: data:; media-src https: http:; style-src 'unsafe-inline'">
            <base href="\(escape(article.url.absoluteString))"><title>\(escape(article.title))</title><style>
            :root { color-scheme: \(paper == "#1c1c1e" || paper == "#000000" ? "dark" : "light"); }
            body { background: \(paper); color: \(ink); font: \(settings.readerSize)px/1.65 \(font); margin: 0; padding: 72px 32px 120px; -webkit-font-smoothing: antialiased; text-wrap: pretty; }
            main { max-width: \(width)em; margin: 0 auto; overflow-wrap: break-word; }
            h1 { font-size: 1.9em; line-height: 1.2; letter-spacing: -0.015em; text-wrap: balance; margin: 0 0 .4em; }
            h2, h3, h4 { line-height: 1.3; margin: 1.8em 0 .5em; } .details { color: \(soft); font: .78em/1.5 -apple-system, sans-serif; margin-bottom: 2.4em; }
            a { color: inherit; text-decoration-color: \(soft); text-underline-offset: .18em; } img, video, svg { max-width: 100%; height: auto; border-radius: 12px; }
            figure { margin: 1.8em 0; } figcaption { color: \(soft); font-size: .8em; margin-top: .5em; }
            blockquote { margin: 1.4em 0; padding-inline-start: 1.1em; border-inline-start: 3px solid \(soft); color: \(soft); }
            pre, code { font-family: ui-monospace, Menlo, monospace; font-size: .86em; } pre { overflow-x: auto; padding: 1em; border-radius: 12px; background: color-mix(in srgb, \(ink) 7%, transparent); }
            table { border-collapse: collapse; display: block; overflow-x: auto; } td, th { border: 1px solid color-mix(in srgb, \(ink) 18%, transparent); padding: .4em .7em; }
            </style></head><body><main><h1>\(escape(article.title))</h1><div class="details">\(details)</div>\(article.content)</main></body></html>
            """
    }
}

private struct ReaderHost: NSViewRepresentable {
    let html: String
    let article: ReaderArticle
    let insets: EdgeInsets
    let open: (URL) -> Void

    final class Coordinator: NSObject, WKNavigationDelegate {
        var open: (URL) -> Void = { _ in }
        var shown = ""
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard action.navigationType == .linkActivated, let url = action.request.url else { return .allow }
            // Footnotes stay inside the article. Everything else leaves the reader.
            if url.fragment() != nil, url.absoluteString.split(separator: "#").first == webView.url?.absoluteString.split(separator: "#").first { return .allow }
            if url.isWeb { open(url) }
            return .cancel
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        configuration.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.underPageBackgroundColor = .clear
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        context.coordinator.open = open
        view.obscuredContentInsets = NSEdgeInsets(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing)
        guard context.coordinator.shown != html else { return }
        context.coordinator.shown = html
        view.loadHTMLString(html, baseURL: article.url)
    }
}

extension SharedSettings.ReaderFont {
    var name: String {
        switch self {
        case .serif: "New York"
        case .sans: "San Francisco"
        case .rounded: "SF Rounded"
        case .mono: "SF Mono"
        }
    }
}
extension SharedSettings.ReaderPaper { var name: String { self == .automatic ? "Match Appearance" : rawValue.capitalized } }
extension SharedSettings.ReaderWidth { var name: String { rawValue.capitalized } }

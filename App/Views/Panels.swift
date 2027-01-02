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
            if let result = state.result { Text(result).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).fixedSize().padding(.horizontal, 8) }
            Button("Previous", systemImage: "chevron.up") { window.findNext(backwards: true) }.disabled(state.text.isEmpty).help(Command.findPrevious.hint("Previous match"))
            Button("Next", systemImage: "chevron.down") { window.findNext() }.disabled(state.text.isEmpty).help(Command.findNext.hint("Next match"))
            Button("Close", systemImage: "xmark") { window.hideFind() }.help("Close (⎋)")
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
            if !tab.isPrivate, tab.url?.isWeb == true { SiteControls(tab: tab) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Theme.margin), count: 4), spacing: Theme.margin) {
                let isMarked = tab.isBookmarked, isSaved = browser.savedPage(tab.url) != nil, isTranslated = tab.translation?.isOn == true
                action("Bookmark", isMarked ? "bookmark.fill" : "bookmark", isOn: isMarked, Command.bookmark.hint(isMarked ? "Remove this bookmark" : "Bookmark this page")) { window.toggleBookmark() }
                action("Read Later", isSaved ? "book.fill" : "book", isOn: isSaved, Command.saveForLater.hint(isSaved ? "Remove from the reading list" : "Keep this page on the reading list, even offline")) { tab.toggleSaved() }
                action("Copy Link", "link", Command.copyLink.hint("Copy this page's address")) { window.copyLink() }
                action("Share", "square.and.arrow.up", "Send this page to someone or to another app") { window.share() }
                action("Reader", "text.page", isOn: tab.reader != nil, Command.reader.hint(tab.reader == nil ? "Show just the article" : "Go back to the page")) { tab.toggleReader() }
                action("Translate", "character.bubble", isOn: isTranslated, Command.translate.hint(isTranslated ? "Show the original" : "Translate this page")) { tab.translate() }
                action("Float Video", "pip.enter", Command.pictureInPicture.hint("Watch this page's video in a small window above everything")) { tab.togglePictureInPicture() }
                action("Assistant", "sparkles", isOn: window.isAssistantVisible, Command.assistant.hint("Ask about this page")) { if !window.isAssistantVisible { window.toggleAssistant() } }
                action("Screenshot", "camera.viewfinder", Command.screenshot.hint("Take a picture of a part or all of this page")) { tab.startCapturing() }
                action("Save PDF", "arrow.down.doc", Command.savePDF.hint("Save this page as a PDF file")) { tab.exportPDF() }
                action("Print", "printer", Command.print.hint("Print this page")) { tab.printPage() }
                action("Find", "magnifyingglass", Command.find.hint("Find words on this page")) { window.showFind() }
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

    /// What is on, such as a saved bookmark, shows in color.
    private func action(_ title: String, _ symbol: String, isOn: Bool = false, _ meaning: String, _ run: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            // Let the popover close first, so sheets and the share menu have a window to attach to.
            Task { run() }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(Theme.symbol).frame(height: Theme.icon)
                Text(title).font(Theme.small).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary)).padding(.horizontal, 2)
            .frame(maxWidth: .infinity).frame(height: 56)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest)).help(meaning).accessibilityAddTraits(isOn ? .isSelected : [])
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
                    .labelsHidden().toggleStyle(.pontil).disabled(!browser.settings.blocksAds)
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
                if isOn, let rule = tab.lastHidden, tab.ownRulesHere.contains(rule) { row("arrow.uturn.backward", "Undo the last thing you hid") { tab.undoHiding() } }
                let hidden = tab.ownRulesHere.count
                if isOn, hidden > 0 { row("eye", hidden == 1 ? "Show what you hid here" : "Show the \(hidden) things you hid here") { tab.showHiddenAgain() } }
                let own = OwnRules.read(browser.settings.ownFilters).filter { $0.concerns(tab.host) }.count
                if own > 0 { row("list.bullet", own == 1 ? "See your rule for this site" : "See your \(own) rules for this site") { SettingsWindow.showRules(for: tab.host) } }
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
                    Button("Smaller Text", systemImage: "textformat.size.smaller") { browser.settings.readerSize = max(14, browser.settings.readerSize - 1) }.help("Smaller text")
                    Button("Larger Text", systemImage: "textformat.size.larger") { browser.settings.readerSize = min(32, browser.settings.readerSize + 1) }.help("Larger text")
                    Menu {
                        Picker("Font", selection: Bindable(browser).settings.readerFont) { ForEach(SharedSettings.ReaderFont.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Background", selection: Bindable(browser).settings.readerPaper) { ForEach(SharedSettings.ReaderPaper.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Width", selection: Bindable(browser).settings.readerWidth) { ForEach(SharedSettings.ReaderWidth.allCases, id: \.self) { Text($0.name).tag($0) } }
                    } label: { Image(systemName: "textformat") }
                    .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().help("Font, background and width").accessibilityLabel("Reader style")
                    Button("Close Reader", systemImage: "xmark") { tab.toggleReader() }.help(Command.reader.hint("Back to the page"))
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
extension SharedSettings.ReaderPaper { var name: String { self == .automatic ? "Match Theme" : rawValue.capitalized } }
extension SharedSettings.ReaderWidth { var name: String { rawValue.capitalized } }

import PontilCore
import SwiftUI
import WebKit

struct FindBar: View {
    let window: WindowModel
    @FocusState private var isFocused: Bool

    var body: some View {
        let state = window.find ?? .init()
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Find on page", text: Binding(get: { state.text }, set: { window.find?.text = $0; window.findNext() }))
                .textFieldStyle(.plain).focused($isFocused).frame(width: 190)
                .onSubmit { window.findNext(backwards: NSEvent.modifierFlags.contains(.shift)); isFocused = true }
                .onExitCommand { window.hideFind() }
            if !state.text.isEmpty, !state.found { Text("Not found").font(.callout).foregroundStyle(.secondary) }
            Button("Previous", systemImage: "chevron.up") { window.findNext(backwards: true) }.disabled(state.text.isEmpty)
            Button("Next", systemImage: "chevron.down") { window.findNext() }.disabled(state.text.isEmpty)
            Button("Done", systemImage: "xmark") { window.hideFind() }
        }
        .buttonStyle(QuietButtonStyle(size: 26))
        .padding(.leading, 14).padding(.trailing, 8).frame(height: 42)
        .glassEffect(Theme.glass, in: .capsule)
        .onAppear { isFocused = true }
    }
}

/// Blocking, zoom, sharing and extensions for the page in front.
struct PageControls: View {
    let window: WindowModel
    @Bindable var tab: Tab
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var anchor: NSView?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                SiteIcon(image: tab.icon, title: tab.host, size: 28)
                VStack(alignment: .leading, spacing: 1) {
                    Text(tab.host).font(.headline).lineLimit(1)
                    Text(connection).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            if tab.url?.isWeb == true {
                Toggle(isOn: Binding(get: { tab.isBlockingAllowed && browser.settings.blocksAds }, set: { _ in tab.toggleBlockingForSite() })) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Block ads and trackers")
                        Text(blocking).font(.caption).foregroundStyle(.secondary).contentTransition(.numericText())
                    }
                }
                .toggleStyle(.switch).disabled(!browser.settings.blocksAds)
            }
            HStack {
                Text("Zoom")
                Spacer()
                Button("Smaller", systemImage: "minus") { tab.zoomOut() }
                Button { tab.setZoom(browser.settings.defaultZoom) } label: { Text(tab.zoom, format: .percent.precision(.fractionLength(0))).monospacedDigit().frame(width: 48) }
                    .buttonStyle(.plain).help("Use the default size")
                Button("Larger", systemImage: "plus") { tab.zoomIn() }
            }
            .buttonStyle(QuietButtonStyle(size: 26))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                action(tab.isBookmarked ? "Saved" : "Bookmark", tab.isBookmarked ? "bookmark.fill" : "bookmark") { window.toggleBookmark() }
                action("Copy Link", "link") { window.copyLink() }
                action("Share", "square.and.arrow.up") { window.share() }
                action("Reader", "text.page") { tab.toggleReader() }
                action("Pop Out", "pip.enter") { tab.togglePictureInPicture() }
                action("Find", "text.magnifyingglass") { window.showFind() }
                action("PDF", "arrow.down.doc") { tab.exportPDF() }
                action("Print", "printer") { tab.printPage() }
            }
            let buttons = window.isPrivate ? [] : browser.extensions.buttons
            if !buttons.isEmpty {
                Divider()
                HStack(spacing: 6) {
                    ForEach(buttons) { item in
                        let action = item.context.action(for: tab)
                        Button { browser.extensions.perform(item, in: tab, from: anchor) } label: {
                            Image(nsImage: action?.icon(for: CGSize(width: 20, height: 20)) ?? NSImage(systemSymbolName: "puzzlepiece.extension", accessibilityDescription: nil)!)
                                .resizable().aspectRatio(contentMode: .fit).frame(width: 20, height: 20)
                                .overlay(alignment: .bottomTrailing) {
                                    if let badge = action?.badgeText, !badge.isEmpty { Text(badge).font(.system(size: 8, weight: .bold)).padding(.horizontal, 3).background(.tint, in: .capsule).foregroundStyle(.white).offset(x: 6, y: 4) }
                                }
                        }
                        .buttonStyle(QuietButtonStyle(size: 34)).disabled(action?.isEnabled == false)
                        .help(action?.label.isEmpty == false ? action!.label : item.name).accessibilityLabel(item.name)
                    }
                }
                .background(AnchorReader { anchor = $0 })
            }
        }
        .padding(18).frame(width: 330).tint(window.tint)
    }

    private var connection: String {
        guard tab.url?.isWeb == true else { return "Not a website" }
        if tab.failure != nil { return "This page didn't load" }
        if tab.isLocal { return "On this Mac or your network" }
        return tab.isExposed ? "Not encrypted. Don't enter passwords here." : "Encrypted connection"
    }

    private var blocking: String {
        if !browser.settings.blocksAds { return "Turned off in Settings" }
        if !tab.isBlockingAllowed { return "Off for this site" }
        return tab.blockedCount == 0 ? "Nothing blocked here yet" : "\(tab.blockedCount) blocked on this page"
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            // Let the popover close first, so sheets and the share menu have a window to attach to.
            Task { run() }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 15, weight: .medium)).frame(height: 18)
                Text(title).font(.caption2).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 50).contentShape(.rect)
        }
        .buttonStyle(TileButtonStyle())
    }
}

struct TileButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Tile(configuration: configuration) }
    private struct Tile: View {
        let configuration: Configuration
        @State private var isHovered = false
        var body: some View {
            configuration.label.background(.primary.opacity(configuration.isPressed ? 0.16 : isHovered ? 0.11 : 0.06), in: .rect(cornerRadius: Theme.radius(14))).onHover { isHovered = $0 }
        }
    }
}

/// Offers to fill, create or save a password. Nothing happens without a click.
struct LoginOfferView: View {
    let tab: Tab
    let offer: LoginOffer
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch offer.kind {
            case .fill(let logins):
                header("key.fill", "Sign in to \(offer.site.host)")
                ForEach(logins.prefix(4)) { login in
                    Button { fill(login) } label: {
                        HStack {
                            Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                            Text(login.username.isEmpty ? login.host : login.username).lineLimit(1)
                            Spacer()
                            Image(systemName: "touchid").foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 10).frame(height: 34).contentShape(.rect)
                    }
                    .buttonStyle(RowButtonStyle())
                }
            case .suggest(let password):
                header("key.fill", "Use a strong password?")
                Text(password).font(.system(.body, design: .monospaced)).textSelection(.enabled)
                HStack {
                    Button("Use Password") { use(password) }.buttonStyle(.glassProminent)
                    Button("Not Now") { tab.offeredLogin = nil }.buttonStyle(.glass)
                }
            case .save(let login, let isUpdate):
                header("key.fill", isUpdate ? "Update the password for \(login.site.host)?" : "Save the password for \(login.site.host)?")
                if !login.username.isEmpty { Text(login.username).foregroundStyle(.secondary).lineLimit(1) }
                HStack {
                    Button(isUpdate ? "Update" : "Save") { save(login) }.buttonStyle(.glassProminent)
                    Button("Not Now") { tab.offeredLogin = nil }.buttonStyle(.glass)
                    if !isUpdate {
                        Spacer()
                        Button("Never") {
                            browser.passwords.neverSave(for: login.site)
                            tab.offeredLogin = nil
                        }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(16).frame(width: 310, alignment: .leading)
        .glassEffect(Theme.glass, in: .rect(cornerRadius: Theme.radius(24)))
    }

    private func header(_ symbol: String, _ text: String) -> some View {
        Label { Text(text).fontWeight(.semibold).lineLimit(2) } icon: { Image(systemName: symbol).foregroundStyle(.tint) }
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
    static let width: CGFloat = 330
    let window: WindowModel
    let tab: Tab
    @State private var question = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let assistant = window.assistant
        VStack(spacing: 12) {
            HStack {
                Label("Ask This Page", systemImage: "sparkles").font(.headline)
                Spacer()
                if !assistant.messages.isEmpty { Button("Start Over", systemImage: "arrow.counterclockwise") { assistant.reset() }.help("Start over") }
                Button("Close", systemImage: "xmark") { window.toggleAssistant() }.help("Close")
            }
            .buttonStyle(QuietButtonStyle(size: 26))
            if let reason = Assistant.unavailableReason {
                Spacer()
                ContentUnavailableView("Not available", systemImage: "sparkles", description: Text(reason))
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if assistant.messages.isEmpty {
                            Text("Apple Intelligence reads this page on your Mac. Nothing is sent anywhere.").font(.callout).foregroundStyle(.secondary)
                            Button("Summarize This Page", systemImage: "text.line.3.summary") { assistant.summarize(tab) }.buttonStyle(.glass)
                        }
                        ForEach(assistant.messages) { message in bubble(message) }
                        if assistant.isAnswering, assistant.messages.last?.text.isEmpty != false || assistant.messages.last?.role == .person {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .defaultScrollAnchor(.bottom, for: .sizeChanges).scrollIndicators(.never)
                TextField("Ask about this page", text: $question).textFieldStyle(.plain).focused($isFocused)
                    .padding(.horizontal, 14).frame(height: 38).background(.primary.opacity(0.07), in: .capsule)
                    .onSubmit {
                        assistant.ask(question.trimmingCharacters(in: .whitespacesAndNewlines), about: tab)
                        question = ""
                        isFocused = true
                    }
                    .disabled(assistant.isAnswering)
            }
        }
        .padding(16).frame(width: Self.width).frame(maxHeight: .infinity)
        .glassEffect(Theme.glass, in: .rect(cornerRadius: Theme.panelRadius))
        .onAppear { isFocused = true }
    }

    @ViewBuilder private func bubble(_ message: Assistant.Message) -> some View {
        switch message.role {
        case .person:
            Text(message.text).padding(.horizontal, 12).padding(.vertical, 8).background(.tint.opacity(0.18), in: .rect(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
        case .model:
            let text = (try? AttributedString(markdown: message.text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(message.text)
            Text(text).textSelection(.enabled).lineSpacing(3)
        case .note: Label(message.text, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
        }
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
                HStack(spacing: 2) {
                    Button("Smaller Text", systemImage: "textformat.size.smaller") { browser.settings.readerSize = max(14, browser.settings.readerSize - 1) }
                    Button("Larger Text", systemImage: "textformat.size.larger") { browser.settings.readerSize = min(32, browser.settings.readerSize + 1) }
                    Menu {
                        Picker("Font", selection: Bindable(browser).settings.readerFont) { ForEach(SharedSettings.ReaderFont.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Page", selection: Bindable(browser).settings.readerPaper) { ForEach(SharedSettings.ReaderPaper.allCases, id: \.self) { Text($0.name).tag($0) } }
                        Picker("Width", selection: Bindable(browser).settings.readerWidth) { ForEach(SharedSettings.ReaderWidth.allCases, id: \.self) { Text($0.name).tag($0) } }
                    } label: { Image(systemName: "textformat").frame(width: 28, height: 28).contentShape(.rect) }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Reader style")
                    Button("Close Reader", systemImage: "xmark") { tab.toggleReader() }
                }
                .buttonStyle(QuietButtonStyle()).padding(.horizontal, 8).frame(height: 40).glassEffect(Theme.glass, in: .capsule)
                .padding(14).padding(insets)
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

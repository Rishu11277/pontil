import AppKit
import Observation
import PontilCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, tabs, pages, blocking, privacy, passwords, account, shortcuts, extensions, importing
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .tabs: "Tabs"
        case .pages: "Pages"
        case .blocking: "Ad Blocking"
        case .privacy: "Privacy"
        case .passwords: "Passwords"
        case .account: "Account and Sync"
        case .shortcuts: "Shortcuts"
        case .extensions: "Extensions"
        case .importing: "Import"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintpalette"
        case .tabs: "square.on.square"
        case .pages: "doc.text"
        case .blocking: "shield"
        case .privacy: "hand.raised"
        case .passwords: "key"
        case .account: "arrow.triangle.2.circlepath"
        case .shortcuts: "keyboard"
        case .extensions: "puzzlepiece.extension"
        case .importing: "square.and.arrow.down"
        }
    }
    /// Every section has a color of its own, on its icon and nowhere else.
    var color: Color {
        switch self {
        case .general: Palette.gray
        case .appearance: Palette.rose
        case .tabs: Palette.orange
        case .pages: Palette.teal
        case .blocking: Palette.ember
        case .privacy: Palette.blue
        case .passwords: Palette.amber
        case .account: Palette.green
        case .shortcuts: Palette.indigo
        case .extensions: Palette.purple
        case .importing: Palette.brown
        }
    }
    var summary: String {
        switch self {
        case .general: "Search, windows, downloads and updates"
        case .appearance: "Layout, shape and color"
        case .tabs: "Opening, switching and sleeping"
        case .pages: "Text size, reader, video and scripts"
        case .blocking: "Ads, trackers, and anything else in your way"
        case .privacy: "Connections, history and your data"
        case .passwords: "Saving, filling and importing"
        case .account: "The same browser on every Mac"
        case .shortcuts: "Keys and trackpad gestures"
        case .extensions: "Add and manage extensions"
        case .importing: "Bring everything from another browser"
        }
    }
    /// What each page contains, so search finds a setting without knowing where it lives.
    var contents: String {
        switch self {
        case .general: "search engine brave google suggestions default browser startup restore windows new tab downloads folder save quit updates global shortcut"
        case .appearance: "theme light dark layout sidebar top tabs page frame glass frosted clear density compact roomy roundness corners color tint strength address buttons toolbar start page orb"
        case .tabs: "new tab position links background close buttons sleep memory peek recent order window last"
        case .pages: "zoom font size autoplay video sound javascript predictions print backgrounds tab key inspector developer reader paper width"
        case .blocking: "ads ad blocker adblock trackers block lists filters annoyances cookie banners newsletter chat social buttons rules hide element allow sites ublock easylist youtube"
        case .privacy: "telemetry connections servers tracking https secure fraud phishing pop-ups popups clean links history clear data cookies cache quit location camera"
        case .passwords: "passwords logins save autofill csv import touch id"
        case .account: "account sync sign in recovery key username encryption macs devices server"
        case .shortcuts: "keyboard shortcuts keys gestures swipe pinch trackpad"
        case .extensions: "extensions add-ons plugins crx zip xpi chrome web store firefox mozilla safari app store"
        case .importing: "import chrome safari firefox arc brave zen bookmarks history html"
        }
    }
}

@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    var section: SettingsSection? = .general
    var query = ""
}

enum SettingsWindow {
    private static var window: PlainWindow?
    private static let delegate = Delegate()

    private final class Delegate: NSObject, NSWindowDelegate {
        func windowDidResize(_ notification: Notification) { (notification.object as? PlainWindow)?.placeControls() }
        func windowDidExitFullScreen(_ notification: Notification) { (notification.object as? PlainWindow)?.placeControls() }
    }

    static func show(_ section: SettingsSection? = nil) {
        if let section { SettingsNavigation.shared.section = section }
        if window == nil {
            let new = PlainWindow(size: NSSize(width: 880, height: 680))
            let host = NSHostingView(rootView: SettingsRoot().environment(Browser.shared))
            host.sizingOptions = []
            host.safeAreaRegions = []
            new.contentView = host
            new.title = "Settings"
            new.minSize = NSSize(width: 760, height: 520)
            new.delegate = delegate
            new.center()
            new.placeControls()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
        // The search field waits for a click instead of blinking at once.
        window?.makeFirstResponder(nil)
        NSApp.activate()
    }
}

struct SettingsRoot: View {
    @Bindable private var navigation = SettingsNavigation.shared
    @Environment(Browser.self) private var browser

    private var sections: [SettingsSection] {
        let words = navigation.query.lowercased().split(separator: " ")
        return SettingsSection.allCases.filter { section in
            words.allSatisfy { section.contents.contains($0) || section.title.lowercased().contains($0) }
        }
    }

    var body: some View {
        let section = navigation.section ?? .general
        HStack(spacing: 0) {
            VStack(spacing: Theme.margin) {
                Spacer().frame(height: Theme.control)
                SearchField(prompt: "Search", text: $navigation.query)
                VStack(spacing: 4) {
                    ForEach(sections) { item in SectionRow(section: item, isChosen: item == section) { navigation.section = item } }
                }
                .focusable().focusEffectDisabled().onMoveCommand(perform: move)
                if sections.isEmpty { Text("No matching settings").foregroundStyle(.secondary).padding(.top, 8) }
                Spacer(minLength: 0)
            }
            .frame(width: 216).padding(Theme.margin)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
            .accessibilityElement(children: .contain).accessibilityLabel("Sections")

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    HStack(spacing: 16) {
                        ColorTile(symbol: section.symbol, color: section.color, size: 48)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(section.title).font(Theme.title).accessibilityAddTraits(.isHeader)
                            Text(section.summary).foregroundStyle(.secondary)
                        }
                    }
                    .padding(.horizontal, 16)
                    page(section)
                }
                .padding(.horizontal, 24).padding(.top, 32).padding(.bottom, 32)
                .frame(maxWidth: 720).frame(maxWidth: .infinity)
            }
            .scrollEdgeEffectStyle(.soft, for: .top).id(section)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Backdrop(tint: browser.accent) }
        .ignoresSafeArea().tint(browser.accent)
        .onChange(of: navigation.query) {
            if !sections.contains(section), let first = sections.first { navigation.section = first }
        }
    }

    @ViewBuilder private func page(_ section: SettingsSection) -> some View {
        switch section {
        case .general: GeneralSettings()
        case .appearance: AppearanceSettings()
        case .tabs: TabSettings()
        case .pages: PageSettings()
        case .blocking: BlockingSettings()
        case .privacy: PrivacySettings()
        case .passwords: PasswordSettings()
        case .account: AccountSettings()
        case .shortcuts: ShortcutSettings()
        case .extensions: ExtensionSettings()
        case .importing: ImportSettings()
        }
    }

    private func move(_ direction: MoveCommandDirection) {
        guard direction == .up || direction == .down, let index = sections.firstIndex(of: navigation.section ?? .general) else { return }
        navigation.section = sections[min(max(index + (direction == .down ? 1 : -1), 0), sections.count - 1)]
    }
}

private struct SectionRow: View {
    let section: SettingsSection
    let isChosen: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: section.symbol, color: section.color)
                Text(section.title).fontWeight(isChosen ? .medium : .regular)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 6).frame(height: 36)
        }
        .buttonStyle(RowButtonStyle(isChosen: isChosen)).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: General

private struct GeneralSettings: View {
    @Environment(Browser.self) private var browser
    @State private var isDefault = DefaultBrowser.isPontil

    var body: some View {
        @Bindable var browser = browser
        let engine = browser.settings.searchEngine
        Groups {
            Section {
                SettingRow("Default browser", "Links from other apps open in Pontil") {
                    if isDefault { Text("Pontil is your default").foregroundStyle(.secondary) } else { Button("Make Default") { DefaultBrowser.request() }.buttonStyle(.main) }
                }
            }
            Section("Search") {
                SettingRow("Search engine") { Choice("Search engine", $browser.settings.searchEngine, SearchEngine.allCases) { $0.name } }
                if engine == .custom {
                    SettingRow("Search address", SearchEngine.customURL(browser.settings.customSearch, for: "x") == nil ? "Put %s where the search words go. Until then, Pontil uses Brave Search." : nil) {
                        TextField("https://example.com/search?q=%s", text: $browser.settings.customSearch).field().frame(width: 280)
                    }
                } else {
                    SwitchRow("Suggestions while typing", "Sends what you type to \(engine.name), but never from private windows", isOn: $browser.settings.showsSuggestions)
                }
            }
            Section("Windows") {
                SettingRow("When Pontil opens") { Choice("When Pontil opens", $browser.settings.startup, [.restore: "Bring back my windows", .fresh: "Start fresh"]) }
                SettingRow("New tabs show") { Choice("New tabs show", $browser.settings.newTab, [.startPage: "The new tab page", .currentPage: "The page I'm on"]) }
                SettingRow("Open Pontil from any app", "Starts a new tab wherever you are") {
                    Choice("Open Pontil from any app", $browser.settings.globalShortcut, GlobalShortcut.Choice.allCases.map(\.rawValue)) { value in GlobalShortcut.Choice(rawValue: value)?.name ?? value }
                }
                SwitchRow("Ask before quitting", isOn: $browser.settings.confirmsQuit)
            }
            Section("Downloads") {
                SettingRow("Save files to", DownloadCenter.folder.lastPathComponent) {
                    if !browser.settings.downloadFolder.isEmpty { Button("Use Default") { browser.settings.downloadFolder = "" }.buttonStyle(.standard) }
                    Button("Choose…") { chooseFolder() }.buttonStyle(.standard)
                }
                SwitchRow("Ask where to save each file", isOn: $browser.settings.asksWhereToSave)
            }
            Section("Updates") {
                SwitchRow("Update Pontil automatically", "Looks once a day and installs new versions when you quit", isOn: $browser.settings.checksForUpdates)
                SettingRow("Version", Updater.shared.status) {
                    Button(Updater.shared.offer ?? "Check Now") { Task { await Updater.shared.check(isManual: true) } }.buttonStyle(.standard)
                }
            }
            Section { ResetRow() }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = DefaultBrowser.isPontil }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = DownloadCenter.folder
        if panel.runModal() == .OK, let url = panel.url { browser.settings.downloadFolder = url.path(percentEncoded: false) }
    }
}

private struct ResetRow: View {
    @Environment(Browser.self) private var browser
    @State private var asks = false
    var body: some View {
        SettingRow("Reset settings", "Your bookmarks, history, passwords and Spaces stay") { Button("Reset…") { asks = true }.buttonStyle(.careful) }
            .confirmationDialog("Reset every setting to its default?", isPresented: $asks) {
                Button("Reset Settings", role: .destructive) { withAnimation(Theme.spring) { browser.settings = SharedSettings() } }
            } message: { Text("This also applies to your other Macs.") }
    }
}

// MARK: Appearance

private struct AppearanceSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        Groups {
            Section("Layout") {
                HStack(spacing: 16) {
                    LayoutChoice(title: "Sidebar", isChosen: browser.settings.layout == .sidebar, isTop: false) { withAnimation(Theme.spring) { browser.settings.layout = .sidebar } }
                    LayoutChoice(title: "Tabs on top", isChosen: browser.settings.layout == .top, isTop: true) { withAnimation(Theme.spring) { browser.settings.layout = .top } }
                }
                .padding(.vertical, 6)
                SettingRow("Pages") { Segments("Pages", $browser.settings.pageFrame.animation(Theme.spring), [.floating: "On a card", .edgeToEdge: "Fill the window"]) }
                SettingRow("Spacing") { Segments("Spacing", $browser.settings.density, [.compact: "Compact", .regular: "Regular", .roomy: "Roomy"]) }
            }
            Section("Color and shape") {
                SettingRow("Theme") { Segments("Appearance", $browser.settings.theme, [.system: "Match macOS", .light: "Light", .dark: "Dark"]) }
                SettingRow("Background", "How much of your desktop shows through") { Segments("Background", $browser.settings.glass, [.frosted: "Calm", .clear: "Clear"]) }
                SliderRow(title: "Space color", detail: "Washes the window in the Space's color", value: $browser.settings.tintStrength, low: "None", high: "Strong")
                SliderRow(title: "Corners", value: $browser.settings.roundness, low: "Square", high: "Round")
            }
            Section("Details") {
                SwitchRow("Full address", "Shows the whole address instead of the site's name", isOn: $browser.settings.showsFullAddress)
                SwitchRow("Where links lead", "Shows a link's address while you point at it", isOn: $browser.settings.showsLinkAddresses)
                ForEach(ToolButtons.Item.allCases) { item in
                    SwitchRow("\(item.name) button", isOn: Binding(
                        get: { !browser.settings.hiddenButtons.contains(item.rawValue) },
                        set: { if $0 { browser.settings.hiddenButtons.remove(item.rawValue) } else { browser.settings.hiddenButtons.insert(item.rawValue) } }))
                }
            }
            Section("Start page") {
                SwitchRow("Glass orb", isOn: $browser.settings.startShowsOrb)
                SwitchRow("Pinned pages", isOn: $browser.settings.startShowsPins)
                SwitchRow("Tabs from other Macs", isOn: $browser.settings.startShowsOtherMacs)
            }
        }
    }
}

private struct LayoutChoice: View {
    let title: String
    let isChosen: Bool
    let isTop: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                let line = Capsule().fill(.primary.opacity(0.16)).frame(height: 5)
                let page = RoundedRectangle(cornerRadius: 6).fill(Raised()).hairline(6)
                Group {
                    if isTop {
                        VStack(spacing: 6) {
                            HStack(spacing: 6) { ForEach(0..<4) { _ in line } }
                            page
                        }
                    } else {
                        HStack(spacing: 6) {
                            VStack(spacing: 6) { ForEach(0..<4) { _ in line } }.frame(width: 32).frame(maxHeight: .infinity, alignment: .top).padding(.top, 2)
                            page
                        }
                    }
                }
                .padding(Theme.margin).frame(maxWidth: .infinity).frame(height: 96)
                .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                .overlay { if isChosen { RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(.tint, lineWidth: 2) } }
                Text(title).fontWeight(.medium).foregroundStyle(isChosen ? .primary : .secondary)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
    }
}

// MARK: Tabs

private struct TabSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        Groups {
            Section("Opening") {
                SettingRow("New tabs go") { Choice("New tabs go", $browser.settings.newTabPosition, [.afterCurrent: "After the current tab", .end: "To the end"]) }
                SwitchRow("⌘-click opens links in front", "Hold ⇧ as well to do the opposite", isOn: $browser.settings.opensLinksInFront)
                SwitchRow("⇧-click peeks at a link", "Opens the page over the current one, for a quick look", isOn: $browser.settings.shiftClickPeeks)
            }
            Section("Switching and closing") {
                SwitchRow("\(Command.nextTab.combo?.symbols ?? "⌃⇥") goes to the last tab you used", "When off, it goes down the list", isOn: $browser.settings.switchesTabsByRecency)
                SwitchRow("Always show close buttons", isOn: $browser.settings.alwaysShowsCloseButtons)
                SwitchRow("Close the window with its last tab", isOn: $browser.settings.closesWindowWithLastTab)
            }
            Section("Memory") {
                SettingRow("Put unused tabs to sleep", "A sleeping tab uses no memory and reopens where you left it") {
                    Choice("Put unused tabs to sleep", $browser.settings.sleepAfterMinutes, [5: "After 5 minutes", 15: "After 15 minutes", 30: "After 30 minutes", 60: "After 1 hour", 240: "After 4 hours", 0: "When memory runs low"])
                }
                SettingRow("Sleep now", "Every tab except the one you're using") {
                    Button("Sleep Now") { browser.activeWindow?.sleepOthers() }.buttonStyle(.standard).disabled(browser.activeWindow == nil)
                }
            }
        }
    }
}

// MARK: Pages

private struct PageSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        let sites = browser.settings.zoomBySite.count
        Groups {
            Section("Size") {
                SettingRow("Page zoom") { Choice("Page zoom", $browser.settings.defaultZoom, [0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2]) { $0.formatted(.percent) } }
                SettingRow("Sites with their own zoom", sites == 0 ? "Pontil remembers the size you choose for each site" : "\(sites) remembered") {
                    Button("Reset") { browser.settings.zoomBySite = [:] }.buttonStyle(.standard).disabled(sites == 0)
                }
                SettingRow("Smallest text") { Choice("Smallest text", $browser.settings.minimumFontSize, [0, 9, 10, 11, 12, 14, 16, 18, 20, 24]) { $0 == 0 ? "Any size" : "\($0) points" } }
            }
            Section("Reader") {
                SettingRow("Font") { Choice("Font", $browser.settings.readerFont, SharedSettings.ReaderFont.allCases) { $0.name } }
                AmountRow(title: "Text size", amount: "\(browser.settings.readerSize)") {
                    browser.settings.readerSize = max(14, browser.settings.readerSize - 1)
                } more: {
                    browser.settings.readerSize = min(32, browser.settings.readerSize + 1)
                }
                SettingRow("Page") { Choice("Page", $browser.settings.readerPaper, SharedSettings.ReaderPaper.allCases) { $0.name } }
                SettingRow("Width") { Segments("Width", $browser.settings.readerWidth, SharedSettings.ReaderWidth.allCases) { $0.name } }
            }
            Section {
                SettingRow("Videos start by themselves") { Choice("Videos start by themselves", $browser.settings.autoplay, [.all: "Always", .silent: "Only without sound", .never: "Never"]) }
                SwitchRow("Predict words while typing", isOn: $browser.settings.predictsText)
                SwitchRow("Print page backgrounds", isOn: $browser.settings.printsBackgrounds)
                SwitchRow("Tab key moves between links", isOn: $browser.settings.tabKeyFocusesLinks)
            } header: { Text("Behavior") } footer: { Text("Video and prediction changes apply to newly opened tabs.") }
            Section("Advanced") {
                SwitchRow("JavaScript", "Most websites stop working without it", isOn: $browser.settings.runsJavaScript)
                SwitchRow("Web Inspector", "Lets you look inside pages", isOn: $browser.settings.allowsInspector)
            }
        }
    }
}

// MARK: Privacy

private struct PrivacySettings: View {
    @Environment(Browser.self) private var browser
    @State private var range = Range.hour
    @State private var clearsHistory = true
    @State private var clearsData = false
    @State private var isClearing = false
    @State private var asks = false

    private enum Range: String, CaseIterable, Identifiable {
        case hour = "The last hour", day = "The last 24 hours", month = "The last 4 weeks", all = "All time"
        var id: Self { self }
        var start: Date? {
            switch self {
            case .hour: .now.addingTimeInterval(-3_600)
            case .day: .now.addingTimeInterval(-86_400)
            case .month: .now.addingTimeInterval(-28 * 86_400)
            case .all: nil
            }
        }
    }

    var body: some View {
        @Bindable var browser = browser
        Groups {
            Section {
                HStack(spacing: 12) {
                    ColorTile(symbol: "checkmark", color: Palette.green, size: 32)
                    Caption("Pontil has no telemetry", "It never reports what you do, how you use it, or that you use it at all")
                }
            }
            Section("Protection") {
                SettingRow("Use encrypted connections", "Stops others on the network from reading pages") {
                    Choice("Use encrypted connections", $browser.settings.httpsMode, [.prefer: "When possible", .strict: "Always", .off: "When the site asks"])
                }
                SwitchRow("Warn about dangerous sites", "Checks addresses against known fraud lists", isOn: $browser.settings.warnsAboutFraud)
                SwitchRow("Let sites open windows by themselves", isOn: $browser.settings.allowsPopUps)
                SwitchRow("Remove tracking codes from links", "When you open, copy or share them. Drops codes such as utm_source and fbclid", isOn: $browser.settings.cleansLinks)
            }
            Section("Everything Pontil itself connects to") {
                ForEach(Connection.all) { connection in ConnectionRow(connection: connection) }
            }
            Section("History") {
                SwitchRow("Remember pages I visit", isOn: $browser.settings.remembersHistory)
                SwitchRow("Clear everything when I quit", "History and website data, which signs you out of websites", isOn: $browser.settings.clearsOnQuit)
            }
            Section("Clear browsing data") {
                SettingRow("From") { Choice("From", $range, Range.allCases) { $0.rawValue } }
                SwitchRow("History", isOn: $clearsHistory)
                SwitchRow("Cookies and website data", "Signs you out of most websites", isOn: $clearsData)
                HStack(spacing: Theme.margin) {
                    Spacer()
                    if isClearing { ProgressView().controlSize(.small) }
                    Button("Clear Data…") { asks = true }.buttonStyle(.careful).disabled(isClearing || !(clearsHistory || clearsData))
                }
                .confirmationDialog("Clear this data?", isPresented: $asks) {
                    Button("Clear", role: .destructive) {
                        isClearing = true
                        Task {
                            await browser.clear(since: range.start, history: clearsHistory, websiteData: clearsData)
                            isClearing = false
                        }
                    }
                } message: { Text(browser.sync.account == nil || !clearsHistory ? "This can't be undone." : "History also disappears from your other Macs. This can't be undone.") }
            }
        }
    }

}

/// One service that Pontil uses, with its servers behind a click.
private struct ConnectionRow: View {
    let connection: Connection
    @State private var isOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingRow(connection.name, connection.reason) {
                Button("Servers", systemImage: isOpen ? "chevron.up" : "chevron.down") { withAnimation(Theme.quick) { isOpen.toggle() } }
                    .buttonStyle(QuietButtonStyle()).help(isOpen ? "Hide the servers" : "Show the servers")
            }
            if isOpen { Text(connection.servers.joined(separator: "\n")).font(Theme.small).foregroundStyle(.secondary).textSelection(.enabled) }
        }
    }
}

// MARK: Ad blocking

private struct BlockingSettings: View {
    @Environment(Browser.self) private var browser
    @State private var newSite = ""
    @FocusState private var isAddingSite: Bool

    var body: some View {
        @Bindable var browser = browser
        let blocker = browser.blocker
        Groups {
            Section {
                SwitchRow("Block ads and trackers", isOn: $browser.settings.blocksAds)
                SettingRow("Filters", status) {
                    if case .updating = blocker.status { ProgressView().controlSize(.small) } else { Button("Update Now") { blocker.updateNow() }.buttonStyle(.standard) }
                }
            }
            Section {
                ForEach(FilterList.all.filter { $0.group == .essential }) { ListRow(list: $0) }
            } header: { Text("Blocked by default") } footer: { Text("The same lists that uBlock Origin starts with.") }
            Section {
                ForEach(FilterList.all.filter { $0.group == .annoyances }) { ListRow(list: $0) }
            } header: { Text("Annoyances") } footer: { Text("Off until you choose them, because hiding a banner can now and then break a page.") }
            Section("Languages") {
                let regions = FilterList.all.filter { $0.group == .regions }
                ForEach(regions.filter(blocker.isOn)) { ListRow(list: $0) }
                SettingRow("Add a language", "For ads on sites in other languages") {
                    Menu("Choose…") {
                        ForEach(regions.filter { !blocker.isOn($0) }) { list in Button(list.name) { blocker.set(list, isOn: true) } }
                    }
                    .menuStyle(.button).buttonStyle(.standard).menuIndicator(.hidden).fixedSize()
                }
            }
            Section("Sites where nothing is blocked") {
                ForEach(browser.settings.allowedSites.sorted(), id: \.self) { site in
                    SettingRow(site) { Button("Block Again") { browser.settings.allowedSites.remove(site) }.buttonStyle(.standard) }
                }
                HStack(spacing: Theme.margin) {
                    TextField("example.com", text: $newSite).field().focused($isAddingSite).onSubmit(allow)
                    Button("Add") { allow() }.buttonStyle(.standard).disabled(AddressParser.host(in: newSite) == nil)
                }
            }
            Section {
                VStack(alignment: .leading, spacing: Theme.margin) {
                    TextEditor(text: $browser.settings.ownFilters)
                        .font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).autocorrectionDisabled()
                        .padding(.horizontal, 6).padding(.vertical, Theme.margin).frame(height: 148)
                        .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                        .accessibilityLabel("Your own rules")
                    if let problem = blocker.ownProblems.first { Text("Pontil can't use this rule: \(problem)").font(Theme.small).foregroundStyle(Careful()).lineLimit(2) }
                }
            } header: { Text("Your own rules") } footer: {
                Text("One per line, in uBlock Origin's format, such as example.com##.banner. To hide something without typing, click the shield next to the address.")
            }
        }
    }

    private func allow() {
        guard let host = AddressParser.host(in: newSite) else { return }
        browser.settings.allowedSites.insert(host)
        newSite = ""
    }

    private var status: String {
        switch browser.blocker.status {
        case .starting: "Getting ready…"
        case .updating: "Updating…"
        case .basic: "Using the built-in list. The full lists load when you're online."
        case .ready(let filters, let updated): "\(filters.formatted()) filters, checked \(updated.formatted(.relative(presentation: .named)))"
        case .failed: "The lists couldn't be downloaded. Pontil will try again."
        }
    }

    private struct ListRow: View {
        let list: FilterList
        @Environment(Browser.self) private var browser
        var body: some View {
            SwitchRow(list.name, list.summary.isEmpty ? nil : list.summary, isOn: Binding(get: { browser.blocker.isOn(list) }, set: { browser.blocker.set(list, isOn: $0) }))
        }
    }
}

// MARK: Passwords

private struct PasswordSettings: View {
    @Environment(Browser.self) private var browser
    @State private var query = ""
    @State private var shown: (id: String, password: String)?
    @State private var message: String?

    var body: some View {
        @Bindable var browser = browser
        let vault = browser.passwords
        Groups {
            Section {
                SwitchRow("Offer to save and fill passwords", "Encrypted on this Mac, and again before syncing", isOn: $browser.settings.savesPasswords)
                SettingRow("Import passwords", message ?? "Reads the CSV file that other browsers and password managers export") {
                    Button("Choose File…") { importFile() }.buttonStyle(.standard)
                }
            }
            Section("Saved passwords") {
                if vault.isLocked {
                    Caption("Pontil can't open its Keychain item", "Quit and reopen Pontil, then allow access when macOS asks")
                } else if vault.logins.isEmpty {
                    Text("No saved passwords yet").foregroundStyle(.secondary)
                } else {
                    TextField("Search passwords", text: $query).field()
                    ForEach(vault.logins.filter { query.isEmpty || $0.host.localizedCaseInsensitiveContains(query) || $0.username.localizedCaseInsensitiveContains(query) }) { login in
                        HStack(spacing: Theme.inset) {
                            AddressIcon(url: URL(string: "https://\(login.host)")!, size: 24)
                            SettingRow(login.host, login.username.isEmpty ? "No username" : login.username) {
                                if shown?.id == login.id { Text(shown?.password ?? "").font(.system(size: 13, design: .monospaced)).textSelection(.enabled) }
                                HStack(spacing: 0) {
                                    Button(shown?.id == login.id ? "Hide" : "Show", systemImage: shown?.id == login.id ? "eye.slash" : "eye") { toggle(login) }.help("Show or hide")
                                    Button("Copy", systemImage: "doc.on.doc") { copy(login) }.help("Copy")
                                    Button("Delete", systemImage: "trash") { Task { await vault.remove(login) } }.help("Delete")
                                }
                                .buttonStyle(QuietButtonStyle())
                            }
                        }
                    }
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
        .task { await vault.load() }
    }

    private func toggle(_ login: SavedLogin) {
        guard shown?.id != login.id else { return shown = nil }
        Task { if let password = await browser.passwords.reveal(login, reason: "show a saved password") { shown = (login.id, password) } }
    }

    private func copy(_ login: SavedLogin) {
        Task {
            guard let password = await browser.passwords.reveal(login, reason: "copy a saved password") else { return }
            let board = NSPasteboard.general
            board.clearContents()
            board.setString(password, forType: .string)
            // Clipboard managers that respect this mark will not record it.
            board.setString("", forType: .init("org.nspasteboard.ConcealedType"))
            let change = board.changeCount
            message = "Copied. The clipboard clears in one minute."
            try? await Task.sleep(for: .seconds(60))
            if board.changeCount == change { board.clearContents() }
            message = nil
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        Task {
            let count = (try? await browser.passwords.importCSV(file)) ?? 0
            message = count == 0 ? "No passwords found in that file." : "Imported \(count) passwords. Delete the file now: anyone can read it."
        }
    }
}

// MARK: Shortcuts

private struct ShortcutSettings: View {
    @Environment(Browser.self) private var browser
    @State private var recording: Command?
    @State private var problem: String?

    var body: some View {
        @Bindable var browser = browser
        Groups {
            Section("Gestures") {
                SwitchRow("Go back and forward", "Swipe with two fingers on a page", isOn: $browser.settings.swipeNavigates)
                SwitchRow("Change Space", "Swipe with two fingers over the sidebar", isOn: $browser.settings.swipeSwitchesSpaces)
                SwitchRow("Zoom pages", "Pinch with two fingers", isOn: $browser.settings.pinchZooms)
            }
            Section("Keys") {
                SettingRow("Change a shortcut", problem ?? "Click it and press the new keys. ⌫ removes it and ⎋ cancels.") {
                    Button("Restore All") { browser.settings.shortcuts = [:] }.buttonStyle(.standard).disabled(browser.settings.shortcuts.isEmpty)
                }
            }
            ForEach(Command.Group.allCases, id: \.self) { group in
                Section(group.rawValue) {
                    ForEach(Command.allCases.filter { $0.group == group }) { command in
                        SettingRow(command.title.replacing("…", with: "")) {
                            if browser.settings.shortcuts[command.rawValue] != nil {
                                Button("Undo", systemImage: "arrow.uturn.backward") { browser.settings.shortcuts[command.rawValue] = nil }.buttonStyle(QuietButtonStyle()).help("Use the original shortcut")
                            }
                            ShortcutField(combo: command.combo, isRecording: recording == command) { recording = recording == command ? nil : command } record: { assign($0, to: command) }
                        }
                    }
                }
            }
        }
    }

    private func assign(_ combo: KeyCombo?, to command: Command) {
        recording = nil
        problem = nil
        guard let combo else { return browser.settings.shortcuts[command.rawValue] = "" }
        guard !combo.modifiers.isDisjoint(with: [.command, .control, .option]) else { return problem = "Add ⌘, ⌃ or ⌥, so the shortcut doesn't get in the way of typing." }
        let fixed: Set<String> = ["cmd+q", "cmd+h", "cmd+m", "cmd+c", "cmd+v", "cmd+x", "cmd+a", "cmd+z", "shift+cmd+z", "opt+cmd+h"]
        guard !fixed.contains(combo.text), !(combo.key.first?.isNumber == true && [.command, .control].contains(combo.modifiers)) else { return problem = "\(combo.symbols) is taken by macOS or by tab switching." }
        if let other = Command.using(combo), other != command {
            browser.settings.shortcuts[other.rawValue] = ""
            problem = "\(combo.symbols) belonged to “\(other.title)”, which has no shortcut now."
        }
        browser.settings.shortcuts[command.rawValue] = combo == command.original ? nil : combo.text
    }
}

private struct ShortcutField: View {
    let combo: KeyCombo?
    let isRecording: Bool
    let toggle: () -> Void
    let record: (KeyCombo?) -> Void

    var body: some View {
        Button(action: toggle) {
            Text(isRecording ? "Press keys…" : combo?.symbols ?? "None").fontWeight(.medium).monospacedDigit()
                .foregroundStyle(isRecording ? AnyShapeStyle(.tint) : combo == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .frame(width: 104, height: Theme.control)
        }
        .buttonStyle(RowButtonStyle(rest: Theme.rest))
        .overlay { if isRecording { RoundedRectangle(cornerRadius: Theme.controlRadius).strokeBorder(.tint, lineWidth: 2) } }
        .background { if isRecording { KeyCatcher(caught: record, cancel: toggle) } }
    }

    private struct KeyCatcher: NSViewRepresentable {
        let caught: (KeyCombo?) -> Void
        let cancel: () -> Void

        final class Catcher: NSView {
            var caught: (KeyCombo?) -> Void = { _ in }
            var cancel: () -> Void = {}
            private var monitor: Any?
            override func viewDidMoveToWindow() {
                super.viewDidMoveToWindow()
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    guard let self, let combo = KeyCombo(event: event) else { return event }
                    if combo.key == "\u{1B}", combo.modifiers.isEmpty { cancel() } else { caught(combo.key == "\u{8}" && combo.modifiers.isEmpty ? nil : combo) }
                    return nil
                }
            }
        }
        func makeNSView(context: Context) -> Catcher { Catcher() }
        func updateNSView(_ view: Catcher, context: Context) {
            view.caught = caught
            view.cancel = cancel
        }
    }
}

// MARK: Extensions

private struct ExtensionSettings: View {
    @Environment(Browser.self) private var browser
    @State private var problem: String?
    @State private var isInstalling = false
    @State private var safari: [SafariExtension] = []

    var body: some View {
        let manager = browser.extensions
        Groups {
            Section("Get more") {
                row(ColorTile(symbol: "puzzlepiece.extension.fill", color: Palette.blue), "Chrome Web Store", "Open an extension there and click “Add to Pontil”") {
                    Button("Open Store") { (browser.regularWindow ?? browser.openWindow()).open(ChromeStore.page, in: .newTab) }.buttonStyle(.main)
                }
                row(ColorTile(symbol: "flame.fill", color: Palette.orange), "Firefox Add-ons", "Works the same way") {
                    Button("Open Store") { (browser.regularWindow ?? browser.openWindow()).open(FirefoxStore.page, in: .newTab) }.buttonStyle(.main)
                }
                row(ColorTile(symbol: "safari.fill", color: Palette.teal), "Safari extensions", "Get them in the App Store, then add them below") {
                    Button("Open App Store") { NSWorkspace.shared.open(SafariExtension.store) }.buttonStyle(.standard)
                }
                row(ColorTile(symbol: "folder.fill", color: Palette.gray), "From a file", "A folder, a .zip, a .crx or an .xpi file") {
                    Button("Choose…") { choose() }.buttonStyle(.standard).disabled(isInstalling)
                }
                if let problem { Text(problem).foregroundStyle(Careful()) }
            }
            let offers = safari.filter { source in source.isPortable && !manager.installed.contains { $0.info.safariID == source.id } }
            Section {
                ForEach(offers) { source in
                    row(Image(nsImage: NSWorkspace.shared.icon(forFile: source.app.path(percentEncoded: false))).resizable().frame(width: 24, height: 24), source.name, "Comes with \(source.app.deletingPathExtension().lastPathComponent)") {
                        Button("Add") { install { try await manager.add(source) } }.buttonStyle(.main).disabled(isInstalling)
                    }
                }
            } header: {
                if !offers.isEmpty { Text("Safari extensions on this Mac") }
            } footer: {
                let others = safari.filter { !$0.isPortable }.map(\.name)
                if !offers.isEmpty, !others.isEmpty { Text("Only Safari itself can run \(others.formatted()).") }
            }
            Section("Installed") {
                if manager.installed.isEmpty { Text("No extensions yet").foregroundStyle(.secondary) }
                ForEach(manager.installed) { item in
                    row(icon(item), item.name, item.warning ?? item.context.webExtension.displayDescription ?? "Version \(item.version)") {
                        if let store = item.info.store, manager.waitingUpdates.contains(item.id) {
                            Button("Update…") { install { try await manager.installFromStore(store) } }.buttonStyle(.main).help("The new version asks for more access")
                        }
                        if item.isEnabled, item.context.optionsPageURL != nil { Button("Options") { manager.openOptions(for: item) }.buttonStyle(.standard) }
                        Button("Remove", systemImage: "trash") { manager.remove(item) }.buttonStyle(QuietButtonStyle()).help("Remove")
                        Toggle(item.name, isOn: Binding(get: { item.isEnabled }, set: { manager.setEnabled($0, for: item) })).labelsHidden().toggleStyle(.switch)
                    }
                }
            }
        }
        .task { safari = await SafariExtension.find() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { safari = await SafariExtension.find() } }
    }

    private func row(_ icon: some View, _ title: String, _ detail: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: Theme.inset) {
            icon
            SettingRow(title, detail, control: control)
        }
    }

    @ViewBuilder private func icon(_ item: ExtensionManager.Installed) -> some View {
        if let icon = item.context.webExtension.icon(for: CGSize(width: 32, height: 32)) {
            Image(nsImage: icon).resizable().frame(width: 24, height: 24)
        } else {
            ColorTile(symbol: "puzzlepiece.extension", color: Palette.purple)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "Choose an extension folder, .zip, .crx or .xpi file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        install { try await browser.extensions.install(from: url) }
    }

    private func install(_ work: @escaping () async throws -> Void) {
        problem = nil
        isInstalling = true
        Task {
            do { try await work() } catch { problem = error.localizedDescription }
            isInstalling = false
        }
    }
}

// MARK: Import

struct ImportSettings: View {
    @Environment(Browser.self) private var browser
    @State private var profiles: [BrowserProfile] = []
    @State private var busy: URL?
    @State private var results: [URL: String] = [:]

    var body: some View {
        Groups {
            Section {
                if profiles.isEmpty { Text("No other browsers found").foregroundStyle(.secondary) }
                ForEach(profiles) { profile in
                    SettingRow(profile.name, results[profile.folder] ?? "Bookmarks and history") {
                        if busy == profile.folder { ProgressView().controlSize(.small) } else { Button("Import") { run(profile) }.buttonStyle(.standard).disabled(busy != nil) }
                    }
                }
            } header: { Text("From this Mac") } footer: { Text("Pontil only reads the other browser's files and never changes them. Importing twice doesn't create copies.") }
            Section("From a file") {
                SettingRow("Bookmarks file", results[URL(filePath: "/")] ?? "The bookmarks.html file that every browser can export") {
                    Button("Choose File…") { chooseFile() }.buttonStyle(.standard)
                }
            }
        }
        .task { profiles = await Self.find() }
    }

    @concurrent static func find() async -> [BrowserProfile] { BrowserImport.profiles() }
    @concurrent static func read(_ profile: BrowserProfile) async throws -> ImportedData { try BrowserImport.read(profile) }

    static func run(_ profile: BrowserProfile, into browser: Browser) async -> String {
        do {
            let data = try await read(profile)
            let bookmarks = browser.add(data.bookmarks)
            try await browser.database.importHistory(data.history)
            browser.sync.changed()
            return "Imported \(bookmarks) bookmarks and \(data.history.count) pages of history."
        } catch {
            return profile.family == .safari
                ? "macOS protects Safari's data. In Safari, choose File › Export, then use “Bookmarks file” below."
                : "\(profile.name)'s data couldn't be read."
        }
    }

    private func run(_ profile: BrowserProfile) {
        busy = profile.folder
        Task {
            results[profile.folder] = await Self.run(profile, into: browser)
            busy = nil
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html]
        guard panel.runModal() == .OK, let file = panel.url, let text = try? String(contentsOf: file, encoding: .utf8) else { return }
        results[URL(filePath: "/")] = "Imported \(browser.add(BookmarkImport.html(text))) bookmarks."
    }
}

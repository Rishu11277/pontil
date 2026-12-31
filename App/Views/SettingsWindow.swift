import AppKit
import Observation
import PontilCore
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case general, appearance, tabs, pages, privacy, passwords, account, shortcuts, extensions, importing
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .appearance: "Appearance"
        case .tabs: "Tabs"
        case .pages: "Pages"
        case .privacy: "Privacy"
        case .passwords: "Passwords"
        case .account: "Account and Sync"
        case .shortcuts: "Shortcuts and Gestures"
        case .extensions: "Extensions"
        case .importing: "Import"
        }
    }
    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .appearance: "paintbrush"
        case .tabs: "square.on.square"
        case .pages: "doc.richtext"
        case .privacy: "hand.raised"
        case .passwords: "key"
        case .account: "arrow.triangle.2.circlepath"
        case .shortcuts: "keyboard"
        case .extensions: "puzzlepiece.extension"
        case .importing: "square.and.arrow.down"
        }
    }
    var color: Color {
        switch self {
        case .general: .gray
        case .appearance: .pink
        case .tabs: .orange
        case .pages: .teal
        case .privacy: .blue
        case .passwords: .yellow
        case .account: .green
        case .shortcuts: .indigo
        case .extensions: .purple
        case .importing: .brown
        }
    }
    /// What each page contains, so search finds a setting without knowing where it lives.
    var contents: String {
        switch self {
        case .general: "search engine brave google suggestions default browser startup restore windows new tab downloads folder save quit updates global shortcut"
        case .appearance: "theme light dark layout sidebar top tabs page frame glass frosted clear density compact roomy roundness corners color tint strength address buttons toolbar start page orb"
        case .tabs: "new tab position links background close buttons sleep memory peek recent order window last"
        case .pages: "zoom font size autoplay video sound javascript predictions print backgrounds tab key inspector developer reader paper width"
        case .privacy: "ads trackers block https secure fraud phishing pop-ups popups clean links history clear data cookies cache quit location camera"
        case .passwords: "passwords logins save autofill csv import touch id"
        case .account: "account sync sign in recovery key username encryption macs devices server"
        case .shortcuts: "keyboard shortcuts keys gestures swipe pinch trackpad"
        case .extensions: "extensions add-ons plugins crx zip chrome"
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
    private static var window: NSWindow?

    static func show(_ section: SettingsSection? = nil) {
        if let section { SettingsNavigation.shared.section = section }
        if window == nil {
            let host = NSHostingController(rootView: SettingsRoot().environment(Browser.shared))
            let new = NSWindow(contentViewController: host)
            new.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            new.titlebarAppearsTransparent = true
            new.toolbarStyle = .unified
            new.title = "Settings"
            new.setContentSize(NSSize(width: 820, height: 620))
            new.minSize = NSSize(width: 720, height: 480)
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

struct SettingsRoot: View {
    @Bindable private var navigation = SettingsNavigation.shared

    private var sections: [SettingsSection] {
        let words = navigation.query.lowercased().split(separator: " ")
        return SettingsSection.allCases.filter { section in
            words.allSatisfy { section.contents.contains($0) || section.title.lowercased().contains($0) }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(sections, selection: $navigation.section) { section in
                Label {
                    Text(section.title)
                } icon: {
                    Image(systemName: section.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(section.color.gradient, in: .rect(cornerRadius: 6))
                }
                .padding(.vertical, 2)
            }
            .searchable(text: $navigation.query, placement: .sidebar, prompt: "Search settings")
            .navigationSplitViewColumnWidth(215)
            .overlay { if sections.isEmpty { ContentUnavailableView.search(text: navigation.query) } }
        } detail: {
            Form {
                switch navigation.section ?? .general {
                case .general: GeneralSettings()
                case .appearance: AppearanceSettings()
                case .tabs: TabSettings()
                case .pages: PageSettings()
                case .privacy: PrivacySettings()
                case .passwords: PasswordSettings()
                case .account: AccountSettings()
                case .shortcuts: ShortcutSettings()
                case .extensions: ExtensionSettings()
                case .importing: ImportSettings()
                }
            }
            .formStyle(.grouped).navigationTitle((navigation.section ?? .general).title)
        }
        .onChange(of: navigation.query) {
            if let section = navigation.section, !sections.contains(section), let first = sections.first { navigation.section = first }
        }
    }
}

private struct Explained: View {
    let title: String
    let detail: String
    init(_ title: String, _ detail: String) {
        self.title = title
        self.detail = detail
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: General

private struct GeneralSettings: View {
    @Environment(Browser.self) private var browser
    @State private var isDefault = DefaultBrowser.isPontil

    var body: some View {
        @Bindable var browser = browser
        Section {
            LabeledContent {
                if isDefault { Label("Default", systemImage: "checkmark.circle.fill").foregroundStyle(.green) } else { Button("Make Default…") { DefaultBrowser.request() } }
            } label: { Explained("Default browser", "Links from other apps open in Pontil.") }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = DefaultBrowser.isPontil }
        Section("Search") {
            Picker("Search engine", selection: $browser.settings.searchEngine) { ForEach(SearchEngine.allCases) { Text($0.name).tag($0) } }
            if browser.settings.searchEngine == .custom {
                TextField("Search address", text: $browser.settings.customSearch, prompt: Text("https://example.com/search?q=%s"))
                if SearchEngine.customURL(browser.settings.customSearch, for: "x") == nil {
                    Text("Put %s where the search words go. Until then, Pontil uses Brave Search.").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                Toggle(isOn: $browser.settings.showsSuggestions) { Explained("Show suggestions", "Sends what you type to \(browser.settings.searchEngine.name). Never in private windows.") }
            }
        }
        Section("Windows") {
            Picker("When Pontil opens", selection: $browser.settings.startup) {
                Text("Bring back my last windows").tag(SharedSettings.Startup.restore)
                Text("Start fresh").tag(SharedSettings.Startup.fresh)
            }
            Picker("New tabs show", selection: $browser.settings.newTab) {
                Text("The command bar").tag(SharedSettings.NewTab.commandBar)
                Text("The start page").tag(SharedSettings.NewTab.startPage)
            }
            Picker(selection: $browser.settings.globalShortcut) {
                ForEach(GlobalShortcut.Choice.allCases) { Text($0.name).tag($0.rawValue) }
            } label: { Explained("Open Pontil from any app", "Brings up the command bar wherever you are.") }
            Toggle("Ask before quitting", isOn: $browser.settings.confirmsQuit)
        }
        Section("Downloads") {
            LabeledContent("Save files to") {
                HStack {
                    Text(DownloadCenter.folder.lastPathComponent).foregroundStyle(.secondary)
                    Button("Choose…") { chooseFolder() }
                    if !browser.settings.downloadFolder.isEmpty { Button("Reset") { browser.settings.downloadFolder = "" } }
                }
            }
            Toggle("Ask where to save each file", isOn: $browser.settings.asksWhereToSave)
        }
        Section {
            Toggle(isOn: $browser.settings.checksForUpdates) { Explained("Check for updates daily", "You have version \(UpdateChecker.currentVersion).") }
            Button("Check Now") { Task { await UpdateChecker.check(isManual: true) } }
        }
        Section { ResetButton() }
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

private struct ResetButton: View {
    @Environment(Browser.self) private var browser
    @State private var asks = false
    var body: some View {
        Button("Reset All Settings…") { asks = true }
            .confirmationDialog("Reset every setting to its default?", isPresented: $asks) {
                Button("Reset Settings", role: .destructive) { withAnimation(Theme.spring) { browser.settings = SharedSettings() } }
            } message: { Text("Your bookmarks, history, passwords and Spaces stay. This also applies to your other Macs.") }
    }
}

// MARK: Appearance

private struct AppearanceSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        Section {
            HStack(spacing: 14) {
                LayoutChoice(title: "Sidebar", isChosen: browser.settings.layout == .sidebar, isTop: false) { withAnimation(Theme.spring) { browser.settings.layout = .sidebar } }
                LayoutChoice(title: "Tabs on Top", isChosen: browser.settings.layout == .top, isTop: true) { withAnimation(Theme.spring) { browser.settings.layout = .top } }
            }
            .frame(maxWidth: .infinity).padding(.vertical, 6)
            Picker("Appearance", selection: $browser.settings.theme) {
                Text("Match macOS").tag(SharedSettings.Theme.system)
                Text("Light").tag(SharedSettings.Theme.light)
                Text("Dark").tag(SharedSettings.Theme.dark)
            }
        }
        Section("Shape") {
            Picker("Pages", selection: $browser.settings.pageFrame.animation(Theme.spring)) {
                Text("Float in a rounded frame").tag(SharedSettings.PageFrame.floating)
                Text("Fill the window").tag(SharedSettings.PageFrame.edgeToEdge)
            }
            LabeledContent("Corners") { Slider(value: $browser.settings.roundness, in: 0...1) { EmptyView() } minimumValueLabel: { Text("Square") } maximumValueLabel: { Text("Round") }.font(.callout).frame(width: 300) }
            Picker("Spacing", selection: $browser.settings.density) {
                Text("Compact").tag(SharedSettings.Density.compact)
                Text("Regular").tag(SharedSettings.Density.regular)
                Text("Roomy").tag(SharedSettings.Density.roomy)
            }
            .pickerStyle(.segmented)
        }
        Section("Glass and color") {
            Picker("Glass", selection: $browser.settings.glass) {
                Text("Frosted").tag(SharedSettings.Glass.frosted)
                Text("Clear").tag(SharedSettings.Glass.clear)
            }
            .pickerStyle(.segmented)
            LabeledContent { Slider(value: $browser.settings.tintStrength, in: 0...1).frame(width: 260) } label: { Explained("Space color", "How much of a Space's color shows through.") }
        }
        Section("Details") {
            Toggle("Show the full address", isOn: $browser.settings.showsFullAddress)
            Toggle("Show where links lead", isOn: $browser.settings.showsLinkAddresses)
            ForEach(ToolButtons.Item.allCases) { item in
                Toggle("Show the \(item.name) button", isOn: Binding(
                    get: { !browser.settings.hiddenButtons.contains(item.rawValue) },
                    set: { if $0 { browser.settings.hiddenButtons.remove(item.rawValue) } else { browser.settings.hiddenButtons.insert(item.rawValue) } }))
            }
        }
        Section("Start page") {
            Toggle("Show the glass orb", isOn: $browser.settings.startShowsOrb)
            Toggle("Show pinned pages", isOn: $browser.settings.startShowsPins)
            Toggle("Show tabs from other Macs", isOn: $browser.settings.startShowsOtherMacs)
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
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 10).fill(.tint.opacity(0.18))
                    if isTop {
                        VStack(spacing: 5) {
                            Capsule().fill(.background).frame(height: 12)
                            RoundedRectangle(cornerRadius: 6).fill(.background)
                        }
                        .padding(7)
                    } else {
                        HStack(spacing: 5) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(0..<4) { Capsule().fill(.secondary.opacity($0 == 1 ? 0.7 : 0.3)).frame(width: 26, height: 5) }
                            }
                            .padding(6).frame(maxHeight: .infinity, alignment: .top).background(.background.opacity(0.7), in: .rect(cornerRadius: 6))
                            RoundedRectangle(cornerRadius: 6).fill(.background)
                        }
                        .padding(7)
                    }
                }
                .frame(width: 168, height: 104)
                .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(isChosen ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator), lineWidth: isChosen ? 3 : 1) }
                Text(title).fontWeight(isChosen ? .semibold : .regular)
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
        Section("Opening") {
            Picker("New tabs go", selection: $browser.settings.newTabPosition) {
                Text("After the current tab").tag(SharedSettings.NewTabPosition.afterCurrent)
                Text("To the end").tag(SharedSettings.NewTabPosition.end)
            }
            Toggle(isOn: $browser.settings.opensLinksInFront) { Explained("⌘-click opens links in front", "Hold ⇧ as well to do the opposite.") }
            Toggle(isOn: $browser.settings.shiftClickPeeks) { Explained("⇧-click peeks at a link", "Opens the page over the current one, for a quick look.") }
        }
        Section("Switching and closing") {
            Toggle(isOn: $browser.settings.switchesTabsByRecency) { Explained("\(Command.nextTab.combo?.symbols ?? "⌃⇥") goes to the last tab you used", "Press it again to flip back. When off, it goes down the list.") }
            Toggle("Always show close buttons", isOn: $browser.settings.alwaysShowsCloseButtons)
            Toggle("Close the window with its last tab", isOn: $browser.settings.closesWindowWithLastTab)
        }
        Section("Memory") {
            Picker(selection: $browser.settings.sleepAfterMinutes) {
                Text("After 5 minutes").tag(5)
                Text("After 15 minutes").tag(15)
                Text("After 30 minutes").tag(30)
                Text("After 1 hour").tag(60)
                Text("After 4 hours").tag(240)
                Text("Only when memory runs low").tag(0)
            } label: { Explained("Put unused tabs to sleep", "A sleeping tab uses no memory. It reopens where you left it.") }
            Button("Put Other Tabs to Sleep Now") { browser.activeWindow?.sleepOthers() }.disabled(browser.activeWindow == nil)
        }
    }
}

// MARK: Pages

private struct PageSettings: View {
    @Environment(Browser.self) private var browser

    var body: some View {
        @Bindable var browser = browser
        Section("Size") {
            Picker("Page zoom", selection: $browser.settings.defaultZoom) {
                ForEach([0.75, 0.8, 0.9, 1, 1.1, 1.25, 1.5, 1.75, 2], id: \.self) { Text($0, format: .percent).tag($0) }
            }
            LabeledContent {
                Button(browser.settings.zoomBySite.isEmpty ? "Reset" : "Reset \(browser.settings.zoomBySite.count)") { browser.settings.zoomBySite = [:] }.disabled(browser.settings.zoomBySite.isEmpty)
            } label: { Explained("Sites with their own zoom", "Pontil remembers the size you choose for each site.") }
            Picker("Smallest text", selection: $browser.settings.minimumFontSize) {
                Text("Any size").tag(0)
                ForEach([9, 10, 11, 12, 14, 16, 18, 20, 24], id: \.self) { Text("\($0) points").tag($0) }
            }
        }
        Section("Reader") {
            Picker("Font", selection: $browser.settings.readerFont) { ForEach(SharedSettings.ReaderFont.allCases, id: \.self) { Text($0.name).tag($0) } }
            Stepper("Text size: \(browser.settings.readerSize) points", value: $browser.settings.readerSize, in: 14...32)
            Picker("Page", selection: $browser.settings.readerPaper) { ForEach(SharedSettings.ReaderPaper.allCases, id: \.self) { Text($0.name).tag($0) } }
            Picker("Width", selection: $browser.settings.readerWidth) { ForEach(SharedSettings.ReaderWidth.allCases, id: \.self) { Text($0.name).tag($0) } }.pickerStyle(.segmented)
        }
        Section {
            Picker("Videos start by themselves", selection: $browser.settings.autoplay) {
                Text("Always").tag(SharedSettings.Autoplay.all)
                Text("Only without sound").tag(SharedSettings.Autoplay.silent)
                Text("Never").tag(SharedSettings.Autoplay.never)
            }
            Toggle("Predict words while typing", isOn: $browser.settings.predictsText)
            Toggle("Print page backgrounds", isOn: $browser.settings.printsBackgrounds)
            Toggle("Tab key moves between links", isOn: $browser.settings.tabKeyFocusesLinks)
        } header: { Text("Behavior") } footer: { Text("Video and prediction changes apply to newly opened tabs.").foregroundStyle(.secondary) }
        Section("Advanced") {
            Toggle(isOn: $browser.settings.runsJavaScript) { Explained("Allow JavaScript", "Most websites stop working without it.") }
            Toggle("Allow the Web Inspector", isOn: $browser.settings.allowsInspector)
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
        Section("Protection") {
            Toggle(isOn: $browser.settings.blocksAds) { Explained("Block ads and trackers", status) }
            if case .updating = browser.blocker.status { ProgressView().controlSize(.small) } else { Button("Update Block Lists") { browser.blocker.updateNow() } }
            if !browser.settings.allowedSites.isEmpty {
                DisclosureGroup("Allowed on \(browser.settings.allowedSites.count) sites") {
                    ForEach(browser.settings.allowedSites.sorted(), id: \.self) { site in
                        LabeledContent(site) { Button("Block Again") { browser.settings.allowedSites.remove(site) } }
                    }
                }
            }
            Picker(selection: $browser.settings.httpsMode) {
                Text("When possible").tag(SharedSettings.HTTPSMode.prefer)
                Text("Always, or don't open the page").tag(SharedSettings.HTTPSMode.strict)
                Text("Only when the site asks").tag(SharedSettings.HTTPSMode.off)
            } label: { Explained("Use encrypted connections", "Stops others on the network from reading pages.") }
            Toggle(isOn: $browser.settings.warnsAboutFraud) { Explained("Warn about dangerous sites", "Checks addresses against known fraud lists.") }
            Toggle("Let sites open windows by themselves", isOn: $browser.settings.allowsPopUps)
            Toggle(isOn: $browser.settings.cleansLinks) { Explained("Remove trackers from copied links", "Drops codes such as utm_source and fbclid.") }
        }
        Section("History") {
            Toggle("Remember pages I visit", isOn: $browser.settings.remembersHistory)
            Toggle(isOn: $browser.settings.clearsOnQuit) { Explained("Clear history and website data when I quit", "Signs you out of websites every time.") }
        }
        Section {
            Picker("From", selection: $range) { ForEach(Range.allCases) { Text($0.rawValue).tag($0) } }
            Toggle("History", isOn: $clearsHistory)
            Toggle(isOn: $clearsData) { Explained("Cookies and website data", "Signs you out of most websites.") }
            HStack {
                Button("Clear Now…") { asks = true }.disabled(isClearing || !(clearsHistory || clearsData))
                if isClearing { ProgressView().controlSize(.small) }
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
        } header: { Text("Clear browsing data") }
    }

    private var status: String {
        switch browser.blocker.status {
        case .starting, .updating: "Preparing the lists…"
        case .basic: "Using the built-in list. The full lists load when you're online."
        case .ready(let rules, let updated): "\(rules.formatted()) rules, updated \(updated.formatted(.relative(presentation: .named)))."
        case .failed: "The lists couldn't be downloaded. Pontil will try again."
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
        Section {
            Toggle(isOn: $browser.settings.savesPasswords) { Explained("Offer to save and fill passwords", "Encrypted on this Mac, and again before syncing.") }
            LabeledContent {
                Button("Choose File…") { importFile() }
            } label: { Explained("Import passwords", "Reads the CSV file that Chrome, Safari, Firefox and password managers export.") }
            if let message { Text(message).foregroundStyle(.secondary) }
        }
        Section {
            if vault.isLocked {
                Label("macOS didn't let Pontil open its Keychain item. Quit and reopen Pontil to try again.", systemImage: "lock.trianglebadge.exclamationmark")
            } else if vault.logins.isEmpty {
                Text("No saved passwords.").foregroundStyle(.secondary)
            } else {
                TextField("Search", text: $query, prompt: Text("Search passwords"))
                ForEach(vault.logins.filter { query.isEmpty || $0.host.localizedCaseInsensitiveContains(query) || $0.username.localizedCaseInsensitiveContains(query) }) { login in
                    LabeledContent {
                        HStack {
                            if shown?.id == login.id { Text(shown?.password ?? "").font(.system(.body, design: .monospaced)).textSelection(.enabled) }
                            Button("Show", systemImage: shown?.id == login.id ? "eye.slash" : "eye") { toggle(login) }
                            Button("Copy", systemImage: "doc.on.doc") { copy(login) }
                            Button("Delete", systemImage: "trash") { Task { await vault.remove(login) } }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                    } label: {
                        HStack {
                            AddressIcon(url: URL(string: "https://\(login.host)")!, size: 20)
                            Explained(login.host, login.username.isEmpty ? "No username" : login.username)
                        }
                    }
                }
            }
        } header: { Text("Saved passwords") }
        if !browser.settings.neverSaveSites.isEmpty {
            Section("Never saved") {
                ForEach(browser.settings.neverSaveSites.sorted(), id: \.self) { site in
                    LabeledContent(site) { Button("Remove") { browser.settings.neverSaveSites.remove(site) } }
                }
            }
        }
        Section {}.task { await vault.load() }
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
        Section("Gestures") {
            Toggle("Swipe with two fingers to go back and forward", isOn: $browser.settings.swipeNavigates)
            Toggle("Swipe over the sidebar to change Space", isOn: $browser.settings.swipeSwitchesSpaces)
            Toggle("Pinch to zoom pages", isOn: $browser.settings.pinchZooms)
        }
        Section {
            Text("Click a shortcut, then press the new keys. Press ⌫ to remove it or ⎋ to cancel.").foregroundStyle(.secondary)
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if !browser.settings.shortcuts.isEmpty { Button("Restore Original Shortcuts") { browser.settings.shortcuts = [:] } }
        }
        ForEach(Command.Group.allCases, id: \.self) { group in
            Section(group.rawValue) {
                ForEach(Command.allCases.filter { $0.group == group }) { command in
                    LabeledContent(command.title.replacing("…", with: "")) {
                        HStack {
                            if browser.settings.shortcuts[command.rawValue] != nil {
                                Button("Undo", systemImage: "arrow.uturn.backward") { browser.settings.shortcuts[command.rawValue] = nil }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Use the original shortcut")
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
            Text(isRecording ? "Press keys…" : combo?.symbols ?? "None").monospacedDigit()
                .foregroundStyle(isRecording ? AnyShapeStyle(.tint) : combo == nil ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
                .frame(minWidth: 84).padding(.vertical, 4).padding(.horizontal, 8)
                .background(.primary.opacity(0.06), in: .capsule)
                .overlay { if isRecording { Capsule().strokeBorder(.tint, lineWidth: 2) } }
        }
        .buttonStyle(.plain)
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

    var body: some View {
        let manager = browser.extensions
        Section {
            LabeledContent {
                Button("Add Extension…") { choose() }.disabled(isInstalling)
            } label: { Explained("Add from a file", "Choose an extension's folder, .zip or .crx. Extensions made for Safari work best, and many made for Chrome do too.") }
            if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
        }
        Section("Installed") {
            if manager.installed.isEmpty { Text("No extensions yet.").foregroundStyle(.secondary) }
            ForEach(manager.installed) { item in
                LabeledContent {
                    HStack {
                        if item.isEnabled, item.context.optionsPageURL != nil { Button("Options") { manager.openOptions(for: item) } }
                        Button("Remove", systemImage: "trash") { manager.remove(item) }.labelStyle(.iconOnly).buttonStyle(.borderless).help("Remove")
                        Toggle("On", isOn: Binding(get: { item.isEnabled }, set: { manager.setEnabled($0, for: item) })).labelsHidden().toggleStyle(.switch)
                    }
                } label: {
                    HStack {
                        if let icon = item.context.webExtension.icon(for: CGSize(width: 32, height: 32)) { Image(nsImage: icon).resizable().frame(width: 28, height: 28) } else { Image(systemName: "puzzlepiece.extension").frame(width: 28) }
                        Explained(item.name, item.context.webExtension.displayDescription ?? "Version \(item.version)")
                    }
                }
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.message = "Choose an extension folder, .zip or .crx file."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        problem = nil
        isInstalling = true
        Task {
            do { try await browser.extensions.install(from: url) } catch { problem = error.localizedDescription }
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
        Section {
            if profiles.isEmpty { Text("No other browsers found.").foregroundStyle(.secondary) }
            ForEach(profiles) { profile in
                LabeledContent {
                    if busy == profile.folder { ProgressView().controlSize(.small) } else { Button("Import") { run(profile) }.disabled(busy != nil) }
                } label: { Explained(profile.name, results[profile.folder] ?? "Bookmarks and history") }
            }
        } footer: { Text("Pontil only reads the other browser's files. It never changes them. Importing twice doesn't create copies.").foregroundStyle(.secondary) }
        Section {
            LabeledContent {
                Button("Choose File…") { chooseFile() }
            } label: { Explained("Bookmarks file", "The bookmarks.html file that every browser can export.") }
            if let text = results[URL(filePath: "/")] { Text(text).foregroundStyle(.secondary) }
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

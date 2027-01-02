import AppKit
import Observation
import PontilCore
import SwiftUI
import WebKit

/// Everything that is shared between windows: Spaces, pins, bookmarks, settings and services.
@Observable
final class Browser {
    static let shared = Browser()

    @ObservationIgnored let database: Database
    @ObservationIgnored let folder: URL
    /// Set when the saved data could not be opened, so nothing is overwritten silently.
    private(set) var isTemporary = false

    private(set) var spaces: [Space] = []
    private(set) var pins: [Pin] = []
    private(set) var bookmarks: [Bookmark] = []
    /// Pages to read later, the newest first.
    private(set) var savedPages: [SavedPage] = []
    /// The person's own styles and scripts.
    private(set) var snippets: [Snippet] = []
    private(set) var otherMacs: [DeviceTabs] = []
    var settings = SharedSettings() { didSet { if settings != oldValue { settingsChanged(from: oldValue) } } }

    private(set) var windows: [WindowModel] = []
    private(set) var activeWindow: WindowModel?
    /// Window models only point back weakly, so this is what keeps each controller alive.
    @ObservationIgnored private var controllers: [UUID: BrowserWindowController] = [:]

    let downloads = DownloadCenter()
    let blocker: ContentBlocker
    let icons: IconStore
    let extensions: ExtensionManager
    let passwords: PasswordVault
    @ObservationIgnored let keeper: SafeKeeper
    let copies: PageCopies
    let sync: SyncService

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var sweepTask: Task<Void, Never>?
    @ObservationIgnored private var memoryPressure: (any DispatchSourceMemoryPressure)?
    @ObservationIgnored private var isApplyingSync = false
    @ObservationIgnored private var bookmarkedURLs: Set<URL> = []
    @ObservationIgnored private var isPrepared = false
    @ObservationIgnored private var waitingPages: [CheckedContinuation<Void, Never>] = []

    private init() {
        folder = Demo.dataFolder ?? URL.applicationSupportDirectory.appending(path: "Pontil", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let stored = try? Database(url: folder.appending(path: "Pontil.sqlite")) {
            database = stored
        } else {
            // An in-memory database cannot fail to open short of the system being out of memory.
            database = try! Database(url: nil)
            isTemporary = true
        }
        let caches = Demo.dataFolder ?? URL.cachesDirectory.appending(path: "Pontil", directoryHint: .isDirectory)
        blocker = ContentBlocker(folder: folder.appending(path: "Filters", directoryHint: .isDirectory))
        icons = IconStore(folder: caches.appending(path: "Icons", directoryHint: .isDirectory))
        let keeper = SafeKeeper(database: database)
        self.keeper = keeper
        let sync = SyncService(database: database, keeper: keeper)
        self.sync = sync
        extensions = ExtensionManager(
            folder: folder.appending(path: "Extensions", directoryHint: .isDirectory), database: database, changed: { sync.changed() })
        copies = PageCopies(folder: folder.appending(path: "Reading", directoryHint: .isDirectory))
        passwords = PasswordVault(database: database, keeper: keeper, changed: { sync.changed() })
    }

    // MARK: Life cycle

    func start() async {
        blocker.open()
        await reload(Set(RecordKind.allCases))
        if spaces.isEmpty {
            // Fixed identifiers, so two new Macs that sign in to one account share these instead of doubling them.
            let first = Space(id: UUID(uuidString: "00000000-0000-4000-8000-000000000001")!, name: "Home", symbol: "house", tint: .cobalt, order: 0)
            spaces = [first]
            // Dated in the past, so an account's existing copy always wins over this default.
            try? await database.save(first, kind: .space, id: first.id.uuidString, at: Date(timeIntervalSince1970: 1))
        }
        Opening.mark("data")
        GlobalShortcut.shared.register(settings.globalShortcut)
        MainMenu.install(isComplete: false)
        applyTheme()
        prepare()
        downloads.restore(from: folder)
        restoreSession()
        sync.start { [weak self] kinds in
            await self?.prepared()
            await self?.applySync(kinds)
        }
        sweepTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60), tolerance: .seconds(20))
                self?.sweep()
            }
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.sweep(isUrgent: true) }
        }
        source.activate()
        memoryPressure = source
        Task { await checkForUpdates() }
        if isTemporary {
            let alert = NSAlert()
            alert.messageText = "Pontil can't open its saved data."
            alert.informativeText = "You can browse, but nothing will be remembered after you quit. The data is in \(folder.path(percentEncoded: false))."
            alert.runModal()
        }
    }

    /// Ad blocking and extensions get ready while the window is already there.
    private func prepare() {
        let blocking = Task { await blocker.start() }
        let adding = Task { await extensions.loadInstalled() }
        Task {
            await blocking.value
            Opening.mark("ad blocker")
            await adding.value
            Opening.mark("extensions")
            finishPreparing()
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            finishPreparing()
        }
    }

    private func finishPreparing() {
        isPrepared = true
        let pages = waitingPages
        waitingPages = []
        for page in pages { page.resume() }
    }

    /// The first pages wait for ad blocking and extensions, but only for a moment.
    func prepared() async {
        if !isPrepared { await withCheckedContinuation { waitingPages.append($0) } }
    }

    private func applyTheme() {
        NSApp.appearance = switch settings.theme {
        case .system: nil
        case .light: NSAppearance(named: .aqua)
        case .dark: NSAppearance(named: .darkAqua)
        }
    }

    func finish() async {
        saveTask?.cancel()
        await downloads.pauseAll()
        await save()
        if settings.clearsOnQuit { await clear(since: nil, history: true, websiteData: true) }
        await sync.flush()
    }

    // MARK: Windows

    var regularWindow: WindowModel? {
        if let activeWindow, !activeWindow.isPrivate { return activeWindow }
        return windows.last { !$0.isPrivate }
    }

    @discardableResult
    func openWindow(isPrivate: Bool = false, frame: NSRect? = nil) -> WindowModel {
        let model = WindowModel(isPrivate: isPrivate, spaceID: activeWindow?.spaceID ?? spaces.first?.id ?? UUID())
        if let width = activeWindow?.sidebarWidth { model.sidebarWidth = width }
        show(model, frame: frame)
        return model
    }

    /// The color of the Space in front, for windows that belong to no Space.
    var accent: Color { activeWindow.flatMap { $0.isPrivate ? nil : $0.tint } ?? spaces.first?.tint.color ?? Palette.blue }

    var canReopenWindow: Bool { !closedWindows.isEmpty }

    /// Brings back the window that was closed last, or opens an empty one.
    func reopenWindow() {
        guard let snapshot = closedWindows.popLast() else {
            openWindow()
            return
        }
        show(WindowModel(snapshot: snapshot, spaces: spaces, pins: pins), frame: snapshot.frame)
    }

    private func show(_ model: WindowModel, frame: NSRect?) {
        let controller = BrowserWindowController(model: model, frame: frame)
        controllers[model.id] = controller
        model.controller = controller
        windows.append(model)
        if frame == nil, let previous = activeWindow?.controller?.window, let window = controller.window {
            window.setFrameTopLeftPoint(previous.cascadeTopLeft(from: NSPoint(x: previous.frame.minX, y: previous.frame.maxY)))
        }
        controller.showWindow(nil)
        activeWindow = model
        extensions.didOpen(window: model)
    }

    func didFocus(_ model: WindowModel) {
        activeWindow = model
        extensions.didFocus(window: model)
    }

    func didClose(_ model: WindowModel) {
        if !model.isPrivate {
            let snapshot = model.snapshot()
            if !snapshot.tabs.isEmpty { closedWindows.append(snapshot) }
            if closedWindows.count > 10 { closedWindows.removeFirst() }
        }
        model.close()
        extensions.didClose(window: model)
        windows.removeAll { $0 === model }
        // The window is still in the middle of closing. Let go once it is done.
        Task { controllers[model.id] = nil }
        if activeWindow === model { activeWindow = windows.last }
        if model.isPrivate, !windows.contains(where: \.isPrivate) { downloads.forgetPrivate() }
        scheduleSave()
    }

    func window(containing tab: Tab) -> WindowModel? { windows.first { $0.contains(tab) } }

    func tab(for webView: WKWebView) -> Tab? {
        for window in windows {
            if let tab = window.allTabs.first(where: { $0.webView === webView }) { return tab }
        }
        return nil
    }

    // MARK: Session

    private nonisolated struct Session: Codable { var windows: [WindowSnapshot] }
    @ObservationIgnored private var closedWindows: [WindowSnapshot] = []
    private var sessionFile: URL { folder.appending(path: "Session.json") }

    private func restoreSession() {
        guard let data = try? Data(contentsOf: sessionFile), let session = try? JSONDecoder().decode(Session.self, from: data)
        else { return }
        // After an update, the windows always come back.
        let isUpdated = UserDefaults.standard.bool(forKey: "opensAfterUpdate")
        UserDefaults.standard.removeObject(forKey: "opensAfterUpdate")
        guard settings.startup == .restore || isUpdated else {
            // Starting fresh still offers the last window from the Dock icon.
            closedWindows = session.windows.filter { !$0.tabs.isEmpty }
            return
        }
        for snapshot in session.windows {
            let model = WindowModel(snapshot: snapshot, spaces: spaces, pins: pins)
            show(model, frame: snapshot.frame ?? .zero)
        }
    }

    func scheduleSave() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled else { return }
            self?.saveTask = nil
            await self?.save()
        }
    }

    private func save() async {
        let regular = windows.filter { !$0.isPrivate }
        var snapshots = regular.map { $0.snapshot() }
        // Closing the last window does not lose its tabs.
        if snapshots.isEmpty, let last = closedWindows.last { snapshots = [last] }
        let session = Session(windows: snapshots), file = sessionFile
        await Task.detached(priority: .utility) {
            guard let data = try? JSONEncoder().encode(session) else { return }
            try? data.write(to: file, options: .atomic)
        }.value

        let open = regular.flatMap(\.tabs).compactMap { tab in
            tab.url.flatMap { $0.isWeb ? DeviceTabs.Item(url: $0, title: tab.displayTitle) : nil }
        }
        let mine = DeviceTabs(id: Device.id, name: Device.name, tabs: Array(open.prefix(100)))
        await store { try await $0.save(mine, kind: .deviceTabs, id: mine.id) }
    }

    /// Pontil itself and extensions from the Chrome Web Store, each once a day at most.
    private func checkForUpdates() async {
        await Updater.shared.check(isManual: false)
        await extensions.updateFromStore()
    }

    /// Puts tabs to sleep that have been out of sight for a while. They wake where they were.
    private func sweep(isUrgent: Bool = false) {
        if !isUrgent {
            blocker.refreshIfOld()
            Task { await checkForUpdates() }
        }
        guard isUrgent || settings.sleepAfterMinutes > 0 else { return }
        var hidden: [Tab] = []
        for window in windows {
            let visible = Set(window.visibleTabs.map(\.id))
            hidden += window.tabs.filter { !visible.contains($0.id) && $0.canSleep }
        }
        let idle = hidden.map { -$0.lastActive.timeIntervalSinceNow }
        for index in TabSleep.due(idle, after: settings.sleepAfterMinutes, isUrgent: isUrgent) {
            let tab = hidden[index]
            Task { await tab.sleepIfSafe() }
        }
        if isUrgent { Task { await ContentBlocker.returnMemory() } }
    }

    // MARK: Data

    /// Runs a write in the background and lets sync know about it.
    private func store(_ work: @Sendable (Database) async throws -> Void) async {
        do {
            try await work(database)
            sync.changed()
        } catch {
            NSLog("Pontil could not save: \(error)")
        }
    }

    private func write(_ work: @escaping @Sendable (Database) async throws -> Void) {
        Task { await store(work) }
    }

    private func reload(_ kinds: Set<RecordKind>) async {
        if kinds.contains(.space) {
            let loaded: [Space] = (try? await database.load(.space)) ?? []
            if !loaded.isEmpty { spaces = loaded.sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) } }
        }
        if kinds.contains(.pin) {
            let loaded: [Pin] = (try? await database.load(.pin)) ?? []
            pins = loaded.sorted { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
        }
        if kinds.contains(.bookmark) {
            let loaded: [Bookmark] = (try? await database.load(.bookmark)) ?? []
            bookmarks = loaded.sorted { $0.createdAt > $1.createdAt }
            bookmarkedURLs = Set(bookmarks.map(\.url))
        }
        if kinds.contains(.reading) {
            let loaded: [SavedPage] = (try? await database.load(.reading)) ?? []
            savedPages = loaded.sorted { $0.savedAt > $1.savedAt }
            // Another Mac may have removed a page that has a copy here.
            let known = Set(loaded.map(\.id))
            for id in copies.ids where !known.contains(id) { copies.remove(id) }
        }
        if kinds.contains(.snippet) {
            let loaded: [Snippet] = (try? await database.load(.snippet)) ?? []
            snippets = Self.sorted(loaded)
        }
        if kinds.contains(.settings), let loaded = (try? await database.load(.settings, as: SharedSettings.self))?.first {
            isApplyingSync = true
            settings = loaded
            isApplyingSync = false
        }
        if kinds.contains(.deviceTabs) {
            let loaded: [DeviceTabs] = (try? await database.load(.deviceTabs)) ?? []
            otherMacs = loaded.filter { $0.id != Device.id && !$0.tabs.isEmpty }.sorted { $0.name < $1.name }
        }
    }

    private func applySync(_ kinds: Set<RecordKind>) async {
        await reload(kinds)
        if kinds.contains(.space) {
            for window in windows where !window.isPrivate { window.spacesChanged(spaces) }
        }
        if kinds.contains(.pin) {
            for window in windows { window.pinsChanged(pins) }
        }
        if kinds.contains(where: \.isSensitive) { await passwords.refresh() }
        if kinds.contains(.snippet) { applySnippets() }
        if kinds.contains(.extensionInfo) || kinds.contains(.extensionPart) { await extensions.applySync() }
    }

    private func settingsChanged(from old: SharedSettings) {
        blocker.settingsChanged(from: old)
        if settings.globalShortcut != old.globalShortcut { GlobalShortcut.shared.register(settings.globalShortcut) }
        if settings.shortcuts != old.shortcuts { MainMenu.install() }
        if settings.theme != old.theme { applyTheme() }
        for tab in windows.flatMap(\.allTabs) { tab.applyPreferences() }
        if settings.zoomBySite != old.zoomBySite || settings.defaultZoom != old.defaultZoom {
            for tab in windows.flatMap(\.allTabs) { tab.applyZoom() }
        }
        guard !isApplyingSync else { return }
        let value = settings
        write { try await $0.save(value, kind: .settings, id: "main") }
    }

    // MARK: Spaces

    func space(_ id: UUID) -> Space? { spaces.first { $0.id == id } }

    @discardableResult
    func addSpace(name: String, symbol: String, tint: Space.Tint, isIsolated: Bool) -> Space {
        let space = Space(name: name, symbol: symbol, tint: tint, order: (spaces.last?.order ?? 0) + 1, isIsolated: isIsolated)
        spaces.append(space)
        write { try await $0.save(space, kind: .space, id: space.id.uuidString) }
        return space
    }

    func update(_ space: Space) {
        guard let index = spaces.firstIndex(where: { $0.id == space.id }) else { return }
        spaces[index] = space
        write { try await $0.save(space, kind: .space, id: space.id.uuidString) }
    }

    /// Removes a Space with its pins and tabs. The last Space always stays.
    func remove(_ space: Space) {
        guard spaces.count > 1 else { return }
        spaces.removeAll { $0.id == space.id }
        let orphans = pins.filter { $0.spaceID == space.id }
        pins.removeAll { $0.spaceID == space.id }
        settings.linkRules.removeAll { $0.spaceID == space.id }
        for window in windows { window.spacesChanged(spaces) }
        write { database in
            for pin in orphans { try await database.remove(kind: .pin, id: pin.id.uuidString) }
            try await database.remove(kind: .space, id: space.id.uuidString)
        }
        if space.isIsolated {
            // The tabs have just let go of this store. WebKit needs a moment before it can be deleted.
            Task {
                try? await Task.sleep(for: .seconds(3))
                try? await WKWebsiteDataStore.remove(forIdentifier: space.id)
            }
        }
    }

    // MARK: Pins

    func pins(in space: UUID) -> [Pin] { pins.filter { $0.spaceID == space } }

    @discardableResult
    func pin(url: URL, title: String, in space: UUID) -> Pin {
        let pin = Pin(spaceID: space, url: url, title: title, order: (pins.map(\.order).max() ?? 0) + 1)
        pins.append(pin)
        write { try await $0.save(pin, kind: .pin, id: pin.id.uuidString) }
        return pin
    }

    func unpin(_ id: UUID) {
        pins.removeAll { $0.id == id }
        for window in windows { window.pinsChanged(pins) }
        write { try await $0.remove(kind: .pin, id: id.uuidString) }
    }

    func movePin(_ id: UUID, before target: UUID) {
        guard id != target, let moving = pins.first(where: { $0.id == id }),
            let goal = pins.first(where: { $0.id == target }), moving.spaceID == goal.spaceID
        else { return }
        var row = pins(in: goal.spaceID)
        guard let from = row.firstIndex(of: moving), let to = row.firstIndex(of: goal) else { return }
        row.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        for (index, pin) in row.enumerated() {
            var copy = pin
            copy.order = Double(index)
            if let position = pins.firstIndex(where: { $0.id == pin.id }) { pins[position] = copy }
            let moved = copy
            if moved != pin { write { try await $0.save(moved, kind: .pin, id: moved.id.uuidString) } }
        }
        pins.sort { ($0.order, $0.id.uuidString) < ($1.order, $1.id.uuidString) }
    }

    // MARK: Bookmarks

    func isBookmarked(_ url: URL?) -> Bool { url.map { _ = bookmarks.count; return bookmarkedURLs.contains($0) } ?? false }

    /// Returns whether the page is bookmarked afterwards.
    @discardableResult
    func toggleBookmark(url: URL, title: String) -> Bool {
        // Two Macs can each have bookmarked it before they synced.
        let existing = bookmarks.filter { $0.url == url }
        if !existing.isEmpty {
            existing.forEach(remove)
            return false
        }
        add([Bookmark(url: url, title: title)])
        return true
    }

    @discardableResult
    func add(_ new: [Bookmark]) -> Int {
        var fresh: [Bookmark] = []
        for bookmark in new where bookmarkedURLs.insert(bookmark.url).inserted { fresh.append(bookmark) }
        guard !fresh.isEmpty else { return 0 }
        bookmarks = (fresh + bookmarks).sorted { $0.createdAt > $1.createdAt }
        let added = fresh
        write { database in
            for bookmark in added { try await database.save(bookmark, kind: .bookmark, id: bookmark.id.uuidString) }
        }
        return fresh.count
    }

    func remove(_ bookmark: Bookmark) {
        bookmarks.removeAll { $0.id == bookmark.id }
        if !bookmarks.contains(where: { $0.url == bookmark.url }) { bookmarkedURLs.remove(bookmark.url) }
        write { try await $0.remove(kind: .bookmark, id: bookmark.id.uuidString) }
    }

    // MARK: Reading list

    func savedPage(_ url: URL?) -> SavedPage? {
        guard let url else { return nil }
        let key = SavedPage.key(url)
        return savedPages.first { SavedPage.key($0.url) == key }
    }

    @discardableResult
    func saveForLater(url: URL, title: String) -> SavedPage {
        if let page = savedPage(url) { return page }
        let page = SavedPage(url: url, title: title)
        savedPages.insert(page, at: 0)
        write { try await $0.save(page, kind: .reading, id: page.id.uuidString) }
        return page
    }

    func mark(_ page: SavedPage, isRead: Bool) {
        guard let index = savedPages.firstIndex(where: { $0.id == page.id }), savedPages[index].isRead != isRead else { return }
        savedPages[index].isRead = isRead
        let changed = savedPages[index]
        write { try await $0.save(changed, kind: .reading, id: changed.id.uuidString) }
    }

    func remove(_ page: SavedPage) {
        savedPages.removeAll { $0.id == page.id }
        copies.remove(page.id)
        write { try await $0.remove(kind: .reading, id: page.id.uuidString) }
    }

    // MARK: Styles and scripts

    private static func sorted(_ snippets: [Snippet]) -> [Snippet] {
        snippets.sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
    }

    private func applySnippets() { for tab in windows.flatMap(\.allTabs) { tab.applySnippets() } }

    /// Adds a style sheet or script, or changes the one with the same identifier.
    func save(_ snippet: Snippet) {
        snippets = Self.sorted(snippets.filter { $0.id != snippet.id } + [snippet])
        applySnippets()
        write { try await $0.save(snippet, kind: .snippet, id: snippet.id.uuidString) }
    }

    func remove(_ snippet: Snippet) {
        snippets.removeAll { $0.id == snippet.id }
        applySnippets()
        write { try await $0.remove(kind: .snippet, id: snippet.id.uuidString) }
    }

    // MARK: History

    func recordVisit(_ url: URL, title: String) {
        guard settings.remembersHistory else { return }
        write { try await $0.recordVisit(url: url, title: title) }
    }
    func updateTitle(_ title: String, for url: URL) { write { try await $0.updateTitle(title, for: url) } }
    func removeHistory(_ url: URL) async { await store { try await $0.removeHistory(url) } }

    func clear(since date: Date?, history: Bool, websiteData: Bool) async {
        if history {
            await store { try await $0.clearHistory(since: date) }
            downloads.clear(since: date)
        }
        if websiteData {
            var stores = [WKWebsiteDataStore.default()]
            stores += spaces.filter(\.isIsolated).map { WKWebsiteDataStore(forIdentifier: $0.id) }
            for store in stores {
                await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: date ?? .distantPast)
            }
            icons.clear()
        }
    }
}

/// How this Mac introduces itself to the person's other Macs.
enum Device {
    static let id: String = {
        if let id = UserDefaults.standard.string(forKey: "deviceID") { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "deviceID")
        return id
    }()
    static let name = Host.current().localizedName ?? "Mac"
}

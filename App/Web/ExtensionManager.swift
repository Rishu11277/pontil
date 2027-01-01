import AppKit
import Observation
import PontilCore
import WebKit

/// Installs and runs web extensions with WebKit's own extension support.
@Observable
final class ExtensionManager: NSObject {
    struct Installed: Identifiable {
        var info: ExtensionInfo
        var context: WKWebExtensionContext
        var isEnabled: Bool
        var id: String { info.id }
        var name: String { context.webExtension.displayName ?? info.name }
        var version: String { context.webExtension.version ?? "" }
        /// What it asks for and cannot have here.
        var warning: String? { info.safariID == nil ? ExtensionManifest(context.webExtension.manifest).warning : nil }
    }

    nonisolated struct Problem: LocalizedError {
        var errorDescription: String?
    }

    private(set) var installed: [Installed] = []
    /// Extensions from a store that are being added right now.
    private(set) var arriving: Set<StoreItem> = []
    /// Newer versions that ask for more than the person agreed to.
    private(set) var waitingUpdates: Set<String> = []
    /// Changes whenever an extension updates its button or badge.
    private(set) var actionRevision = 0
    @ObservationIgnored let controller: WKWebExtensionController
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private weak var popupAnchor: NSView?
    @ObservationIgnored private let database: Database
    @ObservationIgnored private let changed: () -> Void
    /// Larger packages stay on this Mac.
    private static let largestSyncedPackage = 8_000_000

    init(folder: URL, database: Database, changed: @escaping () -> Void) {
        self.folder = folder
        self.database = database
        self.changed = changed
        controller = WKWebExtensionController(configuration: .init(identifier: UUID(uuidString: "6A1C2D0E-7B0F-4E5E-9C55-504F4E54494C")!))
        super.init()
        controller.delegate = self
        WKWebExtension.MatchPattern.registerCustomURLScheme("chrome-extension")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func package(_ id: String) -> URL { folder.appending(path: id + ".zip") }
    private func unpacked(_ id: String) -> URL { folder.appending(path: id, directoryHint: .isDirectory) }

    func loadInstalled() async {
        let wanted = (try? await database.load(.extensionInfo, as: ExtensionInfo.self)) ?? []
        // Looking through all apps takes a moment, so it happens once.
        let safari = wanted.contains { $0.safariID != nil } ? Task { await SafariExtension.find() } : nil
        let jobs = wanted.map { info in Task { await load(info, isStarting: true, among: safari) } }
        for job in jobs { await job.value }
    }

    /// Another Mac added, removed or switched an extension.
    func applySync() async {
        let wanted = (try? await database.load(.extensionInfo, as: ExtensionInfo.self)) ?? []
        for item in installed where !wanted.contains(where: { $0.id == item.id }) { unload(item) }
        for info in wanted {
            if let item = installed.first(where: { $0.id == info.id }) {
                if item.isEnabled != info.isEnabled { setEnabled(info.isEnabled, for: item, tellOthers: false) }
            } else {
                await load(info)
            }
        }
    }

    private func sort() { installed.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending } }

    private func load(_ info: ExtensionInfo, isStarting: Bool = false, among known: Task<[SafariExtension], Never>? = nil) async {
        let item: WKWebExtension
        if let id = info.safariID {
            // The app that brings it may be missing on this Mac.
            let search = known ?? Task { await SafariExtension.find() }
            guard let source = await search.value.first(where: { $0.id == id }), let bundle = Bundle(url: source.url),
                let found = try? await WKWebExtension(appExtensionBundle: bundle)
            else { return }
            item = found
        } else {
            guard let source = await prepare(info), let found = try? await WKWebExtension(resourceBaseURL: source) else { return }
            item = found
        }
        // Another round of syncing may have loaded it meanwhile.
        guard !installed.contains(where: { $0.id == info.id }) else { return }
        start(item, info, isStarting: isStarting)
        sort()
    }

    /// The unpacked files of an extension, from this Mac, another Mac or the store.
    private func prepare(_ info: ExtensionInfo) async -> URL? {
        let file = package(info.id), files = unpacked(info.id)
        if Unpacker.isCurrent(files) { return files }
        if !FileManager.default.fileExists(atPath: file.path(percentEncoded: false)) {
            if let store = info.store {
                guard let data = try? await store.download().archive else { return nil }
                try? data.write(to: file, options: .atomic)
            } else {
                // Parts can arrive over several rounds. This runs again after each one.
                let parts = ((try? await database.load(.extensionPart, as: ExtensionPart.self)) ?? []).filter { $0.extensionID == info.id }
                guard let data = ExtensionPart.join(parts, for: info) else { return nil }
                try? data.write(to: file, options: .atomic)
            }
        }
        do {
            try await Unpacker.unpack(file, to: files)
            return files
        } catch {
            NSLog("Pontil could not unpack \(info.name): \(error)")
            return nil
        }
    }

    private func start(_ item: WKWebExtension, _ info: ExtensionInfo, isStarting: Bool) {
        let context = WKWebExtensionContext(for: item)
        context.uniqueIdentifier = info.chromeID ?? info.firefoxID ?? info.id
        // A lasting address, so what an extension's own pages store is still there the next time.
        if let base = URL(string: info.chromeID.map { "chrome-extension://\($0)/" } ?? "webkit-extension://\(info.id)/") { context.baseURL = base }
        context.isInspectable = true
        // Everything it asks for was shown and approved when it was installed.
        for permission in item.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in item.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        installed.append(Installed(info: info, context: context, isEnabled: info.isEnabled))
        guard info.isEnabled else { return }
        try? controller.load(context)
        // When Pontil opens, WebKit wakes an extension as soon as it has something to do. Until then it costs no memory.
        if item.hasBackgroundContent, !isStarting { context.loadBackgroundContent { _ in } }
    }

    // MARK: Adding

    /// Installs a folder, a .zip or a Chrome .crx after showing what it wants access to.
    func install(from source: URL, approval: ((WKWebExtension) -> Bool)? = nil) async throws {
        let archive = try await Unpacker.archive(from: source)
        try await add(archive, approval: approval ?? { self.confirm($0) })
    }

    func installed(from item: StoreItem) -> Installed? { installed.first { $0.info.store == item } }

    /// Installs an extension from the Chrome Web Store or Firefox Add-ons.
    func installFromStore(_ item: StoreItem, approval: ((WKWebExtension) -> Bool)? = nil) async throws {
        guard arriving.insert(item).inserted else { return }
        defer { arriving.remove(item) }
        let download: (archive: Data, maker: String?)
        do {
            download = try await item.download()
        } catch is ExtensionPackage.Problem {
            throw Problem(errorDescription: "The download is damaged or isn't signed by the extension's maker, so Pontil didn't add it.")
        }
        try await add(download.archive, from: item, maker: download.maker, approval: approval ?? { self.confirm($0) })
        if let id = installed(from: item)?.id { waitingUpdates.remove(id) }
    }

    /// Adds a Safari extension that an app on this Mac brings along.
    func add(_ source: SafariExtension) async throws {
        guard let bundle = Bundle(url: source.url) else { throw Problem(errorDescription: "The app that has this extension is gone.") }
        let item: WKWebExtension
        do { item = try await WKWebExtension(appExtensionBundle: bundle) } catch { throw Problem(errorDescription: "Pontil can't run this extension. \(error.localizedDescription)") }
        guard confirm(item) else { return }
        let info = ExtensionInfo(id: "safari-" + ExtensionPart.checksum(Data(source.id.utf8)).prefix(24), name: source.name, isEnabled: true, safariID: source.id)
        if let old = installed.first(where: { $0.id == info.id }) { unload(old) }
        try await database.save(info, kind: .extensionInfo, id: info.id)
        await load(info)
        changed()
    }

    private func add(_ archive: Data, from store: StoreItem? = nil, maker: String? = nil, approval: (WKWebExtension) -> Bool) async throws {
        let name = ".\(UUID().uuidString)"
        let trial = folder.appending(path: name, directoryHint: .isDirectory), trialFile = folder.appending(path: name + ".zip", directoryHint: .notDirectory)
        defer { for file in [trial, trialFile] { try? FileManager.default.removeItem(at: file) } }
        try archive.write(to: trialFile)
        try await Unpacker.unpack(trialFile, to: trial)
        guard let manifest = (try? Data(contentsOf: trial.appending(path: "manifest.json"))).flatMap(ExtensionManifest.init(_:)) else {
            throw Problem(errorDescription: "This package has no manifest.json, so it isn't an extension.")
        }
        if let refusal = manifest.refusal { throw Problem(errorDescription: refusal) }
        let item: WKWebExtension
        do {
            item = try await WKWebExtension(resourceBaseURL: trial)
        } catch {
            throw Problem(errorDescription: "This isn't an extension Pontil can run. \(error.localizedDescription)")
        }
        guard approval(item) else { return }

        // Named after the extension, so installing it again updates it, on every Mac.
        func short(_ text: String) -> String { String(ExtensionPart.checksum(Data(text.utf8)).prefix(24)) }
        var info = ExtensionInfo(id: short(item.displayName ?? "extension"), name: item.displayName ?? "Extension", isEnabled: true, checksum: ExtensionPart.checksum(archive))
        switch store {
        case .chrome(let name): (info.id, info.chromeID) = (name, name)
        case .firefox(let name): (info.id, info.firefoxID, info.firefoxName) = ("firefox-" + short(maker ?? name), maker, name)
        case nil: break
        }
        let id = info.id
        let old = installed.first { $0.id == id }
        if let old { unload(old) }
        try archive.write(to: package(id), options: .atomic)
        let parts = store == nil && archive.count <= Self.largestSyncedPackage ? ExtensionPart.split(archive, id: id) : []
        info.partCount = parts.count
        info.isEnabled = old?.isEnabled ?? true
        for part in parts { try await database.save(part, kind: .extensionPart, id: part.id) }
        // Saved last, so another Mac learns about the extension once its parts are on the way.
        try await database.save(info, kind: .extensionInfo, id: id)
        await load(info)
        changed()
    }

    /// Gets newer versions from the stores once a day. A version that asks for more access waits for the person.
    func updateFromStore() async {
        let key = "lastExtensionUpdate"
        guard Demo.dataFolder == nil, UserDefaults.standard.double(forKey: key) < Date.now.timeIntervalSince1970 - 86_400 else { return }
        let chrome = installed.compactMap { item in item.info.chromeID.map { (id: $0, version: item.version) } }
        let firefox = installed.compactMap { item in item.info.firefoxID.map { (id: $0, version: item.version) } }
        guard !chrome.isEmpty || !firefox.isEmpty else { return }
        UserDefaults.standard.set(Date.now.timeIntervalSince1970, forKey: key)
        let newer = Set(await ChromeStore.updates(for: chrome).keys).union(await FirefoxStore.updates(for: firefox).keys)
        for old in installed where newer.contains(old.info.chromeID ?? old.info.firefoxID ?? "") {
            guard let store = old.info.store else { continue }
            let before = old.context.webExtension
            try? await installFromStore(store) { new in
                let asksForMore = !new.requestedPermissions.isSubset(of: before.requestedPermissions) || !new.allRequestedMatchPatterns.isSubset(of: before.allRequestedMatchPatterns)
                if asksForMore { self.waitingUpdates.insert(old.id) }
                return !asksForMore
            }
        }
    }

    private func confirm(_ item: WKWebExtension) -> Bool {
        let hosts = item.allRequestedMatchPatterns
        var wants: [String] = []
        if hosts.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) {
            wants.append("• Read and change every page you visit")
        } else {
            wants += Set(hosts.compactMap(\.host)).sorted().prefix(6).map { "• Read and change \($0)" }
        }
        let names: [WKWebExtension.Permission: String] = [
            .cookies: "Read cookies on the pages it can change", .tabs: "See the addresses of your open tabs", .webNavigation: "See which pages you open",
            .webRequest: "See what pages load", .declarativeNetRequest: "Block or change what pages load", .declarativeNetRequestWithHostAccess: "Block or change what pages load",
            .clipboardWrite: "Copy to the clipboard", .nativeMessaging: "Talk to an app on this Mac",
        ]
        wants += Set(item.requestedPermissions.compactMap { names[$0] }).sorted().map { "• " + $0 }
        let alert = NSAlert()
        alert.messageText = "Add “\(item.displayName ?? "this extension")”?"
        var text = wants.isEmpty ? "It asks for no special access." : "It will be able to:\n" + wants.joined(separator: "\n")
        if let warning = ExtensionManifest(item.manifest).warning { text += "\n\n" + warning }
        alert.informativeText = text
        alert.icon = item.icon(for: NSSize(width: 64, height: 64))
        alert.addButton(withTitle: "Add Extension")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func setEnabled(_ isEnabled: Bool, for item: Installed, tellOthers: Bool = true) {
        guard let index = installed.firstIndex(where: { $0.id == item.id }), installed[index].isEnabled != isEnabled else { return }
        do {
            isEnabled ? try controller.load(item.context) : try controller.unload(item.context)
            installed[index].isEnabled = isEnabled
        } catch {
            NSLog("Pontil could not switch \(item.name): \(error)")
            return
        }
        guard tellOthers else { return }
        Task {
            guard var info = try? await database.value(.extensionInfo, id: item.id, as: ExtensionInfo.self) else { return }
            info.isEnabled = isEnabled
            try? await database.save(info, kind: .extensionInfo, id: info.id)
            changed()
        }
    }

    private func unload(_ item: Installed) {
        if item.isEnabled { try? controller.unload(item.context) }
        installed.removeAll { $0.id == item.id }
        for file in [package(item.id), unpacked(item.id)] { try? FileManager.default.removeItem(at: file) }
    }

    func remove(_ item: Installed) {
        unload(item)
        Task {
            if let info = try? await database.value(.extensionInfo, id: item.id, as: ExtensionInfo.self) {
                for index in 0..<info.partCount { try? await database.remove(kind: .extensionPart, id: "\(item.id)/\(index)") }
            }
            try? await database.remove(kind: .extensionInfo, id: item.id)
            changed()
        }
    }

    // MARK: Buttons and menus

    var buttons: [Installed] {
        _ = actionRevision
        return installed.filter { $0.isEnabled && $0.context.action(for: nil) != nil }
    }

    func perform(_ item: Installed, in tab: Tab?, from anchor: NSView?) {
        popupAnchor = anchor
        if let tab { item.context.userGesturePerformed(in: tab) }
        item.context.performAction(for: tab)
    }

    /// Runs the extension command that a key belongs to, if there is one.
    func perform(_ event: NSEvent) -> Bool { installed.contains { $0.isEnabled && $0.context.performCommand(for: event) } }

    func menuItems(for tab: Tab) -> [NSMenuItem] {
        guard !tab.isPrivate else { return [] }
        return installed.filter(\.isEnabled).flatMap { $0.context.menuItems(for: tab) }
    }

    // MARK: Telling extensions what happens

    private func isShared(_ window: WindowModel?) -> Bool { window.map { !$0.isPrivate } ?? false }
    func didOpen(window: WindowModel) { if isShared(window) { controller.didOpenWindow(window) } }
    func didFocus(window: WindowModel) { if isShared(window) { controller.didFocusWindow(window) } }
    func didClose(window: WindowModel) { if isShared(window) { controller.didCloseWindow(window) } }
    func didOpen(tab: Tab) { if isShared(tab.window) { controller.didOpenTab(tab) } }
    func didClose(tab: Tab, windowIsClosing: Bool) {
        if isShared(tab.window) { controller.didCloseTab(tab, windowIsClosing: windowIsClosing) }
    }
    func didActivate(tab: Tab, previous: Tab?) {
        guard isShared(tab.window) else { return }
        controller.didActivateTab(tab, previousActiveTab: previous)
        controller.didSelectTabs([tab])
        if let previous { controller.didDeselectTabs([previous]) }
        actionRevision += 1
    }
    func didChange(tab: Tab, _ properties: WKWebExtension.TabChangedProperties) {
        if isShared(tab.window) { controller.didChangeTabProperties(properties, for: tab) }
    }
}

extension ExtensionManager: WKWebExtensionControllerDelegate {
    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor context: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        let regular = Browser.shared.windows.filter { !$0.isPrivate }
        guard let front = Browser.shared.regularWindow else { return regular }
        return [front] + regular.filter { $0 !== front }
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        Browser.shared.activeWindow.flatMap { $0.isPrivate ? nil : $0 }
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration,
        for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void
    ) {
        let window = configuration.window as? WindowModel ?? Browser.shared.regularWindow ?? Browser.shared.openWindow()
        guard let url = configuration.url else {
            window.newTab()
            return completionHandler(nil, nil)
        }
        completionHandler(window.open(url, in: configuration.shouldBeActive ? .newTab : .background), nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration,
        for context: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void
    ) {
        let window = Browser.shared.openWindow(isPrivate: configuration.shouldBePrivate)
        for url in configuration.tabURLs { window.open(url, in: .newTab) }
        completionHandler(window, nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, openOptionsPageFor context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void
    ) {
        if let page = context.optionsPageURL { openPage(page, of: context) }
        completionHandler(nil)
    }

    /// Extension pages only load in a web view made with the extension's own configuration.
    private func openPage(_ url: URL, of context: WKWebExtensionContext) {
        guard let configuration = context.webViewConfiguration else { return }
        let window = Browser.shared.regularWindow ?? Browser.shared.openWindow()
        let tab = Tab(extensionPage: url, configuration: configuration, window: window)
        window.insert(tab)
    }

    func openOptions(for item: Installed) { if let page = item.context.optionsPageURL { openPage(page, of: item.context) } }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>,
        in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext,
        completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void
    ) {
        let list = permissions.map(\.rawValue).sorted().joined(separator: ", ")
        completionHandler(ask(context, "It also wants to use: \(list).") ? permissions : [], nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?,
        for context: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void
    ) {
        let list = Set(urls.map(\.displayHost)).sorted().prefix(8).joined(separator: ", ")
        completionHandler(ask(context, "It wants to read and change: \(list).") ? urls : [], nil)
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, promptForPermissionMatchPatterns patterns: Set<WKWebExtension.MatchPattern>,
        in tab: (any WKWebExtensionTab)?, for context: WKWebExtensionContext,
        completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void
    ) {
        let list = Set(patterns.compactMap(\.host)).sorted().prefix(8).joined(separator: ", ")
        completionHandler(ask(context, "It wants to read and change: \(list).") ? patterns : [], nil)
    }

    private func ask(_ context: WKWebExtensionContext, _ detail: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "“\(context.webExtension.displayName ?? "An extension")” asks for more access."
        alert.informativeText = detail
        alert.addButton(withTitle: "Allow")
        alert.addButton(withTitle: "Don't Allow")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webExtensionController(_ controller: WKWebExtensionController, didUpdate action: WKWebExtension.Action, forExtensionContext context: WKWebExtensionContext) {
        actionRevision += 1
    }

    func webExtensionController(
        _ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext,
        completionHandler: @escaping ((any Error)?) -> Void
    ) {
        guard let popover = action.popupPopover,
            let anchor = popupAnchor?.window == nil ? Browser.shared.activeWindow?.controller?.window?.contentView : popupAnchor
        else { return completionHandler(Problem(errorDescription: "There is no window to show this in.")) }
        popover.behavior = .transient
        let isFallback = anchor !== popupAnchor
        let spot = isFallback ? NSRect(x: 60, y: anchor.isFlipped ? 60 : anchor.bounds.maxY - 60, width: 1, height: 1) : anchor.bounds
        popover.show(relativeTo: spot, of: anchor, preferredEdge: isFallback ? .maxY : .minY)
        completionHandler(nil)
    }
}

// MARK: How extensions see tabs and windows

extension Tab: WKWebExtensionTab {
    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { window }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { window?.tabs.firstIndex { $0 === self } ?? NSNotFound }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func title(for context: WKWebExtensionContext) -> String? { displayTitle }
    func url(for context: WKWebExtensionContext) -> URL? { url }
    func isPinned(for context: WKWebExtensionContext) -> Bool { pinID != nil }
    func isPlayingAudio(for context: WKWebExtensionContext) -> Bool { isPlaying }
    func isMuted(for context: WKWebExtensionContext) -> Bool { isMuted }
    func isReaderModeAvailable(for context: WKWebExtensionContext) -> Bool { isReadable }
    func isReaderModeActive(for context: WKWebExtensionContext) -> Bool { reader != nil }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !isLoading }
    func isSelected(for context: WKWebExtensionContext) -> Bool { window?.currentTab === self }
    func size(for context: WKWebExtensionContext) -> CGSize { webView?.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { zoom }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }

    func setMuted(_ muted: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        isMuted = muted
        completionHandler(nil)
    }
    func setZoomFactor(_ factor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        setZoom(factor)
        completionHandler(nil)
    }
    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        load(url)
        completionHandler(nil)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        reload(fromOrigin: fromOrigin)
        completionHandler(nil)
    }
    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        goBack()
        completionHandler(nil)
    }
    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        goForward()
        completionHandler(nil)
    }
    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        window?.select(self)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        window?.close(self)
        completionHandler(nil)
    }
}

extension WindowModel: WKWebExtensionWindow {
    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { tabs }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { currentTab }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        isFullScreen ? .fullscreen : controller?.window?.isMiniaturized == true ? .minimized : .normal
    }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { isPrivate }
    func frame(for context: WKWebExtensionContext) -> CGRect { controller?.window?.frame ?? .null }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { controller?.window?.screen?.frame ?? .null }
    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        controller?.showWindow(nil)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        controller?.window?.performClose(nil)
        completionHandler(nil)
    }
}

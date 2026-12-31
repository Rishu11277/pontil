import AppKit
import PontilCore

/// A menu item that runs a closure and asks another one whether it applies right now.
final class ActionItem: NSMenuItem, NSMenuItemValidation {
    private let run: () -> Void
    private let isAvailable: () -> Bool
    private let isChecked: (() -> Bool)?

    init(
        _ title: String, _ combo: KeyCombo? = nil, when isAvailable: @escaping () -> Bool = { true },
        checked isChecked: (() -> Bool)? = nil, _ run: @escaping () -> Void
    ) {
        self.run = run
        self.isAvailable = isAvailable
        self.isChecked = isChecked
        super.init(title: title, action: #selector(perform(_:)), keyEquivalent: combo?.key ?? "")
        keyEquivalentModifierMask = combo?.modifiers ?? []
        target = self
    }

    convenience init(
        _ command: Command, when isAvailable: @escaping () -> Bool = { true }, checked: (() -> Bool)? = nil, _ run: @escaping () -> Void
    ) {
        self.init(command.title, command.combo, when: isAvailable, checked: checked, run)
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("Menu items are made in code") }

    @objc private func perform(_ sender: Any?) { run() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let isChecked { state = isChecked() ? .on : .off }
        return isAvailable()
    }
}

enum MainMenu {
    private static var browser: Browser { .shared }
    private static var window: WindowModel? { browser.activeWindow }
    private static var tab: Tab? { window?.currentTab }
    private static func anyWindow() -> WindowModel { window ?? browser.openWindow() }

    /// Builds the menu bar. Runs again whenever a shortcut changes.
    static func install() {
        let bar = NSMenu()
        for menu in [application, file, edit, view, history, bookmarks, tabs, windowMenu, help] {
            let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
            item.submenu = menu
            bar.addItem(item)
        }
        NSApp.mainMenu = bar
    }

    private static func menu(_ title: String, _ items: [NSMenuItem]) -> NSMenu {
        let menu = NSMenu(title: title)
        menu.items = items
        return menu
    }

    private static func system(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if !key.isEmpty { item.keyEquivalentModifierMask = modifiers }
        return item
    }

    private static let hasTab = { tab?.url != nil }
    private static let hasWindow = { window != nil }

    private static var application: NSMenu {
        let services = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        services.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        return menu("Pontil", [
            system("About Pontil", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            ActionItem("Check for Updates…") { Task { await UpdateChecker.check(isManual: true) } },
            .separator(),
            ActionItem(.settings) { SettingsWindow.show() },
            ActionItem("Make Pontil the Default Browser…", when: { !DefaultBrowser.isPontil }) { DefaultBrowser.request() },
            ActionItem("Import From Another Browser…") { SettingsWindow.show(.importing) },
            .separator(), services, .separator(),
            system("Hide Pontil", #selector(NSApplication.hide(_:)), "h"),
            system("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            system("Show All", #selector(NSApplication.unhideAllApplications(_:))),
            .separator(),
            system("Quit Pontil", #selector(NSApplication.terminate(_:)), "q"),
        ])
    }

    private static var file: NSMenu {
        menu("File", [
            ActionItem(.newTab) { anyWindow().newTab() },
            ActionItem(.newWindow) { browser.openWindow() },
            ActionItem(.newPrivateWindow) { browser.openWindow(isPrivate: true) },
            ActionItem(.reopenTab, when: { window?.canReopenTab == true }) { window?.reopenTab() },
            ActionItem(.openAddress) { anyWindow().showCommandBar(.edit) },
            ActionItem("Open File…", KeyCombo("o")) { openFile() },
            .separator(),
            ActionItem(.closeTab) {
                if let key = NSApp.keyWindow, !(key is BrowserWindow) { key.performClose(nil) } else { window?.closeCurrent() }
            },
            ActionItem(.closeWindow) { NSApp.keyWindow?.performClose(nil) },
            .separator(),
            ActionItem("Share…", when: hasTab) { window?.share() },
            ActionItem(.copyLink, when: hasTab) { window?.copyLink() },
            ActionItem(.savePDF, when: hasTab) { tab?.exportPDF() },
            ActionItem(.print, when: hasTab) { tab?.printPage() },
        ])
    }

    private static func openFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.html, .pdf, .image, .plainText, .webArchive, .svg]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { anyWindow().open(url, in: .newTab) }
    }

    private static var edit: NSMenu {
        let find = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        find.submenu = menu("Find", [
            ActionItem(.find, when: hasTab) { window?.showFind() },
            ActionItem(.findNext, when: { window?.find != nil }) { window?.findNext() },
            ActionItem(.findPrevious, when: { window?.find != nil }) { window?.findNext(backwards: true) },
        ])
        return menu("Edit", [
            system("Undo", Selector(("undo:")), "z"),
            system("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            system("Cut", #selector(NSText.cut(_:)), "x"),
            system("Copy", #selector(NSText.copy(_:)), "c"),
            system("Paste", #selector(NSText.paste(_:)), "v"),
            system("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .option, .shift]),
            system("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(), find,
        ])
    }

    private static var view: NSMenu {
        menu("View", [
            ActionItem(.toggleSidebar, when: hasWindow, checked: { window?.isSidebarVisible == true && browser.settings.layout == .sidebar }) {
                window?.toggleSidebar()
            },
            ActionItem(.togglePlacement, when: hasWindow, checked: { browser.settings.layout == .top }) {
                browser.settings.layout = browser.settings.layout == .top ? .sidebar : .top
            },
            .separator(),
            ActionItem(.reload, when: hasTab) { tab?.reload() },
            ActionItem(.hardReload, when: hasTab) { tab?.reload(fromOrigin: true) },
            ActionItem(.stop, when: { tab?.isLoading == true }) { tab?.stop() },
            .separator(),
            ActionItem(.reader, when: hasTab, checked: { tab?.reader != nil }) { tab?.toggleReader() },
            ActionItem(.pictureInPicture, when: hasTab) { tab?.togglePictureInPicture() },
            ActionItem(.assistant, when: hasTab, checked: { window?.isAssistantVisible == true }) { window?.toggleAssistant() },
            .separator(),
            ActionItem(.actualSize, when: hasTab) { tab?.setZoom(browser.settings.defaultZoom) },
            ActionItem(.zoomIn, when: hasTab) { tab?.zoomIn() },
            ActionItem(.zoomOut, when: hasTab) { tab?.zoomOut() },
            .separator(),
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            ActionItem(.inspector, when: { hasTab() && browser.settings.allowsInspector }) { tab?.showInspector() },
        ])
    }

    private static var history: NSMenu {
        menu("History", [
            ActionItem(.back, when: { tab?.canGoBack == true }) { tab?.goBack() },
            ActionItem(.forward, when: { tab?.canGoForward == true }) { tab?.goForward() },
            .separator(),
            ActionItem(.showHistory, when: hasWindow) { window?.toggleLibrary(.history) },
            ActionItem("Clear Browsing Data…") { SettingsWindow.show(.privacy) },
        ])
    }

    private static var bookmarks: NSMenu {
        menu("Bookmarks", [
            ActionItem(.bookmark, when: hasTab, checked: { tab?.isBookmarked == true }) { window?.toggleBookmark() },
            ActionItem(.pin, when: { hasTab() && window?.isPrivate == false }, checked: { tab?.pinID != nil }) { window?.togglePin() },
            .separator(),
            ActionItem(.showBookmarks, when: hasWindow) { window?.toggleLibrary(.bookmarks) },
        ])
    }

    private static var tabs: NSMenu {
        var items: [NSMenuItem] = [
            ActionItem(.nextTab, when: hasWindow) { window?.selectNeighbor(1) },
            ActionItem(.previousTab, when: hasWindow) { window?.selectNeighbor(-1) },
            .separator(),
            ActionItem(.split, when: { window?.canSplit == true }) { window?.splitWithNeighbor() },
            ActionItem(.separateSplit, when: { (window?.visibleTabs.count ?? 0) > 1 }) { window?.separateSplit() },
            .separator(),
            ActionItem(.duplicateTab, when: hasTab) { window?.duplicateCurrent() },
            ActionItem(.muteTab, when: hasTab, checked: { tab?.isMuted == true }) { tab?.isMuted.toggle() },
            ActionItem(.sleepOthers, when: { (window?.tabs.count ?? 0) > 1 }) { window?.sleepOthers() },
            ActionItem("Close Other Tabs", when: { (window?.spaceTabs.count ?? 0) > 1 }) { window?.closeOthers() },
            .separator(),
            ActionItem(.nextSpace, when: { browser.spaces.count > 1 && hasWindow() }) { window?.stepSpace(1) },
            ActionItem(.previousSpace, when: { browser.spaces.count > 1 && hasWindow() }) { window?.stepSpace(-1) },
            ActionItem(.newSpace, when: { window?.isPrivate == false }) { window?.editingSpace = .init(space: nil) },
            .separator(),
        ]
        for number in 1...9 {
            items.append(ActionItem(number == 9 ? "Last Tab" : "Tab \(number)", KeyCombo("\(number)"), when: hasWindow) {
                window?.selectTab(at: number == 9 ? nil : number - 1)
            })
        }
        for number in 1...9 {
            let item = ActionItem("Space \(number)", KeyCombo("\(number)", .control), when: { browser.spaces.count >= number && hasWindow() }) {
                window?.selectSpace(at: number - 1)
            }
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
            items.append(item)
        }
        return menu("Tabs", items)
    }

    private static var windowMenu: NSMenu {
        let result = menu("Window", [
            system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            system("Zoom", #selector(NSWindow.performZoom(_:))),
            .separator(),
            ActionItem(.showDownloads, when: hasWindow) { window?.toggleLibrary(.downloads) },
            .separator(),
            system("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = result
        return result
    }

    private static var help: NSMenu {
        let result = menu("Help", [
            ActionItem("Keyboard Shortcuts") { SettingsWindow.show(.shortcuts) },
            ActionItem("Pontil on GitHub") { anyWindow().open(Links.repository, in: .newTab) },
        ])
        NSApp.helpMenu = result
        return result
    }
}

enum Links {
    static let repository = URL(string: "https://github.com/Rishu11277/pontil")!
    static let latestRelease = URL(string: "https://api.github.com/repos/Rishu11277/pontil/releases/latest")!
    static let syncServer = URL(string: "https://pontil-sync.anoni69035-2ea.workers.dev")!
}

import AppKit
import PontilCore

/// Runs a closure for a menu item and asks another one whether it applies right now.
final class MenuAction: NSObject, NSMenuItemValidation {
    private let run: () -> Void
    private let isAvailable: () -> Bool
    private let isChecked: (() -> Bool)?
    /// For items that say what a click does now, such as Show or Hide Sidebar.
    private let name: (() -> String)?
    private(set) var command: Command?

    private init(run: @escaping () -> Void, isAvailable: @escaping () -> Bool, isChecked: (() -> Bool)?, name: (() -> String)?) {
        self.run = run
        self.isAvailable = isAvailable
        self.isChecked = isChecked
        self.name = name
    }

    static func item(
        _ title: String, _ combo: KeyCombo? = nil, when isAvailable: @escaping () -> Bool = { true },
        checked isChecked: (() -> Bool)? = nil, named name: (() -> String)? = nil, _ run: @escaping () -> Void
    ) -> NSMenuItem {
        let action = MenuAction(run: run, isAvailable: isAvailable, isChecked: isChecked, name: name)
        let item = NSMenuItem(title: title, action: #selector(menuItemChosen(_:)), keyEquivalent: combo?.key ?? "")
        item.keyEquivalentModifierMask = combo?.modifiers ?? []
        item.target = action
        // The target is a weak reference. This keeps the action alive as long as its item.
        item.representedObject = action
        return item
    }

    static func item(
        _ command: Command, when isAvailable: @escaping () -> Bool = { true }, checked: (() -> Bool)? = nil, named name: (() -> String)? = nil, _ run: @escaping () -> Void
    ) -> NSMenuItem {
        let result = item(command.title, command.combo, when: isAvailable, checked: checked, named: name, run)
        (result.target as? MenuAction)?.command = command
        return result
    }

    // Not named `perform`: NSObject already has one, and the menu would call that instead.
    @objc private func menuItemChosen(_ sender: Any?) { run() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if let isChecked { menuItem.state = isChecked() ? .on : .off }
        if let name { menuItem.title = name() }
        return isAvailable()
    }
}

enum MainMenu {
    private static var browser: Browser { .shared }
    private static var window: WindowModel? { browser.activeWindow }
    private static var tab: Tab? { window?.currentTab }
    private static func anyWindow() -> WindowModel { window ?? browser.openWindow() }

    /// macOS adds items of its own to the Edit menu. To find out which, it loads all of Writing Tools, and everything else
    /// waits for that. So Pontil opens with an empty Edit menu and fills it a moment later.
    static func complete() async {
        try? await Task.sleep(for: .milliseconds(300))
        await loadWritingTools()
        install()
        Opening.mark("menu")
    }

    @concurrent private static func loadWritingTools() async {
        dlopen("/System/Library/PrivateFrameworks/WritingToolsUI.framework/Versions/A/WritingToolsUI", RTLD_LAZY)
    }

    /// Builds the menu bar. Runs again whenever a shortcut changes.
    static func install(isComplete: Bool = true) {
        let bar = NSMenu()
        // macOS knows the Edit menu by its name, so the empty one has an invisible character in it.
        let editing: NSMenu = isComplete ? edit : NSMenu(title: "Edit\u{200B}")
        for menu in [application, file, editing, view, history, bookmarks, tabs, windowMenu, help] {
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
            MenuAction.item("Check for Updates…") { Task { await Updater.shared.check(isManual: true) } },
            .separator(),
            MenuAction.item(.settings) { SettingsWindow.show() },
            MenuAction.item("Make Pontil the Default Browser…", when: { !DefaultBrowser.isPontil }) { DefaultBrowser.request() },
            MenuAction.item("Import From Another Browser…") { SettingsWindow.show(.importing) },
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
            MenuAction.item(.newTab) { anyWindow().newTab() },
            MenuAction.item(.newWindow) { browser.openWindow() },
            MenuAction.item(.newPrivateWindow) { browser.openWindow(isPrivate: true) },
            MenuAction.item(.reopenTab, when: { window?.canReopenTab == true || browser.canReopenWindow }) {
                if let window { window.reopenTab() } else { browser.reopenWindow() }
            },
            MenuAction.item(.openAddress) { anyWindow().showCommandBar(.edit) },
            MenuAction.item("Open File…", KeyCombo("o")) { openFile() },
            .separator(),
            MenuAction.item(.closeTab) {
                if let key = NSApp.keyWindow, !(key is BrowserWindow) { key.performClose(nil) } else { window?.closeCurrent() }
            },
            MenuAction.item(.closeWindow) { NSApp.keyWindow?.performClose(nil) },
            .separator(),
            MenuAction.item("Share…", when: hasTab) { window?.share() },
            MenuAction.item(.copyLink, when: hasTab) { window?.copyLink() },
            MenuAction.item(.savePDF, when: hasTab) { tab?.exportPDF() },
            MenuAction.item(.print, when: hasTab) { tab?.printPage() },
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
            MenuAction.item(.find, when: hasTab) { window?.showFind() },
            MenuAction.item(.findNext, when: { window?.find != nil }) { window?.findNext() },
            MenuAction.item(.findPrevious, when: { window?.find != nil }) { window?.findNext(backwards: true) },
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
            MenuAction.item(.toggleSidebar, when: hasWindow, named: { window?.isSidebarVisible == true && browser.settings.layout == .sidebar ? "Hide Sidebar" : "Show Sidebar" }) {
                window?.toggleSidebar()
            },
            MenuAction.item(.togglePlacement, when: hasWindow, checked: { browser.settings.layout == .top }) {
                browser.settings.layout = browser.settings.layout == .top ? .sidebar : .top
            },
            .separator(),
            MenuAction.item(.reload, when: hasTab) { tab?.reload() },
            MenuAction.item(.hardReload, when: hasTab) { tab?.reload(fromOrigin: true) },
            MenuAction.item(.stop, when: { tab?.isLoading == true }) { tab?.stop() },
            .separator(),
            MenuAction.item(.reader, when: hasTab, checked: { tab?.reader != nil }) { tab?.toggleReader() },
            MenuAction.item(.translate, when: { tab?.url?.isWeb == true }, checked: { tab?.translation?.isOn == true }) { tab?.translate() },
            MenuAction.item(.pictureInPicture, when: hasTab) { tab?.togglePictureInPicture() },
            MenuAction.item(.assistant, when: hasWindow, checked: { window?.isAssistantVisible == true }) { window?.toggleAssistant() },
            MenuAction.item(.hideElement, when: { tab?.url?.isWeb == true && browser.settings.blocksAds }) { tab?.startPicking() },
            MenuAction.item(.screenshot, when: hasTab) { tab?.startCapturing() },
            .separator(),
            MenuAction.item(.actualSize, when: hasTab) { tab?.setZoom(browser.settings.defaultZoom) },
            MenuAction.item(.zoomIn, when: hasTab) { tab?.zoomIn() },
            MenuAction.item(.zoomOut, when: hasTab) { tab?.zoomOut() },
            .separator(),
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
            MenuAction.item(.inspector, when: { hasTab() && browser.settings.allowsInspector }) { tab?.showInspector() },
        ])
    }

    private static var history: NSMenu {
        menu("History", [
            MenuAction.item(.back, when: { tab?.canGoBack == true }) { tab?.goBack() },
            MenuAction.item(.forward, when: { tab?.canGoForward == true }) { tab?.goForward() },
            .separator(),
            MenuAction.item(.showHistory, when: hasWindow) { window?.toggleLibrary(.history) },
            MenuAction.item("Clear Browsing Data…") { SettingsWindow.show(.privacy) },
        ])
    }

    private static var bookmarks: NSMenu {
        menu("Bookmarks", [
            MenuAction.item(.bookmark, when: hasTab, checked: { tab?.isBookmarked == true }) { window?.toggleBookmark() },
            MenuAction.item(.pin, when: { hasTab() && window?.isPrivate == false }, checked: { tab?.pinID != nil }) { window?.togglePin() },
            MenuAction.item(.saveForLater, when: { tab?.url?.isWeb == true }, checked: { browser.savedPage(tab?.url) != nil }) { tab?.toggleSaved() },
            .separator(),
            MenuAction.item(.showBookmarks, when: hasWindow) { window?.toggleLibrary(.bookmarks) },
            MenuAction.item(.showReadingList, when: hasWindow) { window?.toggleLibrary(.reading) },
        ])
    }

    private static var tabs: NSMenu {
        var items: [NSMenuItem] = [
            MenuAction.item(.nextTab, when: hasWindow) { window?.selectNeighbor(1) },
            MenuAction.item(.previousTab, when: hasWindow) { window?.selectNeighbor(-1) },
            .separator(),
            MenuAction.item(.split, when: { window?.canSplit == true }) { window?.splitWithNeighbor() },
            MenuAction.item(.separateSplit, when: { (window?.visibleTabs.count ?? 0) > 1 }) { window?.separateSplit() },
            .separator(),
            MenuAction.item(.duplicateTab, when: hasTab) { window?.duplicateCurrent() },
            MenuAction.item(.muteTab, when: hasTab, checked: { tab?.isMuted == true }) { tab?.isMuted.toggle() },
            MenuAction.item(.sleepOthers, when: { (window?.tabs.count ?? 0) > 1 }) { window?.sleepOthers() },
            MenuAction.item("Close Other Tabs", when: { (window?.spaceTabs.count ?? 0) > 1 }) { window?.closeOthers() },
            .separator(),
            MenuAction.item(.nextSpace, when: { browser.spaces.count > 1 && hasWindow() }) { window?.stepSpace(1) },
            MenuAction.item(.previousSpace, when: { browser.spaces.count > 1 && hasWindow() }) { window?.stepSpace(-1) },
            MenuAction.item(.newSpace, when: { window?.isPrivate == false }) { window?.editingSpace = .init(space: nil) },
            .separator(),
        ]
        for number in 1...9 {
            items.append(MenuAction.item(number == 9 ? "Last Tab" : "Tab \(number)", KeyCombo("\(number)"), when: hasWindow) {
                window?.selectTab(at: number == 9 ? nil : number - 1)
            })
        }
        for number in 1...9 {
            let item = MenuAction.item("Space \(number)", KeyCombo("\(number)", .control), when: { browser.spaces.count >= number && hasWindow() }) {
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
            MenuAction.item(.showDownloads, when: hasWindow) { window?.toggleLibrary(.downloads) },
            MenuAction.item(.showActivity) { ActivityWindow.show() },
            MenuAction.item(.showPasswords) { SettingsWindow.show(.passwords) },
            .separator(),
            system("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))),
        ])
        NSApp.windowsMenu = result
        // macOS only adds windows that open later.
        for window in NSApp.windows where window is BrowserWindow && window.isVisible { NSApp.changeWindowsItem(window, title: window.title, filename: false) }
        return result
    }

    private static var help: NSMenu {
        let result = menu("Help", [
            MenuAction.item("Keyboard Shortcuts") { SettingsWindow.show(.shortcuts) },
            MenuAction.item("Pontil on GitHub") { anyWindow().open(Links.repository, in: .newTab) },
        ])
        NSApp.helpMenu = result
        return result
    }
}

enum Links {
    static let repository = URL(string: "https://github.com/Rishu11277/pontil")!
    static let latestRelease = URL(string: "https://github.com/Rishu11277/pontil/releases/latest")!
    /// Files here always belong to the newest release.
    static let releases = URL(string: "https://github.com/Rishu11277/pontil/releases/latest/download/")!
    static let syncServer = URL(string: "https://pontil-sync.anoni69035-2ea.workers.dev")!
}

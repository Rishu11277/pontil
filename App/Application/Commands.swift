import AppKit
import PontilCore

/// A key with its modifiers, stored as text such as `cmd+shift+k`.
struct KeyCombo: Equatable {
    var key: String
    var modifiers: NSEvent.ModifierFlags

    static let relevant: NSEvent.ModifierFlags = [.command, .shift, .option, .control]
    private static let names: [(String, NSEvent.ModifierFlags, String)] = [
        ("ctrl", .control, "⌃"), ("opt", .option, "⌥"), ("shift", .shift, "⇧"), ("cmd", .command, "⌘"),
    ]
    private static let special: [(name: String, key: String, symbol: String)] = [
        ("tab", "\t", "⇥"), ("return", "\r", "↩"), ("space", " ", "Space"), ("delete", "\u{8}", "⌫"), ("esc", "\u{1B}", "⎋"),
        ("up", String(UnicodeScalar(NSUpArrowFunctionKey)!), "↑"), ("down", String(UnicodeScalar(NSDownArrowFunctionKey)!), "↓"),
        ("left", String(UnicodeScalar(NSLeftArrowFunctionKey)!), "←"), ("right", String(UnicodeScalar(NSRightArrowFunctionKey)!), "→"),
        ("plus", "+", "+"),
    ]

    init(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command) {
        self.key = key
        self.modifiers = modifiers
    }

    init?(text: String) {
        var parts = text.split(separator: "+").map(String.init)
        guard let last = parts.popLast() else { return nil }
        key = Self.special.first { $0.name == last }?.key ?? last
        modifiers = []
        for part in parts {
            guard let match = Self.names.first(where: { $0.0 == part }) else { return nil }
            modifiers.insert(match.1)
        }
    }

    init?(event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(Self.relevant)
        guard var key = event.charactersIgnoringModifiers?.lowercased(), !key.isEmpty else { return nil }
        if key == "\u{19}" { key = "\t" }
        if key == "\u{7F}" { key = "\u{8}" }
        self.init(key, modifiers)
    }

    var text: String {
        let name = Self.special.first { $0.key == key }?.name ?? key
        return (Self.names.filter { modifiers.contains($0.1) }.map(\.0) + [name]).joined(separator: "+")
    }

    var symbols: String {
        let name = Self.special.first { $0.key == key }?.symbol ?? key.uppercased()
        return Self.names.filter { modifiers.contains($0.1) }.map(\.2).joined() + name
    }
}

/// Every command that has, or can be given, a keyboard shortcut.
enum Command: String, CaseIterable, Identifiable {
    case newTab, openAddress, reopenTab, closeTab, duplicateTab, nextTab, previousTab, muteTab, sleepOthers
    case newWindow, newPrivateWindow, closeWindow, toggleSidebar, togglePlacement, showActivity
    case back, forward, reload, hardReload, stop, find, findNext, findPrevious
    case reader, translate, pictureInPicture, assistant, hideElement, screenshot, zoomIn, zoomOut, actualSize, print, savePDF, inspector
    case copyLink, bookmark, pin, saveForLater, showBookmarks, showReadingList, showHistory, showDownloads
    case split, separateSplit, nextSpace, previousSpace, newSpace
    case showPasswords, settings

    var id: Self { self }

    enum Group: String, CaseIterable { case tabs = "Tabs", windows = "Windows", page = "Page", library = "Library", spaces = "Split View and Spaces" }

    var group: Group {
        switch self {
        case .newTab, .openAddress, .reopenTab, .closeTab, .duplicateTab, .nextTab, .previousTab, .muteTab, .sleepOthers: .tabs
        case .newWindow, .newPrivateWindow, .closeWindow, .toggleSidebar, .togglePlacement, .showPasswords, .showActivity, .settings: .windows
        case .back, .forward, .reload, .hardReload, .stop, .find, .findNext, .findPrevious, .reader, .translate, .pictureInPicture, .assistant, .hideElement, .screenshot,
            .zoomIn, .zoomOut, .actualSize, .print, .savePDF, .inspector: .page
        case .copyLink, .bookmark, .pin, .saveForLater, .showBookmarks, .showReadingList, .showHistory, .showDownloads: .library
        case .split, .separateSplit, .nextSpace, .previousSpace, .newSpace: .spaces
        }
    }

    var title: String {
        switch self {
        case .newTab: "New Tab"
        case .openAddress: "Open Address"
        case .reopenTab: "Reopen Closed Tab"
        case .closeTab: "Close Tab"
        case .duplicateTab: "Duplicate Tab"
        case .nextTab: "Next Tab"
        case .previousTab: "Previous Tab"
        case .muteTab: "Mute Tab"
        case .sleepOthers: "Put Other Tabs to Sleep"
        case .newWindow: "New Window"
        case .newPrivateWindow: "New Private Window"
        case .closeWindow: "Close Window"
        case .toggleSidebar: "Show or Hide Sidebar"
        case .togglePlacement: "Tabs on Top"
        case .showActivity: "Activity"
        case .back: "Back"
        case .forward: "Forward"
        case .reload: "Reload Page"
        case .hardReload: "Reload Without Cache"
        case .stop: "Stop Loading"
        case .find: "Find on Page"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .reader: "Reader"
        case .translate: "Translate Page"
        case .pictureInPicture: "Picture in Picture"
        case .assistant: "Assistant"
        case .hideElement: "Hide Something on This Page"
        case .screenshot: "Take a Screenshot"
        case .zoomIn: "Zoom In"
        case .zoomOut: "Zoom Out"
        case .actualSize: "Actual Size"
        case .print: "Print…"
        case .savePDF: "Save as PDF…"
        case .inspector: "Web Inspector"
        case .copyLink: "Copy Link"
        case .bookmark: "Bookmark This Page"
        case .pin: "Pin This Page"
        case .saveForLater: "Add to Reading List"
        case .showBookmarks: "Show Bookmarks"
        case .showReadingList: "Show Reading List"
        case .showHistory: "Show History"
        case .showDownloads: "Show Downloads"
        case .split: "Split View With Another Tab"
        case .separateSplit: "End Split View"
        case .nextSpace: "Next Space"
        case .previousSpace: "Previous Space"
        case .newSpace: "New Space…"
        case .showPasswords: "Passwords"
        case .settings: "Settings…"
        }
    }

    var original: KeyCombo? {
        switch self {
        case .newTab: .init("t")
        case .openAddress: .init("l")
        case .reopenTab: .init("t", [.command, .shift])
        case .closeTab: .init("w")
        case .nextTab: .init("\t", .control)
        case .previousTab: .init("\t", [.control, .shift])
        case .muteTab: .init("m", [.command, .shift])
        case .newWindow: .init("n")
        case .newPrivateWindow: .init("n", [.command, .shift])
        case .closeWindow: .init("w", [.command, .shift])
        case .toggleSidebar: .init("s")
        case .showActivity: .init("m", [.command, .option])
        case .back: .init("[")
        case .forward: .init("]")
        case .reload: .init("r")
        case .hardReload: .init("r", [.command, .option])
        case .stop: .init(".")
        case .find: .init("f")
        case .findNext: .init("g")
        case .findPrevious: .init("g", [.command, .shift])
        case .reader: .init("r", [.command, .shift])
        case .translate: .init("t", [.command, .option])
        case .pictureInPicture: .init("p", [.command, .option])
        case .assistant: .init("a", [.command, .shift])
        case .hideElement: .init("h", [.command, .shift])
        case .screenshot: .init("s", [.command, .shift])
        case .zoomIn: .init("+")
        case .zoomOut: .init("-")
        case .actualSize: .init("0")
        case .print: .init("p")
        case .inspector: .init("i", [.command, .option])
        case .copyLink: .init("c", [.command, .shift])
        case .bookmark: .init("d")
        case .pin: .init("d", [.command, .shift])
        case .saveForLater: .init("s", [.command, .option])
        case .showBookmarks: .init("b", [.command, .option])
        case .showReadingList: .init("l", [.command, .shift])
        case .showHistory: .init("y")
        case .showDownloads: .init("j", [.command, .shift])
        case .split: .init("\\")
        case .separateSplit: .init("\\", [.command, .shift])
        case .nextSpace: .init(String(UnicodeScalar(NSRightArrowFunctionKey)!), [.command, .option])
        case .previousSpace: .init(String(UnicodeScalar(NSLeftArrowFunctionKey)!), [.command, .option])
        case .showPasswords: .init("l", [.command, .option])
        case .settings: .init(",")
        case .duplicateTab, .sleepOthers, .togglePlacement, .savePDF, .newSpace: nil
        }
    }

    /// The person's own shortcut if they set one, otherwise the original.
    var combo: KeyCombo? {
        guard let custom = Browser.shared.settings.shortcuts[rawValue] else { return original }
        return KeyCombo(text: custom)
    }

    /// A tooltip that names the current shortcut, if there is one.
    func hint(_ text: String) -> String { combo.map { "\(text) (\($0.symbols))" } ?? text }

    /// Commands a page may never take over, so there is always a way out of a tab. Showing the sidebar is not one of
    /// them: ⌘S saves in many web editors, and those come first.
    static let reserved: [Command] = [
        .newTab, .openAddress, .reopenTab, .closeTab, .nextTab, .previousTab, .newWindow, .newPrivateWindow, .closeWindow, .settings,
        .nextSpace, .previousSpace,
    ]

    static func using(_ combo: KeyCombo) -> Command? { allCases.first { $0.combo == combo } }
}

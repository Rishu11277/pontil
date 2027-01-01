import AppKit
import Carbon.HIToolbox
import OSLog
import PontilCore

/// Notes in this Mac's own log how far Pontil has come while it opens, for scripts/measure.sh. It never says anything
/// about pages.
enum Opening {
    private static let log = Logger(subsystem: "app.pontil.Pontil", category: "opening")
    private static var done: Set<String> = []

    static func mark(_ step: String) {
        if done.insert(step).inserted { log.notice("\(step, privacy: .public)") }
    }
}

enum DefaultBrowser {
    static var isPontil: Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!) else { return false }
        return Bundle(url: app)?.bundleIdentifier == Bundle.main.bundleIdentifier
    }

    /// macOS shows its own confirmation.
    static func request() {
        Task {
            for scheme in ["http", "https"] {
                try? await NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: scheme)
            }
        }
    }
}

/// A shortcut that works in every app and starts a new tab in Pontil.
final class GlobalShortcut {
    static let shared = GlobalShortcut()

    enum Choice: String, CaseIterable, Identifiable {
        case off, optionSpace, controlOptionSpace, shiftCommandSpace
        var id: Self { self }
        var name: String {
            switch self {
            case .off: "Off"
            case .optionSpace: "⌥ Space"
            case .controlOptionSpace: "⌃⌥ Space"
            case .shiftCommandSpace: "⇧⌘ Space"
            }
        }
        fileprivate var modifiers: Int? {
            switch self {
            case .off: nil
            case .optionSpace: optionKey
            case .controlOptionSpace: controlKey | optionKey
            case .shiftCommandSpace: shiftKey | cmdKey
            }
        }
    }

    private var hotKey: EventHotKeyRef?
    private var isInstalled = false

    func register(_ choice: String) {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        guard let modifiers = Choice(rawValue: choice)?.modifiers else { return }
        if !isInstalled {
            isInstalled = true
            var event = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(
                GetApplicationEventTarget(),
                { _, _, _ in
                    MainActor.assumeIsolated {
                        NSApp.activate()
                        (Browser.shared.regularWindow ?? Browser.shared.openWindow()).newTab()
                    }
                    return noErr
                }, 1, &event, nil, nil)
        }
        let id = EventHotKeyID(signature: OSType(0x504F_4E54), id: 1)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
    }
}

/// Lets the window tests run a debug build in a folder of their own. Release builds ignore it.
nonisolated enum Demo {
    #if DEBUG
        static let dataFolder = ProcessInfo.processInfo.environment["PONTIL_DEMO"].map { URL(filePath: $0, directoryHint: .isDirectory) }
    #else
        static let dataFolder: URL? = nil
    #endif
}

import AppKit
import Carbon.HIToolbox
import Observation
import PontilCore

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

/// A shortcut that works in every app and brings up Pontil's command bar.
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
                        (Browser.shared.regularWindow ?? Browser.shared.openWindow()).showCommandBar(.newTab)
                    }
                    return noErr
                }, 1, &event, nil, nil)
        }
        let id = EventHotKeyID(signature: OSType(0x504F_4E54), id: 1)
        RegisterEventHotKey(UInt32(kVK_Space), UInt32(modifiers), id, GetApplicationEventTarget(), 0, &hotKey)
    }
}

/// Asks GitHub once a day whether a newer version exists. It never installs anything by itself.
@Observable
final class UpdateChecker {
    static let shared = UpdateChecker()
    private(set) var available: (version: String, page: URL)?

    private struct Release: Decodable, Sendable {
        var tag_name: String
        var html_url: URL
    }

    private static var lastTry = Date.distantPast
    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    static func check(isManual: Bool) async {
        let defaults = UserDefaults.standard
        if !isManual {
            guard Demo.dataFolder == nil, Browser.shared.settings.checksForUpdates,
                defaults.double(forKey: "lastUpdateCheck") < Date.now.timeIntervalSince1970 - 86_400, lastTry.timeIntervalSinceNow < -3_600
            else { return }
            lastTry = .now
        }
        var request = URLRequest(url: Links.latestRelease)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let result = try? await URLSession.shared.data(for: request)
        let release = result.flatMap { try? JSONDecoder().decode(Release.self, from: $0.0) }
        guard let release else {
            if isManual { tell("Pontil couldn't check for updates.", "Check your connection and try again.") }
            return
        }
        defaults.set(Date.now.timeIntervalSince1970, forKey: "lastUpdateCheck")
        let version = release.tag_name.trimmingPrefix("v")
        if String(version).compare(currentVersion, options: .numeric) == .orderedDescending {
            shared.available = (String(version), release.html_url)
            if isManual { shared.showDownload() }
        } else if isManual {
            tell("Pontil is up to date.", "You have version \(currentVersion).")
        }
    }

    func showDownload() {
        guard let available else { return }
        (Browser.shared.regularWindow ?? Browser.shared.openWindow()).open(available.page, in: .newTab)
    }

    private static func tell(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }
}

/// Lets automated checks run a debug build against a throwaway folder. Release builds ignore it.
nonisolated enum Demo {
    #if DEBUG
        static let dataFolder = ProcessInfo.processInfo.environment["PONTIL_DEMO"].map { URL(filePath: $0, directoryHint: .isDirectory) }
        static let scene = ProcessInfo.processInfo.environment["PONTIL_SCENE"]
        /// Most screenshots show a local page, so they don't need to download every filter list first.
        static let skipsLists = scene.map { !["shield", "compare", "idle"].contains($0) } ?? false
    #else
        static let dataFolder: URL? = nil
        static let scene: String? = nil
        static let skipsLists = false
    #endif
}

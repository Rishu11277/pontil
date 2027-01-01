import AppKit
import PontilCore

@main
enum Main {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var browser: Browser { .shared }
    private var pendingURLs: [URL] = []
    private var isReady = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.servicesProvider = self
        // macOS is busy with itself for a while now. WebKit and the block lists get ready at the same time.
        WebSetup.warmUp()
        browser.blocker.open()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Opening.mark("macOS is done")
        Task {
            await browser.start()
            isReady = true
            if browser.windows.isEmpty { browser.openWindow() }
            if let window = browser.windows.first { Welcome.shared.offer(in: window) }
            open(pendingURLs)
            pendingURLs = []
            NSApp.activate()
            Opening.mark("window")
            await MainMenu.complete()
        }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // A link clicked elsewhere can arrive before the last session is back.
        if isReady { open(urls) } else { pendingURLs += urls }
    }

    func application(
        _ application: NSApplication, continue userActivity: NSUserActivity,
        restorationHandler: @escaping ([any NSUserActivityRestoring]) -> Void
    ) -> Bool {
        guard userActivity.activityType == NSUserActivityTypeBrowsingWeb, let url = userActivity.webpageURL else { return false }
        self.application(application, open: [url])
        return true
    }

    private func open(_ urls: [URL]) {
        for url in urls { browser.openFromOutside(url).window?.controller?.showWindow(nil) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, isReady {
            if let window = browser.windows.last { window.controller?.showWindow(nil) } else { browser.reopenWindow() }
        }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let active = browser.downloads.active.count
        if active > 0 {
            let alert = NSAlert()
            alert.messageText = active == 1 ? "A download is still running." : "\(active) downloads are still running."
            let stays = browser.downloads.active.allSatisfy(\.canPause)
            alert.informativeText = stays ? "You can continue \(active == 1 ? "it" : "them") the next time you open Pontil." : "Quitting now stops \(active == 1 ? "it" : "them")."
            alert.addButton(withTitle: "Keep Downloading")
            alert.addButton(withTitle: stays ? "Quit and Pause" : "Quit Anyway").hasDestructiveAction = !stays
            if alert.runModal() == .alertFirstButtonReturn {
                Updater.shared.cancelRestart()
                return .terminateCancel
            }
        } else if browser.settings.confirmsQuit, !Updater.shared.restarts {
            let alert = NSAlert()
            alert.messageText = "Quit Pontil?"
            alert.informativeText = "You can turn this question off in Settings."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            if alert.runModal() != .alertFirstButtonReturn { return .terminateCancel }
        }
        Task {
            await browser.finish()
            sender.reply(toApplicationShouldTerminate: Updater.shared.finish())
        }
        return .terminateLater
    }

    func applicationDidBecomeActive(_ notification: Notification) { browser.sync.wake() }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(MenuAction.item("New Window") { [browser] in browser.openWindow() })
        menu.addItem(MenuAction.item("New Private Window") { [browser] in browser.openWindow(isPrivate: true) })
        return menu
    }

    /// The Services menu item "Open or Search in Pontil".
    @objc func openSelection(_ pasteboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        guard let text = pasteboard.string(forType: .string),
            let url = browser.settings.url(for: text)
        else { return }
        application(NSApp, open: [url])
    }
}

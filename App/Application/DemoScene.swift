import Foundation
import PontilCore

/// Sets up a window for automated screenshots. Does nothing in a release build.
enum DemoScene {
    static func runIfRequested() {
        #if DEBUG
            guard let scene = Demo.scene, let window = Browser.shared.windows.first else { return }
            if scene == "web" || scene == "shield" {
                window.open(URL(string: ProcessInfo.processInfo.environment["PONTIL_SITE"]!)!, in: .newTab)
                if scene == "shield" {
                    Task {
                        // Long enough for the full lists to arrive and the page to load again with them.
                        try? await Task.sleep(for: .seconds(28))
                        window.currentTab?.reload()
                        try? await Task.sleep(for: .seconds(12))
                        window.openPanel = .shield
                    }
                }
                return
            }
            let site = URL(string: ProcessInfo.processInfo.environment["PONTIL_SITE"] ?? "http://localhost:8080")!
            let browser = Browser.shared
            for (path, title) in [("mail.html", "Mail"), ("calendar.html", "Calendar"), ("music.html", "Music"), ("notes.html", "Notes")] {
                browser.pin(url: site.appending(path: path), title: title, in: window.spaceID)
            }
            browser.addSpace(name: "Work", symbol: "briefcase", tint: .rose, isIsolated: false)
            browser.addSpace(name: "Reading", symbol: "book", tint: .moss, isIsolated: false)
            Task {
                for name in ["article", "mail", "calendar", "music", "notes"] {
                    let icon = site.appending(path: name == "article" ? "icon.svg" : "\(name).svg")
                    _ = await browser.icons.fetch([icon], for: site.appending(path: "\(name).html"), remember: true)
                }
                for page in ["article.html", "calendar.html", "music.html"] { window.open(site.appending(path: page), in: .newTab) }
                try? await Task.sleep(for: .seconds(3))
                switch scene {
                case "command":
                    window.showCommandBar(.newTab)
                    window.commandBar?.text = "gla"
                case "top": browser.settings.layout = .top
                case "split": window.splitWithNeighbor()
                case "article": window.selectTab(at: 0)
                case "library": window.toggleLibrary(.history)
                case "general": SettingsWindow.show(.general)
                case "tabs": SettingsWindow.show(.tabs)
                case "pages": SettingsWindow.show(.pages)
                case "passwords": SettingsWindow.show(.passwords)
                case "importing": SettingsWindow.show(.importing)
                case "privacy": SettingsWindow.show(.privacy)
                case "blocking": SettingsWindow.show(.blocking)
                case "controls":
                    window.selectTab(at: 0)
                    window.openPanel = .controls
                case "pick":
                    window.selectTab(at: 0)
                    try? await Task.sleep(for: .seconds(1))
                    window.currentTab?.startPicking()
                case "extensions": SettingsWindow.show(.extensions)
                case "space": window.editingSpace = .init(space: nil)
                case "peek": window.open(site.appending(path: "article.html"), in: .peek)
                case "dark":
                    browser.settings.theme = .dark
                    window.selectTab(at: 0)
                case "blue":
                    window.select(space: browser.spaces[1].id)
                    window.open(site.appending(path: "article.html"), in: .newTab)
                case "reader":
                    window.selectTab(at: 0)
                    try? await Task.sleep(for: .seconds(1))
                    window.currentTab?.toggleReader()
                case "edge": browser.settings.pageFrame = .edgeToEdge
                case "edgetop":
                    browser.settings.pageFrame = .edgeToEdge
                    browser.settings.layout = .top
                case "start": browser.openWindow()
                case "private": browser.openWindow(isPrivate: true)
                case "assistant": window.toggleAssistant()
                case "hidden": window.toggleSidebar()
                case "settings": SettingsWindow.show(.appearance)
                case "account": SettingsWindow.show(.account)
                case "shortcuts": SettingsWindow.show(.shortcuts)
                case "failure": window.open(URL(string: "https://nothing.invalid")!, in: .newTab)
                default: break
                }
            }
        #endif
    }
}

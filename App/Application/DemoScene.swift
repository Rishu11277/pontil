import Foundation
import PontilCore

/// Sets up a window for automated screenshots. Does nothing in a release build.
enum DemoScene {
    static func runIfRequested() {
        #if DEBUG
            guard let scene = Demo.scene, let window = Browser.shared.windows.first else { return }
            if scene == "compare" {
                Task { await compare(in: window) }
                return
            }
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
                case "approval":
                    window.toggleAssistant()
                    window.assistant.messages = [
                        .init(role: .person, text: "Send Maya the notes from today"), .init(role: .step, text: "Opening mail.example.com", symbol: "arrow.right"),
                        .init(role: .step, text: "Typing “Notes from today” in Subject", symbol: "keyboard"),
                    ]
                    window.assistant.isAnswering = true
                    window.assistant.isActing = true
                    window.assistant.approval = .init(question: "Press “Send”?", detail: "This sends the form on mail.example.com.") { _ in }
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

    #if DEBUG
        private struct ComparePage: Decodable {
            var name: String
            var url: URL
            var wait: Double
            var read: String
        }

        /// Visits the same pages as `compare/firefox.py` and prints what each one says.
        private static func compare(in window: WindowModel) async {
            let folder = URL(filePath: ProcessInfo.processInfo.environment["PONTIL_COMPARE"]!)
            func say(_ name: String, _ result: String) {
                print("COMPARE pontil | \(name) | \(result)")
                fflush(stdout)
            }
            let blocker = Browser.shared.blocker
            for _ in 0..<240 {
                if case .ready = blocker.status { break }
                try? await Task.sleep(for: .seconds(1))
            }
            say("status", "\(blocker.status)")
            let pages = (try? JSONDecoder().decode([ComparePage].self, from: Data(contentsOf: folder.appending(path: "pages.json")))) ?? []
            let look = (try? String(contentsOf: folder.appending(path: "look.js"), encoding: .utf8)) ?? ""
            let sites = ((try? String(contentsOf: folder.appending(path: "sites.txt"), encoding: .utf8)) ?? "").split(separator: "\n").compactMap { URL(string: String($0)) }
            func visit(_ name: String, _ url: URL, _ read: String, steps: [(String, Double)]) async {
                let tab = window.open(url, in: .newTab)
                for (script, seconds) in steps {
                    if !script.isEmpty { _ = try? await tab.webView?.callAsyncJavaScript(script, contentWorld: .page) }
                    try? await Task.sleep(for: .seconds(seconds))
                }
                let result: String
                do { result = try await tab.webView?.callAsyncJavaScript(read, contentWorld: .page) as? String ?? "nothing" } catch { result = "failed: \(error)" }
                say(name, result + " | blocked \(tab.blockedCount)\(tab.failure.map { ", failure \($0.kind)" } ?? "")")
                window.close(tab, isAgreed: true)
            }
            for page in pages { await visit(page.name, page.url, page.read, steps: [("", page.wait)]) }
            let scroll = [("", 8.0), ("scrollTo(0, 1500)", 3), ("scrollTo(0, 3000)", 3)]
            for site in sites { await visit(site.absoluteString, site, look, steps: scroll) }
            // Once more without blocking, to see whether anything else went missing.
            Browser.shared.settings.blocksAds = false
            for page in pages where page.name.hasPrefix("youtube") { await visit("(blocking off) " + page.name, page.url, page.read, steps: [("", page.wait)]) }
            for site in sites { await visit("(blocking off) " + site.absoluteString, site, look, steps: scroll) }
            exit(0)
        }
    #endif
}

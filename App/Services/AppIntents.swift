import AppIntents
import AppKit
import PontilCore

struct OpenAddressIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Open Address or Search"
    nonisolated static let description = IntentDescription("Opens an address in a new Pontil tab, or searches the web for any other text.")
    nonisolated static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Address or Search") var text: String

    @MainActor func perform() async throws -> some IntentResult {
        guard let url = Browser.shared.settings.url(for: text) else {
            throw $text.needsValueError("What should Pontil open?")
        }
        (Browser.shared.regularWindow ?? Browser.shared.openWindow()).open(url, in: .newTab)
        return .result()
    }
}

struct NewPrivateWindowIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "New Private Window"
    nonisolated static let description = IntentDescription("Opens a Pontil window that remembers nothing.")
    nonisolated static let supportedModes: IntentModes = .foreground

    @MainActor func perform() async throws -> some IntentResult {
        Browser.shared.openWindow(isPrivate: true)
        return .result()
    }
}

struct CurrentPageIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Get Current Page"
    nonisolated static let description = IntentDescription("Returns the address of the page in front in Pontil.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<URL?> {
        .result(value: Browser.shared.regularWindow?.currentTab?.url)
    }
}

struct PageTextIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Get Text From Current Page"
    nonisolated static let description = IntentDescription("Returns the readable text of the page in front in Pontil.")

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<String> {
        .result(value: await Browser.shared.regularWindow?.currentTab?.text(limit: 100_000) ?? "")
    }
}

struct AssistantIntent: AppIntent {
    nonisolated static let title: LocalizedStringResource = "Ask Pontil to Do Something"
    nonisolated static let description = IntentDescription("Pontil's assistant searches, reads and clicks for you. It asks in Pontil before anything that sends, buys or deletes.")
    nonisolated static let supportedModes: IntentModes = .foreground

    @Parameter(title: "Request") var request: String

    @MainActor func perform() async throws -> some IntentResult {
        let window = Browser.shared.regularWindow ?? Browser.shared.openWindow()
        if !window.isAssistantVisible { window.toggleAssistant() }
        window.assistant.mode = .act
        window.assistant.act(request, in: window)
        return .result()
    }
}

struct PontilShortcuts: AppShortcutsProvider {
    nonisolated static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenAddressIntent(), phrases: ["Search with \(.applicationName)", "Open a page in \(.applicationName)"],
            shortTitle: "Open or Search", systemImageName: "magnifyingglass")
        AppShortcut(
            intent: NewPrivateWindowIntent(), phrases: ["New private window in \(.applicationName)"],
            shortTitle: "New Private Window", systemImageName: "eyeglasses")
        AppShortcut(
            intent: CurrentPageIntent(), phrases: ["Get the current page from \(.applicationName)"],
            shortTitle: "Current Page", systemImageName: "link")
        AppShortcut(
            intent: AssistantIntent(), phrases: ["Ask \(.applicationName) to do something", "Use the \(.applicationName) assistant"],
            shortTitle: "Assistant", systemImageName: "sparkles")
    }
}

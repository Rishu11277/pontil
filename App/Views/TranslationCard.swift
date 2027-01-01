import PontilCore
import SwiftUI
@preconcurrency import Translation

/// Offers to translate a page, and shows how it is going.
struct TranslationCard: View {
    let tab: Tab
    let translation: PageTranslation
    @Environment(Browser.self) private var browser

    /// Once a page is translated, the page says it all.
    static func isNeeded(_ translation: PageTranslation) -> Bool { translation.state != .done && translation.state != .original }

    var body: some View {
        let language = PageTranslation.name(translation.source)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: Theme.inset) {
                ColorTile(symbol: "character.bubble.fill", color: Palette.blue)
                Text(title(language)).font(Theme.heading).lineLimit(1)
                Spacer(minLength: 0)
                if translation.state == .working { ProgressView().controlSize(.small) }
                Button("Close", systemImage: "xmark") { translation.state == .working ? translation.showOriginal() : tab.dismissTranslation() }.buttonStyle(QuietButtonStyle()).help("Close")
            }
            if case .failed(let reason) = translation.state {
                Text(reason).font(Theme.small).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if translation.state == .offered {
                HStack(spacing: 8) {
                    Button("Never for \(language)") {
                        if let code = translation.source.languageCode?.identifier { browser.settings.keptLanguages.insert(code) }
                        tab.dismissTranslation()
                    }
                    .buttonStyle(.standard)
                    Spacer(minLength: 0)
                    Button("Translate") { tab.translate() }.buttonStyle(.main)
                }
            }
        }
        .padding(16).frame(width: 320).floating()
        .translationTask(translation.download) { session in
            // macOS asks here whether it may download the language.
            nonisolated(unsafe) let session = session
            do {
                try await session.prepareTranslation()
                translation.downloadEnded(true)
            } catch {
                translation.downloadEnded(false)
            }
        }
    }

    private func title(_ language: String) -> String {
        switch translation.state {
        case .working: "Translating from \(language)"
        case .failed: "Not translated"
        default: "This page is in \(language)"
        }
    }
}

/// How pages in other languages are handled.
struct TranslationSettings: View {
    @Environment(Browser.self) private var browser
    @State private var languages: [String] = []

    var body: some View {
        @Bindable var browser = browser
        Section {
            SwitchRow("Offer to translate pages", "When a page is in a language your Mac doesn't use", isOn: $browser.settings.offersTranslation)
            SettingRow("Translate into") {
                Choice("Translate into", $browser.settings.translatesInto, [""] + languages) { $0.isEmpty ? "The language of this Mac" : PageTranslation.name(.init(identifier: $0)) }
            }
            if !browser.settings.keptLanguages.isEmpty {
                let names = browser.settings.keptLanguages.map { PageTranslation.name(.init(identifier: $0)) }.sorted().formatted(.list(type: .and))
                SettingRow("Never offered", names) { Button("Reset") { browser.settings.keptLanguages = [] }.buttonStyle(.standard) }
            }
        } header: { Text("Translation") } footer: {
            Text("Apple's translator runs on this Mac, so the page's words stay here. Apple may count how often apps translate and between which languages.")
        }
        .task { languages = await PageTranslation.supported() }
    }
}

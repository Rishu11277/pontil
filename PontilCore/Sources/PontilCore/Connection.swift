import PontilFilters

/// Every server that Pontil itself ever contacts. Websites you open are your own business and are not in here.
///
/// A test reads all of Pontil's code and fails if it finds an address that is missing from this list.
public struct Connection: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let reason: String
    public let servers: [String]

    public static let all: [Connection] = [
        .init(
            id: "filters", name: "Filter lists", reason: "Downloads block lists once a day. Sends nothing about you or your browsing.",
            servers: Array(Set(FilterList.all.compactMap { $0.url.host() })).sorted()),
        .init(
            id: "suggestions", name: "Search suggestions", reason: "Sends what you type to your search engine while you type. You can turn this off in General.",
            servers: ["search.brave.com", "suggestqueries.google.com", "api.bing.com", "www.startpage.com", "ac.ecosia.org", "kagi.com", "duckduckgo.com"]),
        .init(
            id: "updates", name: "Updates", reason: "Asks GitHub once a day for the newest version and downloads it. Sends nothing about you. You can turn this off in General.",
            servers: ["github.com", "release-assets.githubusercontent.com"]),
        .init(
            id: "assistant", name: "Assistant", reason: "Only when you ask it something that needs the web. It searches with your search engine and may read up to three of the results.",
            servers: ["Your search engine", "The pages it reads"]),
        .init(
            id: "models", name: "Other models", reason: "Only if you choose one instead of Apple's. What you ask and the pages the assistant works with then go to that provider, and to nobody else.",
            servers: ["api.openai.com", "auth.openai.com", "api.anthropic.com", "generativelanguage.googleapis.com", "api.mistral.ai", "openrouter.ai", "Any address you enter"]),
        .init(
            id: "harnesses", name: "Claude Code and Codex", reason: "Only when you click Install. Downloads the program of Anthropic or OpenAI, which then talks to its own maker.",
            servers: ["registry.npmjs.org"]),
        .init(
            id: "extensions", name: "Extension stores", reason: "Downloads extensions you add from Chrome's and Firefox's stores, and asks once a day for newer versions of them.",
            servers: ["addons.mozilla.org", "clients2.google.com", "clients2.googleusercontent.com"]),
        .init(
            id: "leaks", name: "Password leaks", reason: "Only when you click Check for Leaks. Sends the first five letters of each password's fingerprint, never the password.",
            servers: ["api.pwnedpasswords.com"]),
        .init(
            id: "sync", name: "Sync", reason: "Only with an account. Everything is encrypted on your Mac first, so the server can't read it.",
            servers: ["pontil-sync.anoni69035-2ea.workers.dev"]),
        .init(
            id: "fraud", name: "Dangerous sites", reason: "Apple's web engine checks addresses against a list from Apple and Google. You can turn this off below.",
            servers: ["Apple", "Google Safe Browsing"]),
    ]
}

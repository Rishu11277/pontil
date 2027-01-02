import Foundation
import Observation
import PontilCore

/// Which model the assistant uses, and everything needed to reach it. This belongs to the Mac and is not synced.
@Observable
final class ModelHub {
    static let shared = ModelHub()

    enum Source: String, Codable, CaseIterable {
        case apple, chatGPT, claude, codex, key

        var name: String {
            switch self {
            case .apple: "Apple Models"
            case .chatGPT: "ChatGPT Login"
            case .claude: "Claude"
            case .codex: "Codex"
            case .key: "API Key"
            }
        }
    }

    nonisolated struct Model: Codable, Hashable, Identifiable, Sendable {
        var id: String
        var name: String
    }

    struct Choice: Codable, Hashable {
        var source: Source
        /// Empty for the one that the source itself prefers.
        var model = ""
        var name = ""
        var connection: UUID?

        /// What the button at the top says.
        var title: String {
            switch source {
            case .apple: "Apple Models"
            case .claude: name.isEmpty ? "Claude" : "Claude \(name)"
            case .codex: name.isEmpty ? "Codex" : name
            default: name.isEmpty ? source.name : name
            }
        }
    }

    /// A provider that the person added with a key.
    struct Connection: Codable, Identifiable, Hashable {
        var id = UUID()
        var name: String
        var format: WireFormat
        var base: URL
        var models: [Model] = []
        var seesImages = true
        /// Models typed by hand, for servers that don't list any.
        var ownModels: [String] = []

        var all: [Model] { ownModels.map { Model(id: $0, name: $0) } + models }
    }

    /// Filled in with one click when adding a key.
    struct Preset: Identifiable {
        var name: String
        var format: WireFormat
        var base: String
        /// Where the person gets a key.
        var page: String?
        var id: String { name }

        static let all = [
            Preset(name: "Anthropic", format: .anthropic, base: "https://api.anthropic.com/v1", page: "https://platform.claude.com/settings/keys"),
            Preset(name: "OpenAI", format: .openAI, base: "https://api.openai.com/v1", page: "https://platform.openai.com/api-keys"),
            Preset(name: "Google Gemini", format: .openAI, base: "https://generativelanguage.googleapis.com/v1beta/openai", page: "https://aistudio.google.com/apikey"),
            Preset(name: "Mistral", format: .openAI, base: "https://api.mistral.ai/v1", page: "https://console.mistral.ai/api-keys"),
            Preset(name: "OpenRouter", format: .openAI, base: "https://openrouter.ai/api/v1", page: "https://openrouter.ai/settings/keys"),
            Preset(name: "Ollama on this Mac", format: .openAI, base: "http://localhost:11434/v1"),
            Preset(name: "LM Studio on this Mac", format: .openAI, base: "http://localhost:1234/v1"),
        ]
    }

    private struct Saved: Codable {
        var choice: Choice
        var connections: [Connection]
        var chatGPT: [Model]
        var hasLogin: Bool
    }

    var choice = Choice(source: .apple) { didSet { if choice != oldValue { save() } } }
    private(set) var connections: [Connection] = []
    private(set) var chatGPTModels: [Model] = []
    let login = ChatGPTLogin()
    let claude = HarnessHost(.claude)
    let codex = HarnessHost(.codex)
    @ObservationIgnored private var hasLogin = false
    @ObservationIgnored private var hasLooked = false
    private static let key = "assistantModels"

    private init() {
        guard Demo.dataFolder == nil, let data = UserDefaults.standard.data(forKey: Self.key), let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return }
        (connections, chatGPTModels, hasLogin) = (saved.connections, saved.chatGPT, saved.hasLogin)
        choice = saved.choice
    }

    private func save() {
        guard Demo.dataFolder == nil, let data = try? JSONEncoder().encode(Saved(choice: choice, connections: connections, chatGPT: chatGPTModels, hasLogin: hasLogin)) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
    }

    func harness(_ source: Source) -> HarnessHost? { source == .claude ? claude : source == .codex ? codex : nil }

    /// Finds out what is there. Only when the panel or the settings show it, so that nothing starts without a reason.
    func look(again: Bool = false) async {
        guard again || !hasLooked else { return }
        hasLooked = true
        async let first: Void = claude.check()
        async let second: Void = codex.check()
        if hasLogin { await login.load() }
        _ = await (first, second)
    }

    /// Whether the chosen model can be used, or what is missing.
    var problem: String? {
        switch choice.source {
        case .apple: return Assistant.unavailableReason
        case .chatGPT: return hasLogin || login.isSignedIn ? nil : "Sign in with ChatGPT to use this model."
        case .claude, .codex:
            guard let host = harness(choice.source) else { return nil }
            switch host.state {
            case .missing: return "\(host.harness.name) isn't installed yet."
            case .installing: return "\(host.harness.name) is being installed."
            case .signedOut, .signingIn: return "Sign in to \(host.harness.name) first."
            case .failed(let reason): return reason
            case .unknown, .ready: return nil
            }
        case .key: return connection == nil ? "Add an API key first." : choice.model.isEmpty ? "Choose a model first." : nil
        }
    }

    // MARK: ChatGPT

    func signIn() {
        // A private window would forget the login as soon as it closes.
        login.start(in: Browser.shared.regularWindow ?? Browser.shared.openWindow()) { [self] in
            hasLogin = true
            save()
            Task { await loadChatGPTModels() }
        }
    }

    func signOut() async {
        await login.signOut()
        hasLogin = false
        chatGPTModels = []
        if choice.source == .chatGPT { choice = Choice(source: .apple) }
        save()
    }

    func loadChatGPTModels() async {
        guard let key = try? await login.key(), let found = try? await ModelClient.models(ModelWire(format: .chatGPT, base: ChatGPTLogin.base, model: ""), key: key), !found.isEmpty else { return }
        chatGPTModels = found
        save()
    }

    // MARK: Keys

    var connection: Connection? { choice.connection.flatMap { id in connections.first { $0.id == id } } }

    /// Saves a provider. Without a new key, the old one stays.
    func save(_ connection: Connection, key: String?) async throws {
        if let key { try await Browser.shared.keeper.setModelKey(key, for: connection.id.uuidString) }
        if let index = connections.firstIndex(where: { $0.id == connection.id }) { connections[index] = connection } else { connections.append(connection) }
        save()
    }

    func remove(_ connection: Connection) async {
        connections.removeAll { $0.id == connection.id }
        if choice.connection == connection.id { choice = Choice(source: .apple) }
        try? await Browser.shared.keeper.setModelKey(nil, for: connection.id.uuidString)
        save()
    }

    func key(of connection: Connection) async -> String { (try? await Browser.shared.keeper.open().models?[connection.id.uuidString]) ?? "" }

    /// Remembers that a model can't look at pictures.
    func noteBlind() {
        guard let index = connections.firstIndex(where: { $0.id == choice.connection }) else { return }
        connections[index].seesImages = false
        save()
    }

    /// How to reach the chosen model, and the key for it.
    func wire(isRefused: Bool = false) async throws -> (wire: ModelWire, key: String) {
        if choice.source == .chatGPT {
            let key = try await login.key(isRefused: isRefused)
            if chatGPTModels.isEmpty { await loadChatGPTModels() }
            guard let model = choice.model.isEmpty ? chatGPTModels.first?.id : choice.model else { throw ModelClient.Unwelcome(message: "Your ChatGPT plan offers no models for other apps right now.") }
            return (ModelWire(format: .chatGPT, base: ChatGPTLogin.base, model: model), key)
        }
        guard let connection else { throw ModelClient.Unwelcome(message: "Add an API key first.") }
        var wire = ModelWire(format: connection.format, base: connection.base, model: choice.model)
        wire.seesImages = connection.seesImages
        return (wire, await key(of: connection))
    }
}

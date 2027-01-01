import PontilCore
import SwiftUI

/// Who answers in the assistant: Apple's model, a plan the person already has, or a key of their own.
struct AssistantSettings: View {
    @State private var editing: Edit?
    private var hub: ModelHub { ModelHub.shared }

    private struct Edit: Identifiable {
        let id = UUID()
        var connection: ModelHub.Connection?
    }

    var body: some View {
        Groups {
            Section {
                SettingRow("Model", "You can also change it below the field you write in.") { ModelMenu(isButton: true) }
            } footer: {
                Text("Apple's model runs on this Mac, and nothing leaves it. All others see what you ask, your name, and the pages and tabs they work with. No model ever sees passwords, sign-in codes or card numbers, and all of them ask you before they buy, send, upload or delete anything.")
            }
            Section("Providers") {
                provider("apple.logo", Palette.gray, "Apple Models", Assistant.unavailableReason ?? "Free and private. Best at short jobs.") { EmptyView() }
                provider("bubble.left.and.text.bubble.right", Palette.green, "ChatGPT Login", chatGPT) { login }
                harness(hub.claude, Palette.ember, "asterisk", "Uses your Claude plan through Claude Code, Anthropic's own program.")
                harness(hub.codex, Palette.blue, "chevron.left.forwardslash.chevron.right", "Uses your ChatGPT plan through Codex, OpenAI's own program.")
            }
            Section {
                ForEach(hub.connections) { connection in
                    provider(connection.format == .anthropic ? "a.circle" : "o.circle", Palette.indigo, connection.name, "\(connection.base.host() ?? "") · \(connection.all.count) models") {
                        HStack(spacing: 0) {
                            Button("Edit", systemImage: "pencil") { editing = Edit(connection: connection) }.help("Edit")
                            Button("Remove", systemImage: "trash") { Task { await hub.remove(connection) } }.help("Remove this key")
                        }
                        .buttonStyle(QuietButtonStyle())
                    }
                }
                SettingRow("Use a key of your own", "For Anthropic, OpenAI, Google, Mistral, OpenRouter, a model on this Mac, and every other service that speaks one of their formats.") {
                    Button("Add a Key…") { editing = Edit() }.buttonStyle(.standard)
                }
            } header: {
                Text("API Keys")
            } footer: {
                Text("Keys are kept in this Mac's Keychain. They are not synced, and go only to the address you enter.")
            }
        }
        .task { await hub.look(again: true) }
        .sheet(item: $editing) { ConnectionEditor(old: $0.connection) }
    }

    private func provider(_ symbol: String, _ color: Color, _ title: String, _ detail: String, @ViewBuilder control: () -> some View) -> some View {
        HStack(spacing: 12) {
            ColorTile(symbol: symbol, color: color)
            SettingRow(title, detail, control: control)
        }
    }

    private var chatGPT: String {
        switch hub.login.state {
        case .signedOut: "Uses your ChatGPT plan. You sign in on OpenAI's own page."
        case .waiting: "Finish signing in on the page that opened."
        case .signedIn(let email): email.isEmpty ? "Signed in." : "Signed in as \(email)."
        case .failed(let reason): reason
        }
    }

    @ViewBuilder private var login: some View {
        switch hub.login.state {
        case .signedOut: Button("Sign In") { hub.signIn() }.buttonStyle(.standard)
        case .failed: Button("Try Again") { hub.signIn() }.buttonStyle(.standard)
        case .waiting: Button("Cancel") { hub.login.cancel() }.buttonStyle(.standard)
        case .signedIn: Button("Sign Out") { Task { await hub.signOut() } }.buttonStyle(.standard)
        }
    }

    private func harness(_ host: HarnessHost, _ color: Color, _ symbol: String, _ about: String) -> some View {
        let detail = switch host.state {
        case .unknown: about
        case .missing: about + " Pontil downloads it from \(host.harness.maker) and checks who signed it."
        case .installing(let share): share.map { "Downloading… \($0.formatted(.percent.precision(.fractionLength(0))))" } ?? "Checking and unpacking…"
        case .signedOut: about + " Sign in once, on \(host.harness.maker)'s own page."
        case .signingIn: "Finish signing in in your browser."
        case .ready: "Ready. Version \(host.version)" + (host.isOurs ? "." : ", which you installed yourself.")
        case .failed(let reason): reason
        }
        return provider(symbol, color, host.harness.name, detail) {
            HStack(spacing: Theme.margin) {
                HarnessButton(host: host)
                if host.isOurs, host.isInstalled {
                    Menu {
                        Button("Update to the Newest Version") { host.install() }
                        Button("Remove from This Mac") { Task { await host.uninstall() } }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(QuietButtonStyle()).menuIndicator(.hidden).fixedSize().accessibilityLabel("More")
                }
            }
        }
    }
}

/// Adds or changes a key: which format, which address, which key.
private struct ConnectionEditor: View {
    let old: ModelHub.Connection?
    @State private var preset = ""
    @State private var name: String
    @State private var format: WireFormat
    @State private var base: String
    @State private var key = ""
    @State private var model: String
    @State private var failure = ""
    private static let own = "Another service"

    init(old: ModelHub.Connection?) {
        self.old = old
        _name = State(initialValue: old?.name ?? "")
        _format = State(initialValue: old?.format ?? .openAI)
        _base = State(initialValue: old?.base.absoluteString ?? "")
        _model = State(initialValue: old?.ownModels.joined(separator: ", ") ?? "")
        _preset = State(initialValue: old == nil ? "" : Self.own)
    }

    private var address: URL? { ModelWire.base(base, format: format) }
    private var problem: String? { base.count > 8 && address == nil ? "Enter an address that starts with https://. Only models at home may do without." : nil }

    var body: some View {
        let chosen = ModelHub.Preset.all.first { $0.name == preset }
        EditorSheet(symbol: "key", color: Palette.sky, title: old == nil ? "Add a Key" : "Edit Key", problem: problem, isReady: address != nil, failure: failure, save: save) {
            Section {
                if old == nil {
                    SettingRow("Service") {
                        Choice("Service", Binding(get: { preset }, set: choose), [""] + ModelHub.Preset.all.map(\.name) + [Self.own]) { $0.isEmpty ? "Choose…" : $0 }
                    }
                }
                SettingRow("Format") { Segments("Format", $format, [.openAI: "OpenAI", .anthropic: "Anthropic"]) }
                FieldRow("Base URL", "https://api.example.com/v1", text: $base)
                SettingRow("API key", chosen?.page == nil && chosen != nil ? "Not needed for a model on this Mac." : nil) {
                    SecureField("API key", text: $key, prompt: Text(old == nil ? "" : "Unchanged")).labelsHidden().field().frame(width: 264)
                }
            } footer: {
                if let chosen, let page = chosen.page.flatMap(URL.init(string:)) {
                    Button("Get a key from \(chosen.name)") { Browser.shared.regularWindow?.open(page, in: .newTab) }.buttonStyle(.link)
                }
            }
            Section {
                FieldRow("Name", "Such as Mistral", text: $name)
                FieldRow("Model", "Only if the list is empty", text: $model)
            }
        }
    }

    private func choose(_ new: String) {
        let before = ModelHub.Preset.all.first { $0.name == preset }
        preset = new
        guard let chosen = ModelHub.Preset.all.first(where: { $0.name == new }) else {
            if let before, base == before.base { base = "" }
            return
        }
        if name.isEmpty || name == before?.name { name = chosen.name }
        (format, base) = (chosen.format, chosen.base)
    }

    /// Asks the service for its models, which also shows whether the key is right.
    private func save() async -> Bool {
        guard let address else { return false }
        let hub = ModelHub.shared, typed = model.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let secret = key.trimmingCharacters(in: .whitespacesAndNewlines)
        var new = old ?? ModelHub.Connection(name: "", format: format, base: address)
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        (new.name, new.format, new.base, new.ownModels, new.seesImages) = (title.isEmpty ? address.host() ?? "Key" : title, format, address, typed, true)
        var test = secret
        if secret.isEmpty, let old { test = await hub.key(of: old) }
        do {
            new.models = try await ModelClient.models(ModelWire(format: format, base: address, model: ""), key: test)
        } catch let refusal as ModelClient.Unwelcome {
            failure = "The service didn't accept this key: \(AgentRules.line(refusal.message, limit: 160))"
            return false
        } catch {
            guard !typed.isEmpty else {
                failure = "\((error as? ModelReply.Failure)?.message ?? "The service didn't answer.") If it has no list of models, type the name of one under Model."
                return false
            }
            new.models = []
        }
        guard let first = new.all.first else {
            failure = "The service lists no models. Type the name of one under Model."
            return false
        }
        do { try await hub.save(new, key: secret.isEmpty && old != nil ? nil : secret) } catch {
            failure = "The key couldn't be kept in the Keychain. Try again."
            return false
        }
        if old == nil { hub.choice = .init(source: .key, model: first.id, name: first.name, connection: new.id) }
        return true
    }
}

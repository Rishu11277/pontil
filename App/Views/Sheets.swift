import Observation
import PontilCore
import SwiftUI

struct SpaceEditor: View {
    let window: WindowModel
    let space: Space?
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "sparkles"
    @State private var tint = Space.Tint.lagoon
    @State private var isIsolated = false

    private static let symbols = [
        "circle.hexagongrid", "house", "briefcase", "book", "graduationcap", "heart", "leaf", "flame", "drop", "moon.stars", "sparkles",
        "music.note", "gamecontroller", "airplane", "cart", "camera", "paintpalette", "hammer", "terminal", "flask", "globe.americas", "pawprint",
        "cup.and.saucer", "bolt",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                ColorTile(symbol: symbol, color: tint.color, size: 48)
                TextField("Name", text: $name, prompt: Text("Name this Space")).textFieldStyle(.plain).font(Theme.title).onSubmit(save)
            }
            HStack(spacing: 16) {
                ForEach(Space.Tint.allCases, id: \.self) { option in
                    Button { tint = option } label: {
                        Circle().fill(option.color).frame(width: 24, height: 24)
                            .background { Circle().strokeBorder(option.color, lineWidth: 2).padding(-4).opacity(tint == option ? 1 : 0) }
                    }
                    .buttonStyle(.plain).accessibilityLabel(option.name).accessibilityAddTraits(tint == option ? .isSelected : [])
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 8), count: 8), spacing: 8) {
                ForEach(Self.symbols, id: \.self) { option in
                    Button { symbol = option } label: {
                        Image(systemName: option).font(Theme.symbol).frame(width: 32, height: 32)
                            .foregroundStyle(symbol == option ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(symbol == option ? AnyShapeStyle(tint.color) : AnyShapeStyle(.primary.opacity(Theme.rest)), in: .rect(cornerRadius: Theme.controlRadius))
                    }
                    .buttonStyle(.plain).accessibilityLabel(option)
                }
            }
            if space == nil {
                SwitchRow("Separate logins", "Use different accounts here than in your other Spaces. This can't be changed later.", isOn: $isIsolated)
            }
            HStack(spacing: Theme.margin) {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.buttonStyle(.standard).keyboardShortcut(.cancelAction)
                Button(space == nil ? "Create Space" : "Save", action: save).buttonStyle(.main).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }
        .padding(24).frame(width: 360).tint(tint.color)
        .onAppear {
            guard let space else { return }
            (name, symbol, tint) = (space.name, space.symbol, space.tint)
        }
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func save() {
        guard !trimmed.isEmpty else { return }
        if var space {
            (space.name, space.symbol, space.tint) = (trimmed, symbol, tint)
            browser.update(space)
        } else {
            let new = browser.addSpace(name: trimmed, symbol: symbol, tint: tint, isIsolated: isIsolated)
            withAnimation(Theme.spring) { window.select(space: new.id) }
        }
        dismiss()
    }
}

/// Greets a new person once.
@Observable
final class Welcome {
    static let shared = Welcome()
    private var target: UUID?

    func offer(in window: WindowModel) {
        let key = "didWelcome"
        guard Demo.dataFolder == nil || Demo.scene == "welcome", !UserDefaults.standard.bool(forKey: key) || Demo.scene == "welcome" else { return }
        UserDefaults.standard.set(true, forKey: key)
        target = window.id
    }

    subscript(isPresentedIn id: UUID) -> Bool {
        get { target == id }
        set { if !newValue, target == id { target = nil } }
    }
}

struct WelcomeView: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var profiles: [BrowserProfile] = []
    @State private var chosen: BrowserProfile?
    @State private var isWorking = false
    @State private var makesDefault = true

    var body: some View {
        @Bindable var browser = browser
        VStack(spacing: 24) {
            Orb(tint: window.tint).frame(width: 96, height: 96).padding(.top, 8)
            VStack(spacing: 8) {
                Text("Welcome to Pontil").font(Theme.title)
                Text("Fast, quiet and yours to shape.").foregroundStyle(.secondary)
            }
            Groups {
                Section {
                    SettingRow("Search with") { Choice("Search with", $browser.settings.searchEngine, SearchEngine.allCases.filter { $0 != .custom }) { $0.name } }
                    SettingRow("Bring bookmarks and history from") { Choice("Bring bookmarks and history from", $chosen, [BrowserProfile?.none] + profiles.map(Optional.some)) { $0?.name ?? "Nowhere" } }
                    SettingRow("Tabs") { Segments("Tabs", $browser.settings.layout, [.sidebar: "Sidebar", .top: "On Top"]) }
                    SwitchRow("Make Pontil my default browser", isOn: $makesDefault)
                }
            }
            Button(action: start) {
                Group { if isWorking { ProgressView().controlSize(.small) } else { Text("Start Browsing") } }
            }
            .buttonStyle(.wideMain).keyboardShortcut(.defaultAction).disabled(isWorking)
            Text("Have an account? Sign in under Settings › Account and Sync.").font(Theme.small).foregroundStyle(.secondary)
        }
        .padding(24).frame(width: 456)
        .task {
            profiles = await ImportSettings.find().filter { $0.family != .safari }
        }
    }

    private func start() {
        isWorking = true
        Task {
            if let chosen {
                let result = await ImportSettings.run(chosen, into: browser)
                window.show(.init(symbol: "square.and.arrow.down", text: result))
            }
            isWorking = false
            dismiss()
            if makesDefault, !DefaultBrowser.isPontil { DefaultBrowser.request() }
        }
    }
}

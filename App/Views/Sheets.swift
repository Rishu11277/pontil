import Observation
import PontilCore
import SwiftUI

struct SpaceEditor: View {
    let window: WindowModel
    let space: Space?
    @Environment(Browser.self) private var browser
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var symbol = "star"
    @State private var tint = Space.Tint.lagoon
    @State private var isIsolated = false
    @FocusState private var isNaming: Bool

    /// What a Space can look like, and how VoiceOver reads it. None of these is also a button somewhere in Pontil.
    private static let symbols: [(symbol: String, name: String)] = [
        ("house", "House"), ("briefcase", "Briefcase"), ("graduationcap", "Graduation cap"), ("book", "Book"), ("heart", "Heart"), ("star", "Star"), ("flag", "Flag"), ("person.2", "People"),
        ("cart", "Shopping cart"), ("creditcard", "Card"), ("airplane", "Airplane"), ("fork.knife", "Fork and knife"), ("cup.and.saucer", "Cup"), ("dumbbell", "Dumbbell"),
        ("gamecontroller", "Game controller"), ("music.note", "Music"), ("film", "Film"), ("camera", "Camera"), ("paintpalette", "Paint palette"), ("hammer", "Hammer"), ("terminal", "Terminal"),
        ("flask", "Flask"), ("chart.bar", "Chart"), ("newspaper", "Newspaper"), ("envelope", "Envelope"), ("globe.americas", "Globe"), ("leaf", "Leaf"), ("pawprint", "Paw print"),
        ("flame", "Flame"), ("drop", "Drop"), ("bolt", "Bolt"), ("moon.stars", "Moon and stars"),
    ]

    /// An icon from an older version, or one that the assistant chose, stays on offer for its own Space.
    private var choices: [(symbol: String, name: String)] {
        guard let old = space?.symbol, !Self.symbols.contains(where: { $0.symbol == old }) else { return Self.symbols }
        return Self.symbols + [(old, "The icon it has now")]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack(spacing: 16) {
                ColorTile(symbol: symbol, color: tint.color, size: 48)
                VStack(alignment: .leading, spacing: 4) {
                    Text(space == nil ? "New Space" : "Edit Space").font(Theme.title).accessibilityAddTraits(.isHeader)
                    Text("Keeps its own tabs and pinned pages").foregroundStyle(.secondary)
                }
            }
            part("Name") { TextField("Name", text: $name, prompt: Text("Work, School, Family…")).field().focused($isNaming).onSubmit(save) }
            part("Color") {
                HStack(spacing: 16) {
                    ForEach(Space.Tint.allCases, id: \.self) { option in
                        Button { tint = option } label: {
                            Circle().fill(option.color).frame(width: 24, height: 24)
                                .background { Circle().strokeBorder(option.color, lineWidth: 2).padding(-4).opacity(tint == option ? 1 : 0) }
                        }
                        .buttonStyle(.plain).help(option.name).accessibilityLabel(option.name).accessibilityAddTraits(tint == option ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 4).padding(.vertical, 4)
            }
            part("Icon") {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(32), spacing: 8), count: 8), spacing: 8) {
                    ForEach(choices, id: \.symbol) { option in
                        Button { symbol = option.symbol } label: {
                            Image(systemName: option.symbol).font(Theme.symbol).frame(width: 32, height: 32)
                                .foregroundStyle(symbol == option.symbol ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                                .background(symbol == option.symbol ? AnyShapeStyle(tint.color) : AnyShapeStyle(.primary.opacity(Theme.rest)), in: .rect(cornerRadius: Theme.controlRadius))
                        }
                        .buttonStyle(.plain).accessibilityLabel(option.name).accessibilityAddTraits(symbol == option.symbol ? .isSelected : [])
                    }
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
            isNaming = true
            guard let space else {
                // Something no other Space has, so that they can be told apart without choosing anything.
                let used = browser.spaces
                symbol = Self.symbols.dropFirst().first { option in !used.contains { $0.symbol == option.symbol } }?.symbol ?? symbol
                tint = Space.Tint.allCases.first { option in !used.contains { $0.tint == option } } ?? tint
                return
            }
            (name, symbol, tint) = (space.name, space.symbol, space.tint)
        }
    }

    private func part(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.label).foregroundStyle(.secondary)
            content()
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
        guard Demo.dataFolder == nil, !UserDefaults.standard.bool(forKey: key) else { return }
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
            Mark(tint: window.tint).frame(width: 152, height: 152).padding(.bottom, -12)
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

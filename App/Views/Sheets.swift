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
    @State private var hasChosenSymbol = false
    @FocusState private var isNaming: Bool

    /// What a Space can look like, and how VoiceOver reads it. None of these is also a button somewhere in Pontil.
    /// The words are names of Spaces that it fits.
    private static let symbols: [(symbol: String, name: String, words: String)] = [
        ("house", "House", "home house"),
        ("briefcase", "Briefcase", "work job office business company client clients"),
        ("graduationcap", "Graduation cap", "school class classes college university study homework education learning"),
        ("book", "Book", "book books reading library research"),
        ("heart", "Heart", "health personal love me"),
        ("star", "Star", "favorites important"),
        ("flag", "Flag", "goals plans"),
        ("person.2", "People", "family friends people kids parents team social"),
        ("cart", "Shopping cart", "shopping shop store groceries"),
        ("creditcard", "Card", "money bank banking finance finances budget bills taxes"),
        ("airplane", "Airplane", "travel trip trips vacation holiday holidays flights"),
        ("fork.knife", "Fork and knife", "food recipes cooking restaurants dinner"),
        ("cup.and.saucer", "Cup", "coffee tea break"),
        ("dumbbell", "Dumbbell", "gym fitness workout sport sports exercise"),
        ("gamecontroller", "Game controller", "game games gaming play fun"),
        ("music.note", "Music", "music songs singing"),
        ("film", "Film", "movies movie films film video videos tv youtube"),
        ("camera", "Camera", "photos photo photography camera"),
        ("paintpalette", "Paint palette", "art design drawing creative"),
        ("hammer", "Hammer", "project projects build building diy"),
        ("terminal", "Terminal", "code coding dev development programming software"),
        ("flask", "Flask", "science lab chemistry experiments"),
        ("chart.bar", "Chart", "data stats analytics marketing investing stocks"),
        ("newspaper", "Newspaper", "news"),
        ("envelope", "Envelope", "mail email"),
        ("globe.americas", "Globe", "world web internet languages"),
        ("leaf", "Leaf", "garden nature plants"),
        ("pawprint", "Paw print", "pets pet dog cat animals"),
        ("flame", "Flame", ""),
        ("drop", "Drop", "water"),
        ("bolt", "Bolt", "energy quick"),
        ("moon.stars", "Moon and stars", "night sleep relax"),
    ]

    private static func symbol(for name: String) -> String? {
        let words = Set(name.lowercased().split { !$0.isLetter })
        return symbols.first { option in option.words.split(separator: " ").contains { words.contains($0) } }?.symbol
    }

    /// An icon from an older version, or one that the assistant chose, stays on offer for its own Space.
    private var choices: [(symbol: String, name: String)] {
        let all: [(symbol: String, name: String)] = Self.symbols.map { ($0.symbol, $0.name) }
        guard let old = space?.symbol, !Self.symbols.contains(where: { $0.symbol == old }) else { return all }
        return all + [(old, "The icon it has now")]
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
                        Button { (symbol, hasChosenSymbol) = (option.symbol, true) } label: {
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
        .onChange(of: name) { if space == nil, !hasChosenSymbol { symbol = Self.symbol(for: name) ?? spare } }
        .onAppear {
            isNaming = true
            guard let space else {
                symbol = spare
                // The color that the fewest Spaces have, so that they can be told apart without choosing anything.
                let used = browser.spaces.map(\.tint)
                tint = Space.Tint.allCases.min { first, second in used.count { $0 == first } < used.count { $0 == second } } ?? tint
                return
            }
            (name, symbol, tint) = (space.name, space.symbol, space.tint)
        }
    }

    /// An icon that no other Space has.
    private var spare: String {
        Self.symbols.dropFirst().first { option in !browser.spaces.contains { $0.symbol == option.symbol } }?.symbol ?? "star"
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
            profiles = await ImportSettings.find().filter { $0.family != .safari && !$0.isProtected }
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

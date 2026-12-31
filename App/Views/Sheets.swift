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
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 14) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).frame(width: 52, height: 52).background(tint.color.gradient, in: .circle)
                TextField("Name", text: $name, prompt: Text("Name this Space")).textFieldStyle(.plain).font(.title2.weight(.semibold)).onSubmit(save)
            }
            HStack(spacing: 10) {
                ForEach(Space.Tint.allCases, id: \.self) { option in
                    Button { tint = option } label: {
                        Circle().fill(option.color.gradient).frame(width: 28, height: 28)
                            .overlay { Circle().strokeBorder(.background, lineWidth: 3).padding(2).opacity(tint == option ? 1 : 0) }
                    }
                    .buttonStyle(.plain).accessibilityLabel(option.name).accessibilityAddTraits(tint == option ? .isSelected : [])
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(36), spacing: 8), count: 8), spacing: 8) {
                ForEach(Self.symbols, id: \.self) { option in
                    Button { symbol = option } label: {
                        Image(systemName: option).font(.system(size: 14, weight: .medium)).frame(width: 36, height: 36)
                            .foregroundStyle(symbol == option ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                            .background(symbol == option ? AnyShapeStyle(tint.color) : AnyShapeStyle(.primary.opacity(0.06)), in: .rect(cornerRadius: 11))
                    }
                    .buttonStyle(.plain).accessibilityLabel(option)
                }
            }
            if space == nil {
                Toggle(isOn: $isIsolated) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Separate logins")
                        Text("Stay signed in to different accounts than in your other Spaces. This can't be changed later.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(space == nil ? "Create Space" : "Save", action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
            }
        }
        .padding(24).frame(width: 396).tint(tint.color)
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
        VStack(spacing: 22) {
            Orb(tint: window.tint).frame(width: 84, height: 84).padding(.top, 10)
            VStack(spacing: 6) {
                Text("Welcome to Pontil").font(.system(size: 28, weight: .bold))
                Text("Fast, quiet and yours to shape.").font(.title3).foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                row("Search with") {
                    Picker("Search engine", selection: $browser.settings.searchEngine) { ForEach(SearchEngine.allCases.filter { $0 != .custom }) { Text($0.name).tag($0) } }.labelsHidden().fixedSize()
                }
                Divider().padding(.leading, 16)
                row("Bring bookmarks and history from") {
                    Picker("Browser", selection: $chosen) {
                        Text("Nowhere").tag(BrowserProfile?.none)
                        ForEach(profiles) { Text($0.name).tag(Optional($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                Divider().padding(.leading, 16)
                row("Tabs") {
                    Picker("Tabs", selection: $browser.settings.layout) {
                        Text("Sidebar").tag(SharedSettings.Layout.sidebar)
                        Text("On Top").tag(SharedSettings.Layout.top)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Divider().padding(.leading, 16)
                row("Make Pontil my default browser") { Toggle("Default browser", isOn: $makesDefault).labelsHidden().toggleStyle(.switch) }
            }
            .background(.primary.opacity(0.05), in: .rect(cornerRadius: 16))
            Button(action: start) {
                Group { if isWorking { ProgressView().controlSize(.small) } else { Text("Start Browsing").fontWeight(.semibold) } }.frame(maxWidth: .infinity).frame(height: 26)
            }
            .buttonStyle(.glassProminent).controlSize(.large).keyboardShortcut(.defaultAction).disabled(isWorking)
            Text("Have an account? Sign in under Settings › Account and Sync.").font(.callout).foregroundStyle(.secondary)
        }
        .padding(28).frame(width: 470)
        .task {
            profiles = await ImportSettings.find().filter { $0.family != .safari }
        }
    }

    private func row(_ title: String, @ViewBuilder _ control: () -> some View) -> some View {
        HStack {
            Text(title)
            Spacer()
            control()
        }
        .padding(.horizontal, 16).frame(height: 48)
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

import PontilCore
import SwiftUI

/// Which Space a link from another app opens in.
struct LinkRuleSettings: View {
    @Environment(Browser.self) private var browser
    @State private var trial = ""
    @FocusState private var editing: UUID?

    var body: some View {
        let rules = browser.settings.linkRules
        Section {
            if rules.isEmpty { Text("Every link opens in the Space in front").foregroundStyle(.secondary) }
            ForEach(rules) { rule in LinkRuleRow(rule: rule, isFirst: rule.id == rules.first?.id, isLast: rule.id == rules.last?.id, editing: $editing) }
            SettingRow("Add a rule", "The first rule that fits a link decides") { Button("Add Rule", action: add).buttonStyle(.standard) }
            if !rules.isEmpty { tryOut }
        } header: { Text("Links from other apps") } footer: {
            Text("A site such as github.com includes everything on it and under it, such as gist.github.com. Use * for anything, as in github.com/work/*.")
        }
    }

    private var tryOut: some View {
        SettingRow("Try a link", answer) { TextField(String("https://github.com/pontil"), text: $trial).field().frame(width: 280).autocorrectionDisabled().accessibilityLabel("Link to try") }
    }

    private var answer: String {
        guard case .address(let url) = AddressParser.parse(trial) else { return "Type an address to see where it opens" }
        return browser.space(for: url).map { "Opens in \($0.name)" } ?? "Opens in the Space in front"
    }

    private func add() {
        guard let space = browser.spaces.last else { return }
        let rule = LinkRule(pattern: "", spaceID: space.id)
        withAnimation(Theme.quick) { browser.settings.linkRules.append(rule) }
        // Its field has to be there before it can take the cursor.
        Task { editing = rule.id }
    }
}

private struct LinkRuleRow: View {
    let rule: LinkRule
    let isFirst: Bool
    let isLast: Bool
    var editing: FocusState<UUID?>.Binding
    @Environment(Browser.self) private var browser
    @State private var pattern = ""

    private var isUnclear: Bool { !pattern.isEmpty && LinkRule.normalized(pattern) == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: Theme.margin) {
                TextField("github.com", text: $pattern).field().autocorrectionDisabled().focused(editing, equals: rule.id).onSubmit(tidy).accessibilityLabel("Site or address")
                spaces
                Toggle("Use this rule", isOn: Binding(get: { rule.isOn }, set: { isOn in change { $0.isOn = isOn } })).labelsHidden().toggleStyle(.switch)
                buttons
            }
            if isUnclear { Text("Type a site, such as github.com").font(Theme.small).foregroundStyle(Careful()) }
        }
        .onChange(of: rule.pattern, initial: true) { if pattern != rule.pattern { pattern = rule.pattern } }
        .onChange(of: pattern) { if pattern != rule.pattern { change { $0.pattern = pattern } } }
    }

    private var spaces: some View {
        let chosen = browser.space(rule.spaceID)
        return Menu {
            Picker("Space", selection: Binding(get: { rule.spaceID }, set: { id in change { $0.spaceID = id } })) {
                ForEach(browser.spaces) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
            }
            .pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: chosen?.symbol ?? "questionmark").foregroundStyle(chosen?.tint.color ?? Palette.gray).frame(width: Theme.icon)
                Text(chosen?.name ?? "Choose a Space").lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button).buttonStyle(.standard).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel("Space").accessibilityValue(chosen?.name ?? "None")
    }

    private var buttons: some View {
        HStack(spacing: 0) {
            if !isFirst || !isLast {
                Button("Move Up", systemImage: "chevron.up") { move(-1) }.disabled(isFirst).help("Move up")
                Button("Move Down", systemImage: "chevron.down") { move(1) }.disabled(isLast).help("Move down")
            }
            Button("Delete", systemImage: "trash") { withAnimation(Theme.quick) { browser.settings.linkRules.removeAll { $0.id == rule.id } } }.help("Delete")
        }
        .buttonStyle(QuietButtonStyle())
    }

    private func tidy() { if let short = LinkRule.normalized(pattern) { pattern = short } }

    private func change(_ edit: (inout LinkRule) -> Void) {
        guard let index = browser.settings.linkRules.firstIndex(where: { $0.id == rule.id }) else { return }
        edit(&browser.settings.linkRules[index])
    }

    private func move(_ step: Int) {
        let rules = browser.settings.linkRules
        guard let index = rules.firstIndex(where: { $0.id == rule.id }), rules.indices.contains(index + step) else { return }
        withAnimation(Theme.quick) { browser.settings.linkRules.swapAt(index, index + step) }
    }
}

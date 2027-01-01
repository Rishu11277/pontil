import AppKit
import PontilCore
import SwiftUI
import UniformTypeIdentifiers

/// The person's own blocking rules: a list to look through, or the plain text behind it.
struct OwnRuleSettings: View {
    /// What the settings window scrolls to.
    static let anchor = "own rules"

    @Environment(Browser.self) private var browser
    @State private var showsText = false
    @State private var query = ""
    @State private var newRule = ""
    @State private var message: String?
    /// What was deleted, the latest last.
    @State private var removed: [[OwnRule]] = []
    /// The groups that are not the way they start out.
    @State private var flipped: Set<String> = []
    @State private var limit = 50

    private var rules: [OwnRule] { OwnRules.read(browser.settings.ownFilters) }

    var body: some View {
        let rules = self.rules
        Section {
            tools(rules)
            if showsText {
                editor
            } else {
                if let last = removed.last { undo(last) }
                if rules.count > 6 || !query.isEmpty { SearchField(prompt: "Search your rules", text: $query) }
                list(rules)
                field
            }
        } header: { Text("Your own rules") } footer: {
            Text(showsText ? "One per line, in uBlock Origin's format. Lines that start with !off are switched off." : "To hide something without typing, click the shield next to the address.")
        }
    }

    // MARK: Parts

    private func tools(_ rules: [OwnRule]) -> some View {
        VStack(alignment: .leading, spacing: Theme.margin) {
            HStack(spacing: Theme.margin) {
                Segments("View", $showsText, [false: "List", true: "Text"])
                Spacer(minLength: 16)
                Button("Import…", action: read).buttonStyle(.standard)
                Button("Export…", action: write).buttonStyle(.standard).disabled(rules.isEmpty)
            }
            .id(Self.anchor)
            if let message { Text(message).font(Theme.small).foregroundStyle(.secondary) }
        }
        .onChange(of: SettingsNavigation.shared.ruleSite, initial: true) { _, site in
            guard let site else { return }
            showsText = false
            query = site
        }
    }

    private func undo(_ last: [OwnRule]) -> some View {
        SettingRow(last.count == 1 ? "Rule deleted" : "\(last.count) rules deleted", last.count == 1 ? last[0].text : nil) {
            Button("Undo") {
                change { OwnRules.restoring(last, to: $0) }
                removed.removeLast()
            }
            .buttonStyle(.standard)
        }
    }

    @ViewBuilder private func list(_ rules: [OwnRule]) -> some View {
        let host = query.lowercased(), groups = OwnRules.groups(query.isEmpty ? rules : rules.filter { $0.mentions(query) || $0.concerns(host) })
        let startsOpen = groups.count < 4 || !query.isEmpty, problems = Set(browser.blocker.ownProblems)
        if groups.isEmpty { Text(query.isEmpty ? "No rules yet" : "No rule mentions “\(query)”").foregroundStyle(.secondary) }
        ForEach(groups.prefix(limit)) { group in
            OwnRuleGroup(group: group, isOpen: startsOpen != flipped.contains(group.id), problems: problems) { flip(group.id) } turn: { chosen, isOn in
                change { OwnRules.setting(chosen, isOn: isOn, in: $0) }
            } remove: { chosen in
                removed.append(chosen)
                change { OwnRules.removing(chosen, from: $0) }
            }
        }
        if groups.count > limit { Button("Show More") { limit += 100 }.buttonStyle(.standard) }
    }

    private var field: some View {
        HStack(spacing: Theme.margin) {
            TextField("example.com##.banner", text: $newRule).field().font(.system(size: 12, design: .monospaced)).autocorrectionDisabled().onSubmit(add).accessibilityLabel("New rule")
            Button("Add", action: add).buttonStyle(.standard).disabled(newRule.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    private var editor: some View {
        @Bindable var browser = browser
        return VStack(alignment: .leading, spacing: Theme.margin) {
            TextEditor(text: $browser.settings.ownFilters)
                .font(.system(size: 12, design: .monospaced)).scrollContentBackground(.hidden).autocorrectionDisabled()
                .padding(.horizontal, 6).padding(.vertical, Theme.margin).frame(height: 260)
                .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
                .accessibilityLabel("Your own rules")
            ForEach(browser.blocker.ownProblems.prefix(3), id: \.self) { problem in
                Text("Pontil can't use this rule: \(problem)").font(Theme.small).foregroundStyle(Careful()).lineLimit(2)
            }
            if browser.settings.ownFilters.utf8.count > OwnRules.longest { Text("These rules are too long to sync to your other Macs.").font(Theme.small).foregroundStyle(Careful()) }
        }
    }

    // MARK: Actions

    private func change(_ edit: (String) -> String) { withAnimation(Theme.quick) { browser.settings.ownFilters = edit(browser.settings.ownFilters) } }

    private func flip(_ id: String) { withAnimation(Theme.quick) { if flipped.remove(id) == nil { flipped.insert(id) } } }

    private func add() {
        let typed = newRule.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return }
        guard let rule = OwnRules.read(typed).first, rule.isOn, OwnFilters(rule.text).used > 0 else { return message = "Pontil can't use that rule. Try something like example.com##.banner" }
        change { OwnRules.adding(rule.text, to: $0) }
        message = nil
        newRule = ""
    }

    private func write() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "My Pontil rules.txt"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do {
            try OwnRules.exported(browser.settings.ownFilters).write(to: file, atomically: true, encoding: .utf8)
            message = "Saved as \(file.lastPathComponent)."
        } catch {
            message = "The file couldn't be saved."
        }
    }

    private func read() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        guard panel.runModal() == .OK, let file = panel.url else { return }
        guard let text = try? String(contentsOf: file, encoding: .utf8) else { return message = "Pontil can't read that file." }
        guard let result = OwnRules.merging(text, into: browser.settings.ownFilters) else { return message = "That file is too long for your own rules, which have room for about 40 KB." }
        change { _ in result.text }
        message = result.added == 0 ? "Nothing new in that file." : result.added == 1 ? "Added 1 rule." : "Added \(result.added) rules."
    }
}

/// The rules for one site, or for every site.
private struct OwnRuleGroup: View {
    let group: OwnRules.Group
    let isOpen: Bool
    let problems: Set<String>
    let flip: () -> Void
    let turn: ([OwnRule], Bool) -> Void
    let remove: ([OwnRule]) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: Theme.margin) {
                Button(action: flip) {
                    HStack(spacing: Theme.inset) {
                        Image(systemName: "chevron.right").font(Theme.label).foregroundStyle(.secondary).rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: Theme.icon)
                        Caption(group.title, detail)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "Open" : "Closed")
                if group.rules.count > 1 { controls(group.rules, name: "All rules for \(group.title)") }
            }
            if isOpen { ForEach(group.rules) { row($0) } }
        }
    }

    private var detail: String {
        let off = group.rules.filter { !$0.isOn }.count, count = group.rules.count
        return (count == 1 ? "1 rule" : "\(count) rules") + (off == 0 ? "" : ", \(off) off")
    }

    private func row(_ rule: OwnRule) -> some View {
        HStack(spacing: Theme.margin) {
            VStack(alignment: .leading, spacing: 2) {
                Text(rule.summary).foregroundStyle(rule.isOn ? .primary : .secondary)
                Text(rule.text).font(.system(size: 11, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2).textSelection(.enabled)
                if rule.isOn, problems.contains(rule.text) { Text("Pontil can't use this rule").font(Theme.small).foregroundStyle(Careful()) }
            }
            Spacer(minLength: 16)
            controls([rule], name: rule.summary)
        }
        .padding(.leading, Theme.icon + Theme.inset)
    }

    private func controls(_ rules: [OwnRule], name: String) -> some View {
        HStack(spacing: Theme.margin) {
            Toggle(name, isOn: Binding(get: { rules.contains(where: \.isOn) }, set: { turn(rules, $0) })).labelsHidden().toggleStyle(.switch)
            Button("Delete", systemImage: "trash") { remove(rules) }.buttonStyle(QuietButtonStyle()).help(rules.count == 1 ? "Delete" : "Delete all \(rules.count)")
        }
    }
}

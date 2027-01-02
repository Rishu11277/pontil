import PontilCore
import SwiftUI
import UniformTypeIdentifiers

extension TabGroup {
    /// Groups work without a name too.
    var title: String { name.isEmpty ? "Group" : name }
}

/// The line above the tabs of a group: its color, its name, how many tabs it has, and the arrow that folds it.
struct GroupHeader: View {
    let window: WindowModel
    let group: TabGroup
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: Theme.inset) {
            Circle().fill(group.tint.color).frame(width: 8, height: 8).frame(width: Theme.icon)
            if window.namingGroup == group.id {
                GroupNameField(window: window, group: group)
            } else {
                Text(group.title).fontWeight(.medium).lineLimit(1)
            }
            Spacer(minLength: 0)
            Text(window.tabs(in: group).count, format: .number).font(Theme.small).foregroundStyle(.secondary).monospacedDigit()
            Image(systemName: "chevron.right").font(Theme.label).foregroundStyle(.secondary).rotationEffect(.degrees(group.isFolded ? 0 : 90)).frame(width: 24, height: 24)
        }
        .padding(.leading, Theme.inset).padding(.trailing, 6).frame(height: Theme.rowHeight)
        .rowBackground(isHovered: isHovered)
        .contentShape(.rect)
        .onTapGesture { window.fold(group) }
        .onPointer { isHovered = $0 }
        .onDrop(of: [.pontilTab], delegate: GroupDrop(window: window, group: group))
        .contextMenu { GroupMenu(window: window, group: group) }
        .accessibilityElement(children: .combine).accessibilityLabel("\(group.title), group with \(window.tabs(in: group).count) tabs")
        .accessibilityValue(group.isFolded ? "Folded" : "Open").accessibilityAddTraits(.isButton).accessibilityAction { window.fold(group) }
    }
}

/// The same for tabs at the top of the window.
struct GroupChip: View {
    let window: WindowModel
    let group: TabGroup

    var body: some View {
        HStack(spacing: 6) {
            if window.namingGroup == group.id {
                GroupNameField(window: window, group: group).frame(width: 90)
            } else {
                Text(group.title).font(Theme.label).lineLimit(1)
            }
            if group.isFolded { Text(window.tabs(in: group).count, format: .number).font(Theme.label).monospacedDigit().opacity(0.8) }
        }
        .foregroundStyle(.white).padding(.horizontal, 8).frame(height: 22)
        .background(group.tint.color, in: .rect(cornerRadius: Theme.tileRadius))
        .frame(height: Theme.control).contentShape(.rect)
        .onTapGesture { window.fold(group) }
        .onDrop(of: [.pontilTab], delegate: GroupDrop(window: window, group: group))
        .contextMenu { GroupMenu(window: window, group: group) }
        .help(group.isFolded ? "Show the tabs of \(group.title)" : "Fold \(group.title)")
        .accessibilityElement(children: .combine).accessibilityLabel("\(group.title), group with \(window.tabs(in: group).count) tabs")
        .accessibilityValue(group.isFolded ? "Folded" : "Open").accessibilityAddTraits(.isButton).accessibilityAction { window.fold(group) }
    }
}

private struct GroupNameField: View {
    let window: WindowModel
    let group: TabGroup
    @State private var name = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField("Name", text: $name).textFieldStyle(.plain).focused($isFocused)
            .onSubmit(finish).onExitCommand { window.namingGroup = nil }
            .onChange(of: isFocused) { _, isFocused in if !isFocused { finish() } }
            .task {
                name = group.name
                isFocused = true
            }
    }

    private func finish() {
        guard window.namingGroup == group.id else { return }
        window.namingGroup = nil
        var copy = window.group(group.id) ?? group
        copy.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        window.update(copy)
    }
}

private struct GroupMenu: View {
    let window: WindowModel
    let group: TabGroup

    var body: some View {
        Button("Rename…", systemImage: "pencil") { window.namingGroup = group.id }
        Picker("Color", selection: Binding(get: { group.tint }, set: { new in change { $0.tint = new } })) {
            ForEach(Space.Tint.allCases, id: \.self) { Text($0.name).tag($0) }
        }
        .pickerStyle(.menu)
        Button(group.isFolded ? "Unfold" : "Fold", systemImage: group.isFolded ? "chevron.down" : "chevron.right") { window.fold(group) }
        Divider()
        Button("Ungroup", systemImage: "rectangle.stack.badge.minus") { withAnimation(Theme.spring) { window.ungroup(window.tabs(in: group)) } }
        Button("Close Group", systemImage: "xmark") { withAnimation(Theme.quick) { for tab in window.tabs(in: group) { window.close(tab) } } }
    }

    private func change(_ edit: (inout TabGroup) -> Void) {
        var copy = group
        edit(&copy)
        withAnimation(Theme.quick) { window.update(copy) }
    }
}

/// What a tab's own menu says about groups.
struct TabGroupItems: View {
    let window: WindowModel
    let tab: Tab

    var body: some View {
        if tab.pinID == nil {
            let others = window.groups.filter { $0.spaceID == tab.spaceID && $0.id != tab.groupID }
            if others.isEmpty {
                if tab.groupID == nil { Button("New Group with This Tab", systemImage: "rectangle.stack.badge.plus") { window.groupByHand([tab]) } }
            } else {
                Menu("Move to Group") {
                    ForEach(others) { group in Button(group.title) { withAnimation(Theme.spring) { window.add([tab], to: group) } } }
                    Divider()
                    Button("New Group", systemImage: "plus") { window.groupByHand([tab]) }
                }
            }
            if tab.groupID != nil { Button("Remove from Group", systemImage: "rectangle.stack.badge.minus") { withAnimation(Theme.spring) { window.ungroup([tab]) } } }
        }
    }
}

/// A tab dropped on a group's name joins the group.
private struct GroupDrop: DropDelegate {
    let window: WindowModel
    let group: TabGroup
    func validateDrop(info: DropInfo) -> Bool { window.draggedTab != nil }
    func dropEntered(info: DropInfo) {
        guard let tab = window.draggedTab.flatMap({ window.tab($0) }), tab.groupID != group.id else { return }
        withAnimation(Theme.spring) {
            if tab.pinID != nil { window.unpin(tab) }
            window.add([tab], to: group)
        }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        window.draggedTab = nil
        return true
    }
}

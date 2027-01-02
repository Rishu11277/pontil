import PontilCore
import SwiftUI

/// Tabs along the top, for people who prefer them there.
struct TopBar: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: Theme.margin) {
            HStack(spacing: 0) {
                Spacer().frame(width: window.isFullScreen ? 0 : 74)
                NavigationButtons(window: window)
            }
            AddressField(window: window).frame(minWidth: 150, idealWidth: 240, maxWidth: 240)
            ExtensionBar(window: window, isLine: true)
            SpaceMenu(window: window)
            ScrollViewReader { scroller in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(browser.pins(in: window.spaceID)) { pin in TopPin(window: window, pin: pin) }
                        ForEach(window.spaceTabs) { tab in
                            let group = window.group(tab.groupID)
                            if let group, window.tabs(in: group).first === tab { GroupChip(window: window, group: group) }
                            if group?.isFolded != true || tab === window.currentTab { TopTab(window: window, tab: tab, tint: group?.tint.color) }
                        }
                        Button("New Tab", systemImage: "plus") { window.newTab() }.help(Command.newTab.hint("New tab"))
                    }
                }
                .scrollIndicators(.never)
                .onAppear { if let id = window.currentTab?.id { scroller.scrollTo(id) } }
                .onChange(of: window.currentTab?.id) { _, id in if let id { withAnimation(Theme.quick) { scroller.scrollTo(id) } } }
            }
            .frame(maxWidth: .infinity).clipShape(.rect(cornerRadius: Theme.controlRadius))
            HStack(spacing: 0) {
                DownloadsButton(window: window)
                ToolButtons(window: window)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
        .frame(height: Theme.control)
        .accessibilityElement(children: .contain).accessibilityLabel("Toolbar")
    }
}

/// Takes the sidebar's place while it is hidden, so that the window's buttons, the address and the way back stay in view.
struct SlimBar: View {
    let window: WindowModel

    var body: some View {
        HStack(spacing: Theme.margin) {
            HStack(spacing: 0) {
                Spacer().frame(width: window.isFullScreen ? 0 : 74)
                Button("Show Sidebar", systemImage: "sidebar.left") { window.toggleSidebar() }.help(Command.toggleSidebar.hint("Show the sidebar"))
                NavigationButtons(window: window)
                SpaceMenu(window: window).padding(.leading, Theme.margin)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            AddressField(window: window).frame(minWidth: 180, maxWidth: 440).layoutPriority(1)
            HStack(spacing: 0) {
                Spacer(minLength: 0)
                ExtensionBar(window: window, isLine: true)
                Button("New Tab", systemImage: "plus") { window.newTab() }.help(Command.newTab.hint("New tab"))
                DownloadsButton(window: window)
                ToolButtons(window: window)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(QuietButtonStyle())
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
        .frame(height: Theme.control)
        .accessibilityElement(children: .contain).accessibilityLabel("Toolbar")
    }
}

/// The Space in front by icon and name, with a menu of all of them. Stands in for the icons at the bottom of the sidebar.
private struct SpaceMenu: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        if !window.isPrivate, browser.spaces.count > 1, let space = window.space {
            Menu {
                Picker("Spaces", selection: Binding(get: { window.spaceID }, set: { id in withAnimation(Theme.spring) { window.select(space: id) } })) {
                    ForEach(browser.spaces) { Label($0.name, systemImage: $0.symbol).tag($0.id) }
                }
                .pickerStyle(.inline).labelsHidden()
                Divider()
                SpaceItems(window: window, space: space)
            } label: {
                HStack(spacing: 8) {
                    ColorTile(symbol: space.symbol, color: space.tint.color, size: 20)
                    Text(space.name.count > 20 ? "\(space.name.prefix(19))…" : space.name).fontWeight(.medium).fixedSize()
                }
                .padding(.leading, 6).padding(.trailing, Theme.inset).frame(height: Theme.control)
            }
            .menuStyle(.button).buttonStyle(RowButtonStyle()).menuIndicator(.hidden).fixedSize()
            .help("Change Space").accessibilityLabel("Space").accessibilityValue(space.name)
        }
    }
}

private struct TopPin: View {
    let window: WindowModel
    let pin: Pin
    var body: some View {
        let tab = window.tabs.first { $0.pinID == pin.id }
        Button { window.open(pin) } label: {
            Group {
                if let icon = tab?.icon { SiteIcon(image: icon, title: pin.title) } else { AddressIcon(url: pin.url, title: pin.title) }
            }
            .frame(width: Theme.control, height: Theme.control)
        }
        .buttonStyle(RowButtonStyle(isChosen: tab != nil && tab === window.currentTab)).help(pin.title).accessibilityLabel(pin.title)
        .contextMenu { Button("Unpin") { Browser.shared.unpin(pin.id) } }
    }
}

private struct TopTab: View {
    let window: WindowModel
    let tab: Tab
    /// The color of its group.
    var tint: Color?
    @State private var isHovered = false

    var body: some View {
        let isCurrent = tab === window.currentTab, isVisible = window.visibleTabs.contains { $0 === tab }
        HStack(spacing: Theme.inset) {
            SiteIcon(image: tab.icon, title: tab.host).opacity(tab.isAsleep ? 0.55 : 1)
            if tab.isPlaying || tab.isMuted { Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(Theme.symbol).foregroundStyle(.secondary) }
            Text(tab.displayTitle).fontWeight(isCurrent ? .medium : .regular).lineLimit(1).foregroundStyle(tab.isAsleep ? .secondary : .primary)
            Spacer(minLength: 0)
            if isHovered || Browser.shared.settings.alwaysShowsCloseButtons {
                Button("Close Tab", systemImage: "xmark") { withAnimation(Theme.quick) { window.close(tab) } }.buttonStyle(QuietButtonStyle(size: 24))
            }
        }
        .padding(.leading, Theme.inset).padding(.trailing, 6).frame(minWidth: 90, idealWidth: 176, maxWidth: 200).frame(height: Theme.control)
        .rowBackground(isChosen: isCurrent, isHovered: isHovered, rest: isVisible ? Theme.rest : 0)
        .overlay(alignment: .bottom) { if let tint { Capsule().fill(tint).frame(height: 2).padding(.horizontal, Theme.inset) } }
        .contentShape(.rect).onTapGesture { window.select(tab) }.onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }.onPointer { isHovered = $0 }
        .tabDragging(tab, in: window)
        .contextMenu { TabMenu(window: window, tab: tab) }
        .help(tab.displayTitle).accessibilityElement(children: .combine).accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton).accessibilityAction { window.select(tab) }
        .id(tab.id)
    }
}

/// The small buttons at the edge of the chrome. Each can be hidden in Settings.
struct ToolButtons: View {
    let window: WindowModel
    /// Whether names appear at once, as they do for the Spaces beside them.
    var isTagged = false
    @Environment(Browser.self) private var browser

    enum Item: String, CaseIterable, Identifiable {
        case library, assistant = "helper", settings, extensions
        var id: Self { self }
        var name: String {
            switch self {
            case .library: "Library"
            case .assistant: "Assistant"
            case .settings: "Settings"
            case .extensions: "Extensions"
            }
        }
        /// Where its button is and what it opens.
        var summary: String {
            switch self {
            case .library: "History, bookmarks, reading list and downloads"
            case .assistant: "Answers questions and does things in the browser"
            case .settings: "Everything in this window"
            case .extensions: "The puzzle piece in the address field"
            }
        }
        var symbol: String {
            switch self {
            case .library: "clock"
            case .assistant: "sparkles"
            case .settings: "gearshape"
            case .extensions: "puzzlepiece.extension"
            }
        }
    }

    var body: some View {
        ForEach(Item.allCases.filter { !browser.settings.hiddenButtons.contains($0.rawValue) }) { item in button(item) }
    }

    @ViewBuilder func button(_ item: Item) -> some View {
        switch item {
        case .library:
            Button(item.name, systemImage: item.symbol) { window.toggleLibrary(.history) }
                .buttonStyle(QuietButtonStyle(isActive: window.library != nil && window.library != .downloads)).named(Command.showHistory.hint("History and bookmarks"), isTagged: isTagged)
        case .assistant:
            Button(item.name, systemImage: item.symbol) { window.toggleAssistant() }
                .buttonStyle(QuietButtonStyle(isActive: window.isAssistantVisible)).named(Command.assistant.hint("Assistant"), isTagged: isTagged)
        case .settings:
            Button(item.name, systemImage: item.symbol) { SettingsWindow.show() }.buttonStyle(QuietButtonStyle()).named(Command.settings.hint("Settings"), isTagged: isTagged)
        case .extensions:
            // The puzzle piece sits in the address field.
            EmptyView()
        }
    }
}

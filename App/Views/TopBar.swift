import PontilCore
import SwiftUI

/// Tabs along the top, for people who prefer them there.
struct TopBar: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    Spacer().frame(width: window.isFullScreen ? 4 : 68)
                    Button("Back", systemImage: "chevron.left") { window.currentTab?.goBack() }.disabled(window.currentTab?.canGoBack != true).help(Command.back.hint("Back"))
                    Button("Forward", systemImage: "chevron.right") { window.currentTab?.goForward() }.disabled(window.currentTab?.canGoForward != true).help(Command.forward.hint("Forward"))
                }
                .padding(.horizontal, 8).frame(height: Theme.topBarHeight).glassEffect(Theme.glass, in: .capsule)

                AddressPill(window: window).frame(minWidth: 150, idealWidth: 230, maxWidth: 230).padding(.horizontal, 5)
                    .frame(height: Theme.topBarHeight).glassEffect(Theme.glass, in: .capsule)

                ScrollViewReader { scroller in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(browser.pins(in: window.spaceID)) { pin in TopPin(window: window, pin: pin) }
                            ForEach(window.spaceTabs) { tab in TopTab(window: window, tab: tab) }
                            Button("New Tab", systemImage: "plus") { window.newTab() }.help(Command.newTab.hint("New tab"))
                        }
                        .padding(.horizontal, 6)
                    }
                    .scrollIndicators(.never)
                    .onAppear { if let id = window.currentTab?.id { scroller.scrollTo(id) } }
                    .onChange(of: window.currentTab?.id) { _, id in if let id { withAnimation(Theme.quick) { scroller.scrollTo(id) } } }
                }
                .frame(maxWidth: .infinity).frame(height: Theme.topBarHeight).clipShape(.capsule).glassEffect(Theme.glass, in: .capsule)

                HStack(spacing: 2) {
                    if !window.isPrivate, browser.spaces.count > 1 { SpaceMenu(window: window) }
                    DownloadsButton(window: window)
                    ToolButtons(window: window)
                }
                .padding(.horizontal, 8).frame(height: Theme.topBarHeight).glassEffect(Theme.glass, in: .capsule)
            }
        }
        .buttonStyle(QuietButtonStyle())
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
        .frame(height: Theme.topBarHeight)
        .accessibilityElement(children: .contain).accessibilityLabel("Toolbar")
    }
}

private struct SpaceMenu: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser
    var body: some View {
        Menu {
            ForEach(browser.spaces) { space in
                Button(space.name, systemImage: space.symbol) { withAnimation(Theme.spring) { window.select(space: space.id) } }
            }
            Divider()
            Button("New Space…", systemImage: "plus") { window.editingSpace = .init(space: nil) }
        } label: {
            Image(systemName: window.space?.symbol ?? "circle").foregroundStyle(.tint).frame(width: 28, height: 28).contentShape(.rect)
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("Spaces")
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
            .frame(width: 32, height: 32)
            .background(.primary.opacity(tab != nil && tab === window.currentTab ? 0.13 : 0), in: .capsule).contentShape(.capsule)
        }
        .buttonStyle(.plain).help(pin.title).accessibilityLabel(pin.title)
        .contextMenu { Button("Unpin") { Browser.shared.unpin(pin.id) } }
    }
}

private struct TopTab: View {
    let window: WindowModel
    let tab: Tab
    @State private var isHovered = false

    var body: some View {
        let isCurrent = tab === window.currentTab, isVisible = window.visibleTabs.contains { $0 === tab }
        HStack(spacing: 7) {
            SiteIcon(image: tab.icon, title: tab.host).opacity(tab.isAsleep ? 0.55 : 1)
            if tab.isPlaying || tab.isMuted { Image(systemName: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").font(.caption).foregroundStyle(.secondary) }
            Text(tab.displayTitle).lineLimit(1).foregroundStyle(tab.isAsleep ? .secondary : .primary)
            Spacer(minLength: 0)
            if isHovered || Browser.shared.settings.alwaysShowsCloseButtons {
                Button("Close Tab", systemImage: "xmark") { withAnimation(Theme.quick) { window.close(tab) } }.buttonStyle(QuietButtonStyle(size: 18))
            }
        }
        .font(.callout).padding(.leading, 10).padding(.trailing, 7).frame(minWidth: 90, idealWidth: 170, maxWidth: 190).frame(height: 32)
        .background(.primary.opacity(isCurrent ? 0.13 : isVisible ? 0.09 : isHovered ? 0.06 : 0), in: .capsule)
        .contentShape(.capsule).onTapGesture { window.select(tab) }.onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }.onHover { isHovered = $0 }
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
    @Environment(Browser.self) private var browser

    enum Item: String, CaseIterable, Identifiable {
        case library, assistant, settings
        var id: Self { self }
        var name: String {
            switch self {
            case .library: "Library"
            case .assistant: "Ask This Page"
            case .settings: "Settings"
            }
        }
        var symbol: String {
            switch self {
            case .library: "books.vertical"
            case .assistant: "sparkles"
            case .settings: "gearshape"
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
                .buttonStyle(QuietButtonStyle(isActive: window.library != nil && window.library != .downloads)).help(Command.showHistory.hint("History and bookmarks"))
        case .assistant:
            Button(item.name, systemImage: item.symbol) { window.toggleAssistant() }
                .buttonStyle(QuietButtonStyle(isActive: window.isAssistantVisible)).disabled(window.currentTab == nil).help(Command.assistant.hint("Ask this page"))
        case .settings:
            Button(item.name, systemImage: item.symbol) { SettingsWindow.show() }.buttonStyle(QuietButtonStyle()).help(Command.settings.hint("Settings"))
        }
    }
}

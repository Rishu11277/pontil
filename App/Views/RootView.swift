import PontilCore
import SwiftUI

/// One calm surface with the page as a card on it. Glass is only for what floats above the page.
struct RootView: View {
    @Bindable var window: WindowModel
    @Environment(Browser.self) private var browser

    private var isTop: Bool { browser.settings.layout == .top }
    private var isDocked: Bool { !isTop && window.isSidebarVisible }

    /// Without tabs on top or a sidebar, a slim bar keeps the window's buttons and the address in view.
    private var isSlim: Bool { !isTop && !window.isSidebarVisible }

    /// Whether the page runs under the sidebar or bar, which then needs glass of its own to stay readable.
    private var isOverPage: Bool { browser.settings.pageFrame == .edgeToEdge && window.currentTab != nil }

    /// How much of the page the floating glass covers, so WebKit can lay out around it.
    private var insets: EdgeInsets {
        EdgeInsets(
            top: isTop || isSlim ? Theme.control + Theme.margin * 2 : 0,
            leading: isDocked ? window.sidebarWidth + Theme.margin * 2 : 0, bottom: 0,
            trailing: window.isAssistantVisible ? AssistantPanel.width + Theme.margin * 2 : 0)
    }

    var body: some View {
        // Fixing the size here keeps wide content in one panel from pushing the others out of the window.
        GeometryReader { proxy in
            content.frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .padding(.top, window.titleBarHeight)
        .ignoresSafeArea()
        .tint(window.tint)
        .onChange(of: window.title) { _, title in window.controller?.window?.title = title }
        .sheet(item: $window.editingSpace) { SpaceEditor(window: window, space: $0.space).tint(window.tint) }
        .sheet(isPresented: Bindable(Welcome.shared)[isPresentedIn: window.id]) { WelcomeView(window: window).tint(window.tint) }
        .dropDestination(for: URL.self) { urls, _ in
            let pages = urls.filter { $0.isWeb || $0.isFileURL }
            for url in pages { window.open(url, in: .newTab) }
            return !pages.isEmpty
        }
    }

    private var content: some View {
        ZStack(alignment: .topLeading) {
            Backdrop(tint: window.tint)
            PageArea(window: window, insets: insets)
            if let section = window.library {
                LibraryView(window: window, section: section)
                    .card()
                    .padding(EdgeInsets(
                        top: max(insets.top, Theme.margin), leading: max(insets.leading, Theme.margin), bottom: Theme.margin,
                        trailing: max(insets.trailing, Theme.margin)))
                    .transition(.opacity)
            }
            chrome
            overlays
        }
        .overlayPreferenceValue(FieldPlace.self) { place in
            if let model = window.commandBar, let place {
                GeometryReader { proxy in SuggestionList(model: model, field: proxy[place], area: proxy.size) }
            }
        }
    }

    @ViewBuilder private var chrome: some View {
        if isSlim, !window.isSidebarPeeking {
            SlimBar(window: window).modifier(OverPage(isActive: isOverPage)).padding(Theme.margin).transition(.opacity)
        }
        if isTop {
            TopBar(window: window).modifier(OverPage(isActive: isOverPage)).padding(Theme.margin).transition(.move(edge: .top).combined(with: .opacity))
        } else if window.isSidebarShown {
            Sidebar(window: window)
                .frame(width: window.sidebarWidth)
                .modifier(OverPage(isActive: isOverPage || isSlim))
                .padding(Theme.margin)
                .transition(.move(edge: .leading).combined(with: .opacity))
                .onPointer { if !$0, window.isSidebarPeeking, window.commandBar == nil { withAnimation(Theme.spring) { window.isSidebarPeeking = false } } }
        }
        if !isTop, !window.isSidebarVisible, !window.isSidebarPeeking {
            // With the sidebar away, resting the pointer on the left edge brings it back for a moment.
            EdgeSensor { withAnimation(Theme.spring) { window.isSidebarPeeking = true } }
                .frame(width: 6).frame(maxHeight: .infinity)
        }
    }

    @ViewBuilder private var overlays: some View {
        if window.assistant.isActing {
            // The page is in the assistant's hands.
            RoundedRectangle(cornerRadius: Theme.panelRadius).strokeBorder(.tint, lineWidth: 2)
                .padding(EdgeInsets(
                    top: max(insets.top, Theme.margin), leading: max(insets.leading, Theme.margin), bottom: Theme.margin, trailing: max(insets.trailing, Theme.margin)))
                .allowsHitTesting(false).transition(.opacity).accessibilityHidden(true)
        }
        if window.isAssistantVisible {
            AssistantPanel(window: window, tab: window.currentTab)
                .padding(.vertical, Theme.margin).padding(.trailing, Theme.margin).padding(.top, insets.top == 0 ? 0 : insets.top - Theme.margin)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                .transition(.move(edge: .trailing).combined(with: .opacity))
        }
        VStack(alignment: .trailing, spacing: 8) {
            if window.downloadsPanel != nil, !isDocked { DownloadsPanel(window: window).transition(.move(edge: .top).combined(with: .opacity)) }
            if window.find != nil { FindBar(window: window).transition(.move(edge: .top).combined(with: .opacity)) }
            if !window.isPrivate, let tab = window.currentTab, let item = tab.storeOffer, StoreItem(page: tab.url) == item {
                StoreOffer(window: window, item: item).transition(.move(edge: .top).combined(with: .opacity))
            }
            if let tab = window.currentTab, let translation = tab.translation, TranslationCard.isNeeded(translation) {
                TranslationCard(tab: tab, translation: translation).id(tab.id).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Theme.quick, value: window.currentTab?.translation?.state)
        .animation(Theme.quick, value: window.currentTab?.picking == nil)
        .animation(Theme.quick, value: window.currentTab?.storeOffer)
        .padding(16).padding(insets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)

        if window.downloadsPanel != nil, isDocked {
            // Next to its button at the bottom of the sidebar.
            DownloadsPanel(window: window).padding(16).padding(insets)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        if let tab = window.currentTab, let picking = tab.picking {
            PickerBar(tab: tab, picking: picking)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(16).padding(insets)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }
        if let tab = window.currentTab, let capturing = tab.capturing {
            CaptureBar(tab: tab, capturing: capturing)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom).padding(16).padding(insets)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        }

        VStack(alignment: .leading) {
            Spacer()
            if let toast = window.toast {
                Label(toast.text, systemImage: toast.symbol).fontWeight(.medium).padding(.horizontal, 16).frame(height: 40)
                    .floating().id(toast.id)
                    .frame(maxWidth: .infinity).transition(.move(edge: .bottom).combined(with: .opacity))
                    .accessibilityAddTraits(.isStaticText)
            } else if let link = window.visibleTabs.lazy.compactMap(\.hoveredLink).first ?? window.peek?.hoveredLink, window.commandBar == nil,
                browser.settings.showsLinkAddresses, window.downloadsPanel == nil || !isDocked
            {
                Text(link.absoluteString).font(Theme.small).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, Theme.inset).frame(height: 24).glassEffect(Theme.glass, in: .rect(cornerRadius: Theme.tileRadius))
                    .frame(maxWidth: 520, alignment: .leading).transition(.opacity)
            }
        }
        .animation(Theme.quick, value: window.currentTab?.hoveredLink == nil)
        .padding(16).padding(insets).frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)

        if let tab = window.peek { PeekView(window: window, tab: tab).transition(.scale(scale: 0.94).combined(with: .opacity)) }

        if let tab = window.peek ?? window.currentTab { vaultPanels(tab) }
    }
}

extension RootView {
    /// The vault's questions come last, so that nothing on the page or in the window can cover them.
    @ViewBuilder fileprivate func vaultPanels(_ tab: Tab) -> some View {
        VaultOverlay(window: window, tab: tab)
        VStack(alignment: .trailing, spacing: 8) {
            if let request = tab.vault.passkey {
                PasskeyCard(vault: tab.vault, request: request).id(request.id).transition(.move(edge: .top).combined(with: .opacity))
            } else if let offer = tab.vault.offer {
                LoginOfferView(tab: tab, offer: offer).id(offer.id).transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Theme.quick, value: tab.vault.passkey?.id)
        .animation(Theme.quick, value: tab.vault.offer?.id)
        .padding(16).padding(insets)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

/// Glass behind the sidebar or bar, for as long as there is a page under it.
private struct OverPage: ViewModifier {
    let isActive: Bool
    func body(content: Content) -> some View {
        content.background {
            if isActive { Color.clear.floating().padding(-Theme.margin / 2) }
        }
    }
}

/// Notices the pointer without taking clicks away from the page below.
private struct EdgeSensor: NSViewRepresentable {
    let entered: () -> Void

    final class Sensor: NSView {
        var entered: () -> Void = {}
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self))
        }
        override func mouseEntered(with event: NSEvent) { entered() }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Sensor { Sensor() }
    func updateNSView(_ view: Sensor, context: Context) { view.entered = entered }
}

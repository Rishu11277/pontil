import PontilCore
import SwiftUI
import WebKit

/// Shows the current page, two or three side by side, or the start page.
struct PageArea: View {
    let window: WindowModel
    let insets: EdgeInsets
    @Environment(Browser.self) private var browser

    /// A rounded frame, except in full screen with the sidebar away, where the page gets everything.
    private var isFloating: Bool { browser.settings.pageFrame == .floating && !(window.isFullScreen && insets == EdgeInsets()) }

    var body: some View {
        let tabs = window.visibleTabs
        if tabs.count > 1 {
            HStack(spacing: Theme.margin) {
                ForEach(tabs) { tab in
                    let isCurrent = tab === window.currentTab
                    PageView(tab: tab, insets: EdgeInsets())
                        .background(.background)
                        .clipShape(.rect(cornerRadius: Theme.pageRadius))
                        .overlay {
                            RoundedRectangle(cornerRadius: Theme.pageRadius)
                                .strokeBorder(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.1)), lineWidth: isCurrent ? 2 : 1)
                                .allowsHitTesting(false)
                        }
                        .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
                        .background(FocusReporter { if tab !== window.currentTab { window.select(tab) } })
                }
            }
            .modifier(FramePadding(insets: insets))
        } else if let tab = tabs.first {
            if isFloating {
                PageView(tab: tab, insets: EdgeInsets())
                    .background(.background)
                    .clipShape(.rect(cornerRadius: Theme.pageRadius))
                    .overlay { RoundedRectangle(cornerRadius: Theme.pageRadius).strokeBorder(.primary.opacity(0.07)).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
                    .modifier(FramePadding(insets: insets))
            } else {
                PageView(tab: tab, insets: insets)
            }
        } else {
            StartPage(window: window).padding(insets)
        }
    }
}

/// Keeps floating pages an even distance from the window's edges and from the glass beside them.
private struct FramePadding: ViewModifier {
    let insets: EdgeInsets
    func body(content: Content) -> some View {
        let margin = Theme.margin
        content.padding(
            EdgeInsets(
                top: max(insets.top, margin), leading: max(insets.leading, margin), bottom: margin, trailing: max(insets.trailing, margin)))
    }
}

/// Selects a split pane as soon as it is clicked, before the page handles the click.
private struct FocusReporter: NSViewRepresentable {
    let clicked: () -> Void

    final class Reporter: NSView {
        var clicked: () -> Void = {}
        private var monitor: Any?
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, event.window === window, bounds.contains(convert(event.locationInWindow, from: nil)) { clicked() }
                return event
            }
        }
    }

    func makeNSView(context: Context) -> Reporter { Reporter() }
    func updateNSView(_ view: Reporter, context: Context) { view.clicked = clicked }
}

struct PageView: View {
    let tab: Tab
    let insets: EdgeInsets

    var body: some View {
        ZStack {
            WebHost(tab: tab, insets: insets)
            if let article = tab.reader {
                ReaderView(tab: tab, article: article, insets: insets).transition(.opacity)
            }
            if let failure = tab.failure {
                FailureView(tab: tab, failure: failure).padding(insets).background(.background)
            }
        }
        .animation(Theme.quick, value: tab.reader == nil)
    }
}

/// Puts a tab's web view into the window and tells WebKit which parts the glass covers.
private struct WebHost: NSViewRepresentable {
    let tab: Tab
    let insets: EdgeInsets

    final class Container: NSView {
        private weak var current: NSView?

        func show(_ view: NSView?) {
            guard current !== view || view?.superview !== self else { return }
            if let current, current.superview === self { current.removeFromSuperview() }
            current = view
            guard let view else { return }
            view.frame = bounds
            view.autoresizingMask = [.width, .height]
            addSubview(view)
            if let window, window.firstResponder === window { window.makeFirstResponder(view) }
        }
        override var isOpaque: Bool { false }
    }

    func makeNSView(context: Context) -> Container { Container() }

    func updateNSView(_ container: Container, context: Context) {
        container.show(tab.webView)
        let covered = NSEdgeInsets(top: insets.top, left: insets.leading, bottom: insets.bottom, right: insets.trailing)
        if let view = tab.webView, !NSEdgeInsetsEqual(view.obscuredContentInsets, covered) { view.obscuredContentInsets = covered }
    }

    static func dismantleNSView(_ container: Container, coordinator: ()) { container.show(nil) }
}

struct FailureView: View {
    let tab: Tab
    let failure: PageFailure

    private var content: (symbol: String, title: String, advice: String) {
        let host = failure.url?.displayHost ?? "This page"
        return switch failure.kind {
        case .offline: ("wifi.slash", "You're offline", "Pontil will load the page again once you're connected and reload.")
        case .notFound: ("questionmark.circle", "\(host) can't be found", "Check the address for a typing mistake.")
        case .refused: ("bolt.horizontal.circle", "\(host) isn't answering", "The site may be down. Try again in a few minutes.")
        case .timedOut: ("hourglass", "\(host) took too long", "The site or your connection may be slow. Try again.")
        case .certificate: ("lock.trianglebadge.exclamationmark", "This connection isn't private", "\(host) couldn't prove it's the real site. Someone may be trying to read what you send.")
        case .crashed: ("arrow.clockwise.circle", "This page keeps stopping", "Reload it, or close the tab if it happens again.")
        case .other: ("exclamationmark.circle", "\(host) didn't load", failure.detail)
        }
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: content.symbol).font(.system(size: 44, weight: .light)).foregroundStyle(.tint)
            Text(content.title).font(.title2.weight(.semibold)).multilineTextAlignment(.center)
            Text(content.advice).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack {
                Button("Try Again") { tab.reload() }.buttonStyle(.glassProminent).keyboardShortcut(.defaultAction)
                if tab.canGoBack { Button("Go Back") { tab.goBack() }.buttonStyle(.glass) }
                if failure.kind == .certificate, let host = failure.url?.host(), PageCoordinator.canAccept(host) {
                    Button("Visit Anyway") {
                        PageCoordinator.acceptCertificate(for: host)
                        tab.reload()
                    }
                    .buttonStyle(.glass)
                }
            }
            .controlSize(.large).buttonBorderShape(.capsule).padding(.top, 6)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A page opened over the current one, for a quick look.
struct PeekView: View {
    let window: WindowModel
    let tab: Tab

    var body: some View {
        ZStack {
            Color.black.opacity(0.28).onTapGesture { window.closePeek() }
            HStack(alignment: .top, spacing: 12) {
                PageView(tab: tab, insets: EdgeInsets())
                    .background(.background)
                    .clipShape(.rect(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
                GlassEffectContainer(spacing: 8) {
                    VStack(spacing: 8) {
                        button("Close", "xmark") { window.closePeek() }
                        button("Open as Tab", "arrow.up.left.and.arrow.down.right") { window.keepPeek() }
                        button("Open in Split", "rectangle.split.2x1") { window.keepPeek(split: true) }
                    }
                }
            }
            .padding(.vertical, 44).padding(.horizontal, 70).frame(maxWidth: 1240)
        }
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).buttonStyle(QuietButtonStyle(size: 34))
            .glassEffect(.regular.interactive(), in: .circle).help(title)
    }
}

/// What a window shows before anything is open.
struct StartPage: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(spacing: 26) {
            if browser.settings.startShowsOrb || window.isPrivate { Orb(tint: window.tint).frame(width: 108, height: 108) }
            if window.isPrivate {
                VStack(spacing: 6) {
                    Text("Private Window").font(.title2.weight(.semibold))
                    Text("Pontil forgets history, cookies and searches from this window when you close it. Websites and your network can still see your visits.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                }
            }
            Button { window.showCommandBar(.newTab) } label: {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    Text("Search or enter an address").foregroundStyle(.secondary)
                    Spacer()
                    Text(Command.newTab.combo?.symbols ?? "").foregroundStyle(.tertiary)
                }
                .font(.title3).padding(.horizontal, 20).frame(width: 460, height: 52).contentShape(.capsule)
            }
            .buttonStyle(.plain).glassEffect(.regular.interactive(), in: .capsule)

            let pins = window.isPrivate || !browser.settings.startShowsPins ? [] : browser.pins(in: window.spaceID)
            if !pins.isEmpty {
                HStack(spacing: 14) {
                    ForEach(pins.prefix(8)) { pin in
                        Button { window.open(pin) } label: {
                            VStack(spacing: 7) {
                                AddressIcon(url: pin.url, title: pin.title, size: 26).frame(width: 54, height: 54).glassEffect(Theme.glass.interactive(), in: .rect(cornerRadius: Theme.radius(18)))
                                Text(pin.title).font(.caption).foregroundStyle(.secondary).lineLimit(1).frame(width: 62)
                            }
                        }
                        .buttonStyle(.plain).help(pin.title)
                    }
                }
            }
            if !window.isPrivate, browser.settings.startShowsOtherMacs, let mac = browser.otherMacs.first {
                VStack(alignment: .leading, spacing: 2) {
                    Label("Open on \(mac.name)", systemImage: "laptopcomputer").font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 10).padding(.bottom, 4)
                    ForEach(mac.tabs.prefix(4), id: \.self) { item in
                        Button { window.open(item.url, in: .newTab) } label: {
                            HStack(spacing: 10) {
                                AddressIcon(url: item.url)
                                Text(item.title).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10).frame(height: 30).contentShape(.rect)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                }
                .frame(width: 440)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }
}

/// Molten glass at the end of the rod: Pontil's mark, drawn live in the Space's color.
struct Orb: View {
    let tint: Color

    var body: some View {
        GeometryReader { proxy in
            let side = min(proxy.size.width, proxy.size.height)
            Circle()
                .fill(
                    EllipticalGradient(
                        colors: [.white.opacity(0.95), tint.opacity(0.75), tint], center: UnitPoint(x: 0.36, y: 0.28),
                        startRadiusFraction: 0, endRadiusFraction: 0.75))
                .overlay {
                    Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.1)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: side * 0.018)
                }
                .glassEffect(.clear, in: .circle)
                .shadow(color: tint.opacity(0.45), radius: side * 0.22, y: side * 0.1)
                .frame(width: side, height: side)
        }
        .accessibilityHidden(true)
    }
}

struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }
    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false
        var body: some View {
            configuration.label.background(.primary.opacity(configuration.isPressed ? 0.12 : isHovered ? 0.07 : 0), in: .rect(cornerRadius: Theme.rowRadius))
                .onHover { isHovered = $0 }
        }
    }
}

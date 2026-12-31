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
                        .card()
                        .overlay { if isCurrent { RoundedRectangle(cornerRadius: Theme.panelRadius).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false) } }
                        .background(FocusReporter { if tab !== window.currentTab { window.select(tab) } })
                }
            }
            .modifier(FramePadding(insets: insets))
        } else if let tab = tabs.first {
            if isFloating {
                PageView(tab: tab, insets: EdgeInsets())
                    .card()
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
                FailureView(tab: tab, failure: failure).padding(insets).background(Raised())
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
        case .blocked: ("hand.raised", "\(host) was stopped", "This site is on a list of scams and harmful software. It may try to trick you or damage your Mac.")
        case .crashed: ("arrow.clockwise.circle", "This page keeps stopping", "Reload it, or close the tab if it happens again.")
        case .other: ("exclamationmark.circle", "\(host) didn't load", failure.detail)
        }
    }

    var body: some View {
        Notice(symbol: content.symbol, color: failure.kind == .blocked ? Palette.rose : Palette.gray, title: content.title, text: content.advice) {
            if failure.kind == .blocked {
                Button(tab.canGoBack ? "Go Back" : "Close Tab") { tab.canGoBack ? tab.goBack() : tab.window?.close(tab) }.buttonStyle(.main).keyboardShortcut(.defaultAction)
            } else {
                Button("Try Again") { tab.reload() }.buttonStyle(.main).keyboardShortcut(.defaultAction)
                if tab.canGoBack { Button("Go Back") { tab.goBack() }.buttonStyle(.standard) }
            }
            if failure.kind == .blocked, let host = failure.url?.host() {
                Button("Visit Anyway") {
                    PageCoordinator.acceptStop(for: host)
                    tab.reload()
                }
                .buttonStyle(.careful)
            }
            if failure.kind == .certificate, let host = failure.url?.host(), PageCoordinator.canAccept(host) {
                Button("Visit Anyway") {
                    PageCoordinator.acceptCertificate(for: host)
                    tab.reload()
                }
                .buttonStyle(.careful)
            }
        }
    }
}

/// A page opened over the current one, for a quick look.
struct PeekView: View {
    let window: WindowModel
    let tab: Tab

    var body: some View {
        ZStack {
            Color.black.opacity(0.28).onTapGesture { window.closePeek() }
            HStack(alignment: .top, spacing: Theme.margin) {
                PageView(tab: tab, insets: EdgeInsets())
                    .card().shadow(color: .black.opacity(0.25), radius: 30, y: 12)
                VStack(spacing: 4) {
                    button("Close", "xmark") { window.closePeek() }
                    button("Open as Tab", "arrow.up.left.and.arrow.down.right") { window.keepPeek() }
                    button("Open in Split", "rectangle.split.2x1") { window.keepPeek(split: true) }
                }
                .padding(Theme.margin).floating()
            }
            .padding(.vertical, 44).padding(.horizontal, 70).frame(maxWidth: 1240)
        }
    }

    private func button(_ title: String, _ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(title, systemImage: symbol, action: action).buttonStyle(QuietButtonStyle()).help(title)
    }
}

/// What a window shows before anything is open.
struct StartPage: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(spacing: 24) {
            if browser.settings.startShowsOrb || window.isPrivate { Orb(tint: window.tint).frame(width: 96, height: 96) }
            if window.isPrivate {
                VStack(spacing: 8) {
                    Text("Private Window").font(Theme.title)
                    Text("Pontil forgets history, cookies and searches from this window when you close it. Websites and your network can still see your visits.")
                        .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 440)
                }
            }
            StartField(window: window)

            let pins = window.isPrivate || !browser.settings.startShowsPins ? [] : browser.pins(in: window.spaceID)
            if !pins.isEmpty {
                HStack(spacing: Theme.margin) {
                    ForEach(pins.prefix(7)) { pin in
                        Button { window.open(pin) } label: {
                            VStack(spacing: 8) {
                                AddressIcon(url: pin.url, title: pin.title, size: 24)
                                Text(pin.title).font(Theme.small).foregroundStyle(.secondary).lineLimit(1)
                            }
                            .padding(.horizontal, 4).frame(width: 57, height: 64)
                        }
                        .buttonStyle(RowButtonStyle()).help(pin.title)
                    }
                }
            }
            if !window.isPrivate, browser.settings.startShowsOtherMacs, let mac = browser.otherMacs.first {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Open on \(mac.name)").font(Theme.label).foregroundStyle(.secondary).padding(.leading, Theme.inset).frame(height: 24)
                    ForEach(mac.tabs.prefix(4), id: \.self) { item in
                        Button { window.open(item.url, in: .newTab) } label: {
                            HStack(spacing: Theme.inset) {
                                AddressIcon(url: item.url)
                                Text(item.title).lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, Theme.inset).frame(height: Theme.rowHeight)
                        }
                        .buttonStyle(RowButtonStyle())
                    }
                }
                .frame(width: 448)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(.rect)
        .gesture(WindowDragGesture())
    }
}

/// The field in the middle of the start page.
private struct StartField: View {
    let window: WindowModel

    var body: some View {
        let typing = window.commandBar.flatMap { $0.place == .start ? $0 : nil }
        Group {
            if let typing {
                row { AddressEditor(model: typing, size: 15) }
            } else {
                Button { window.showCommandBar(.newTab) } label: {
                    row {
                        Text(window.isPrivate ? "Search privately or enter an address" : "Search or enter an address").font(.system(size: 15)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .card().typingRing(isActive: typing != nil, radius: Theme.panelRadius)
    }

    private func row(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: Theme.inset) {
            Image(systemName: "magnifyingglass").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).frame(width: 18)
            content()
        }
        .padding(.horizontal, 16).frame(width: 448, height: 48)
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

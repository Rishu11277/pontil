import AppKit
import PontilCore
import SwiftUI

/// A window without a title bar. Its close button lines up with the icons in the column below it.
class PlainWindow: NSWindow {
    /// The middle of the close button, from the window's top left corner.
    private let origin = CGPoint(x: Theme.margin + Theme.inset + 7, y: Theme.margin + Theme.control / 2)

    convenience init(size: NSSize) {
        self.init(
            contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered, defer: true)
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
        isReleasedWhenClosed = false
        isRestorable = false
        // An empty toolbar gives the window macOS's softest corners. Its items would sit where our own controls do.
        toolbar = NSToolbar()
        toolbarStyle = .unified
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(hideToolbar), name: NSWindow.willEnterFullScreenNotification, object: self)
        center.addObserver(self, selector: #selector(showToolbar), name: NSWindow.didExitFullScreenNotification, object: self)
    }

    /// In full screen, macOS keeps even an empty toolbar in view, as a thick bar over Pontil's own buttons.
    @objc func hideToolbar() { toolbar = nil }

    @objc func showToolbar() {
        if toolbar == nil { toolbar = NSToolbar() }
        placeControls()
    }

    override func layoutIfNeeded() {
        super.layoutIfNeeded()
        placeControls()
    }

    private var controls: [NSButton] {
        [.closeButton, .miniaturizeButton, .zoomButton].compactMap(standardWindowButton)
    }

    func placeControls() {
        guard !styleMask.contains(.fullScreen), let first = controls.first, let bar = first.superview,
            let container = bar.superview
        else { return }
        let height = origin.y * 2
        let frame = NSRect(x: 0, y: self.frame.height - height, width: self.frame.width, height: height)
        if container.frame != frame { container.frame = frame }
        for (index, button) in controls.enumerated() {
            let place = NSPoint(
                x: origin.x - button.frame.width / 2 + CGFloat(index) * 22,
                y: (bar.bounds.height - button.frame.height) / 2)
            if button.frame.origin != place { button.setFrameOrigin(place) }
        }
    }
}

final class BrowserWindow: PlainWindow {
    weak var model: WindowModel?

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let combo = KeyCombo(event: event) else { return super.performKeyEquivalent(with: event) }
        let isNumber = combo.key.count == 1 && combo.key.first?.isNumber == true && [.command, .control].contains(combo.modifiers)
        // Pages see most keys first. These go straight to the menu instead.
        if isNumber || Command.reserved.contains(where: { $0.combo == combo }) {
            if NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        }
        // "=" is where "+" lives on most keyboards, so both should zoom.
        if combo == KeyCombo("="), Command.zoomIn.combo == Command.zoomIn.original, let tab = model?.currentTab {
            tab.zoomIn()
            return true
        }
        if model?.isPrivate == false, Browser.shared.extensions.perform(event) { return true }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if model?.dismissTopmost() != true { super.cancelOperation(sender) }
    }
}

final class BrowserWindowController: NSWindowController, NSWindowDelegate {
    let model: WindowModel
    private var scrollMonitor: Any?
    private var swipe: CGFloat = 0
    private var didSwipe = false

    init(model: WindowModel, frame: NSRect?) {
        self.model = model
        let window = BrowserWindow(size: NSSize(width: 1280, height: 820))
        super.init(window: window)
        window.model = model
        window.delegate = self
        window.minSize = NSSize(width: 560, height: 380)
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.tabbingMode = .disallowed
        if model.isPrivate { window.appearance = NSAppearance(named: .darkAqua) }

        let host = NSHostingView(rootView: RootView(window: model).environment(Browser.shared))
        host.sizingOptions = []
        host.safeAreaRegions = []
        window.contentView = host
        if let frame, NSScreen.screens.contains(where: { $0.visibleFrame.intersects(frame) }) {
            window.setFrame(frame, display: false)
        } else if let visible = NSScreen.main?.visibleFrame {
            let size = NSSize(width: min(1360, visible.width * 0.9), height: min(900, visible.height * 0.92))
            window.setFrame(
                NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
                display: false)
        }
        window.placeControls()
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handleScroll(event) == true ? nil : event
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Windows are made in code") }

    /// A two-finger swipe over the sidebar moves between Spaces.
    private func handleScroll(_ event: NSEvent) -> Bool {
        guard event.window === window, model.isSidebarShown, Browser.shared.settings.swipeSwitchesSpaces, Browser.shared.spaces.count > 1, !model.isPrivate,
            event.locationInWindow.x < model.sidebarWidth + 16, model.commandBar == nil
        else { return false }
        if event.phase == .began {
            swipe = 0
            didSwipe = false
        }
        guard event.phase == .changed || event.phase == .began else { return didSwipe && event.momentumPhase != [] }
        guard abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) || didSwipe else { return false }
        swipe += event.scrollingDeltaX * (event.isDirectionInvertedFromDevice ? 1 : -1)
        if !didSwipe, abs(swipe) > 46 {
            didSwipe = true
            model.stepSpace(swipe < 0 ? 1 : -1)
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        }
        return true
    }

    override func showWindow(_ sender: Any?) {
        window?.title = model.title
        super.showWindow(sender)
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        window?.makeKeyAndOrderFront(sender)
    }

    func windowDidBecomeKey(_ notification: Notification) { Browser.shared.didFocus(model) }

    /// Quitting should work even while a sheet such as the welcome is open.
    func windowWillBeginSheet(_ notification: Notification) {
        Task { window?.attachedSheet?.preventsApplicationTerminationWhenModal = false }
    }
    func windowDidResize(_ notification: Notification) {
        (window as? BrowserWindow)?.placeControls()
        makeRoomForTitleBar()
        Browser.shared.scheduleSave()
    }
    func windowDidMove(_ notification: Notification) { Browser.shared.scheduleSave() }
    func windowDidEnterFullScreen(_ notification: Notification) {
        model.isFullScreen = true
        makeRoomForTitleBar()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) { (window as? BrowserWindow)?.showToolbar() }
    func windowWillExitFullScreen(_ notification: Notification) { model.isFullScreen = false }
    func windowDidExitFullScreen(_ notification: Notification) { makeRoomForTitleBar() }

    /// macOS can be set to keep the menu bar in full screen. Then the title bar stays as well, and Pontil goes below it.
    private func makeRoomForTitleBar() {
        guard let window else { return }
        let isKept = window.styleMask.contains(.fullScreen) && UserDefaults.standard.bool(forKey: "AppleMenuBarVisibleInFullscreen")
        let height = isKept ? max(0, window.frame.height - window.contentLayoutRect.maxY) : 0
        if model.titleBarHeight != height { model.titleBarHeight = height }
    }

    func windowWillClose(_ notification: Notification) {
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
        Browser.shared.didClose(model)
    }
}

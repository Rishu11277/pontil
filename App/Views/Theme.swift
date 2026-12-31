import PontilCore
import SwiftUI
import UniformTypeIdentifiers

enum Theme {
    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var spring: Animation { reducesMotion ? .linear(duration: 0.12) : .smooth(duration: 0.34, extraBounce: 0.06) }
    static var quick: Animation { reducesMotion ? .linear(duration: 0.1) : .smooth(duration: 0.18) }
    static let privateTint = Color(red: 0.42, green: 0.38, blue: 0.72)
    private static var settings: SharedSettings { Browser.shared.settings }

    /// The gap between the window's edge and floating glass.
    static var margin: CGFloat { settings.density == .compact ? 6 : 8 }
    static var rowHeight: CGFloat {
        switch settings.density {
        case .compact: 29
        case .regular: 34
        case .roomy: 40
        }
    }
    static var topBarHeight: CGFloat { rowHeight + 10 }

    /// Scales a corner by the person's roundness setting. Sizes are given for the softest setting.
    static func radius(_ full: CGFloat) -> CGFloat { full * (0.25 + 0.75 * settings.roundness) }
    static var panelRadius: CGFloat { radius(22) }
    static var pageRadius: CGFloat { radius(20) }
    static var rowRadius: CGFloat { radius(13) }

    static var glass: Glass { settings.glass == .clear ? .clear : .regular }
}

extension Space.Tint {
    var color: Color {
        switch self {
        case .ember: Color(red: 0.93, green: 0.36, blue: 0.20)
        case .amber: Color(red: 0.90, green: 0.60, blue: 0.14)
        case .moss: Color(red: 0.36, green: 0.60, blue: 0.35)
        case .lagoon: Color(red: 0.08, green: 0.61, blue: 0.62)
        case .cobalt: Color(red: 0.17, green: 0.42, blue: 0.90)
        case .iris: Color(red: 0.47, green: 0.36, blue: 0.86)
        case .rose: Color(red: 0.87, green: 0.28, blue: 0.51)
        case .smoke: Color(red: 0.45, green: 0.50, blue: 0.56)
        }
    }
    var name: String { rawValue.capitalized }
}

extension UTType {
    static let pontilTab = UTType(exportedAs: "app.pontil.tab")
}

/// A borderless icon button that lights up under the pointer.
struct QuietButtonStyle: ButtonStyle {
    var size: CGFloat = 28
    var isActive = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, size: size, isActive: isActive) }

    private struct Face: View {
        let configuration: Configuration
        let size: CGFloat
        let isActive: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .labelStyle(.iconOnly)
                .font(.system(size: size * 0.5, weight: .medium))
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(isEnabled ? 0.78 : 0.25)))
                .frame(width: size, height: size)
                .background(.primary.opacity(isEnabled && configuration.isPressed ? 0.14 : isEnabled && isHovered ? 0.08 : 0), in: .rect(cornerRadius: size * 0.3))
                .contentShape(.rect)
                .onHover { isHovered = $0 }
                .animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

/// A website's icon, or its first letter while there is none.
struct SiteIcon: View {
    let image: NSImage?
    let title: String
    var size: CGFloat = 16

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.2))
        } else {
            let letter = title.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
            RoundedRectangle(cornerRadius: size * 0.26).fill(.primary.opacity(0.1))
                .overlay {
                    if let letter {
                        Text(letter).font(.system(size: size * 0.6, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                    } else {
                        Image(systemName: "globe").font(.system(size: size * 0.6)).foregroundStyle(.secondary)
                    }
                }
                .frame(width: size, height: size)
        }
    }
}

/// Shows an icon for an address, looking it up in the cache.
struct AddressIcon: View {
    @Environment(Browser.self) private var browser
    let url: URL
    var title: String?
    var size: CGFloat = 16
    @State private var image: NSImage?

    private struct Lookup: Equatable {
        var host: String
        var revision: Int
    }

    var body: some View {
        // Once an icon is found, later arrivals for other sites no longer matter.
        SiteIcon(image: image, title: title ?? url.displayHost, size: size)
            .task(id: Lookup(host: url.displayHost, revision: image == nil ? browser.icons.revision : -1)) {
                image = await browser.icons.stored(url.displayHost) ?? image
            }
    }
}

/// The desktop's light seen through the window, warmed by the Space's color.
struct Backdrop: View {
    let tint: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let strength = Browser.shared.settings.tintStrength * 2
        ZStack {
            WindowMaterial()
            LinearGradient(
                colors: [tint.opacity((scheme == .dark ? 0.30 : 0.24) * strength), tint.opacity((scheme == .dark ? 0.10 : 0.07) * strength)],
                startPoint: .topLeading, endPoint: .bottomTrailing)
        }
        .ignoresSafeArea()
    }

    private struct WindowMaterial: NSViewRepresentable {
        func makeNSView(context: Context) -> NSVisualEffectView {
            let view = NSVisualEffectView()
            view.material = .underWindowBackground
            view.blendingMode = .behindWindow
            view.state = .followsWindowActiveState
            return view
        }
        func updateNSView(_ view: NSVisualEffectView, context: Context) {}
    }
}

/// Hands out the AppKit view behind a control, for popovers that only AppKit can show.
struct AnchorReader: NSViewRepresentable {
    let found: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { found(view) }
        return view
    }
    func updateNSView(_ view: NSView, context: Context) {}
}

/// Runs an action for the middle mouse button and lets every other click through.
private struct MiddleClick: NSViewRepresentable {
    let action: () -> Void

    final class Catcher: NSView {
        var action: () -> Void = {}
        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent, [.otherMouseDown, .otherMouseUp].contains(event.type), event.buttonNumber == 2 else { return nil }
            return super.hitTest(point)
        }
        override func otherMouseDown(with event: NSEvent) {}
        override func otherMouseUp(with event: NSEvent) {
            if bounds.contains(convert(event.locationInWindow, from: nil)) { action() }
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }
}

extension View {
    func onMiddleClick(perform action: @escaping () -> Void) -> some View { overlay { MiddleClick(action: action).accessibilityHidden(true) } }
}

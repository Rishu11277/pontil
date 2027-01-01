import PontilCore
import SwiftUI
import UniformTypeIdentifiers

/// Every size, corner, shade and color in Pontil comes from here, so nothing can drift apart.
///
/// Gaps are multiples of 4. Corners nest: the window's is 26, a panel sits 8 inside it (18), and a control 8 inside that (10).
enum Theme {
    private static var settings: SharedSettings { Browser.shared.settings }
    private static var reducesMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }
    static var spring: Animation { reducesMotion ? .linear(duration: 0.12) : .smooth(duration: 0.32) }
    static var quick: Animation { reducesMotion ? .linear(duration: 0.1) : .smooth(duration: 0.18) }

    // Sizes
    static let margin: CGFloat = 8
    /// The height of every button and field.
    static let control: CGFloat = 32
    /// From the edge of a row to its icon, and from the icon to the text.
    static let inset: CGFloat = 10
    static let icon: CGFloat = 16
    static var rowHeight: CGFloat {
        switch settings.density {
        case .compact: 28
        case .regular: 32
        case .roomy: 36
        }
    }

    // Corners. The setting stretches or squares all of them together. Its default gives exactly these sizes.
    private static func radius(_ size: CGFloat) -> CGFloat { size * (0.2 + 0.8 * settings.roundness / 0.7) }
    static var panelRadius: CGFloat { radius(18) }
    static var controlRadius: CGFloat { radius(10) }
    static var tileRadius: CGFloat { radius(7) }

    // Shades of the text color, for things that react to the pointer.
    static let rest = 0.05
    static let hover = 0.08
    static let pressed = 0.13
    static let line = 0.07

    // Type. Body text is 13 points everywhere.
    static let symbol = Font.system(size: 13, weight: .medium)
    static let small = Font.system(size: 11)
    static let label = Font.system(size: 11, weight: .semibold)
    static let heading = Font.system(size: 13, weight: .semibold)
    static let title = Font.system(size: 22, weight: .bold)

    static var glass: Glass { settings.glass == .clear ? .clear : .regular }
    /// How solid floating panels are, so that text on them stays readable over any page.
    static var glassBody: Double { settings.glass == .clear ? 0.6 : 0.84 }
}

/// The only colors Pontil uses. White text is readable on every one of them.
enum Palette {
    static let gray = Color(hex: 0x6B7280)
    static let rose = Color(hex: 0xCB2F68)
    static let ember = Color(hex: 0xCC4015)
    static let orange = Color(hex: 0xC25600)
    static let amber = Color(hex: 0x946400)
    static let green = Color(hex: 0x1F7D3A)
    static let teal = Color(hex: 0x0B7A85)
    static let blue = Color(hex: 0x2F6BE6)
    static let indigo = Color(hex: 0x5B5BD6)
    static let purple = Color(hex: 0x8F48CF)
    static let brown = Color(hex: 0x8A5A3A)
    static let olive = Color(hex: 0x5A7410)
    static let sky = Color(hex: 0x0A74B0)
}

extension Color {
    fileprivate init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// The surface of whatever is chosen or can be typed into, and of every card.
nonisolated struct Raised: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { environment.colorScheme == .dark ? Color(white: 0.185) : .white }
}

/// The window itself.
nonisolated struct Ground: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color { environment.colorScheme == .dark ? Color(white: 0.11) : Color(white: 0.953) }
}

/// Red text for actions that cannot be undone.
nonisolated struct Careful: ShapeStyle {
    func resolve(in environment: EnvironmentValues) -> Color {
        environment.colorScheme == .dark ? Color(red: 1, green: 0.50, blue: 0.54) : Color(red: 0.769, green: 0.157, blue: 0.227)
    }
}

extension Space.Tint {
    var color: Color {
        switch self {
        case .ember: Palette.ember
        case .amber: Palette.amber
        case .moss: Palette.green
        case .lagoon: Palette.teal
        case .cobalt: Palette.blue
        case .iris: Palette.indigo
        case .rose: Palette.rose
        case .smoke: Palette.gray
        }
    }
    var name: String { rawValue.capitalized }
}

extension UTType {
    static let pontilTab = UTType(exportedAs: "app.pontil.tab")
}

/// A website's icon, or its first letter while there is none.
struct SiteIcon: View {
    let image: NSImage?
    let title: String
    var size: CGFloat = 16

    var body: some View {
        if let image {
            Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.25))
        } else {
            let letter = title.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() }
            RoundedRectangle(cornerRadius: size * 0.25).fill(.primary.opacity(0.1))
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
        var key: String
        var revision: Int
    }

    var body: some View {
        // Once an icon is found, later arrivals for other sites no longer matter.
        SiteIcon(image: image, title: title ?? url.displayHost, size: size)
            .task(id: Lookup(key: browser.icons.key(for: url), revision: image == nil ? browser.icons.revision : -1)) {
                image = await browser.icons.stored(url) ?? image
            }
    }
}

/// The window's background: calm gray with a little of the desktop's light, and the Space's color for those who want it.
struct Backdrop: View {
    let tint: Color

    var body: some View {
        let settings = Browser.shared.settings
        ZStack {
            WindowMaterial()
            Rectangle().fill(Ground()).opacity(settings.glass == .clear ? 0.45 : 0.88)
            tint.opacity(0.28 * settings.tintStrength)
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

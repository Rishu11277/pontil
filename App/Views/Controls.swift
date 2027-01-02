import SwiftUI

// The parts every window is built from. A button, switch, field or card looks and behaves the same wherever it appears.

// MARK: Surfaces

extension View {
    /// Anything that sits on the window: pages, lists and groups of settings.
    func card() -> some View {
        background(Raised()).clipShape(.rect(cornerRadius: Theme.panelRadius)).hairline(Theme.panelRadius)
            .shadow(color: .black.opacity(0.05), radius: 3, y: 1)
    }

    /// Anything that floats above a page. Glass alone turns gray over a white page in the dark, so there is a surface in it.
    func floating() -> some View {
        background(Raised().opacity(Theme.glassBody), in: .rect(cornerRadius: Theme.panelRadius))
            .glassEffect(Theme.glass, in: .rect(cornerRadius: Theme.panelRadius)).shadow(color: .black.opacity(0.14), radius: 16, y: 6)
    }

    /// The inside of a popover. macOS only blurs what is behind it, which is hard to read on top of a bright page. The arrow
    /// gets its color from what reaches beyond the edges.
    func popoverBody() -> some View {
        background { Rectangle().fill(Raised().opacity(Theme.glassBody)).padding(-40) }
    }

    func hairline(_ radius: CGFloat) -> some View {
        overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(Theme.line)).allowsHitTesting(false) }
    }

    /// The background of a row, tile or field in each of its states.
    func rowBackground(isChosen: Bool = false, isHovered: Bool = false, isPressed: Bool = false, rest: Double = 0) -> some View {
        background {
            let shape = RoundedRectangle(cornerRadius: Theme.controlRadius)
            if isChosen {
                shape.fill(Raised()).overlay { shape.strokeBorder(.primary.opacity(Theme.line)) }
            } else {
                shape.fill(.primary.opacity(isPressed ? Theme.pressed : isHovered ? max(Theme.hover, rest) : rest))
            }
        }
    }
}

// MARK: Buttons

/// Words on a button. Color says what kind it is: the Space's color for the main action, gray for the rest, red for care.
struct PontilButtonStyle: ButtonStyle {
    enum Kind { case main, standard, careful }
    let kind: Kind
    var isWide = false

    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, kind: kind, isWide: isWide) }

    private struct Face: View {
        let configuration: Configuration
        let kind: Kind
        let isWide: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.controlRadius)
            configuration.label
                .font(.system(size: 13, weight: kind == .standard ? .medium : .semibold)).lineLimit(1)
                .foregroundStyle(kind == .main ? AnyShapeStyle(.white) : kind == .careful ? AnyShapeStyle(Careful()) : AnyShapeStyle(.primary))
                .padding(.horizontal, 16).frame(maxWidth: isWide ? .infinity : nil).frame(height: Theme.control)
                .background {
                    switch kind {
                    case .main: shape.fill(.tint).overlay { shape.fill(.black.opacity(configuration.isPressed ? 0.18 : isHovered ? 0.08 : 0)) }
                    case .standard: shape.fill(.primary.opacity(configuration.isPressed ? Theme.pressed : isHovered ? Theme.hover : Theme.rest))
                    case .careful: shape.fill(Careful().opacity(configuration.isPressed ? 0.24 : isHovered ? 0.17 : 0.11))
                    }
                }
                .contentShape(shape).opacity(isEnabled ? 1 : 0.4)
                .onPointer { isHovered = $0 }.animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

extension ButtonStyle where Self == PontilButtonStyle {
    static var main: PontilButtonStyle { .init(kind: .main) }
    static var wideMain: PontilButtonStyle { .init(kind: .main, isWide: true) }
    static var standard: PontilButtonStyle { .init(kind: .standard) }
    static var wideStandard: PontilButtonStyle { .init(kind: .standard, isWide: true) }
    static var careful: PontilButtonStyle { .init(kind: .careful) }
}

/// An icon that lights up under the pointer.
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
                .labelStyle(.iconOnly).font(Theme.symbol)
                .foregroundStyle(isActive ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(isEnabled ? 0.72 : 0.22)))
                .frame(width: size, height: size)
                .background(
                    .primary.opacity(!isEnabled ? 0 : configuration.isPressed ? Theme.pressed : isHovered ? Theme.hover : 0),
                    in: .rect(cornerRadius: size < 28 ? Theme.tileRadius : Theme.controlRadius))
                .contentShape(.rect)
                .onPointer { isHovered = $0 }.animation(.easeOut(duration: 0.1), value: isHovered)
        }
    }
}

/// A whole row that can be clicked.
struct RowButtonStyle: ButtonStyle {
    var isChosen = false
    var rest = 0.0
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration, isChosen: isChosen, rest: rest) }

    private struct Row: View {
        let configuration: Configuration
        let isChosen: Bool
        let rest: Double
        @State private var isHovered = false
        var body: some View {
            configuration.label.contentShape(.rect)
                .rowBackground(isChosen: isChosen, isHovered: isHovered, isPressed: configuration.isPressed, rest: rest)
                .onPointer { isHovered = $0 }
        }
    }
}

// MARK: Choosing

/// A menu that shows what is chosen.
struct Choice<Value: Hashable>: View {
    private struct Option: Identifiable {
        let id: Value
        let name: String
    }

    let title: String
    @Binding var selection: Value
    private let options: [Option]

    init(_ title: String, _ selection: Binding<Value>, _ options: KeyValuePairs<Value, String>) {
        self.title = title
        _selection = selection
        self.options = options.map { Option(id: $0.key, name: $0.value) }
    }

    init(_ title: String, _ selection: Binding<Value>, _ values: [Value], name: (Value) -> String) {
        self.title = title
        _selection = selection
        options = values.map { Option(id: $0, name: name($0)) }
    }

    var body: some View {
        let current = options.first { $0.id == selection }?.name ?? ""
        Menu {
            Picker(title, selection: $selection) { ForEach(options) { Text($0.name).tag($0.id) } }.pickerStyle(.inline).labelsHidden()
        } label: {
            HStack(spacing: 8) {
                Text(current)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .menuStyle(.button).buttonStyle(.standard).menuIndicator(.hidden).fixedSize()
        .accessibilityLabel(title).accessibilityValue(current)
    }
}

/// Two or three choices side by side.
struct Segments<Value: Hashable>: View {
    private struct Option: Identifiable {
        let id: Value
        let name: String
    }

    let title: String
    @Binding var selection: Value
    private let options: [Option]
    @Namespace private var space

    init(_ title: String, _ selection: Binding<Value>, _ options: KeyValuePairs<Value, String>) {
        self.title = title
        _selection = selection
        self.options = options.map { Option(id: $0.key, name: $0.value) }
    }

    init(_ title: String, _ selection: Binding<Value>, _ values: [Value], name: (Value) -> String) {
        self.title = title
        _selection = selection
        options = values.map { Option(id: $0, name: name($0)) }
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isChosen = option.id == selection
                Button { withAnimation(Theme.quick) { selection = option.id } } label: {
                    Text(option.name).fontWeight(.medium).foregroundStyle(isChosen ? .primary : .secondary).lineLimit(1)
                        .padding(.horizontal, 12).frame(height: Theme.control - 6)
                        .background {
                            if isChosen {
                                RoundedRectangle(cornerRadius: Theme.tileRadius).fill(Raised()).hairline(Theme.tileRadius)
                                    .matchedGeometryEffect(id: "chosen", in: space)
                            }
                        }
                        .contentShape(.rect)
                }
                .buttonStyle(.plain).accessibilityAddTraits(isChosen ? .isSelected : [])
            }
        }
        .padding(3).background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
        .accessibilityElement(children: .contain).accessibilityLabel(title)
    }
}

/// A switch that keeps its color while another window is in front. macOS turns its own gray there, on or off.
struct PontilSwitchStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration) }

    private struct Face: View {
        let configuration: Configuration
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            let isOn = configuration.isOn
            Button { withAnimation(Theme.quick) { configuration.isOn.toggle() } } label: {
                Capsule().fill(isOn ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary.opacity(0.2))).frame(width: 38, height: 22)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 1, y: 0.5).frame(width: 18, height: 18).padding(2)
                    }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain).opacity(isEnabled ? 1 : 0.4)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch) }
        }
    }
}

extension ToggleStyle where Self == PontilSwitchStyle {
    static var pontil: PontilSwitchStyle { .init() }
}

// MARK: Pointing

/// Notices the pointer without taking clicks away from what it belongs to. SwiftUI's own onHover goes quiet in a whole window
/// as soon as a lazy list or grid in it has rows, which in a browser is always.
private struct PointerArea: NSViewRepresentable {
    let changed: (Bool) -> Void

    final class Area: NSView {
        var changed: (Bool) -> Void = { _ in }
        private var isInside = false

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
            // What scrolls away from under a resting pointer gets no event of its own. This runs in the middle of layout, so the news waits.
            if isInside, !isPointedAt { Task { tell(isPointedAt) } }
        }

        private var isPointedAt: Bool { window.map { visibleRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false }

        override func mouseEntered(with event: NSEvent) { tell(true) }
        override func mouseExited(with event: NSEvent) { tell(false) }

        private func tell(_ isInside: Bool) {
            // Behind a sheet, nothing can be clicked.
            let isInside = isInside && window?.attachedSheet == nil
            guard isInside != self.isInside else { return }
            self.isInside = isInside
            changed(isInside)
        }
    }

    func makeNSView(context: Context) -> Area { Area() }
    func updateNSView(_ view: Area, context: Context) { view.changed = changed }
}

extension View {
    /// Runs when the pointer comes and when it leaves.
    func onPointer(_ changed: @escaping (Bool) -> Void) -> some View { background { PointerArea(changed: changed).accessibilityHidden(true) } }
}

// MARK: Naming

/// Where the pointer rests, and what is there.
private struct Pointed: PreferenceKey {
    struct Place {
        let name: String
        let bounds: Anchor<CGRect>
    }
    static var defaultValue: Place? { nil }
    static func reduce(value: inout Place?, nextValue: () -> Place?) { value = value ?? nextValue() }
}

private struct NameTag: ViewModifier {
    let name: String
    @State private var isHovered = false

    func body(content: Content) -> some View {
        content.onPointer { isHovered = $0 }.anchorPreference(key: Pointed.self, value: .bounds) { isHovered ? .init(name: name, bounds: $0) : nil }
    }
}

/// Puts a name right above what it belongs to, and keeps it from sticking out at the sides.
nonisolated private struct Above: Layout {
    let target: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { proposal.replacingUnspecifiedDimensions() }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for view in subviews {
            let size = view.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
            let x = max(0, min(target.midX - size.width / 2, bounds.width - size.width))
            view.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + target.minY - size.height - 4), proposal: ProposedViewSize(size))
        }
    }
}

extension View {
    /// Says what an icon is the moment the pointer is on it. macOS's own help tags wait for more than a second.
    func nameTag(_ name: String) -> some View { modifier(NameTag(name: name)) }

    /// Where the name tags of everything inside appear.
    func showsNameTags(_ isOn: Bool = true) -> some View {
        overlayPreferenceValue(Pointed.self) { place in
            GeometryReader { proxy in
                if isOn, let place {
                    Above(target: proxy[place.bounds]) {
                        Text(place.name).font(Theme.label).lineLimit(1).padding(.horizontal, 8).frame(height: 24)
                            .background(Raised(), in: .rect(cornerRadius: Theme.tileRadius)).hairline(Theme.tileRadius)
                            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
                    }
                }
            }
            .allowsHitTesting(false).accessibilityHidden(true)
        }
    }

    /// A name tag where there is room for one, and macOS's help tag everywhere else.
    @ViewBuilder func named(_ name: String, isTagged: Bool) -> some View {
        if isTagged { nameTag(name) } else { help(name) }
    }
}

// MARK: Typing

extension View {
    /// The look of every text field that isn't part of a bigger control.
    func field() -> some View {
        textFieldStyle(.plain).padding(.horizontal, Theme.inset).frame(height: Theme.control)
            .background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
    }
}

/// A search field for lists and settings.
struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: Theme.inset) {
            Image(systemName: "magnifyingglass").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty { Button("Clear", systemImage: "xmark") { text = "" }.buttonStyle(QuietButtonStyle(size: 24)).help("Clear").padding(.trailing, -4) }
        }
        .padding(.horizontal, Theme.inset).frame(height: Theme.control).rowBackground(isChosen: true)
    }
}

// MARK: Settings

/// Turns sections into titled cards with evenly spaced rows.
struct Groups<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            ForEach(sections: content) { section in
                if !section.content.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        if !section.header.isEmpty { section.header.font(Theme.heading).padding(.horizontal, 16) }
                        VStack(spacing: 0) {
                            ForEach(subviews: section.content) { row in
                                if row.id != section.content.first?.id { Rectangle().fill(.primary.opacity(Theme.line)).frame(height: 1) }
                                row.frame(maxWidth: .infinity, minHeight: Theme.control, alignment: .leading).padding(.vertical, 10).padding(.horizontal, 16)
                            }
                        }
                        .card()
                        if !section.footer.isEmpty { section.footer.font(Theme.small).foregroundStyle(.secondary).padding(.horizontal, 16) }
                    }
                }
            }
        }
    }
}

/// A title, an optional explanation and a control at the end.
struct SettingRow<Control: View>: View {
    let title: String
    let detail: String?
    let control: Control

    init(_ title: String, _ detail: String? = nil, @ViewBuilder control: () -> Control) {
        self.title = title
        self.detail = detail
        self.control = control()
    }

    var body: some View {
        HStack(spacing: 8) {
            Caption(title, detail)
            Spacer(minLength: 16)
            control
        }
    }
}

/// A title with an explanation under it.
struct Caption: View {
    let title: String
    let detail: String?
    init(_ title: String, _ detail: String? = nil) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).fontWeight(.medium)
            if let detail { Text(detail).font(Theme.small).foregroundStyle(.secondary) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct SwitchRow: View {
    let title: String
    let detail: String?
    @Binding var isOn: Bool
    init(_ title: String, _ detail: String? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.detail = detail
        _isOn = isOn
    }

    var body: some View {
        SettingRow(title, detail) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.pontil) }
    }
}

struct SliderRow: View {
    let title: String
    var detail: String?
    @Binding var value: Double
    let low: String
    let high: String

    var body: some View {
        SettingRow(title, detail) {
            HStack(spacing: Theme.inset) {
                Text(low)
                Slider(value: $value, in: 0...1) { Text(title) }.labelsHidden().frame(width: 160)
                Text(high)
            }
            .font(Theme.small).foregroundStyle(.secondary)
        }
    }
}

/// A number with a button on each side.
struct AmountRow: View {
    let title: String
    let amount: String
    let less: () -> Void
    let more: () -> Void

    var body: some View {
        SettingRow(title) {
            HStack(spacing: 2) {
                Button("Less", systemImage: "minus", action: less).help("Less")
                Text(amount).fontWeight(.medium).monospacedDigit().frame(minWidth: 44)
                Button("More", systemImage: "plus", action: more).help("More")
            }
            .buttonStyle(QuietButtonStyle()).padding(2).background(.primary.opacity(Theme.rest), in: .rect(cornerRadius: Theme.controlRadius))
        }
    }
}

/// A message in the middle of an empty place: what is going on, and what to do about it.
struct Notice<Actions: View>: View {
    let symbol: String
    var color = Palette.gray
    let title: String
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 16) {
            ColorTile(symbol: symbol, color: color, size: 48)
            VStack(spacing: 8) {
                Text(title).font(Theme.title)
                if !text.isEmpty { Text(text).foregroundStyle(.secondary) }
            }
            .multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack(spacing: Theme.margin) { actions }.padding(.top, 8)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

extension Notice where Actions == EmptyView {
    init(symbol: String, color: Color = Palette.gray, title: String, text: String) { self.init(symbol: symbol, color: color, title: title, text: text) { EmptyView() } }
}

/// A white symbol on a colored tile.
struct ColorTile: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 24

    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(color, in: .rect(cornerRadius: Theme.tileRadius * size / 24)).accessibilityHidden(true)
    }
}

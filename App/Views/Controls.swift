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
                .onHover { isHovered = $0 }.animation(.easeOut(duration: 0.1), value: isHovered)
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
                .onHover { isHovered = $0 }.animation(.easeOut(duration: 0.1), value: isHovered)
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
                .onHover { isHovered = $0 }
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
            if !text.isEmpty { Button("Clear", systemImage: "xmark") { text = "" }.buttonStyle(QuietButtonStyle(size: 24)).padding(.trailing, -4) }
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
        SettingRow(title, detail) { Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch) }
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
                Button("Less", systemImage: "minus", action: less)
                Text(amount).fontWeight(.medium).monospacedDigit().frame(minWidth: 44)
                Button("More", systemImage: "plus", action: more)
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

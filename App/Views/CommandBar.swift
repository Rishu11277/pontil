import Observation
import PontilCore
import SwiftUI

struct CommandItem: Identifiable {
    enum Icon { case symbol(String), site(URL), image(NSImage?, String) }
    let id: String
    var icon: Icon
    var title: String
    var detail = ""
    var hint = ""
    var run: (_ inBackground: Bool) -> Void
}

/// Finds tabs, pages, commands and searches while the person types.
@Observable
final class CommandBarModel {
    let window: WindowModel
    let opensNewTab: Bool
    var text: String { didSet { if text != oldValue { update() } } }
    private(set) var items: [CommandItem] = []
    var selected = 0
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var suggestions: [String] = []
    @ObservationIgnored private var history: [HistoryEntry] = []

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 4
        return URLSession(configuration: configuration)
    }()

    init(window: WindowModel, opensNewTab: Bool) {
        self.window = window
        self.opensNewTab = opensNewTab
        text = opensNewTab ? "" : window.currentTab?.url?.absoluteString ?? ""
        update()
    }

    func cancel() { work?.cancel() }

    func move(_ offset: Int) {
        guard !items.isEmpty else { return }
        selected = (selected + offset + items.count) % items.count
    }

    func run(_ item: CommandItem? = nil, inBackground: Bool = false) {
        guard let item = item ?? (items.indices.contains(selected) ? items[selected] : nil) else { return }
        window.hideCommandBar()
        item.run(inBackground)
    }

    private var isUntouched: Bool { !opensNewTab && text == window.currentTab?.url?.absoluteString }

    private func update() {
        work?.cancel()
        selected = 0
        let query = isUntouched ? "" : text.trimmingCharacters(in: .whitespacesAndNewlines)
        rebuild(query)
        let settings = Browser.shared.settings
        let asksEngine = settings.showsSuggestions && !window.isPrivate && query.count > 1 && query.count < 80 && settings.searchEngine != .custom
            && !query.contains("://")
        work = Task { [weak self] in
            let database = Browser.shared.database
            let found = query.isEmpty ? try? await database.recentHistory(limit: 6) : try? await database.searchHistory(query, limit: 12)
            guard let self, !Task.isCancelled else { return }
            history = found ?? []
            rebuild(query)

            guard asksEngine else {
                suggestions = []
                return
            }
            // A short pause keeps half-typed words from being sent.
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled, let (data, _) = try? await Self.session.data(from: settings.searchEngine.suggestionURL(for: query)),
                !Task.isCancelled
            else { return }
            suggestions = SearchEngine.parseSuggestions(data).filter { $0.caseInsensitiveCompare(query) != .orderedSame }
            rebuild(query)
        }
    }

    private func open(_ url: URL, _ inBackground: Bool) {
        window.open(url, in: inBackground ? .background : opensNewTab || window.currentTab == nil ? .newTab : .current)
    }

    private func rebuild(_ query: String) {
        let previous = items.indices.contains(selected) && selected > 0 ? items[selected].id : nil
        items = query.isEmpty ? resting() : matching(query)
        // Late results may shift the list. Keep the choice the person has already made.
        if let previous, let index = items.firstIndex(where: { $0.id == previous }) { selected = index } else { selected = min(selected, max(items.count - 1, 0)) }
    }

    private func resting() -> [CommandItem] {
        var result: [CommandItem] = []
        if !window.isPrivate {
            let open = window.spaceTabs.filter { $0 !== window.currentTab }.sorted { $0.lastActive > $1.lastActive }.prefix(3)
            result += open.map(switchTo)
            result += history.filter { entry in !open.contains { $0.url == entry.url } && entry.url != window.currentTab?.url }.prefix(5).map(page)
        }
        return result
    }

    private func matching(_ query: String) -> [CommandItem] {
        let settings = Browser.shared.settings
        var result: [CommandItem] = [], seen: Set<String> = []
        func add(_ item: CommandItem) { if seen.insert(item.id).inserted { result.append(item) } }

        let destination = AddressParser.parse(query)
        if case .address(let url) = destination {
            add(CommandItem(id: "go:\(url)", icon: .site(url), title: query, detail: "Open address") { [self] in open(url, $0) })
        } else if let top = topHit(query) {
            add(page(top))
        }
        if let value = Calculator.evaluate(query) {
            let answer = Calculator.format(value)
            add(CommandItem(id: "sum", icon: .symbol("equal"), title: answer, detail: "Copy answer") { [window] _ in
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(answer, forType: .string)
                window.show(.init(symbol: "doc.on.doc", text: "Copied \(answer)"))
            })
        }
        if case .search(let words) = destination {
            let name = settings.searchEngine == .custom ? "Search the web" : settings.searchEngine.name
            add(CommandItem(id: "search:\(words.lowercased())", icon: .symbol("magnifyingglass"), title: words, detail: name) { [self] in
                open(settings.searchURL(for: words), $0)
            })
        }

        // Everything else competes on how well it matches.
        var ranked: [(Double, CommandItem)] = []
        let tabs = window.isPrivate ? window.tabs : Browser.shared.windows.filter { !$0.isPrivate }.flatMap(\.tabs)
        for tab in tabs where tab !== window.currentTab {
            if let score = best(query, tab.displayTitle, tab.host) { ranked.append((score + 6, switchTo(tab))) }
        }
        if !window.isPrivate {
            for bookmark in Browser.shared.bookmarks {
                if let score = best(query, bookmark.title, bookmark.url.displayHost) {
                    ranked.append((score + 3, CommandItem(id: "page:\(bookmark.url)", icon: .site(bookmark.url), title: bookmark.title, detail: bookmark.url.displayHost, hint: "Bookmark") { [self] in open(bookmark.url, $0) }))
                }
            }
            for mac in Browser.shared.otherMacs {
                for item in mac.tabs {
                    if let score = best(query, item.title, item.url.displayHost) {
                        ranked.append((score, CommandItem(id: "page:\(item.url)", icon: .site(item.url), title: item.title, detail: item.url.displayHost, hint: mac.name) { [self] in open(item.url, $0) }))
                    }
                }
            }
            for space in Browser.shared.spaces where space.id != window.spaceID {
                if let score = FuzzyMatcher.score(query, in: space.name) {
                    ranked.append((score, CommandItem(id: "space:\(space.id)", icon: .symbol(space.symbol), title: space.name, detail: "Go to Space") { [window] _ in withAnimation(Theme.spring) { window.select(space: space.id) } }))
                }
            }
        }
        for command in Command.allCases {
            if let score = FuzzyMatcher.score(query, in: command.title), score > Double(query.count) * 2.2 {
                ranked.append((score - 2, CommandItem(id: "command:\(command.rawValue)", icon: .symbol("command"), title: command.title, detail: "Command", hint: command.combo?.symbols ?? "") { _ in Self.perform(command) }))
            }
        }
        for (_, item) in ranked.sorted(by: { $0.0 > $1.0 }).prefix(4) { add(item) }
        for entry in history.prefix(4) { add(page(entry)) }
        for words in suggestions.prefix(5) {
            add(CommandItem(id: "search:\(words.lowercased())", icon: .symbol("magnifyingglass"), title: words) { [self] in open(settings.searchURL(for: words), $0) })
        }
        return Array(result.prefix(9))
    }

    /// A site the person clearly means: often visited, and its name starts with what they typed.
    private func topHit(_ query: String) -> HistoryEntry? {
        let wanted = query.lowercased()
        guard !wanted.contains(" "), wanted.count > 1 else { return nil }
        return history.filter { $0.visits > 2 && $0.url.displayHost.hasPrefix(wanted) }
            .min { ($0.url.path().count, -$0.visits) < ($1.url.path().count, -$1.visits) }
    }

    private func best(_ query: String, _ texts: String...) -> Double? { texts.compactMap { FuzzyMatcher.score(query, in: $0) }.max() }

    private func page(_ entry: HistoryEntry) -> CommandItem {
        CommandItem(
            id: "page:\(entry.url)", icon: .site(entry.url), title: entry.title.isEmpty ? entry.url.displayHost : entry.title,
            detail: entry.url.displayHost + (entry.url.path().count > 1 ? entry.url.path(percentEncoded: false) : "")
        ) { [self] in open(entry.url, $0) }
    }

    private func switchTo(_ tab: Tab) -> CommandItem {
        CommandItem(id: "page:\(tab.url?.absoluteString ?? tab.id.uuidString)", icon: .image(tab.icon, tab.host), title: tab.displayTitle, detail: tab.host, hint: "Switch to Tab") { _ in
            tab.window?.controller?.showWindow(nil)
            tab.window?.select(tab)
        }
    }

    /// Runs a command through the menu bar, so it behaves exactly as its menu item does.
    static func perform(_ command: Command) {
        func search(_ menu: NSMenu) -> Bool {
            menu.update()
            for (index, item) in menu.items.enumerated() {
                if let inner = item.submenu, search(inner) { return true }
                if item.target is MenuAction, item.title == command.title, item.isEnabled {
                    menu.performActionForItem(at: index)
                    return true
                }
            }
            return false
        }
        if let menu = NSApp.mainMenu, !search(menu) { NSSound.beep() }
    }
}

struct CommandBar: View {
    @Bindable var model: CommandBarModel

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: Theme.inset) {
                Image(systemName: "magnifyingglass").font(.system(size: 16, weight: .medium)).foregroundStyle(.secondary).frame(width: 20)
                CommandField(text: $model.text, placeholder: model.window.isPrivate ? "Search privately or enter an address" : "Search, or go anywhere") { action in
                    switch action {
                    case .up: model.move(-1)
                    case .down: model.move(1)
                    case .submit(let inBackground): model.run(inBackground: inBackground)
                    case .cancel: model.window.hideCommandBar()
                    }
                }
                .frame(height: 24)
            }
            .padding(.horizontal, Theme.margin + Theme.inset).frame(height: 56)
            if !model.items.isEmpty {
                Rectangle().fill(.primary.opacity(Theme.line)).frame(height: 1)
                VStack(spacing: 4) {
                    ForEach(Array(model.items.enumerated()), id: \.element.id) { index, item in
                        CommandRow(item: item, isSelected: index == model.selected)
                            .onTapGesture { model.run(item, inBackground: NSEvent.modifierFlags.contains(.command)) }
                            .onContinuousHover { if case .active = $0, NSApp.currentEvent?.type == .mouseMoved { model.selected = index } }
                    }
                }
                .padding(Theme.margin)
            }
        }
        .frame(width: 640)
        .floating().shadow(color: .black.opacity(0.16), radius: 40, y: 18)
        .padding(.top, 112).padding(.horizontal, 20)
        .accessibilityElement(children: .contain).accessibilityLabel("Command bar")
    }
}

private struct CommandRow: View {
    let item: CommandItem
    let isSelected: Bool

    private var soft: AnyShapeStyle { isSelected ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.secondary) }

    var body: some View {
        HStack(spacing: Theme.inset) {
            Group {
                switch item.icon {
                case .symbol(let name): Image(systemName: name).font(Theme.symbol).foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                case .site(let url): AddressIcon(url: url)
                case .image(let image, let title): SiteIcon(image: image, title: title)
                }
            }
            .frame(width: 20)
            Text(item.title).fontWeight(.medium).lineLimit(1).layoutPriority(1)
            if !item.detail.isEmpty { Text(item.detail).foregroundStyle(soft).lineLimit(1).truncationMode(.middle) }
            Spacer(minLength: 8)
            if !item.hint.isEmpty { Text(item.hint).font(Theme.small).foregroundStyle(soft).lineLimit(1).fixedSize() }
        }
        .foregroundStyle(isSelected ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .padding(.horizontal, Theme.inset).frame(height: 36)
        .background(isSelected ? AnyShapeStyle(.tint) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Theme.controlRadius))
        .contentShape(.rect)
        .accessibilityElement(children: .combine).accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

/// A plain text field that reports arrow keys, Return and Escape instead of using them itself.
private struct CommandField: NSViewRepresentable {
    enum Action { case up, down, submit(inBackground: Bool), cancel }
    @Binding var text: String
    let placeholder: String
    let act: (Action) -> Void

    final class Field: NSTextField {
        private var isFirst = true
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard isFirst, let window else { return }
            isFirst = false
            window.makeFirstResponder(self)
            currentEditor()?.selectAll(nil)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: CommandField
        init(_ parent: CommandField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            // Let input methods for Hindi, Japanese and others finish a word first.
            guard !textView.hasMarkedText() else { return false }
            switch selector {
            case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.insertBacktab(_:)): parent.act(.up)
            case #selector(NSResponder.moveDown(_:)), #selector(NSResponder.insertTab(_:)): parent.act(.down)
            case #selector(NSResponder.insertNewline(_:)): parent.act(.submit(inBackground: false))
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): parent.act(.submit(inBackground: true))
            case #selector(NSResponder.cancelOperation(_:)): parent.act(.cancel)
            default: return false
            }
            return true
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: text)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 18, weight: .regular)
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.cell?.usesSingleLineMode = true
        field.placeholderString = placeholder
        field.delegate = context.coordinator
        field.setAccessibilityLabel("Search or enter an address")
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}

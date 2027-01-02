import AppKit
import Observation
import PontilCore
import SwiftUI
import WebKit

nonisolated struct TabSnapshot: Codable, Sendable {
    var id: UUID
    var spaceID: UUID
    var url: URL?
    var title: String
    var pinID: UUID?
    var groupID: UUID?
    var state: Data?
}

nonisolated struct WindowSnapshot: Codable, Sendable {
    var frame: NSRect?
    var spaceID: UUID
    var tabs: [TabSnapshot]
    var selection: [UUID: UUID]
    var splits: [[UUID]]
    /// Missing in windows that an older version saved.
    var groups: [TabGroup]?
    var isSidebarVisible: Bool
    var sidebarWidth: Double
}

enum OpenTarget { case current, newTab, background, split, peek }

/// One browser window: its tabs, what is selected and which panels are open.
@Observable
final class WindowModel: NSObject, Identifiable {
    let id = UUID()
    let isPrivate: Bool
    @ObservationIgnored weak var controller: BrowserWindowController?
    /// Private windows share one store that lives in memory and disappears with the window.
    @ObservationIgnored lazy var privateStore = WKWebsiteDataStore.nonPersistent()

    private(set) var tabs: [Tab] = []
    private(set) var spaceID: UUID
    private(set) var selection: [UUID: UUID] = [:]
    /// Tabs that are shown side by side, in order from left to right.
    private(set) var splits: [[UUID]] = []
    private(set) var groups: [TabGroup] = []
    @ObservationIgnored private var closed: [TabSnapshot] = []
    @ObservationIgnored private var recency: [UUID] = []

    var isSidebarVisible = true { didSet { Browser.shared.scheduleSave() } }
    var isSidebarPeeking = false
    var sidebarWidth: CGFloat = 248
    var isFullScreen = false
    /// How much of the window's top macOS's own title bar covers. Only in full screen, and only if the menu bar stays there.
    var titleBarHeight: CGFloat = 0

    enum CommandBarMode { case newTab, edit }
    /// What is being typed into the address field or the start page's field.
    private(set) var commandBar: CommandBarModel?
    /// The tab that comes back when a new tab is given up.
    @ObservationIgnored private var leftTab: UUID?
    var find: FindState?
    var library: LibrarySection?
    var downloadsPanel: DownloadsOpening?
    var isAssistantVisible = false
    let assistant = Assistant()
    private(set) var peek: Tab?
    private(set) var toast: Toast?
    var editingSpace: SpaceDraft?
    @ObservationIgnored var draggedTab: UUID?
    @ObservationIgnored var draggedPin: UUID?

    struct FindState: Equatable {
        var text = ""
        var found = true
        /// Which match is selected, and how many there are. Zero where Pontil can't tell.
        var place = 0
        var total = 0

        var result: String? {
            if text.isEmpty { return nil }
            if !found { return "No matches" }
            return total == 0 ? nil : place == 0 ? (total == 1 ? "1 match" : "\(total) matches") : "\(place) of \(total)"
        }
    }
    /// The panel that hangs from the address field.
    enum Panel { case controls, shield, extensions }
    var openPanel: Panel?
    /// The button that extensions open their own panels from.
    @ObservationIgnored weak var extensionAnchor: NSView?

    struct Toast: Equatable, Identifiable {
        let id = UUID()
        var symbol: String
        var text: String
    }
    struct SpaceDraft: Identifiable {
        let id = UUID()
        var space: Space?
    }

    init(isPrivate: Bool, spaceID: UUID) {
        self.isPrivate = isPrivate
        self.spaceID = spaceID
    }

    init(snapshot: WindowSnapshot, spaces: [Space], pins: [Pin]) {
        isPrivate = false
        let known = Set(spaces.map(\.id)), knownPins = Set(pins.map(\.id))
        let fallback = spaces.first?.id ?? snapshot.spaceID
        spaceID = known.contains(snapshot.spaceID) ? snapshot.spaceID : fallback
        super.init()
        tabs = snapshot.tabs.map { saved in
            var copy = saved
            if !known.contains(copy.spaceID) { copy.spaceID = fallback }
            if let pin = copy.pinID, !knownPins.contains(pin) { copy.pinID = nil }
            return Tab(snapshot: copy, window: self)
        }
        let ids = Set(tabs.map(\.id))
        selection = snapshot.selection.filter { known.contains($0.key) && ids.contains($0.value) }
        splits = snapshot.splits.map { $0.filter(ids.contains) }.filter { $0.count > 1 }
        groups = (snapshot.groups ?? []).filter { known.contains($0.spaceID) }
        tidyGroups()
        isSidebarVisible = snapshot.isSidebarVisible
        sidebarWidth = min(max(snapshot.sidebarWidth, 200), 380)
        currentTab?.activate()
    }

    func snapshot() -> WindowSnapshot {
        WindowSnapshot(
            frame: controller?.window?.frame, spaceID: spaceID,
            tabs: tabs.filter { $0.url != nil }.map(\.snapshot), selection: selection, splits: splits, groups: groups,
            isSidebarVisible: isSidebarVisible, sidebarWidth: sidebarWidth)
    }

    // MARK: Reading

    var allTabs: [Tab] { tabs + (peek.map { [$0] } ?? []) }
    func contains(_ tab: Tab) -> Bool { tabs.contains { $0 === tab } || peek === tab }
    func tab(_ id: UUID) -> Tab? { tabs.first { $0.id == id } }

    var space: Space? { Browser.shared.space(spaceID) }
    /// Tabs in this Space that are not pinned.
    var spaceTabs: [Tab] { tabs.filter { $0.spaceID == spaceID && $0.pinID == nil } }
    var currentTab: Tab? { selection[spaceID].flatMap(tab) }
    var visibleTabs: [Tab] {
        guard let current = currentTab else { return [] }
        guard let group = splits.first(where: { $0.contains(current.id) }) else { return [current] }
        return group.compactMap(tab)
    }
    /// What macOS calls this window in the Window menu, the Dock and Mission Control.
    var title: String {
        let page = library?.title ?? currentTab?.displayTitle ?? "New Tab"
        return isPrivate ? "\(page) (Private)" : page
    }
    var isSidebarShown: Bool { Browser.shared.settings.layout == .sidebar && (isSidebarVisible || isSidebarPeeking) }
    var tint: Color { isPrivate ? Palette.indigo : (space?.tint.color ?? Palette.blue) }

    /// Tabs in the order the sidebar shows them, for keyboard stepping.
    private var orderedTabs: [Tab] {
        let pinned = Browser.shared.pins(in: spaceID).compactMap { pin in tabs.first { $0.pinID == pin.id } }
        let current = currentTab
        return pinned + spaceTabs.filter { $0 === current || group($0.groupID)?.isFolded != true }
    }

    // MARK: Opening

    @discardableResult
    func open(_ url: URL, in target: OpenTarget, after opener: Tab? = nil) -> Tab {
        if target == .current, let current = currentTab {
            // The list may be what the person is leaving.
            library = nil
            current.load(url)
            return current
        }
        let tab = Tab(url: url, spaceID: opener?.spaceID ?? spaceID, window: self)
        if target == .peek {
            show(peek: tab)
        } else {
            insert(tab, after: opener, target: target)
        }
        return tab
    }

    func insert(_ tab: Tab, after opener: Tab? = nil, target: OpenTarget = .newTab) {
        if let opener, let index = tabs.firstIndex(where: { $0 === opener }), opener.pinID == nil {
            // Links opened from one page line up after it in the order they were opened.
            var position = index + 1
            while position < tabs.count, tabs[position].openerID == opener.id { position += 1 }
            tabs.insert(tab, at: position)
            tab.openerID = opener.id
            tab.groupID = tab.groupID ?? opener.groupID
        } else if let opener {
            let position = tabs.firstIndex { $0.pinID == nil && $0.openerID != opener.id } ?? tabs.count
            tabs.insert(tab, at: position)
            tab.openerID = opener.id
        } else if Browser.shared.settings.newTabPosition == .afterCurrent, let current = currentTab, current.pinID == nil,
            let index = tabs.firstIndex(where: { $0 === current })
        {
            tabs.insert(tab, at: index + 1)
        } else {
            tabs.append(tab)
        }
        tidyGroups()
        Browser.shared.extensions.didOpen(tab: tab)
        switch target {
        case .background: tab.wake()
        case .split:
            if let current = currentTab { join(tab, with: current) }
            select(tab)
        default: select(tab)
        }
        Browser.shared.scheduleSave()
    }

    func open(_ pin: Pin) {
        if let tab = tabs.first(where: { $0.pinID == pin.id }) {
            // Choosing a pin that is already in front brings it back to its own page.
            if currentTab === tab, tab.url != pin.url { tab.load(pin.url) }
            select(tab)
            return
        }
        let tab = Tab(url: pin.url, spaceID: pin.spaceID, window: self)
        tab.pinID = pin.id
        tab.title = pin.title
        insert(tab)
    }

    // MARK: Selecting

    func select(_ tab: Tab) {
        let previous = currentTab
        dropCommandBar()
        if tab.spaceID != spaceID { spaceID = tab.spaceID }
        library = nil
        if previous !== tab {
            find = nil
            previous?.lastActive = .now
            previous?.vault.close()
        }
        selection[tab.spaceID] = tab.id
        recency.removeAll { $0 == tab.id }
        recency.append(tab.id)
        for visible in visibleTabs { visible.activate() }
        if previous !== tab { Browser.shared.extensions.didActivate(tab: tab, previous: previous) }
        Browser.shared.scheduleSave()
    }

    /// Opens whatever the person chose for new tabs.
    func newTab() {
        if Browser.shared.settings.newTab == .startPage {
            if let current = currentTab {
                current.lastActive = .now
                leftTab = current.id
                find = nil
            }
            withAnimation(Theme.quick) {
                library = nil
                selection[spaceID] = nil
            }
        }
        showCommandBar(.newTab)
    }

    func sleepOthers() {
        let visible = Set(visibleTabs.map(\.id))
        for tab in tabs where !visible.contains(tab.id) { Task { await tab.sleepIfSafe() } }
        show(Toast(symbol: "moon.fill", text: "Other tabs are asleep"))
    }

    func selectNeighbor(_ offset: Int) {
        if Browser.shared.settings.switchesTabsByRecency, offset > 0 {
            // The tab before the current one in time, so pressing again flips back.
            let recent = recency.reversed().compactMap(tab).filter { $0.spaceID == spaceID && $0 !== currentTab }
            if let tab = recent.first { return select(tab) }
        }
        let row = orderedTabs
        guard !row.isEmpty else { return }
        let index = currentTab.flatMap { current in row.firstIndex { $0 === current } } ?? 0
        select(row[(index + offset + row.count) % row.count])
    }

    func selectTab(at index: Int?) {
        let row = orderedTabs
        guard let tab = index.map({ row.indices.contains($0) ? row[$0] : nil }) ?? row.last else { return }
        select(tab)
    }

    func select(space id: UUID) {
        guard id != spaceID, Browser.shared.space(id) != nil, !isPrivate else { return }
        currentTab?.lastActive = .now
        dropCommandBar()
        find = nil
        library = nil
        spaceID = id
        for tab in visibleTabs { tab.activate() }
        Browser.shared.scheduleSave()
    }

    func selectSpace(at index: Int) {
        let spaces = Browser.shared.spaces
        if spaces.indices.contains(index) { withAnimation(Theme.spring) { select(space: spaces[index].id) } }
    }

    func stepSpace(_ offset: Int) {
        let spaces = Browser.shared.spaces
        guard let index = spaces.firstIndex(where: { $0.id == spaceID }), spaces.indices.contains(index + offset) else { return }
        withAnimation(Theme.spring) { select(space: spaces[index + offset].id) }
    }

    // MARK: Closing

    func closeCurrent() {
        if peek != nil {
            closePeek()
        } else if library != nil {
            library = nil
        } else if let current = currentTab {
            close(current)
        } else {
            controller?.window?.performClose(nil)
        }
    }

    /// A page with unsaved work asks first, and closes later if the person agrees.
    func close(_ tab: Tab, isAgreed: Bool = false) {
        guard isAgreed || tab.closesQuietly() else { return }
        guard let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        let wasCurrent = currentTab === tab
        let row = orderedTabs
        let position = row.firstIndex { $0 === tab } ?? 0
        let partner = splits.first { $0.contains(tab.id) }?.first { $0 != tab.id }
        if tab.url != nil, !isPrivate {
            closed.append(tab.snapshot)
            if closed.count > 50 { closed.removeFirst() }
        }
        remove(from: tab)
        tabs.remove(at: index)
        recency.removeAll { $0 == tab.id }
        Browser.shared.extensions.didClose(tab: tab, windowIsClosing: false)
        tab.tearDown()

        if selection[tab.spaceID] == tab.id {
            selection[tab.spaceID] = nil
            let remaining = row.filter { $0 !== tab }
            // Prefer the split partner, then the page that opened this one, then the nearest tab.
            let next = partner.flatMap(self.tab) ?? tab.openerID.flatMap(self.tab)
                ?? (remaining.isEmpty ? nil : remaining[min(position, remaining.count - 1)])
            if wasCurrent, let next { select(next) } else if let next { selection[tab.spaceID] = next.id }
            if tabs.isEmpty, Browser.shared.settings.closesWindowWithLastTab { controller?.window?.performClose(nil) }
        }
        tidyGroups()
        Browser.shared.scheduleSave()
    }

    func closeOthers() {
        let keep = Set(visibleTabs.map(\.id))
        for tab in spaceTabs where !keep.contains(tab.id) { close(tab) }
    }

    var canReopenTab: Bool { !closed.isEmpty }

    /// Brings back the last closed tab, or the last closed window once there are none left.
    func reopenTab() {
        guard var snapshot = closed.popLast() else {
            if Browser.shared.canReopenWindow { Browser.shared.reopenWindow() }
            return
        }
        if Browser.shared.space(snapshot.spaceID) == nil { snapshot.spaceID = spaceID }
        if let pin = snapshot.pinID, tabs.contains(where: { $0.pinID == pin }) || !Browser.shared.pins.contains(where: { $0.id == pin }) {
            snapshot.pinID = nil
        }
        snapshot.id = UUID()
        if group(snapshot.groupID)?.spaceID != snapshot.spaceID { snapshot.groupID = nil }
        insert(Tab(snapshot: snapshot, window: self))
    }

    func duplicateCurrent() {
        guard let current = currentTab else { return }
        var snapshot = current.snapshot
        snapshot.id = UUID()
        snapshot.pinID = nil
        insert(Tab(snapshot: snapshot, window: self), after: current)
    }

    /// The window is going away. Lets go of every page.
    func close() {
        for tab in allTabs {
            Browser.shared.extensions.didClose(tab: tab, windowIsClosing: true)
            tab.tearDown()
        }
        tabs = []
        peek = nil
        toastTask?.cancel()
    }

    // MARK: Arranging

    func move(_ id: UUID, before target: UUID) {
        guard id != target, let from = tabs.firstIndex(where: { $0.id == id }),
            let goal = tabs.firstIndex(where: { $0.id == target })
        else { return }
        // Removing a tab above the target shifts the target up by one, so the same index works both ways.
        let tab = tabs.remove(at: from)
        tabs.insert(tab, at: goal)
        tab.openerID = nil
        if tab.pinID != nil { unpin(tab) }
        // Dropped among the tabs of a group, it belongs to them. Dropped anywhere else, it leaves its own.
        tab.groupID = self.tab(target)?.groupID
        tidyGroups()
        Browser.shared.scheduleSave()
    }

    func move(_ tab: Tab, to space: Space) {
        guard tab.spaceID != space.id else { return }
        let wasCurrent = currentTab === tab
        remove(from: tab)
        if wasCurrent {
            let row = spaceTabs.filter { $0 !== tab }
            selection[spaceID] = row.last?.id
        }
        tab.pinID = nil
        tab.groupID = nil
        tab.move(to: space)
        tidyGroups()
        if wasCurrent { select(space: space.id) }
        selection[space.id] = tab.id
        for visible in visibleTabs { visible.activate() }
        Browser.shared.scheduleSave()
    }

    func togglePin() { if let tab = currentTab { tab.pinID == nil ? pin(tab) : unpin(tab) } }

    func pin(_ tab: Tab) {
        guard let url = tab.url, tab.pinID == nil, !isPrivate else { return }
        withAnimation(Theme.spring) {
            tab.pinID = Browser.shared.pin(url: url, title: tab.displayTitle, in: tab.spaceID).id
            tab.groupID = nil
            tidyGroups()
        }
        show(Toast(symbol: "pin.fill", text: "Pinned to \(space?.name ?? "this Space")"))
    }

    func unpin(_ tab: Tab) {
        guard let pin = tab.pinID else { return }
        withAnimation(Theme.spring) {
            tab.pinID = nil
            Browser.shared.unpin(pin)
        }
    }

    func pinsChanged(_ pins: [Pin]) {
        let known = Set(pins.map(\.id))
        for tab in tabs { if let pin = tab.pinID, !known.contains(pin) { tab.pinID = nil } }
    }

    func spacesChanged(_ spaces: [Space]) {
        // Private windows stand apart from Spaces.
        guard !isPrivate else { return }
        let known = Set(spaces.map(\.id))
        for tab in tabs where !known.contains(tab.spaceID) {
            remove(from: tab)
            Browser.shared.extensions.didClose(tab: tab, windowIsClosing: false)
            tab.tearDown()
        }
        tabs.removeAll { !known.contains($0.spaceID) }
        selection = selection.filter { known.contains($0.key) }
        tidyGroups()
        if !known.contains(spaceID), let first = spaces.first {
            spaceID = first.id
            for tab in visibleTabs { tab.activate() }
        }
    }

    // MARK: Groups

    func group(_ id: UUID?) -> TabGroup? { id.flatMap { id in groups.first { $0.id == id } } }
    func tabs(in group: TabGroup) -> [Tab] { tabs.filter { $0.groupID == group.id } }
    /// The groups of this Space, in the order of their tabs.
    var spaceGroups: [TabGroup] {
        var seen: Set<UUID> = []
        return spaceTabs.compactMap { tab in tab.groupID.flatMap { seen.insert($0).inserted ? group($0) : nil } }
    }

    /// Keeps the tabs of each group together, and lets go of groups without tabs.
    private func tidyGroups() {
        guard !groups.isEmpty || tabs.contains(where: { $0.groupID != nil }) else { return }
        let places = Dictionary(groups.map { ($0.id, $0.spaceID) }) { first, _ in first }
        for tab in tabs { if let id = tab.groupID, tab.pinID != nil || places[id] != tab.spaceID { tab.groupID = nil } }
        let used = Set(tabs.compactMap(\.groupID))
        if groups.contains(where: { !used.contains($0.id) }) { groups.removeAll { !used.contains($0.id) } }
        let gathered = TabGroup.gathered(tabs, group: \.groupID)
        if gathered.map(\.id) != tabs.map(\.id) { tabs = gathered }
    }

    /// Makes a group out of tabs of one Space. Returns nil if there is nothing to group.
    @discardableResult
    func makeGroup(_ members: [Tab], name: String = "", tint: Space.Tint? = nil) -> TabGroup? {
        let members = members.filter { $0.pinID == nil }
        guard let space = members.first?.spaceID else { return nil }
        let group = TabGroup(spaceID: space, name: name, tint: tint ?? TabGroup.freshTint(among: groups.filter { $0.spaceID == space }))
        groups.append(group)
        add(members.filter { $0.spaceID == space }, to: group)
        return group
    }

    func add(_ members: [Tab], to group: TabGroup) {
        for tab in members where tab.spaceID == group.spaceID && tab.pinID == nil { tab.groupID = group.id }
        tidyGroups()
        Browser.shared.scheduleSave()
    }

    func ungroup(_ members: [Tab]) {
        for tab in members {
            guard let group = group(tab.groupID) else { continue }
            tab.groupID = nil
            // It goes right behind the others, instead of staying between them.
            if let last = tabs.lastIndex(where: { $0.groupID == group.id }), let from = tabs.firstIndex(where: { $0 === tab }), from < last {
                tabs.remove(at: from)
                tabs.insert(tab, at: last)
            }
        }
        tidyGroups()
        Browser.shared.scheduleSave()
    }

    func update(_ group: TabGroup) {
        guard let index = groups.firstIndex(where: { $0.id == group.id }) else { return }
        groups[index] = group
        Browser.shared.scheduleSave()
    }

    func fold(_ group: TabGroup) {
        var copy = group
        copy.isFolded.toggle()
        withAnimation(Theme.spring) { update(copy) }
    }

    /// Opens a little field for the name, for groups made by hand.
    var namingGroup: UUID?

    func groupByHand(_ members: [Tab]) {
        withAnimation(Theme.spring) { namingGroup = makeGroup(members)?.id }
    }

    /// Puts the tabs of a Space in an order. Tabs that aren't in the list go to the end.
    func order(_ ids: [UUID], in space: UUID) {
        let own = TabGroup.ordered(tabs.filter { $0.spaceID == space && $0.pinID == nil }, by: ids, id: \.id)
        tabs = tabs.filter { $0.spaceID != space || $0.pinID != nil } + own
        for tab in own { tab.openerID = nil }
        tidyGroups()
        Browser.shared.scheduleSave()
    }

    // MARK: Taking things back

    /// Where every tab is, to go back to after the assistant changed it.
    struct Arrangement {
        fileprivate var order: [UUID]
        fileprivate var spaces: [UUID: UUID]
        fileprivate var members: [UUID: UUID]
        fileprivate var groups: [TabGroup]
        fileprivate var splits: [[UUID]]
    }

    var arrangement: Arrangement {
        Arrangement(
            order: tabs.map(\.id), spaces: Dictionary(tabs.map { ($0.id, $0.spaceID) }) { first, _ in first },
            members: Dictionary(tabs.compactMap { tab in tab.groupID.map { (tab.id, $0) } }) { first, _ in first }, groups: groups, splits: splits)
    }

    /// Tabs that were opened later stay where they are, at the end.
    func restore(_ old: Arrangement) {
        let current = currentTab
        for tab in tabs {
            guard let id = old.spaces[tab.id], id != tab.spaceID, let space = Browser.shared.space(id) else { continue }
            remove(from: tab)
            tab.move(to: space)
        }
        let newer = groups.filter { group in !old.groups.contains { $0.id == group.id } }
        groups = old.groups.filter { Browser.shared.space($0.spaceID) != nil || isPrivate } + newer
        for tab in tabs where old.spaces[tab.id] != nil { tab.groupID = old.members[tab.id] }
        tabs = TabGroup.ordered(tabs, by: old.order, id: \.id)
        let ids = Set(tabs.map(\.id))
        splits = old.splits.map { $0.filter(ids.contains) }.filter { $0.count > 1 }
        tidyGroups()
        selection = selection.filter { space, id in tab(id)?.spaceID == space }
        if let current, contains(current) { select(current) } else if currentTab == nil, let last = spaceTabs.last { select(last) }
        Browser.shared.scheduleSave()
    }

    /// Brings closed tabs back as they were, without showing them.
    func bringBack(_ snapshots: [TabSnapshot]) {
        for var snapshot in snapshots where tab(snapshot.id) == nil {
            if Browser.shared.space(snapshot.spaceID) == nil { snapshot.spaceID = spaceID }
            if let pin = snapshot.pinID, tabs.contains(where: { $0.pinID == pin }) || !Browser.shared.pins.contains(where: { $0.id == pin }) { snapshot.pinID = nil }
            closed.removeAll { $0.id == snapshot.id }
            let tab = Tab(snapshot: snapshot, window: self)
            tabs.append(tab)
            Browser.shared.extensions.didOpen(tab: tab)
        }
        tidyGroups()
        if currentTab == nil, let last = spaceTabs.last { select(last) }
        Browser.shared.scheduleSave()
    }

    // MARK: Splits

    var canSplit: Bool { visibleTabs.count == 1 && spaceTabs.count > 1 }

    func splitWithNeighbor() {
        guard let current = currentTab, visibleTabs.count == 1 else { return }
        let inUse = Set(splits.flatMap(\.self))
        let recent = recency.reversed().compactMap(tab)
        guard let partner = (recent + spaceTabs).first(where: { $0 !== current && $0.spaceID == spaceID && !inUse.contains($0.id) })
        else { return }
        withAnimation(Theme.spring) { join(partner, with: current) }
        partner.activate()
    }

    func join(_ tab: Tab, with other: Tab) {
        guard tab !== other else { return }
        remove(from: tab)
        if let index = splits.firstIndex(where: { $0.contains(other.id) }) {
            guard splits[index].count < 3 else { return }
            splits[index].append(tab.id)
        } else {
            splits.append([other.id, tab.id])
        }
        Browser.shared.scheduleSave()
    }

    func separateSplit() {
        guard let current = currentTab else { return }
        withAnimation(Theme.spring) { splits.removeAll { $0.contains(current.id) } }
        Browser.shared.scheduleSave()
    }

    private func remove(from tab: Tab) {
        for index in splits.indices { splits[index].removeAll { $0 == tab.id } }
        splits.removeAll { $0.count < 2 }
    }

    // MARK: Panels

    func showCommandBar(_ mode: CommandBarMode) {
        if peek != nil { closePeek() }
        let isEditing = mode == .edit && currentTab != nil
        let place: CommandBarModel.Place = mode == .newTab && currentTab == nil && library == nil ? .start : .address
        guard commandBar?.place != place || commandBar?.opensNewTab == isEditing else { return }
        commandBar?.cancel()
        withAnimation(Theme.quick) {
            openPanel = nil
            // The field has to be on screen to type in it.
            commandBar = CommandBarModel(window: self, place: place, opensNewTab: !isEditing)
        }
        controller?.showWindow(nil)
    }

    /// Stops typing. Giving up a new tab goes back to the tab before it.
    func hideCommandBar(goesBack: Bool = false) {
        guard let bar = commandBar else { return }
        dropCommandBar()
        if goesBack, bar.place == .start, currentTab == nil, let former = leftTab.flatMap({ self.tab($0) }), former.spaceID == spaceID { select(former) }
        leftTab = nil
        focusPage()
    }

    private func dropCommandBar() {
        guard commandBar != nil else { return }
        commandBar?.cancel()
        withAnimation(Theme.quick) {
            commandBar = nil
            if isSidebarPeeking { isSidebarPeeking = false }
        }
    }

    func toggleSidebar() {
        if Browser.shared.settings.layout == .top { return Browser.shared.settings.layout = .sidebar }
        withAnimation(Theme.spring) {
            isSidebarVisible.toggle()
            isSidebarPeeking = false
        }
    }

    func toggleLibrary(_ section: LibrarySection) {
        withAnimation(Theme.quick) { library = library == section ? nil : section }
    }

    // MARK: Downloads

    enum DownloadsOpening { case byItself, byHand }

    /// A download started. The panel opens so that it is clear, unless the person is looking at the full list.
    func showDownloads() {
        guard library != .downloads, downloadsPanel == nil else { return }
        withAnimation(Theme.spring) { downloadsPanel = .byItself }
    }

    func toggleDownloads() { withAnimation(Theme.quick) { downloadsPanel = downloadsPanel == nil ? .byHand : nil } }
    func hideDownloads() { withAnimation(Theme.quick) { downloadsPanel = nil } }

    func toggleAssistant() {
        // It never works out of sight.
        if isAssistantVisible { assistant.stop() }
        withAnimation(Theme.spring) { isAssistantVisible.toggle() }
    }

    func show(peek tab: Tab) {
        peek?.tearDown()
        withAnimation(Theme.spring) { peek = tab }
        tab.activate()
    }

    func closePeek() {
        let tab = peek
        withAnimation(Theme.quick) { peek = nil }
        tab?.tearDown()
        focusPage()
    }

    /// Turns the peeked page into a normal tab without reloading it.
    func keepPeek(split: Bool = false) {
        guard let tab = peek else { return }
        withAnimation(Theme.spring) { peek = nil }
        insert(tab, after: currentTab, target: split ? .split : .newTab)
    }

    func showFind() {
        guard currentTab != nil else { return }
        withAnimation(Theme.quick) { find = find ?? FindState() }
    }

    func hideFind() {
        withAnimation(Theme.quick) { find = nil }
        currentTab?.clearFind()
        focusPage()
    }

    func findNext(backwards: Bool = false) {
        guard let text = find?.text, let tab = currentTab else { return }
        guard !text.isEmpty else {
            find = FindState()
            return
        }
        Task {
            let found = await tab.find(text, backwards: backwards), count = await tab.countMatches(text)
            guard find?.text == text else { return }
            find = FindState(text: text, found: found, place: count.0, total: count.1)
        }
    }

    /// Escape closes one thing at a time, from the top down.
    func dismissTopmost() -> Bool {
        let vault = (peek ?? currentTab)?.vault
        if commandBar != nil { hideCommandBar(goesBack: true) }
        else if vault?.passkey != nil { vault?.dismissPasskey() }
        else if vault?.menu != nil { vault?.closeMenu() }
        else if peek != nil { closePeek() }
        else if currentTab?.capturing != nil { currentTab?.stopCapturing() }
        else if find != nil { hideFind() }
        else if downloadsPanel != nil { hideDownloads() }
        else if library != nil { withAnimation(Theme.quick) { library = nil } }
        else if currentTab?.reader != nil { currentTab?.toggleReader() }
        else if isAssistantVisible { toggleAssistant() }
        else { return false }
        return true
    }

    func focusPage() {
        guard let view = (peek ?? currentTab)?.webView, view.window != nil else { return }
        controller?.window?.makeFirstResponder(view)
    }

    // MARK: Page actions

    /// Adds the extension that a page of a store shows, and keeps the store's own button up to date.
    func addFromStore(_ item: StoreItem) {
        let tab = currentTab
        Task {
            tab?.showStore("adding", for: item)
            do {
                try await Browser.shared.extensions.installFromStore(item)
                if let new = Browser.shared.extensions.installed(from: item) {
                    show(Toast(symbol: "puzzlepiece.extension.fill", text: "\(new.name) added"))
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "This extension couldn't be added."
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
            tab?.showStore(Browser.shared.extensions.installed(from: item) == nil ? "add" : "added", for: item)
        }
    }

    func copyLink() {
        guard let url = currentTab?.url else { return }
        let clean = Browser.shared.settings.cleansLinks ? URLCleaner.clean(url) : url
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([clean as NSURL])
        NSPasteboard.general.setString(clean.absoluteString, forType: .string)
        show(Toast(symbol: "link", text: clean == url ? "Link copied" : "Link copied without trackers"))
    }

    func toggleBookmark() {
        guard let tab = currentTab, let url = tab.url else { return }
        let added = Browser.shared.toggleBookmark(url: url, title: tab.displayTitle)
        show(Toast(symbol: added ? "bookmark.fill" : "bookmark", text: added ? "Bookmarked" : "Bookmark removed"))
    }

    func share() {
        guard let url = currentTab?.url, let view = controller?.window?.contentView else { return }
        let picker = NSSharingServicePicker(items: [URLCleaner.clean(url)])
        let x = isSidebarShown ? sidebarWidth / 2 : view.bounds.midX
        picker.show(relativeTo: NSRect(x: x, y: view.isFlipped ? 70 : view.bounds.maxY - 70, width: 1, height: 1), of: view, preferredEdge: .maxX)
    }

    @ObservationIgnored private var toastTask: Task<Void, Never>?

    func show(_ new: Toast) {
        toastTask?.cancel()
        withAnimation(Theme.spring) { toast = new }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.quick) { self?.toast = nil }
        }
    }
}

import PontilCore
import SwiftUI
import UniformTypeIdentifiers

struct Sidebar: View {
    @Bindable var window: WindowModel

    var body: some View {
        VStack(spacing: Theme.margin) {
            HStack(spacing: 0) {
                Spacer()
                // While the sidebar only peeks out, the same button makes it stay.
                let isDocked = window.isSidebarVisible
                Button(isDocked ? "Hide Sidebar" : "Keep Sidebar", systemImage: "sidebar.left") { window.toggleSidebar() }
                    .help(Command.toggleSidebar.hint(isDocked ? "Hide the sidebar" : "Keep the sidebar open"))
                NavigationButtons(window: window)
            }
            .buttonStyle(QuietButtonStyle()).padding(.trailing, 4).frame(height: Theme.control)

            AddressField(window: window)
            ExtensionBar(window: window)
            if !window.isPrivate { PinGrid(window: window) }
            VStack(spacing: 4) {
                SpaceTitle(window: window)
                TabList(window: window)
            }
            if let offer = Updater.shared.offer, !window.isPrivate {
                Button(offer) { Updater.shared.act() }.buttonStyle(.wideMain)
            }
            SidebarFooter(window: window)
        }
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
        .overlay(alignment: .trailing) { ResizeHandle(width: $window.sidebarWidth) }
        .accessibilityElement(children: .contain).accessibilityLabel("Sidebar")
    }
}

/// Back, forward and reload.
struct NavigationButtons: View {
    let window: WindowModel

    var body: some View {
        let tab = window.currentTab
        Button("Back", systemImage: "chevron.left") { tab?.goBack() }.disabled(tab?.canGoBack != true).help(Command.back.hint("Back"))
        Button("Forward", systemImage: "chevron.right") { tab?.goForward() }.disabled(tab?.canGoForward != true).help(Command.forward.hint("Forward"))
        if let tab, tab.showsLoading {
            Button("Stop", systemImage: "xmark") { tab.stop() }.help(Command.stop.hint("Stop"))
        } else {
            Button("Reload", systemImage: "arrow.clockwise") { tab?.reload() }.disabled(tab?.url == nil).help(Command.reload.hint("Reload"))
        }
    }
}

private struct ResizeHandle: View {
    @Binding var width: CGFloat
    @State private var start: CGFloat?

    var body: some View {
        Color.clear.frame(width: 8).contentShape(.rect).offset(x: 4)
            .pointerStyle(.columnResize)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { drag in
                        let origin = start ?? width
                        start = origin
                        width = min(max(origin + drag.translation.width, 200), 380)
                    }
                    .onEnded { _ in
                        start = nil
                        Browser.shared.scheduleSave()
                    })
            .accessibilityHidden(true)
    }
}

/// The current address. Click to type right in it, or point at it for the page's controls.
struct AddressField: View {
    let window: WindowModel
    @State private var isHovered = false

    var body: some View {
        let tab = window.currentTab
        let typing = window.commandBar.flatMap { $0.place == .address ? $0 : nil }
        HStack(spacing: 0) {
            if let typing {
                HStack(spacing: Theme.inset) {
                    Image(systemName: "magnifyingglass").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
                    AddressEditor(model: typing)
                }
                .padding(.horizontal, Theme.inset)
            } else {
                address(tab)
                HStack(spacing: 0) {
                    if let tab, tab.url != nil { controls(tab) }
                    if !window.isPrivate, !Browser.shared.settings.hiddenButtons.contains(ToolButtons.Item.extensions.rawValue) {
                        Button("Extensions", systemImage: "puzzlepiece.extension") { window.openPanel = .extensions }.help("Extensions")
                            .background(AnchorReader { window.extensionAnchor = $0 })
                            .popover(isPresented: shows(.extensions), arrowEdge: .bottom) { ExtensionPanel(window: window).popoverBody() }
                    }
                }
                .buttonStyle(QuietButtonStyle(size: 24)).padding(.trailing, 4)
            }
        }
        .frame(height: Theme.control).rowBackground(isChosen: true)
        .overlay(alignment: .bottom) {
            if let tab, tab.showsLoading, typing == nil { LoadingLine(progress: tab.progress).padding(.horizontal, Theme.inset) }
        }
        .clipShape(.rect(cornerRadius: Theme.controlRadius))
        .typingRing(isActive: typing != nil, radius: Theme.controlRadius)
        .onPointer { isHovered = $0 }
    }

    private func address(_ tab: Tab?) -> some View {
        Button { window.showCommandBar(.edit) } label: {
            HStack(spacing: Theme.inset) {
                if let tab, tab.url != nil {
                    // Almost every page is encrypted. Only what is different gets an icon, and the address gets the room.
                    if let sign = sign(for: tab) {
                        Image(systemName: sign.symbol).font(Theme.symbol).frame(width: Theme.icon)
                            .foregroundStyle(tab.isExposed ? AnyShapeStyle(Palette.orange) : AnyShapeStyle(.secondary)).help(sign.meaning)
                    }
                    Text(Browser.shared.settings.showsFullAddress ? tab.url?.absoluteString ?? "" : tab.host).lineLimit(1)
                        .truncationMode(Browser.shared.settings.showsFullAddress ? .tail : .head)
                } else {
                    Image(systemName: "magnifyingglass").font(Theme.symbol).foregroundStyle(.secondary).frame(width: Theme.icon)
                    Text("Search or address").foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, Theme.inset).frame(maxHeight: .infinity).contentShape(.rect)
        }
        .buttonStyle(.plain).help(tab?.url?.absoluteString ?? Command.openAddress.hint("Search or enter an address"))
        .accessibilityLabel(tab?.url == nil ? "Search or enter an address" : "Address: \(tab?.host ?? "")")
    }

    private func controls(_ tab: Tab) -> some View {
        HStack(spacing: 0) {
            // This one waits for the pointer, and for room. It is also in the panel next to it.
            if isHovered, tab.isReadable, tab.reader == nil, !window.isSidebarShown || window.sidebarWidth >= 260 {
                Button("Reader", systemImage: "text.page") { tab.toggleReader() }.help(Command.reader.hint("Show in Reader"))
            }
            Button("Page Settings", systemImage: "slider.horizontal.3") { window.openPanel = .controls }
                .help("This page: zoom, sharing and more")
                .popover(isPresented: shows(.controls), arrowEdge: .bottom) { PageControls(window: window, tab: tab).popoverBody() }
            if tab.url?.isWeb == true {
                let isBlocking = tab.isBlocking(on: tab.url)
                Button("Ad Blocking", systemImage: isBlocking ? "shield" : "shield.slash") { window.openPanel = .shield }
                    .help(isBlocking ? "\(tab.blockedCount) blocked on this page" : "Ads and trackers are allowed here")
                    .popover(isPresented: shows(.shield), arrowEdge: .bottom) { ShieldPanel(window: window, tab: tab).popoverBody() }
            }
        }
    }

    private func shows(_ panel: WindowModel.Panel) -> Binding<Bool> {
        Binding(get: { window.openPanel == panel }, set: { if !$0, window.openPanel == panel { window.openPanel = nil } })
    }

    private func sign(for tab: Tab) -> (symbol: String, meaning: String)? {
        guard let url = tab.url else { return nil }
        if url.isFileURL { return ("doc", "A file on this Mac") }
        if !url.isWeb { return ("puzzlepiece.extension", "A page of an extension") }
        if tab.failure != nil { return ("exclamationmark.circle", "This page didn't load") }
        if tab.isExposed { return ("lock.open", "Not encrypted. Don't enter passwords here.") }
        return tab.isLocal ? ("desktopcomputer", "On this Mac or your network") : nil
    }
}

extension View {
    /// Marks the field that is being typed into and tells the list where to hang.
    func typingRing(isActive: Bool, radius: CGFloat) -> some View {
        overlay { if isActive { RoundedRectangle(cornerRadius: radius).strokeBorder(.tint, lineWidth: 1.5).allowsHitTesting(false) } }
            .anchorPreference(key: FieldPlace.self, value: .bounds) { isActive ? $0 : nil }
    }
}

/// Load progress as a thin line.
struct LoadingLine: View {
    let progress: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.tint).frame(width: max(8, proxy.size.width * progress))
                .animation(.smooth(duration: 0.25), value: progress)
        }
        .frame(height: 2).accessibilityLabel("Loading").accessibilityValue("\(Int(progress * 100)) percent")
    }
}

private struct PinGrid: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser
    @State private var isTargeted = false

    var body: some View {
        let pins = browser.pins(in: window.spaceID)
        if !pins.isEmpty {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: Theme.margin)], spacing: Theme.margin) {
                ForEach(pins) { pin in PinTile(window: window, pin: pin) }
            }
            .onDrop(of: [.pontilTab], isTargeted: $isTargeted) { providers in
                guard let id = window.draggedTab, let tab = window.tab(id) else { return false }
                window.pin(tab)
                window.draggedTab = nil
                return !providers.isEmpty
            }
            .background(isTargeted ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: Theme.controlRadius))
        }
    }
}

private struct PinTile: View {
    let window: WindowModel
    let pin: Pin
    @Environment(Browser.self) private var browser
    @State private var isHovered = false

    var body: some View {
        let tab = window.tabs.first { $0.pinID == pin.id }
        let isCurrent = tab != nil && tab === window.currentTab
        Button { window.open(pin) } label: {
            Group {
                if let icon = tab?.icon { SiteIcon(image: icon, title: pin.title, size: 20) } else { AddressIcon(url: pin.url, title: pin.title, size: 20) }
            }
            .frame(maxWidth: .infinity).frame(height: 40)
            .rowBackground(isChosen: isCurrent, isHovered: isHovered, rest: Theme.rest)
            .overlay(alignment: .bottom) {
                if tab?.isAsleep == false { Circle().fill(.tint).frame(width: 4, height: 4).padding(.bottom, 3) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onPointer { isHovered = $0 }
        .help(pin.title).accessibilityLabel(pin.title).accessibilityAddTraits(isCurrent ? .isSelected : [])
        .onDrag {
            window.draggedPin = pin.id
            return NSItemProvider(object: pin.url as NSURL)
        }
        .onDrop(of: [.url], delegate: PinDrop(window: window, target: pin.id))
        .contextMenu {
            Button("Open in New Tab") { window.open(pin.url, in: .newTab) }
            if let tab, tab.url != pin.url {
                Button("Go Back to Pinned Page") { tab.load(pin.url) }
            }
            if let tab { Button("Close Page") { window.close(tab) } }
            Divider()
            Button("Unpin") { withAnimation(Theme.spring) { browser.unpin(pin.id) } }
        }
    }

    private struct PinDrop: DropDelegate {
        let window: WindowModel
        let target: UUID
        func validateDrop(info: DropInfo) -> Bool { window.draggedPin != nil }
        func dropEntered(info: DropInfo) {
            if let id = window.draggedPin, id != target { withAnimation(Theme.spring) { Browser.shared.movePin(id, before: target) } }
        }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
        func performDrop(info: DropInfo) -> Bool {
            window.draggedPin = nil
            return true
        }
    }
}

/// Says which Space the tabs below belong to.
private struct SpaceTitle: View {
    let window: WindowModel

    var body: some View {
        HStack(spacing: Theme.inset) {
            Image(systemName: window.isPrivate ? "eyeglasses" : window.space?.symbol ?? "house").font(Theme.symbol).foregroundStyle(.tint).frame(width: Theme.icon)
            Text(window.isPrivate ? "Private" : window.space?.name ?? "").font(Theme.label).foregroundStyle(.secondary).lineLimit(1)
            Spacer(minLength: 0)
            if !window.isPrivate, let space = window.space {
                Menu { SpaceItems(window: window, space: space) } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.button).buttonStyle(QuietButtonStyle(size: 24)).menuIndicator(.hidden).fixedSize()
                    .help("Edit, add or delete a Space").accessibilityLabel("Space options")
            }
        }
        .padding(.leading, Theme.inset).padding(.trailing, 6).frame(height: 24)
    }
}

private struct TabList: View {
    let window: WindowModel

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(rows) { row in
                        if let header = row.header {
                            GroupHeader(window: window, group: header)
                        } else {
                            Group { if row.tabs.count == 1 { TabRow(window: window, tab: row.tabs[0]) } else { SplitRow(window: window, tabs: row.tabs) } }
                                .padding(.leading, row.group == nil ? 0 : 14)
                                // A thin line in the group's color holds its tabs together.
                                .overlay(alignment: .leading) {
                                    if let group = row.group { Capsule().fill(group.tint.color.opacity(0.55)).frame(width: 2).padding(.vertical, 2).padding(.leading, 6) }
                                }
                        }
                    }
                    Button { window.newTab() } label: {
                        HStack(spacing: Theme.inset) {
                            Image(systemName: "plus").font(Theme.symbol).frame(width: Theme.icon)
                            Text("New Tab")
                            Spacer()
                        }
                        .foregroundStyle(.secondary).padding(.horizontal, Theme.inset).frame(height: Theme.rowHeight)
                    }
                    .buttonStyle(RowButtonStyle(isChosen: window.currentTab == nil)).help(Command.newTab.hint("New tab"))
                }
                .padding(.bottom, 8)
                .id(window.spaceID).transition(.opacity)
            }
            .scrollIndicators(.never).scrollEdgeEffectStyle(.soft, for: .vertical)
            .onChange(of: window.currentTab?.id) { _, id in
                if let id { withAnimation(Theme.quick) { scroller.scrollTo(id) } }
            }
        }
    }

    /// One line of the list: the name of a group, a tab, or tabs that are shown side by side.
    private struct Row: Identifiable {
        let id: UUID
        var header: TabGroup?
        var group: TabGroup?
        var tabs: [Tab] = []
    }

    /// Tabs in a split share one row, placed where the first of them is.
    private var rows: [Row] {
        var used: Set<UUID> = [], result: [Row] = [], last: UUID?
        let tabs = window.spaceTabs, current = window.currentTab
        for tab in tabs where !used.contains(tab.id) {
            let group = window.group(tab.groupID)
            if let group, group.id != last { result.append(Row(id: group.id, header: group)) }
            last = group?.id
            // Of a folded group, only the page that is open stays in the list.
            if group?.isFolded == true, tab !== current { continue }
            let split = window.splits.first { $0.contains(tab.id) }?.compactMap { id in tabs.first { $0.id == id } } ?? []
            let members = split.isEmpty ? [tab] : split
            used.formUnion(members.map(\.id))
            result.append(Row(id: members[0].id, group: group, tabs: members))
        }
        return result
    }
}

struct TabRow: View {
    let window: WindowModel
    let tab: Tab
    @State private var isHovered = false

    var body: some View {
        let isCurrent = tab === window.currentTab
        HStack(spacing: Theme.inset) {
            ZStack {
                if tab.showsLoading, tab.icon == nil { ProgressView().controlSize(.small).scaleEffect(0.7) } else { SiteIcon(image: tab.icon, title: tab.host) }
            }
            .frame(width: 16, height: 16).opacity(tab.isAsleep ? 0.55 : 1)
            if tab.isCapturing { Image(systemName: "record.circle").foregroundStyle(Careful()).help("Using your camera or microphone") }
            if tab.isPlaying || tab.isMuted {
                Button(tab.isMuted ? "Unmute" : "Mute", systemImage: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") { tab.isMuted.toggle() }
                    .buttonStyle(QuietButtonStyle(size: 24)).padding(.horizontal, -4).help(tab.isMuted ? "Unmute" : "Mute")
            }
            Text(tab.displayTitle).fontWeight(isCurrent ? .medium : .regular).lineLimit(1).truncationMode(.tail).foregroundStyle(tab.isAsleep ? .secondary : .primary)
            Spacer(minLength: 0)
            if isHovered || isCurrent || Browser.shared.settings.alwaysShowsCloseButtons {
                Button("Close Tab", systemImage: "xmark") { withAnimation(Theme.quick) { window.close(tab) } }
                    .buttonStyle(QuietButtonStyle(size: 24)).help(Command.closeTab.hint("Close tab"))
            }
        }
        .padding(.leading, Theme.inset).padding(.trailing, 6).frame(height: Theme.rowHeight)
        .rowBackground(isChosen: isCurrent, isHovered: isHovered)
        .contentShape(.rect)
        .onTapGesture { window.select(tab) }
        .onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }
        .onPointer { isHovered = $0 }
        .tabDragging(tab, in: window)
        .contextMenu { TabMenu(window: window, tab: tab) }
        .help(tab.displayTitle)
        .accessibilityElement(children: .combine).accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { window.select(tab) }
        .accessibilityAction(named: "Close") { window.close(tab) }
        .id(tab.id)
    }
}

private struct SplitRow: View {
    let window: WindowModel
    let tabs: [Tab]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(tabs) { tab in
                let isCurrent = tab === window.currentTab
                HStack(spacing: 6) {
                    SiteIcon(image: tab.icon, title: tab.host)
                    Text(tab.displayTitle).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, Theme.inset).frame(height: Theme.rowHeight)
                .rowBackground(isChosen: isCurrent, rest: Theme.rest)
                .contentShape(.rect).onTapGesture { window.select(tab) }
                .onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }
                .contextMenu { TabMenu(window: window, tab: tab) }
                .help(tab.displayTitle).accessibilityLabel("\(tab.displayTitle), in split view")
                .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                .id(tab.id)
            }
        }
    }
}

struct TabMenu: View {
    let window: WindowModel
    let tab: Tab
    @Environment(Browser.self) private var browser

    var body: some View {
        Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }
        Button("Duplicate", systemImage: "plus.square.on.square") {
            window.select(tab)
            window.duplicateCurrent()
        }
        if !window.isPrivate {
            Button(tab.pinID == nil ? "Pin" : "Unpin", systemImage: "pin") { tab.pinID == nil ? window.pin(tab) : window.unpin(tab) }
        }
        TabGroupItems(window: window, tab: tab)
        if let current = window.currentTab, current !== tab, window.visibleTabs.count < 3 {
            Button("Open Beside Current Tab", systemImage: "rectangle.split.2x1") {
                withAnimation(Theme.spring) { window.join(tab, with: current) }
                tab.activate()
            }
        }
        if window.visibleTabs.contains(where: { $0 === tab }), window.visibleTabs.count > 1 {
            Button("End Split View", systemImage: "rectangle") { window.separateSplit() }
        }
        Button(tab.isMuted ? "Unmute" : "Mute", systemImage: tab.isMuted ? "speaker.wave.2" : "speaker.slash") { tab.isMuted.toggle() }
        if !window.isPrivate, browser.spaces.count > 1 {
            Menu("Move to Space") {
                ForEach(browser.spaces.filter { $0.id != tab.spaceID }) { space in
                    Button(space.name, systemImage: space.symbol) { window.move(tab, to: space) }
                }
            }
            if let site = tab.url, site.isWeb, LinkRule.normalized(site.displayHost) == site.displayHost {
                Picker("Open Links to \(site.displayHost) In", selection: browser.linkSpace(forSite: site.displayHost)) {
                    Text("The Space in Front").tag(Optional<UUID>.none)
                    ForEach(browser.spaces) { Label($0.name, systemImage: $0.symbol).tag(Optional($0.id)) }
                }
                .pickerStyle(.menu)
            }
        }
        if !tab.isAsleep, tab !== window.currentTab { Button("Put to Sleep", systemImage: "moon") { tab.sleep() } }
        Divider()
        Button("Close Tab", systemImage: "xmark") { withAnimation(Theme.quick) { window.close(tab) } }
    }
}

extension View {
    /// Lets a tab be dragged to a new place, or out of the window as a link.
    func tabDragging(_ tab: Tab, in window: WindowModel) -> some View {
        onDrag {
            window.draggedTab = tab.id
            let provider = tab.url.map { NSItemProvider(object: $0 as NSURL) } ?? NSItemProvider()
            provider.registerDataRepresentation(for: .pontilTab, visibility: .ownProcess) { done in
                done(Data(), nil)
                return nil
            }
            return provider
        }
        .onDrop(of: [.pontilTab], delegate: TabDrop(window: window, target: tab.id))
    }
}

private struct TabDrop: DropDelegate {
    let window: WindowModel
    let target: UUID
    func validateDrop(info: DropInfo) -> Bool { window.draggedTab != nil }
    func dropEntered(info: DropInfo) {
        if let id = window.draggedTab, id != target { withAnimation(Theme.spring) { window.move(id, before: target) } }
    }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
    func performDrop(info: DropInfo) -> Bool {
        window.draggedTab = nil
        return true
    }
}

/// The bottom of the sidebar: every Space, and below them the library, the assistant and the settings. Everything starts at
/// the left and keeps its place, however many Spaces there are.
private struct SidebarFooter: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !window.isPrivate {
                SpaceButtons(window: window, spaces: browser.spaces, current: window.spaceID)
                Rectangle().fill(.primary.opacity(Theme.line)).frame(height: 1).padding(.horizontal, 6)
            }
            let hidden = browser.settings.hiddenButtons, buttons = ToolButtons(window: window, isTagged: true)
            HStack(spacing: 0) {
                if !hidden.contains(ToolButtons.Item.library.rawValue) { buttons.button(.library) }
                if !hidden.contains(ToolButtons.Item.assistant.rawValue) { buttons.button(.assistant) }
                if !hidden.contains(ToolButtons.Item.settings.rawValue) { buttons.button(.settings) }
                // Last, so that the others stay where they are when a download starts.
                DownloadsButton(window: window, isTagged: true)
            }
            .frame(height: 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4).showsNameTags(window.editingSpace == nil)
    }
}

/// The icon of every Space. The one in front sits on a tile in its color.
private struct SpaceButtons: View {
    let window: WindowModel
    let spaces: [Space]
    // Handed in rather than read below. SwiftUI didn't notice when it changed right after a Space was added.
    let current: UUID

    private static let most = 4
    private var columns: Int { max(1, Int((window.sidebarWidth - 8) / Rows.cell)) }

    var body: some View {
        let rows = (spaces.count + 1 + columns - 1) / columns
        if rows > Self.most {
            ScrollViewReader { scroller in
                ScrollView { icons }.scrollIndicators(.automatic).frame(height: Rows.cell * CGFloat(Self.most))
                    .onChange(of: current, initial: true) { _, id in scroller.scrollTo(id) }
            }
        } else {
            icons
        }
    }

    private var icons: some View {
        Rows {
            ForEach(spaces) { space in SpaceButton(window: window, space: space, isCurrent: space.id == current) }
            Button("New Space", systemImage: "plus") { window.editingSpace = .init(space: nil) }.buttonStyle(QuietButtonStyle()).nameTag("New Space")
        }
    }
}

private struct SpaceButton: View {
    let window: WindowModel
    let space: Space
    let isCurrent: Bool

    var body: some View {
        Button { withAnimation(Theme.spring) { window.select(space: space.id) } } label: {
            if isCurrent { ColorTile(symbol: space.symbol, color: space.tint.color) } else { Image(systemName: space.symbol) }
        }
        .buttonStyle(QuietButtonStyle()).nameTag(space.name)
        .accessibilityLabel(space.name).accessibilityAddTraits(isCurrent ? .isSelected : [])
        .contextMenu { SpaceItems(window: window, space: space) }
    }
}

/// Buttons side by side, from the left, in as many rows as they need.
nonisolated private struct Rows: Layout {
    static let cell: CGFloat = 28

    private func columns(in width: CGFloat?) -> Int {
        guard let width, width.isFinite else { return 6 }
        return max(1, Int(width / Self.cell))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let columns = columns(in: proposal.width), rows = (subviews.count + columns - 1) / columns
        return CGSize(width: CGFloat(min(columns, subviews.count)) * Self.cell, height: CGFloat(rows) * Self.cell)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let columns = columns(in: proposal.width)
        for (index, view) in subviews.enumerated() {
            let place = CGPoint(x: bounds.minX + CGFloat(index % columns) * Self.cell, y: bounds.minY + CGFloat(index / columns) * Self.cell)
            view.place(at: place, proposal: ProposedViewSize(width: Self.cell, height: Self.cell))
        }
    }
}

/// What can be done with a Space, the same in every menu.
struct SpaceItems: View {
    let window: WindowModel
    let space: Space
    @Environment(Browser.self) private var browser

    var body: some View {
        Button("Edit “\(space.name)”…", systemImage: "pencil") { window.editingSpace = .init(space: space) }
        Button("New Space…", systemImage: "plus") { window.editingSpace = .init(space: nil) }
        if browser.spaces.count > 1 {
            Divider()
            Button("Delete “\(space.name)”…", systemImage: "trash", role: .destructive, action: confirmDelete)
        }
    }

    private func confirmDelete() {
        let alert = NSAlert()
        alert.messageText = "Delete “\(space.name)”?"
        alert.informativeText = "Its pins and open tabs go with it\(space.isIsolated ? ", and so do its logins" : ""). This can't be undone."
        alert.addButton(withTitle: "Delete Space").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard let host = window.controller?.window else { return }
        alert.beginSheetModal(for: host) { if $0 == .alertFirstButtonReturn { withAnimation(Theme.spring) { browser.remove(space) } } }
    }
}

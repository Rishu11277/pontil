import PontilCore
import SwiftUI
import UniformTypeIdentifiers

struct Sidebar: View {
    @Bindable var window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                Spacer().frame(width: 66)
                Spacer()
                Button("Hide Sidebar", systemImage: "sidebar.left") { window.toggleSidebar() }.help(Command.toggleSidebar.hint("Hide the sidebar"))
                Button("Back", systemImage: "chevron.left") { window.currentTab?.goBack() }
                    .disabled(window.currentTab?.canGoBack != true).help(Command.back.hint("Back"))
                Button("Forward", systemImage: "chevron.right") { window.currentTab?.goForward() }
                    .disabled(window.currentTab?.canGoForward != true).help(Command.forward.hint("Forward"))
            }
            .buttonStyle(QuietButtonStyle())
            .frame(height: 28)

            AddressPill(window: window)
            if !window.isPrivate { PinGrid(window: window) }
            SpaceTitle(window: window)
            TabList(window: window)
            if let update = UpdateChecker.shared.available, !window.isPrivate {
                Button { UpdateChecker.shared.showDownload() } label: {
                    Label("Pontil \(update.version) is ready", systemImage: "sparkles").font(.callout.weight(.medium)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.glass)
            }
            SidebarFooter(window: window)
        }
        .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 8)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()).allowsWindowActivationEvents() }
        .glassEffect(Theme.glass.tint(window.tint.opacity(0.14 * browser.settings.tintStrength)), in: .rect(cornerRadius: Theme.panelRadius))
        .overlay(alignment: .trailing) { ResizeHandle(width: $window.sidebarWidth) }
        .accessibilityElement(children: .contain).accessibilityLabel("Sidebar")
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

/// The current address. Click to edit it, or open the page's controls from the button beside it.
struct AddressPill: View {
    let window: WindowModel
    @State private var showsControls = false

    var body: some View {
        let tab = window.currentTab
        HStack(spacing: 0) {
            Button { window.showCommandBar(tab == nil ? .newTab : .edit) } label: {
                HStack(spacing: 7) {
                    if let tab, tab.url != nil {
                        Image(systemName: symbol(for: tab)).font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(tab.isExposed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                            .help(tab.failure != nil ? "This page didn't load" : tab.isExposed ? "Not encrypted" : tab.isLocal ? "On this Mac or your network" : "Encrypted connection")
                        Text(Browser.shared.settings.showsFullAddress ? tab.url?.absoluteString ?? "" : tab.host).lineLimit(1)
                            .truncationMode(Browser.shared.settings.showsFullAddress ? .tail : .head)
                    } else {
                        Image(systemName: "magnifyingglass").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        Text("Search or address").foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 12).frame(maxHeight: .infinity).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(tab?.url == nil ? "Search or enter an address" : "Address: \(tab?.host ?? "")")

            if let tab, tab.url != nil {
                if tab.isReadable, tab.reader == nil {
                    Button("Reader", systemImage: "text.page") { tab.toggleReader() }.help(Command.reader.hint("Show in Reader"))
                }
                Button("Page Controls", systemImage: "slider.horizontal.3") { showsControls.toggle() }
                    .help("Blocking, zoom, sharing and more")
                    .popover(isPresented: $showsControls, arrowEdge: .bottom) { PageControls(window: window, tab: tab) }
                if tab.isLoading {
                    Button("Stop", systemImage: "xmark") { tab.stop() }.help(Command.stop.hint("Stop"))
                } else {
                    Button("Reload", systemImage: "arrow.clockwise") { tab.reload() }.help(Command.reload.hint("Reload"))
                }
            }
        }
        .buttonStyle(QuietButtonStyle(size: 24))
        .padding(.trailing, 6)
        .frame(height: 34)
        .background(.primary.opacity(0.07), in: .capsule)
        .overlay(alignment: .bottom) {
            if let tab, tab.isLoading { LoadingLine(progress: tab.progress).padding(.horizontal, 14) }
        }
        .clipShape(.capsule)
    }

    private func symbol(for tab: Tab) -> String {
        guard let url = tab.url else { return "globe" }
        if url.isFileURL { return "doc" }
        if !url.isWeb { return "puzzlepiece.extension" }
        if tab.failure != nil { return "exclamationmark.circle" }
        return tab.isExposed ? "lock.open.fill" : tab.isLocal ? "desktopcomputer" : "lock.fill"
    }
}

/// Load progress as a thin line of light.
struct LoadingLine: View {
    let progress: Double
    var body: some View {
        GeometryReader { proxy in
            Capsule().fill(.tint).frame(width: max(8, proxy.size.width * progress))
                .shadow(color: .accentColor.opacity(0.7), radius: 4)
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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 46), spacing: 6)], spacing: 6) {
                ForEach(pins) { pin in PinTile(window: window, pin: pin) }
            }
            .onDrop(of: [.pontilTab], isTargeted: $isTargeted) { providers in
                guard let id = window.draggedTab, let tab = window.tab(id) else { return false }
                window.pin(tab)
                window.draggedTab = nil
                return !providers.isEmpty
            }
            .background(isTargeted ? AnyShapeStyle(.tint.opacity(0.15)) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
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
            .background(.primary.opacity(isCurrent ? 0.16 : isHovered ? 0.11 : 0.06), in: .rect(cornerRadius: Theme.radius(15)))
            .overlay(alignment: .bottom) {
                if tab?.isAsleep == false { Circle().fill(.tint).frame(width: 4, height: 4).padding(.bottom, 3) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain).onHover { isHovered = $0 }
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

private struct SpaceTitle: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: window.isPrivate ? "eyeglasses" : window.space?.symbol ?? "circle").foregroundStyle(.tint)
            Text(window.isPrivate ? "Private" : window.space?.name ?? "").fontWeight(.semibold).lineLimit(1)
            Spacer()
            if !window.isPrivate, let space = window.space {
                Menu {
                    Button("Edit Space…", systemImage: "pencil") { window.editingSpace = .init(space: space) }
                    Button("New Space…", systemImage: "plus") { window.editingSpace = .init(space: nil) }
                    if browser.spaces.count > 1 {
                        Divider()
                        Button("Delete Space…", systemImage: "trash", role: .destructive) { confirmDelete(space) }
                    }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 22, height: 20).contentShape(.rect)
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().foregroundStyle(.secondary)
                .accessibilityLabel("Space options")
            }
        }
        .font(.callout).padding(.horizontal, 8).padding(.top, 2)
    }

    private func confirmDelete(_ space: Space) {
        let alert = NSAlert()
        alert.messageText = "Delete “\(space.name)”?"
        alert.informativeText = "Its pins and open tabs go with it\(space.isIsolated ? ", and so do its logins" : ""). This can't be undone."
        alert.addButton(withTitle: "Delete Space").hasDestructiveAction = true
        alert.addButton(withTitle: "Cancel")
        guard let host = window.controller?.window else { return }
        alert.beginSheetModal(for: host) { if $0 == .alertFirstButtonReturn { withAnimation(Theme.spring) { browser.remove(space) } } }
    }
}

private struct TabList: View {
    let window: WindowModel

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 2) {
                    Button { window.newTab() } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 12, weight: .semibold)).frame(width: 16)
                            Text("New Tab")
                            Spacer()
                        }
                        .foregroundStyle(.secondary).padding(.horizontal, 10).frame(height: Theme.rowHeight).contentShape(.rect)
                    }
                    .buttonStyle(RowButtonStyle()).help(Command.newTab.hint("New tab"))
                    ForEach(rows, id: \.first!.id) { row in
                        if row.count == 1 { TabRow(window: window, tab: row[0]) } else { SplitRow(window: window, tabs: row) }
                    }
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

    /// Tabs in a split share one row, placed where the first of them is.
    private var rows: [[Tab]] {
        var used: Set<UUID> = []
        var result: [[Tab]] = []
        let tabs = window.spaceTabs
        for tab in tabs where !used.contains(tab.id) {
            let group = window.splits.first { $0.contains(tab.id) }?.compactMap { id in tabs.first { $0.id == id } } ?? [tab]
            let row = group.isEmpty ? [tab] : group
            used.formUnion(row.map(\.id))
            result.append(row)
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
        HStack(spacing: 10) {
            ZStack {
                if tab.isLoading, tab.icon == nil { ProgressView().controlSize(.small).scaleEffect(0.7) } else { SiteIcon(image: tab.icon, title: tab.host) }
            }
            .frame(width: 16, height: 16).opacity(tab.isAsleep ? 0.55 : 1)
            if tab.isCapturing { Image(systemName: "record.circle").foregroundStyle(.red).help("Using your camera or microphone") }
            if tab.isPlaying || tab.isMuted {
                Button(tab.isMuted ? "Unmute" : "Mute", systemImage: tab.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill") { tab.isMuted.toggle() }
                    .buttonStyle(QuietButtonStyle(size: 20)).help(tab.isMuted ? "Unmute" : "Mute")
            }
            Text(tab.displayTitle).lineLimit(1).truncationMode(.tail).foregroundStyle(tab.isAsleep ? .secondary : .primary)
            Spacer(minLength: 0)
            if isHovered || isCurrent || Browser.shared.settings.alwaysShowsCloseButtons {
                Button("Close Tab", systemImage: "xmark") { withAnimation(Theme.quick) { window.close(tab) } }
                    .buttonStyle(QuietButtonStyle(size: 20)).help(Command.closeTab.hint("Close tab"))
            }
        }
        .padding(.leading, 10).padding(.trailing, 7).frame(height: Theme.rowHeight)
        .background(.primary.opacity(isCurrent ? 0.13 : isHovered ? 0.07 : 0), in: .rect(cornerRadius: Theme.rowRadius))
        .contentShape(.rect)
        .onTapGesture { window.select(tab) }
        .onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }
        .onHover { isHovered = $0 }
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
                .padding(.horizontal, 8).frame(height: 30)
                .background(.primary.opacity(isCurrent ? 0.13 : 0.05), in: .rect(cornerRadius: max(Theme.rowRadius - 3, 2)))
                .contentShape(.rect).onTapGesture { window.select(tab) }
                .onMiddleClick { withAnimation(Theme.quick) { window.close(tab) } }
                .contextMenu { TabMenu(window: window, tab: tab) }
                .help(tab.displayTitle).accessibilityLabel("\(tab.displayTitle), in split view")
                .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
                .id(tab.id)
            }
        }
        .padding(3).background(.primary.opacity(0.05), in: .rect(cornerRadius: Theme.rowRadius))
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
        if let current = window.currentTab, current !== tab, window.visibleTabs.count < 3 {
            Button("Show Beside Current Tab", systemImage: "rectangle.split.2x1") {
                withAnimation(Theme.spring) { window.join(tab, with: current) }
                tab.activate()
            }
        }
        if window.visibleTabs.contains(where: { $0 === tab }), window.visibleTabs.count > 1 {
            Button("Separate Split", systemImage: "rectangle") { window.separateSplit() }
        }
        Button(tab.isMuted ? "Unmute" : "Mute", systemImage: tab.isMuted ? "speaker.wave.2" : "speaker.slash") { tab.isMuted.toggle() }
        if !window.isPrivate, browser.spaces.count > 1 {
            Menu("Move to Space") {
                ForEach(browser.spaces.filter { $0.id != tab.spaceID }) { space in
                    Button(space.name, systemImage: space.symbol) { window.move(tab, to: space) }
                }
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

private struct SidebarFooter: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        HStack(spacing: 4) {
            let hidden = browser.settings.hiddenButtons
            if !hidden.contains(ToolButtons.Item.library.rawValue) { ToolButtons(window: window).button(.library) }
            DownloadsButton(window: window)
            Spacer(minLength: 0)
            if !window.isPrivate { SpaceDots(window: window) }
            Spacer(minLength: 0)
            if !hidden.contains(ToolButtons.Item.assistant.rawValue) { ToolButtons(window: window).button(.assistant) }
            if !hidden.contains(ToolButtons.Item.settings.rawValue) { ToolButtons(window: window).button(.settings) }
        }
    }
}

struct DownloadsButton: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        if !browser.downloads.items.isEmpty {
            Button("Downloads", systemImage: "arrow.down.circle") { window.toggleLibrary(.downloads) }
                .buttonStyle(QuietButtonStyle(isActive: window.library == .downloads || !browser.downloads.active.isEmpty))
                .overlay {
                    if !browser.downloads.active.isEmpty {
                        Circle().trim(from: 0, to: browser.downloads.overallFraction ?? 0.25).stroke(.tint, style: .init(lineWidth: 2, lineCap: .round))
                            .rotationEffect(.degrees(-90)).padding(3).allowsHitTesting(false)
                    }
                }
                .symbolEffect(.bounce, value: browser.downloads.startCount).help(Command.showDownloads.hint("Downloads"))
        }
    }
}

struct SpaceDots: View {
    let window: WindowModel
    @Environment(Browser.self) private var browser

    var body: some View {
        // Many Spaces scroll instead of squeezing the buttons beside them.
        if browser.spaces.count > 5 {
            ScrollViewReader { scroller in
                ScrollView(.horizontal) { row }.scrollIndicators(.never).frame(maxWidth: 134).frame(height: 24)
                    .onChange(of: window.spaceID, initial: true) { _, id in withAnimation(Theme.quick) { scroller.scrollTo(id) } }
            }
        } else {
            row
        }
    }

    private var row: some View {
        HStack(spacing: 2) {
            ForEach(browser.spaces) { space in
                let isCurrent = space.id == window.spaceID
                Button { withAnimation(Theme.spring) { window.select(space: space.id) } } label: {
                    Image(systemName: space.symbol).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(space.tint.color) : AnyShapeStyle(.secondary))
                        .frame(width: 24, height: 24).background(.primary.opacity(isCurrent ? 0.1 : 0), in: .circle).contentShape(.circle)
                }
                .buttonStyle(.plain).help(space.name).accessibilityLabel(space.name).accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
            if browser.spaces.count == 1 {
                Button { window.editingSpace = .init(space: nil) } label: {
                    Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(width: 24, height: 24).contentShape(.circle)
                }
                .buttonStyle(.plain).help("New Space").accessibilityLabel("New Space")
            }
        }
        .lineLimit(1)
    }
}

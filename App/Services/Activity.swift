import AppKit
import Observation
import PontilCore
import UniformTypeIdentifiers
import WebKit

/// Measures Pontil's processes, tabs and blocking while the Activity window is open.
@Observable
final class Activity {
    static let shared = Activity()

    private(set) var report: ActivityReport?
    @ObservationIgnored private var former: [Int32: ProcessReader.Sample] = [:]
    /// Largest first when the window opens. After that the rows stay put, so none moves away from under the pointer.
    @ObservationIgnored private var order: [UUID] = []
    @ObservationIgnored private var work: Task<Void, Never>?

    func start() {
        guard work == nil else { return }
        order = []
        work = Task { [weak self] in
            // Processor use needs two looks, so the second one comes sooner.
            var pause = Duration.milliseconds(700)
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: pause)
                pause = .seconds(2)
            }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
    }

    // MARK: Measuring

    func refresh() async {
        let tabs = Browser.shared.windows.flatMap(\.allTabs).filter { $0.url != nil || $0.webView != nil }
        var owners: [UUID: Int32] = [:], graphics: Int32?, network: Int32?
        for tab in tabs {
            guard let view = tab.webView else { continue }
            owners[tab.id] = Self.identifier("_webProcessIdentifier", in: [view])
            if graphics == nil { graphics = Self.identifier("_gpuProcessIdentifier", in: [view, Self.pool(of: view)]) }
            if network == nil { network = Self.identifier("_networkProcessIdentifier", in: [view.configuration.websiteDataStore, Self.pool(of: view)]) }
        }
        let found = await ProcessReader.read(pages: Set(owners.values), graphics: graphics, network: network)
        let new = ActivityReport(
            date: .now, version: Updater.currentVersion, system: Self.system, parts: parts(found, hasPages: !owners.isEmpty), isEveryProcessKnown: found.isComplete,
            pages: pages(tabs, owners, found), blocksAds: Browser.shared.settings.blocksAds, lists: Self.lists, compiledLists: Browser.shared.blocker.compiledCount,
            blockedSinceStart: Browser.shared.blocker.blockedCount, servers: Self.servers)
        former = found.samples
        report = new
    }

    private func parts(_ found: ProcessReader.Found, hasPages: Bool) -> [ActivityReport.Part] {
        ActivityReport.Part.Kind.allCases.compactMap { kind -> ActivityReport.Part? in
            let members = found.kinds.filter { $0.value == kind }.map(\.key)
            guard !members.isEmpty else {
                // With an open page, WebKit always runs these two. Not finding one is not the same as zero.
                let isMissing = hasPages && !found.isComplete && (kind == .graphics || kind == .network)
                return isMissing ? ActivityReport.Part(kind: kind, memory: nil) : nil
            }
            let sizes = members.compactMap { found.samples[$0]?.memory }, shares = members.compactMap { share($0, in: found) }
            return ActivityReport.Part(
                kind: kind, count: members.count, memory: sizes.count == members.count ? sizes.reduce(0, +) : nil, processor: shares.isEmpty ? nil : shares.reduce(0, +))
        }
    }

    private func pages(_ tabs: [Tab], _ owners: [UUID: Int32], _ found: ProcessReader.Found) -> [ActivityReport.Page] {
        var pages: [ActivityReport.Page] = []
        for tab in tabs {
            let isPrivate = tab.isPrivate, process = owners[tab.id]
            var page = ActivityReport.Page(id: tab.id, title: isPrivate ? "" : tab.displayTitle, site: isPrivate ? "" : tab.host, isPrivate: isPrivate, isAwake: !tab.isAsleep)
            page.process = process
            page.memory = process.flatMap { found.samples[$0]?.memory }
            page.processor = process.flatMap { share($0, in: found) }
            page.blocked = tab.isAsleep ? 0 : tab.blockedCount
            pages.append(page)
        }
        if order.isEmpty { order = pages.sorted { ($0.memory ?? 0) > ($1.memory ?? 0) }.map(\.id) }
        let known = Set(order)
        order += pages.map(\.id).filter { !known.contains($0) }
        let byID = Dictionary(pages.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return order.compactMap { byID[$0] }
    }

    /// The share of one processor core since the last look.
    private func share(_ process: Int32, in found: ProcessReader.Found) -> Double? {
        guard let new = found.samples[process], let old = former[process], old.start == new.start, new.taken > old.taken else { return nil }
        return max(0, new.busy - old.busy) / (new.taken - old.taken)
    }

    // MARK: Blocking

    private static var lists: [ActivityReport.Count] {
        let blocker = Browser.shared.blocker, counts = blocker.ruleCounts
        var lists = FilterList.all.filter(blocker.isOn).map { ActivityReport.Count($0.group == .regions ? "\($0.name) list" : $0.name, counts[$0.id]) }
        if let count = counts["baseline"] { lists.append(.init("Built into Pontil", count)) }
        if blocker.ownCount > 0 { lists.append(.init("Your own rules", blocker.ownCount)) }
        return lists
    }

    private static var servers: [ActivityReport.Count] {
        let sorted = Browser.shared.blocker.blockedServers.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        return sorted.prefix(8).map { ActivityReport.Count($0.key, $0.value) }
    }

    // MARK: WebKit's processes

    /// WebKit knows which process draws a page, but Apple does not document how to ask. Each question is checked first,
    /// so a macOS without it only loses that number.
    private static func identifier(_ name: String, in objects: [NSObject?]) -> Int32? {
        for case let object? in objects where object.responds(to: Selector((name))) {
            if let number = object.value(forKey: name) as? NSNumber, number.int32Value > 0 { return number.int32Value }
        }
        return nil
    }

    private static func pool(of view: WKWebView) -> NSObject? {
        let configuration = view.configuration
        return configuration.responds(to: Selector(("processPool"))) ? configuration.value(forKey: "processPool") as? NSObject : nil
    }

    private static var system: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let short = "\(version.majorVersion).\(version.minorVersion)"
        return version.patchVersion > 0 ? "\(short).\(version.patchVersion)" : short
    }

    // MARK: Going there

    func tab(_ id: UUID) -> Tab? {
        for window in Browser.shared.windows { if let tab = window.allTabs.first(where: { $0.id == id }) { return tab } }
        return nil
    }

    func show(_ id: UUID) {
        guard let tab = self.tab(id), let window = tab.window else { return }
        if window.tab(id) != nil { window.select(tab) }
        window.controller?.showWindow(nil)
    }

    // MARK: The receipt

    static func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    static func save(_ text: String) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Pontil activity.txt"
        guard panel.runModal() == .OK, let file = panel.url else { return }
        do { try text.write(to: file, atomically: true, encoding: .utf8) } catch { NSAlert(error: error).runModal() }
    }

    static func print(_ text: String, from window: NSWindow?) {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo.shared
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isVerticallyCentered = false
        let width = info.paperSize.width - info.leftMargin - info.rightMargin
        let page = NSTextView(frame: NSRect(x: 0, y: 0, width: width, height: 100))
        // Paper is white, even when the Mac is dark.
        page.appearance = NSAppearance(named: .aqua)
        page.isVerticallyResizable = true
        page.string = text
        page.font = NSFont.monospacedSystemFont(ofSize: 9.5, weight: .regular)
        page.textColor = .black
        // Lays out every line now, so the last page isn't cut off.
        if let layout = page.layoutManager, let container = page.textContainer { layout.ensureLayout(for: container) }
        page.sizeToFit()
        let operation = NSPrintOperation(view: page, printInfo: info)
        operation.jobTitle = "Pontil activity"
        if let window { operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil) } else { operation.run() }
    }
}

/// Asks macOS which processes belong to Pontil and what they use. The functions are looked up by name, so a macOS without
/// one of them only loses that answer.
nonisolated enum ProcessReader {
    nonisolated struct Sample: Sendable {
        /// What Activity Monitor calls Memory.
        var memory: Int64
        /// Seconds of work since the process began.
        var busy: Double
        var start: UInt64
        var taken: Double
    }

    nonisolated struct Found: Sendable {
        var samples: [Int32: Sample] = [:]
        /// What each process is for. Those that draw open pages are not in here.
        var kinds: [Int32: ActivityReport.Part.Kind] = [:]
        var isComplete = false
    }

    private typealias Measure = @convention(c) (Int32, Int32, UnsafeMutableRawPointer) -> Int32
    private typealias List = @convention(c) (UnsafeMutableRawPointer?, Int32) -> Int32
    private typealias Path = @convention(c) (Int32, UnsafeMutableRawPointer, UInt32) -> Int32
    private typealias Owner = @convention(c) (Int32) -> Int32

    private static func function(_ name: String) -> UnsafeMutableRawPointer? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name) }

    @concurrent static func read(pages: Set<Int32>, graphics: Int32?, network: Int32?) async -> Found {
        let mine = getpid(), owned = helpers(of: mine)
        var found = Found()
        // If macOS doesn't name a page's process as ours, its answer can't be relied on for the others either.
        found.isComplete = owned.map { pages.isSubset(of: Set($0.keys)) } ?? false
        found.kinds = owned ?? [:]
        found.kinds[mine] = .app
        if let graphics { found.kinds[graphics] = .graphics }
        if let network { found.kinds[network] = .network }
        for page in pages { found.kinds[page] = nil }

        guard let address = function("proc_pid_rusage") else {
            found.isComplete = false
            return found
        }
        let measure = unsafeBitCast(address, to: Measure.self)
        // These times are in the processor's own ticks, which are not nanoseconds on Apple silicon.
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        let tick = base.denom == 0 ? 1e-9 : Double(base.numer) / Double(base.denom) * 1e-9
        for process in Array(found.kinds.keys) + Array(pages) {
            var usage = rusage_info_v4()
            let result = withUnsafeMutablePointer(to: &usage) { measure(process, Int32(RUSAGE_INFO_V4), UnsafeMutableRawPointer($0)) }
            guard result == 0 else {
                // It ended a moment ago.
                if errno == ESRCH { found.kinds[process] = nil }
                continue
            }
            let busy = Double(usage.ri_user_time) + Double(usage.ri_system_time)
            found.samples[process] = Sample(
                memory: Int64(clamping: usage.ri_phys_footprint), busy: busy * tick, start: usage.ri_proc_start_abstime, taken: ProcessInfo.processInfo.systemUptime)
        }
        return found
    }

    /// Every process that macOS runs on Pontil's behalf. `nil` if macOS can't say.
    private static func helpers(of mine: Int32) -> [Int32: ActivityReport.Part.Kind]? {
        guard let listing = function("proc_listallpids"), let naming = function("proc_pidpath"), let owning = function("responsibility_get_pid_responsible_for_pid") else { return nil }
        let list = unsafeBitCast(listing, to: List.self), path = unsafeBitCast(naming, to: Path.self), owner = unsafeBitCast(owning, to: Owner.self)
        var processes = [Int32](repeating: 0, count: 16_384)
        let count = processes.withUnsafeMutableBytes { list($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return nil }
        var result: [Int32: ActivityReport.Part.Kind] = [:], buffer = [UInt8](repeating: 0, count: 4_096)
        for process in processes.prefix(Int(count)) where process > 0 && process != mine && owner(process) == mine {
            let length = buffer.withUnsafeMutableBytes { bytes in bytes.baseAddress.map { path(process, $0, UInt32(bytes.count)) } ?? 0 }
            result[process] = kind(length > 0 ? String(decoding: buffer.prefix(Int(length)), as: UTF8.self) : "")
        }
        return result
    }

    private static func kind(_ path: String) -> ActivityReport.Part.Kind {
        if path.contains("WebKit.WebContent") { return .spare }
        if path.contains("WebKit.GPU") { return .graphics }
        if path.contains("WebKit.Networking") { return .network }
        return .other
    }
}

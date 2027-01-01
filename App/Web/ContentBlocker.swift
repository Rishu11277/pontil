import CryptoKit
import Observation
import PontilCore
import WebKit

/// Keeps the filter lists current and prepares them: rules about requests go to WebKit, rules for certain sites to a small
/// database that is asked as pages open.
@Observable
final class ContentBlocker {
    enum Status: Equatable { case starting, basic, updating, ready(filters: Int, updated: Date), failed }

    private(set) var status = Status.starting
    /// What came of the person's own rules.
    private(set) var ownCount = 0
    private(set) var ownProblems: [String] = []
    /// How many rules came from each list. The list that ships with Pontil is `baseline`.
    private(set) var ruleCounts: [String: Int] = [:]
    /// What was blocked since Pontil opened. Only the Activity window reads this, and it is gone when Pontil quits.
    @ObservationIgnored private(set) var blockedCount = 0
    @ObservationIgnored private(set) var blockedServers: [String: Int] = [:]

    @ObservationIgnored private var lists: [WKContentRuleList] = []
    @ObservationIgnored private var ownLists: [WKContentRuleList] = []
    @ObservationIgnored private var sites: SiteFilterStore?
    @ObservationIgnored private var own = OwnFilters("")
    @ObservationIgnored private var recent: [String: [SiteMatch]] = [:]
    /// Counts up whenever the rules change, so open pages know that theirs are old.
    @ObservationIgnored private(set) var generation = 0
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: WKContentRuleListStore?
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<Void, Never>?
    @ObservationIgnored private var prepared: Prepared?
    @ObservationIgnored private var ownWork: Task<Void, Never>?
    @ObservationIgnored private var lastTry = Date.distantPast
    /// Downloads leave no cookies and carry nothing about the person.
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieAcceptPolicy = .never
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 30
        return URLSession(configuration: configuration)
    }()

    private var settings: SharedSettings { Browser.shared.settings }

    private nonisolated struct Manifest: Codable {
        struct Document: Codable {
            var identifier: String
            var digest: String
        }
        struct Copy: Codable {
            var tag: String?
            var checked: Date
        }
        var documents: [Document] = []
        var siteFile = ""
        var filters = 0
        var updated = Date.distantPast
        var engine = 0
        /// The lists that went into this, and the person's exceptions.
        var ingredients = ""
        var copies: [String: Copy] = [:]
        /// Missing in files from before these were counted.
        var counts: [String: Int]?
    }
    /// Raise this when the engine changes, so existing lists are prepared again.
    private static let engine = 4
    @ObservationIgnored private var manifest = Manifest()
    private var manifestFile: URL { folder.appending(path: "Lists.json") }
    private func file(_ list: FilterList) -> URL { folder.appending(path: "\(list.id).txt") }

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = WKContentRuleListStore(url: folder)
    }

    // MARK: Choosing lists

    func isOn(_ list: FilterList) -> Bool { settings.filterLists[list.id] ?? list.startsOn(languages: Locale.preferredLanguages) }

    func set(_ list: FilterList, isOn: Bool) {
        Browser.shared.settings.filterLists[list.id] = isOn == list.startsOn(languages: Locale.preferredLanguages) ? nil : isOn
    }

    private var chosen: [FilterList] { FilterList.all.filter(isOn) }

    private var ingredients: String { chosen.map(\.id).joined(separator: ",") + "\n" + own.exceptions }

    // MARK: Life cycle

    /// Starts reading what was prepared before, while Pontil still opens its window.
    func open() { if opening == nil { opening = Task.immediate { await self.readPrepared() } } }

    /// Returns once pages are protected. Newer lists may still be on their way.
    func start() async {
        own = OwnFilters(settings.ownFilters)
        open()
        await withCheckedContinuation { isProtected in
            run { [self] in
                await opening?.value
                if let found = prepared {
                    prepared = nil
                    lists = found.lists
                    sites = found.sites
                    ruleCounts = manifest.counts ?? [:]
                    rulesChanged()
                    status = .ready(filters: manifest.filters, updated: manifest.updated)
                } else {
                    await useBaseline()
                }
                await prepareOwn(isFirst: true)
                isProtected.resume()
                await update(isForced: false)
            }
        }
    }

    /// Runs one piece of work after another, so two updates never get in each other's way.
    private func run(_ next: @escaping () async -> Void) {
        let previous = work
        work = Task {
            await previous?.value
            await next()
        }
    }

    func updateNow() { run { [self] in await update(isForced: true) } }

    /// Pontil can stay open for weeks, so the lists are checked while it runs. After a failure it waits an hour.
    func refreshIfOld() {
        guard settings.blocksAds, -lastTry.timeIntervalSinceNow > 3_600, status != .updating else { return }
        if chosen.contains(where: isOld) { run { [self] in await update(isForced: false) } }
    }

    func settingsChanged(from old: SharedSettings) {
        if settings.blocksAds != old.blocksAds || settings.allowedSites != old.allowedSites { refreshPages() }
        if settings.ownFilters != old.ownFilters {
            ownWork?.cancel()
            ownWork = Task {
                // While someone types, wait for a pause.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                await prepareOwn()
                if manifest.ingredients != ingredients { run { [self] in await update(isForced: false) } }
            }
        } else if settings.filterLists != old.filterLists {
            run { [self] in await update(isForced: false) }
        }
    }

    // MARK: Preparing

    private struct Prepared {
        var lists: [WKContentRuleList]
        var sites: SiteFilterStore
    }

    /// Reads the notes about the lists, and the lists themselves if they are complete and made for this version.
    private func readPrepared() async {
        guard let saved = (try? Data(contentsOf: manifestFile)).flatMap({ try? JSONDecoder().decode(Manifest.self, from: $0) }) else { return }
        manifest = saved
        guard let store, saved.engine == Self.engine, !saved.documents.isEmpty else { return }
        // All at once, because WebKit reads them beside everything else that Pontil does.
        let reading: [Task<WKContentRuleList?, Never>] = saved.documents.map { document in
            Task.immediate { try? await store.contentRuleList(forIdentifier: document.identifier) }
        }
        var found: [WKContentRuleList] = []
        for list in reading {
            guard let list = await list.value else { return }
            found.append(list)
        }
        guard let stored = try? await SiteFilterStore.open(folder.appending(path: saved.siteFile)) else { return }
        prepared = Prepared(lists: found, sites: stored)
    }

    /// The built-in list is ready in a moment, so the very first page is already protected.
    private func useBaseline() async {
        guard let store, let text = try? String(contentsOf: Bundle.baselineFilters, encoding: .utf8) else { return }
        let output = FilterCompiler.compile([FilterSource(text: text)])
        var found: [WKContentRuleList] = []
        for document in output.documents {
            if let list = try? await store.compileContentRuleList(forIdentifier: "baseline-\(document.name)", encodedContentRuleList: document.json) { found.append(list) }
        }
        guard !found.isEmpty else { return }
        lists = found
        ruleCounts = ["baseline": output.used]
        rulesChanged()
        status = .basic
    }

    private func prepareOwn(isFirst: Bool = false) async {
        let text = settings.ownFilters
        let new = await Self.read(text)
        var found: [WKContentRuleList] = []
        if let store {
            for document in new.documents {
                let identifier = "own-\(document.name)"
                if let list = try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: document.json) { found.append(list) }
            }
        }
        own = new
        ownLists = found
        ownCount = new.used
        ownProblems = new.skippedLines
        // Most people have no rules of their own. Then open pages already have everything.
        if !isFirst || !found.isEmpty { rulesChanged() }
    }

    @concurrent private static func read(_ text: String) async -> OwnFilters { OwnFilters(text) }

    private func isOld(_ list: FilterList) -> Bool {
        guard let copy = manifest.copies[list.id] else { return true }
        // Repairs for sites such as YouTube are out within hours.
        return -copy.checked.timeIntervalSinceNow > (list.id == "ublock-quick-fixes" ? 6 : 24) * 3_600
    }

    private func update(isForced: Bool) async {
        guard settings.blocksAds || isForced else { return }
        let wanted = chosen, due = wanted.filter { isForced || isOld($0) || !FileManager.default.fileExists(atPath: file($0).path(percentEncoded: false)) }
        let isCurrent = manifest.engine == Self.engine && manifest.ingredients == ingredients && !manifest.documents.isEmpty
        guard !due.isEmpty || !isCurrent else { return }
        let before = status
        status = .updating
        lastTry = .now

        var hasNews = false
        await withTaskGroup(of: (FilterList, Download).self) { group in
            for list in due {
                let tag = FileManager.default.fileExists(atPath: file(list).path(percentEncoded: false)) ? manifest.copies[list.id]?.tag : nil
                let session = self.session, target = file(list)
                group.addTask { (list, await Self.download(list, tag: tag, with: session, to: target)) }
            }
            for await (list, result) in group {
                switch result {
                case .new(let tag):
                    manifest.copies[list.id] = .init(tag: tag, checked: .now)
                    hasNews = true
                case .same: manifest.copies[list.id]?.checked = .now
                case .failed: break
                }
            }
        }

        let files = wanted.filter { FileManager.default.fileExists(atPath: file($0).path(percentEncoded: false)) }
        let hasEssentials = files.contains { $0.id == "easylist" } || !wanted.contains { $0.id == "easylist" }
        guard hasEssentials, !files.isEmpty || wanted.isEmpty else {
            status = before == .starting || before == .updating ? .failed : before
            return
        }
        if hasNews || !isCurrent {
            guard await prepare(files) else {
                status = before == .updating ? .failed : before
                return
            }
            await Self.returnMemory()
        }
        manifest.updated = .now
        saveManifest()
        status = .ready(filters: manifest.filters, updated: manifest.updated)
    }

    private func saveManifest() { try? JSONEncoder().encode(manifest).write(to: manifestFile, options: .atomic) }

    /// Preparing the lists takes a lot of memory for a few seconds. This gives it back to macOS at once.
    @concurrent static func returnMemory() async { malloc_zone_pressure_relief(nil, 0) }

    private nonisolated enum Download { case new(tag: String?), same, failed }

    @concurrent
    private static func download(_ list: FilterList, tag: String?, with session: URLSession, to file: URL) async -> Download {
        var request = URLRequest(url: list.url)
        if let tag { request.setValue(tag, forHTTPHeaderField: "If-None-Match") }
        guard let (data, response) = try? await session.data(for: request), let http = response as? HTTPURLResponse else { return .failed }
        if http.statusCode == 304 { return .same }
        // A sign-in page of a hotel network is not a filter list.
        guard http.statusCode == 200, data.count > 500, let text = String(data: data, encoding: .utf8), !text.hasPrefix("<"),
            (try? data.write(to: file, options: .atomic)) != nil
        else { return .failed }
        return .new(tag: http.value(forHTTPHeaderField: "ETag"))
    }

    private nonisolated struct Output: Sendable {
        var documents: [CompiledFilters.Document]
        var digests: [String]
        var filters: Int
        var counts: [String: Int]
    }

    @concurrent
    private static func compile(_ files: [(URL, Bool)], exceptions: String, siteFile: URL) async -> Output? {
        var sources: [FilterSource] = [], names: [String] = []
        for (file, isTrusted) in files {
            guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
            sources.append(FilterSource(text: text, isTrusted: isTrusted))
            names.append(file.deletingPathExtension().lastPathComponent)
        }
        if let baseline = try? String(contentsOf: Bundle.baselineFilters, encoding: .utf8) {
            sources.append(FilterSource(text: baseline))
            names.append("baseline")
        }
        sources.append(FilterSource(text: exceptions, isTrusted: true))
        let output = FilterCompiler.compile(sources, separatesNames: true)
        guard (try? await SiteFilterStore.write(output.siteRules, names: output.names, to: siteFile)) != nil else { return nil }
        let digests = output.documents.map { SHA256.hash(data: Data($0.json.utf8)).map { String(format: "%02x", $0) }.joined() }
        // The person's own exceptions come last and have no name here. They count with their own rules.
        let counts = Dictionary(zip(names, output.usedBySource), uniquingKeysWith: +)
        return Output(documents: output.documents, digests: digests, filters: output.used, counts: counts)
    }

    private func prepare(_ wanted: [FilterList]) async -> Bool {
        guard let store else { return false }
        let stamp = String(Int(Date.now.timeIntervalSince1970)), siteFile = "Sites-\(stamp).sqlite", recipe = ingredients
        guard let output = await Self.compile(wanted.map { (file($0), $0.isTrusted) }, exceptions: own.exceptions, siteFile: folder.appending(path: siteFile))
        else { return false }

        var found: [WKContentRuleList] = [], documents: [Manifest.Document] = []
        for (document, digest) in zip(output.documents, output.digests) {
            // Most documents stay the same from day to day.
            if let same = manifest.documents.first(where: { $0.digest == digest }), let list = try? await store.contentRuleList(forIdentifier: same.identifier) {
                found.append(list)
                documents.append(same)
                continue
            }
            let identifier = "\(document.name)-\(stamp)"
            // Without a document its ads would show, but a mistake in one must not cost the others.
            guard let list = try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: document.json) else { continue }
            found.append(list)
            documents.append(.init(identifier: identifier, digest: digest))
        }
        guard found.count * 2 >= output.documents.count, let stored = try? await SiteFilterStore.open(folder.appending(path: siteFile)) else { return false }
        let oldSites = manifest.siteFile
        manifest.documents = documents
        manifest.siteFile = siteFile
        manifest.filters = output.filters
        manifest.counts = output.counts
        manifest.engine = Self.engine
        manifest.ingredients = recipe
        manifest.updated = .now
        saveManifest()
        lists = found
        sites = stored
        ruleCounts = output.counts
        rulesChanged()
        await removeLeftovers(keeping: Set(documents.map(\.identifier)), oldSites: oldSites)
        return true
    }

    private func removeLeftovers(keeping identifiers: Set<String>, oldSites: String) async {
        if !oldSites.isEmpty, oldSites != manifest.siteFile { try? FileManager.default.removeItem(at: folder.appending(path: oldSites)) }
        guard let store else { return }
        for identifier in await store.availableIdentifiers() ?? [] where !identifiers.contains(identifier) && !identifier.hasPrefix("own-") && !identifier.hasPrefix("baseline-") {
            try? await store.removeContentRuleList(forIdentifier: identifier)
        }
    }

    // MARK: Pages

    private func rulesChanged() {
        generation += 1
        recent = [:]
        refreshPages()
    }

    private func refreshPages() {
        for tab in Browser.shared.windows.flatMap(\.allTabs) { tab.updateBlocking() }
    }

    /// How many sets of rules WebKit runs for a page.
    var compiledCount: Int { lists.count + ownLists.count }

    /// Servers that private windows ran into count, but are not named.
    func didBlock(on server: String, isPrivate: Bool) {
        blockedCount += 1
        if !isPrivate, blockedServers[server] != nil || blockedServers.count < 5_000 { blockedServers[server, default: 0] += 1 }
    }

    func blocks(on host: String) -> Bool { settings.blocksAds && !settings.allowedSites.contains(host) }

    func apply(to controller: WKUserContentController) { for list in lists + ownLists { controller.add(list) } }

    /// What Pontil has to do inside a page or frame.
    func fixes(for url: URL, inside top: URL?) async -> SiteFixes {
        guard let host = url.host() else { return SiteFixes() }
        return SiteLookup.fixes(from: await rules(for: host, inside: top?.host()), url: url.absoluteString)
    }

    /// What to hide on a page or frame that uses these classes and ids.
    func hidden(among names: [String], on host: String, inside top: String) async -> [String] {
        await sites?.hidden(among: names, keys: Self.keys(host, top)) ?? []
    }

    /// The hiding rules for any page that need no certain class or id.
    func general(for host: String, inside top: String) async -> String { await sites?.general(keys: Self.keys(host, top)) ?? "" }

    /// An exception for a page also counts for the frames in it.
    private static func keys(_ host: String, _ top: String) -> [String] {
        host == top ? SiteLookup.keys(host: host) : SiteLookup.keys(host: host, top: top) + SiteLookup.keys(host: top)
    }

    /// A page asks for these twice, and its frames often once more.
    private func rules(for host: String, inside top: String? = nil) async -> [SiteMatch] {
        let name = "\(host) \(top ?? host)", now = generation
        if let known = recent[name] { return known }
        let keys = SiteLookup.keys(host: host, top: top)
        let found = own.matches(keys) + (await sites?.matches(keys) ?? [])
        if recent.count > 30 { recent = [:] }
        if now == generation { recent[name] = found }
        return found
    }

    /// Whether a page should open, stay closed, or make way for the address it leads to.
    func verdict(for url: URL) async -> SiteLookup.Verdict {
        guard let host = url.host() else { return .open }
        return SiteLookup.verdict(from: await rules(for: host), url: url)
    }
}

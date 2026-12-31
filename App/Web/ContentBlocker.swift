import Observation
import PontilCore
import WebKit

/// Keeps ad and tracker lists current and hands the compiled result to WebKit.
@Observable
final class ContentBlocker {
    enum Status: Equatable { case starting, basic, updating, ready(rules: Int, updated: Date), failed }

    private(set) var status = Status.starting
    @ObservationIgnored var isEnabled = true
    @ObservationIgnored private var lists: [WKContentRuleList] = []
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var applied: NSMapTable<WKUserContentController, NSNumber> = .weakToStrongObjects()
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let store: WKContentRuleListStore?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var lastTry = Date.now

    private static let sources = [
        URL(string: "https://easylist.to/easylist/easylist.txt")!,
        URL(string: "https://easylist.to/easylist/easyprivacy.txt")!,
    ]
    private static let lifetime: TimeInterval = 4 * 86_400

    private struct Manifest: Codable {
        var identifiers: [String]
        var rules: Int
        var updated: Date
        var converter: Int
    }
    /// Raise this when the converter changes, so existing lists are rebuilt.
    private static let converterVersion = 1

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = WKContentRuleListStore(url: folder)
    }

    private var manifestFile: URL { folder.appending(path: "manifest.json") }

    func start(isEnabled: Bool) {
        self.isEnabled = isEnabled
        refreshTask = Task {
            let manifest = (try? Data(contentsOf: manifestFile)).flatMap { try? JSONDecoder().decode(Manifest.self, from: $0) }
            if let manifest, await load(manifest.identifiers) {
                status = .ready(rules: manifest.rules, updated: manifest.updated)
                if manifest.converter == Self.converterVersion, -manifest.updated.timeIntervalSinceNow < Self.lifetime { return }
            } else {
                await useBaseline()
            }
            await update()
        }
    }

    func updateNow() { Task { await update() } }

    /// Pontil can stay open for weeks, so the lists are checked while it runs. After a failure it waits an hour.
    func refreshIfOld() {
        guard isEnabled, -lastTry.timeIntervalSinceNow > 3_600 else { return }
        if case .ready(_, let updated) = status, -updated.timeIntervalSinceNow < Self.lifetime { return }
        updateNow()
    }

    private func load(_ identifiers: [String]) async -> Bool {
        guard let store, !identifiers.isEmpty else { return false }
        var found: [WKContentRuleList] = []
        for identifier in identifiers {
            guard let list = try? await store.contentRuleList(forIdentifier: identifier) else { return false }
            found.append(list)
        }
        use(found)
        return true
    }

    /// The built-in list compiles in a moment, so the very first page is already protected.
    private func useBaseline() async {
        guard let text = try? String(contentsOf: Bundle.baselineFilters, encoding: .utf8) else { return }
        let output = await Self.convert([text])
        if let compiled = await compile(output.documents, prefix: "baseline") {
            use(compiled.lists)
            status = .basic
        }
    }

    private func update() async {
        let previous = status
        guard previous != .updating else { return }
        status = .updating
        lastTry = .now
        var texts: [String] = []
        for source in Self.sources {
            guard let (data, response) = try? await URLSession.shared.data(from: source),
                (response as? HTTPURLResponse)?.statusCode == 200, data.count > 100_000
            else {
                status = previous == .starting ? .failed : previous
                return
            }
            texts.append(String(decoding: data, as: UTF8.self))
        }
        if let baseline = try? String(contentsOf: Bundle.baselineFilters, encoding: .utf8) { texts.append(baseline) }
        let output = await Self.convert(texts)
        let stamp = String(Int(Date.now.timeIntervalSince1970))
        guard output.ruleCount > 10_000, let compiled = await compile(output.documents, prefix: "full-\(stamp)") else {
            status = previous
            return
        }
        use(compiled.lists)
        let manifest = Manifest(
            identifiers: compiled.identifiers, rules: output.ruleCount, updated: .now, converter: Self.converterVersion)
        try? JSONEncoder().encode(manifest).write(to: manifestFile, options: .atomic)
        status = .ready(rules: output.ruleCount, updated: manifest.updated)
        await removeLists(except: Set(compiled.identifiers))
    }

    @concurrent
    private static func convert(_ texts: [String]) async -> FilterListConverter.Output { FilterListConverter().convert(texts) }

    private func compile(_ documents: [String], prefix: String) async -> (lists: [WKContentRuleList], identifiers: [String])? {
        guard let store else { return nil }
        var lists: [WKContentRuleList] = [], identifiers: [String] = []
        for (index, document) in documents.enumerated() {
            let identifier = "\(prefix)-\(index)"
            guard let list = try? await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: document)
            else { return nil }
            lists.append(list)
            identifiers.append(identifier)
        }
        return (lists, identifiers)
    }

    private func removeLists(except keep: Set<String>) async {
        guard let store else { return }
        for identifier in await store.availableIdentifiers() ?? [] where !keep.contains(identifier) {
            try? await store.removeContentRuleList(forIdentifier: identifier)
        }
    }

    private func use(_ new: [WKContentRuleList]) {
        lists = new
        generation += 1
        for tab in Browser.shared.windows.flatMap(\.allTabs) { tab.updateBlocking() }
    }

    func apply(to controller: WKUserContentController) {
        for list in lists { controller.add(list) }
        applied.setObject(NSNumber(value: generation), forKey: controller)
    }

    /// Whether a page still uses an older set of lists.
    func needsRefresh(_ controller: WKUserContentController) -> Bool {
        applied.object(forKey: controller)?.intValue != generation && isEnabled
    }
}

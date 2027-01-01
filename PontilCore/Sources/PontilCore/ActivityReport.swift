import Foundation

/// What Pontil uses and blocks at one moment, as the Activity window shows it. It is made on request, and never stored or sent.
public struct ActivityReport: Sendable, Equatable {
    /// One process, or several that do the same job. `nil` means it couldn't be measured.
    public struct Part: Sendable, Equatable, Identifiable {
        public enum Kind: String, Sendable, CaseIterable { case app, graphics, network, spare, other }
        public var kind: Kind
        public var count: Int
        public var memory: Int64?
        /// The share of one processor core since the last look.
        public var processor: Double?
        public var id: Kind { kind }

        public init(kind: Kind, count: Int = 1, memory: Int64?, processor: Double? = nil) {
            self.kind = kind
            self.count = count
            self.memory = memory
            self.processor = processor
        }

        public var name: String {
            switch kind {
            case .app: "Pontil itself"
            case .graphics: "Graphics and video"
            case .network: "Network"
            case .spare: "Extensions, and pages kept ready"
            case .other: "Other helpers"
            }
        }
    }

    public struct Page: Sendable, Equatable, Identifiable {
        public var id: UUID
        /// Empty for private windows.
        public var title: String
        public var site: String
        public var isPrivate: Bool
        public var isAwake: Bool
        /// Pages of one site can share a process, whose memory then counts once.
        public var process: Int32?
        public var memory: Int64?
        public var processor: Double?
        public var blocked: Int

        public init(
            id: UUID = UUID(), title: String, site: String, isPrivate: Bool = false, isAwake: Bool, process: Int32? = nil, memory: Int64? = nil, processor: Double? = nil, blocked: Int = 0
        ) {
            self.id = id
            self.title = title
            self.site = site
            self.isPrivate = isPrivate
            self.isAwake = isAwake
            self.process = process
            self.memory = memory
            self.processor = processor
            self.blocked = blocked
        }

        public var name: String { isPrivate ? "Private tab" : title.isEmpty ? site : title }
    }

    /// A name with a number, such as a block list and its rules. `nil` means the number isn't known yet.
    public struct Count: Sendable, Equatable, Identifiable {
        public var name: String
        public var count: Int?
        public var id: String { name }
        public init(_ name: String, _ count: Int?) {
            self.name = name
            self.count = count
        }
    }

    public var date: Date
    public var version: String
    public var system: String
    public var parts: [Part]
    /// Whether macOS listed every process that belongs to Pontil, or only the ones WebKit names.
    public var isEveryProcessKnown: Bool
    public var pages: [Page]
    public var blocksAds: Bool
    public var lists: [Count]
    public var compiledLists: Int
    public var blockedSinceStart: Int
    public var servers: [Count]

    public init(
        date: Date, version: String, system: String, parts: [Part], isEveryProcessKnown: Bool, pages: [Page], blocksAds: Bool, lists: [Count], compiledLists: Int, blockedSinceStart: Int,
        servers: [Count]
    ) {
        self.date = date
        self.version = version
        self.system = system
        self.parts = parts
        self.isEveryProcessKnown = isEveryProcessKnown
        self.pages = pages
        self.blocksAds = blocksAds
        self.lists = lists
        self.compiledLists = compiledLists
        self.blockedSinceStart = blockedSinceStart
        self.servers = servers
    }

    // MARK: Sums

    public var awake: [Page] { pages.filter(\.isAwake) }
    public var asleep: [Page] { pages.filter { !$0.isAwake } }
    public var blockedOnPages: Int { pages.reduce(0) { $0 + $1.blocked } }
    public var rules: Int { lists.reduce(0) { $0 + ($1.count ?? 0) } }

    /// The pages' processes, each once.
    private var pageProcesses: [Int32: Int64] {
        var found: [Int32: Int64] = [:]
        for page in pages { if let process = page.process, let memory = page.memory { found[process] = memory } }
        return found
    }
    public var pageProcessCount: Int { Set(pages.compactMap(\.process)).count }
    public var pageMemory: Int64? { pageProcesses.isEmpty && !awake.isEmpty ? nil : pageProcesses.values.reduce(0, +) }
    /// Everything that could be measured.
    public var totalMemory: Int64 { parts.reduce(pageMemory ?? 0) { $0 + ($1.memory ?? 0) } }

    /// Whether something is missing from the total.
    public var isIncomplete: Bool { parts.contains { $0.memory == nil } || awake.contains { $0.memory == nil } }

    /// What the numbers cover, in plain words.
    public var coverage: String {
        let base = isEveryProcessKnown
            ? "Counts Pontil and every process that macOS runs for it, each once, the way Activity Monitor measures memory."
            : "Counts Pontil, its network and graphics processes, and the process of each open page, each once, the way Activity Monitor measures memory. Extensions and processes that WebKit keeps ready are not included."
        return isIncomplete ? "\(base) Something couldn't be measured, so the real total may be higher." : base
    }

    // MARK: Words

    public static func size(_ bytes: Int64?) -> String { bytes?.formatted(.byteCount(style: .memory, spellsOutZero: false)) ?? "Not measured" }
    public static func share(_ processor: Double?) -> String {
        processor.map { $0.formatted(.percent.precision(.fractionLength(1))) } ?? "Not measured"
    }

    /// A plain receipt that can be copied, saved or printed.
    public func text(timeZone: TimeZone = .current) -> String {
        var style = Date.FormatStyle(date: .long, time: .standard)
        style.timeZone = timeZone
        var lines = ["PONTIL ACTIVITY", date.formatted(style), "Pontil \(version) on macOS \(system)", ""]

        lines.append("MEMORY")
        lines.append(Self.line("Total", Self.size(totalMemory)))
        for part in parts { lines.append(Self.line(part.count > 1 ? "  \(part.name) (\(part.count))" : "  \(part.name)", Self.size(part.memory))) }
        if !awake.isEmpty { lines.append(Self.line("  Open pages (\(pageProcessCount) \(pageProcessCount == 1 ? "process" : "processes"))", Self.size(pageMemory))) }
        lines += Self.wrapped(coverage) + [""]

        lines.append("TABS")
        lines.append(Self.line("Awake", awake.count.formatted()))
        lines.append(Self.line("Asleep, without a process", asleep.count.formatted()))
        for page in awake {
            lines.append(Self.line("  \(page.name)", Self.size(page.memory)))
            let details = [page.isPrivate ? "" : page.site, "processor \(Self.share(page.processor).lowercased())", "\(page.blocked.formatted()) blocked"].filter { !$0.isEmpty }
            lines.append("    \(details.joined(separator: ", "))")
        }
        lines.append("")

        lines.append("BLOCKING\(blocksAds ? "" : " (OFF)")")
        lines.append(Self.line("Rules", rules.formatted()))
        for list in lists { lines.append(Self.line("  \(list.name)", list.count?.formatted() ?? "Not counted yet")) }
        lines.append(Self.line("Rule sets WebKit runs", compiledLists.formatted()))
        lines.append(Self.line("Blocked on the open pages", blockedOnPages.formatted()))
        lines.append(Self.line("Blocked since Pontil opened", blockedSinceStart.formatted()))
        for server in servers { lines.append(Self.line("  \(server.name)", (server.count ?? 0).formatted())) }
        lines += ["", "Made on this Mac. Pontil doesn't store or send these numbers."]
        return lines.joined(separator: "\n") + "\n"
    }

    private static let width = 72

    /// A name on the left and its value on the right.
    static func line(_ name: String, _ value: String) -> String {
        let room = width - value.count - 2
        let short = name.count > room ? "\(name.prefix(max(room - 1, 1)))…" : name
        return short + String(repeating: " ", count: max(width - short.count - value.count, 2)) + value
    }

    private static func wrapped(_ text: String) -> [String] {
        var lines: [String] = [], current = ""
        for word in text.split(separator: " ") {
            if !current.isEmpty, current.count + word.count + 1 > width {
                lines.append(current)
                current = ""
            }
            current += current.isEmpty ? String(word) : " \(word)"
        }
        return current.isEmpty ? lines : lines + [current]
    }
}

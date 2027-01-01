import AppKit
import Observation
import PontilCore
import WebKit

@Observable
final class DownloadItem: Identifiable {
    enum State: Equatable { case running, paused, finished, failed(String), cancelled }

    let id: UUID
    let source: URL?
    let startedAt: Date
    let isPrivate: Bool
    fileprivate(set) var name: String
    fileprivate(set) var file: URL?
    fileprivate(set) var state = State.running
    fileprivate(set) var received: Int64 = 0
    fileprivate(set) var expected: Int64 = 0
    /// Whether the site lets a download go on from the middle.
    fileprivate(set) var canPause = false
    fileprivate(set) var speed = 0.0
    fileprivate(set) var secondsLeft: Double?
    fileprivate(set) var isStalled = false

    @ObservationIgnored fileprivate var download: WKDownload?
    @ObservationIgnored fileprivate var resumeData: Data?
    @ObservationIgnored fileprivate weak var webView: WKWebView?
    @ObservationIgnored fileprivate var page: URL?
    @ObservationIgnored fileprivate var meter = TransferMeter()
    /// What was here already when it went on. WebKit starts counting at zero and then jumps there.
    @ObservationIgnored fileprivate var startedFrom: Int64 = 0
    /// Counts the tries, so an earlier one that only begins now can't take the place of a later one.
    @ObservationIgnored fileprivate var attempt = 0

    init(source: URL?, name: String, page: URL? = nil, isPrivate: Bool = false, id: UUID = UUID(), startedAt: Date = .now) {
        self.source = source
        self.name = name
        self.page = page
        self.isPrivate = isPrivate
        self.id = id
        self.startedAt = startedAt
    }

    var isActive: Bool { state == .running }
    var hasFailed: Bool { if case .failed = state { true } else { false } }
    var canRetry: Bool { source?.isWeb == true }
    var fraction: Double? { expected > 0 ? min(1, Double(received) / Double(expected)) : nil }
    var exists: Bool { file.map { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } ?? false }

    /// “12.3 MB of 50 MB · 4.2 MB/s · 9 seconds left”
    var status: String {
        func size(_ bytes: Int64) -> String { bytes.formatted(.byteCount(style: .file)) }
        let amount = expected > 0 ? "\(size(received)) of \(size(expected))" : size(received)
        switch state {
        case .running:
            if received == 0 { return isStalled ? "Waiting for the site…" : expected > 0 ? "Starting… \(size(expected))" : "Starting…" }
            if isStalled { return "\(amount) · Waiting for the site…" }
            return [amount, speed > 0 ? "\(size(Int64(speed)))/s" : nil, secondsLeft.map(TransferMeter.timeLeft)].compactMap(\.self).joined(separator: " · ")
        case .paused: return "Paused · \(amount)"
        case .finished: return exists ? "\(size(received)) · \(startedAt.formatted(.relative(presentation: .named)))" : "Moved or deleted"
        case .failed(let reason): return reason
        case .cancelled: return "Cancelled"
        }
    }
}

/// Runs downloads and remembers them.
@Observable
final class DownloadCenter: NSObject, WKDownloadDelegate {
    private(set) var items: [DownloadItem] = []
    /// Counts up whenever a download starts, so windows can draw attention to it.
    private(set) var startCount = 0
    @ObservationIgnored private var store: URL?
    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private var helper: WKWebView?

    var active: [DownloadItem] { items.filter(\.isActive) }
    /// Whether the button is worth showing: something was downloaded since Pontil opened, or is waiting to go on.
    var isInUse: Bool { startCount > 0 && !items.isEmpty || items.contains { $0.isActive || $0.state == .paused } }
    var overallFraction: Double? {
        let running = active.filter { $0.expected > 0 }
        guard !running.isEmpty else { return nil }
        return Double(running.reduce(0) { $0 + $1.received }) / Double(running.reduce(0) { $0 + $1.expected })
    }

    // MARK: Starting

    func track(_ download: WKDownload, from tab: Tab?) {
        let link = download.originalRequest?.url, name = link?.lastPathComponent.removingPercentEncoding ?? ""
        let item = DownloadItem(source: link, name: name.isEmpty || name == "/" ? link?.displayHost ?? "Download" : name, page: tab?.url, isPrivate: tab?.isPrivate == true)
        item.webView = tab?.webView
        items.insert(item, at: 0)
        attach(download, to: item)
        startCount += 1
        (tab?.window ?? Browser.shared.activeWindow)?.showDownloads()
        // A tab that opened only to start a download has nothing to show.
        if let tab, tab.webView?.backForwardList.currentItem == nil, let window = tab.window, tab.failure == nil {
            if window.peek === tab { window.closePeek() } else if window.contains(tab) { window.close(tab, isAgreed: true) }
        }
    }

    private func attach(_ download: WKDownload, to item: DownloadItem) {
        item.download = download
        item.state = .running
        item.meter = TransferMeter()
        item.startedFrom = item.received
        item.isStalled = false
        download.delegate = self
        guard ticker == nil else { return }
        // Looking four times a second is smoother and far cheaper than hearing about every packet.
        ticker = Task { [weak self] in
            while let self, !Task.isCancelled, self.tick() { try? await Task.sleep(for: .milliseconds(250)) }
            self?.ticker = nil
            self?.helper = nil
        }
    }

    /// Returns `false` when there is nothing left to watch.
    private func tick() -> Bool {
        let now = ProcessInfo.processInfo.systemUptime, running = active
        for item in running {
            guard let progress = item.download?.progress else { continue }
            let received = max(0, progress.completedUnitCount)
            guard received >= item.startedFrom else { continue }
            if received != item.received { item.received = received }
            if progress.totalUnitCount > 0, progress.totalUnitCount != item.expected { item.expected = progress.totalUnitCount }
            item.meter.add(received, at: now)
            item.speed = item.meter.speed
            item.secondsLeft = item.meter.secondsLeft(received: received, expected: item.expected)
            if item.isStalled != item.meter.isStalled { item.isStalled = item.meter.isStalled }
        }
        NSApp.dockTile.badgeLabel = running.isEmpty ? nil : String(running.count)
        return !running.isEmpty
    }

    private func item(for download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let item = item(for: download)
        if let file = item?.file, item?.resumeData != nil { return file }
        item?.expected = max(response.expectedContentLength, 0)
        if let http = response as? HTTPURLResponse {
            // Going on later only works if the site can send part of a file, and can tell that it is still the same file.
            let isSame = http.value(forHTTPHeaderField: "ETag") != nil || http.value(forHTTPHeaderField: "Last-Modified") != nil
            item?.canPause = http.value(forHTTPHeaderField: "Accept-Ranges")?.lowercased().contains("bytes") == true && isSame
        }
        let destination: URL
        if Browser.shared.settings.asksWhereToSave {
            let panel = NSSavePanel()
            panel.nameFieldStringValue = suggestedFilename
            panel.directoryURL = Self.folder
            guard panel.runModal() == .OK, let chosen = panel.url else {
                items.removeAll { $0 === item }
                return nil
            }
            // WebKit never replaces a file. The panel has already asked, so make way for the new one.
            try? FileManager.default.removeItem(at: chosen)
            destination = chosen
        } else {
            destination = await Self.place(suggestedFilename, in: Self.folder)
        }
        item?.file = destination
        item?.name = destination.lastPathComponent
        return destination
    }

    /// The chosen folder, or Downloads when it does not exist on this Mac.
    static var folder: URL {
        if let test = Demo.dataFolder { return test }
        let chosen = Browser.shared.settings.downloadFolder
        var isFolder: ObjCBool = false
        guard !chosen.isEmpty, FileManager.default.fileExists(atPath: chosen, isDirectory: &isFolder), isFolder.boolValue else {
            return .downloadsDirectory
        }
        return URL(filePath: chosen, directoryHint: .isDirectory)
    }

    /// The first time, macOS asks whether Pontil may use the folder, and whoever touches it waits for the answer. That must
    /// not be the main thread, or the whole browser stands still.
    @concurrent private static func place(_ name: String, in folder: URL) async -> URL {
        _ = try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
        return freeName(for: name, in: folder)
    }

    /// "report.pdf", then "report 2.pdf", and so on. Never replaces a file.
    nonisolated static func freeName(for suggested: String, in folder: URL) -> URL {
        var name = suggested.replacing("/", with: "-").replacing(":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        if name.isEmpty { name = "Download" }
        if name.utf8.count > 240 {
            let ending = (name as NSString).pathExtension
            name = String(name.prefix(100)) + (ending.isEmpty ? "" : ".\(ending)")
        }
        let base = (name as NSString).deletingPathExtension, ending = (name as NSString).pathExtension
        var candidate = folder.appending(path: name), number = 2
        while FileManager.default.fileExists(atPath: candidate.path(percentEncoded: false)) {
            candidate = folder.appending(path: ending.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ending)")
            number += 1
        }
        return candidate
    }

    // MARK: Ending

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        quarantine(item)
        item.resumeData = nil
        if let path = item.file?.path(percentEncoded: false) {
            if let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64 { item.received = size }
            // Makes the Downloads stack in the Dock bounce.
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: path)
        }
        finish(item, .finished)
        if !NSApp.isActive { NSApp.requestUserAttention(.informationalRequest) }
    }

    /// Marks the file as coming from the internet, so macOS checks it for malware before it first opens.
    private func quarantine(_ item: DownloadItem) {
        guard var file = item.file else { return }
        var mark: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Pontil", kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String,
            kLSQuarantineTimeStampKey as String: Date.now,
        ]
        if let id = Bundle.main.bundleIdentifier { mark[kLSQuarantineAgentBundleIdentifierKey as String] = id }
        // macOS keeps these addresses in a log, which a private window must not leave behind.
        if !item.isPrivate {
            mark[kLSQuarantineDataURLKey as String] = item.source
            mark[kLSQuarantineOriginURLKey as String] = item.page
        }
        var values = URLResourceValues()
        values.quarantineProperties = mark
        do { try file.setResourceValues(values) } catch { NSLog("Pontil could not mark a download: \(error)") }
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        guard let item = item(for: download) else { return }
        if item.state == .cancelled { return finish(item, .cancelled) }
        item.resumeData = resumeData ?? item.resumeData
        if item.state == .paused { return }
        // A lost connection can be picked up again. Everything else has to start over.
        if resumeData != nil, (error as NSError).domain == NSURLErrorDomain { return finish(item, .paused) }
        finish(item, .failed(Self.explain(error)))
    }

    private static func explain(_ error: any Error) -> String {
        let error = error as NSError
        switch (error.domain, error.code) {
        case (NSURLErrorDomain, NSURLErrorNotConnectedToInternet), (NSURLErrorDomain, NSURLErrorNetworkConnectionLost): return "The connection was lost. Try again."
        case (NSURLErrorDomain, NSURLErrorTimedOut): return "The site took too long. Try again."
        case (NSURLErrorDomain, NSURLErrorCannotCreateFile), (NSURLErrorDomain, NSURLErrorCannotWriteToFile), (NSURLErrorDomain, NSURLErrorCannotOpenFile):
            return "The file couldn't be saved. Check the folder and the free space."
        default: return error.localizedDescription
        }
    }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.state = state
        item.download = nil
        item.speed = 0
        item.secondsLeft = nil
        item.isStalled = false
        remember()
    }

    // MARK: Actions

    func pause(_ item: DownloadItem) {
        guard item.canPause, item.isActive else { return }
        Task { await stop(item) }
    }

    /// Ends the transfer, but keeps what is needed to go on later.
    private func stop(_ item: DownloadItem) async {
        guard let download = item.download else { return }
        item.state = .paused
        if let data = await download.cancel() { item.resumeData = data }
        // Cancelled, or already finished, in the meantime.
        guard item.state == .paused else { return }
        finish(item, item.resumeData == nil ? .failed("This download can't go on where it stopped. Try again.") : .paused)
    }

    func cancel(_ item: DownloadItem) {
        let download = item.download, file = item.file
        item.state = .cancelled
        Task {
            _ = await download?.cancel()
            item.resumeData = nil
            // Half a file is of no use to anybody.
            if let file { try? FileManager.default.removeItem(at: file) }
            item.received = 0
            finish(item, .cancelled)
        }
    }

    func resume(_ item: DownloadItem) {
        guard let data = item.resumeData else { return retry(item) }
        item.state = .running
        item.attempt += 1
        let attempt = item.attempt
        webView(for: item).resumeDownload(fromResumeData: data) { [weak self] download in self?.began(download, for: item, attempt) }
    }

    func retry(_ item: DownloadItem) {
        guard let source = item.source, source.isWeb, !item.isActive else { return }
        item.resumeData = nil
        item.file = nil
        item.received = 0
        item.expected = 0
        item.state = .running
        item.attempt += 1
        let attempt = item.attempt
        startCount += 1
        webView(for: item).startDownload(using: URLRequest(url: source)) { [weak self] download in self?.began(download, for: item, attempt) }
    }

    /// WebKit asks where the file goes right after this. Nobody would answer if the download got its delegate any later,
    /// and it would never move, so this must not wait for anything.
    private func began(_ download: WKDownload, for item: DownloadItem, _ attempt: Int) {
        if item.isActive, item.attempt == attempt {
            attach(download, to: item)
        } else {
            // Cancelled in the moment before it began.
            download.cancel { _ in }
        }
    }

    /// Any web view with the right cookies can carry on a download, even after its page is gone.
    private func webView(for item: DownloadItem) -> WKWebView {
        if let view = item.webView { return view }
        if let view = Browser.shared.windows.first(where: { $0.isPrivate == item.isPrivate })?.currentTab?.webView { return view }
        if item.isPrivate {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            return WKWebView(frame: .zero, configuration: configuration)
        }
        let view = helper ?? WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        helper = view
        return view
    }

    func remove(_ item: DownloadItem) {
        guard !item.isActive else { return }
        if item.state == .paused, let file = item.file { try? FileManager.default.removeItem(at: file) }
        items.removeAll { $0.id == item.id }
        remember()
    }

    func clearFinished() {
        items.removeAll { !$0.isActive && $0.state != .paused }
        remember()
    }

    /// Forgets what was downloaded after a date, along with the rest of the history.
    func clear(since date: Date?) {
        items.removeAll { !$0.isActive && $0.state != .paused && $0.startedAt >= date ?? .distantPast }
        remember()
    }

    /// The last private window closed.
    func forgetPrivate() { items.removeAll { $0.isPrivate && !$0.isActive } }

    func open(_ item: DownloadItem) { if let file = item.file { NSWorkspace.shared.open(file) } }
    func reveal(_ item: DownloadItem) { if let file = item.file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
    func trash(_ item: DownloadItem) { if let file = item.file { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) } }

    // MARK: Remembering

    private struct Record: Codable {
        var id: UUID
        var name: String
        var source: URL?
        var page: URL?
        var file: URL?
        var received: Int64
        var expected: Int64
        var startedAt: Date
        var state: String
        var reason: String?
        var resumeData: Data?
    }

    func restore(from folder: URL) {
        let store = folder.appending(path: "Downloads.json")
        self.store = store
        guard let data = try? Data(contentsOf: store), let records = try? JSONDecoder().decode([Record].self, from: data) else { return }
        items += records.map { record in
            let item = DownloadItem(source: record.source, name: record.name, page: record.page, id: record.id, startedAt: record.startedAt)
            item.file = record.file
            item.received = record.received
            item.expected = record.expected
            item.resumeData = record.resumeData
            item.canPause = record.resumeData != nil
            item.state = switch record.state {
            case "finished": .finished
            case "paused": .paused
            case "cancelled": .cancelled
            default: .failed(record.reason ?? "This download stopped when Pontil quit.")
            }
            return item
        }
    }

    private func remember() {
        guard let store else { return }
        let records = items.filter { !$0.isPrivate }.prefix(200).map { item in
            var record = Record(
                id: item.id, name: item.name, source: item.source, page: item.page, file: item.file, received: item.received, expected: item.expected, startedAt: item.startedAt, state: "stopped",
                resumeData: item.resumeData)
            switch item.state {
            case .finished: record.state = "finished"
            case .paused: record.state = "paused"
            case .cancelled: record.state = "cancelled"
            case .failed(let reason): record.reason = reason
            case .running: break
            }
            return record
        }
        try? JSONEncoder().encode(Array(records)).write(to: store, options: .atomic)
    }

    /// Before Pontil quits, everything that can go on later is paused.
    func pauseAll() async {
        for item in active where item.canPause { await stop(item) }
        for item in active {
            _ = await item.download?.cancel()
            if let file = item.file { try? FileManager.default.removeItem(at: file) }
            finish(item, .failed("This download stopped when Pontil quit."))
        }
        remember()
    }
}

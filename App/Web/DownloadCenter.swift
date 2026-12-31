import AppKit
import Observation
import WebKit

@Observable
final class DownloadItem: Identifiable {
    enum State: Equatable { case running, finished, failed(String), cancelled }

    let id = UUID()
    let source: URL?
    fileprivate(set) var name: String
    fileprivate(set) var file: URL?
    fileprivate(set) var state = State.running
    fileprivate(set) var received: Int64 = 0
    fileprivate(set) var expected: Int64 = 0
    fileprivate(set) var canResume = false
    let startedAt = Date.now

    @ObservationIgnored fileprivate var download: WKDownload?
    @ObservationIgnored fileprivate var resumeData: Data?
    @ObservationIgnored fileprivate weak var webView: WKWebView?
    @ObservationIgnored fileprivate var isPrivate = false
    @ObservationIgnored fileprivate var page: URL?
    @ObservationIgnored fileprivate var observation: NSKeyValueObservation?

    init(source: URL?, name: String) {
        self.source = source
        self.name = name
    }

    var isActive: Bool { state == .running }
    var fraction: Double? { expected > 0 ? min(1, Double(received) / Double(expected)) : nil }
    var status: String {
        let size = received.formatted(.byteCount(style: .file))
        return switch state {
        case .running: expected > 0 ? "\(size) of \(expected.formatted(.byteCount(style: .file)))" : size
        case .finished: size
        case .failed(let reason): reason
        case .cancelled: "Stopped"
        }
    }
    var exists: Bool { file.map { FileManager.default.fileExists(atPath: $0.path(percentEncoded: false)) } ?? false }
}

/// Runs downloads and remembers the ones from this session.
@Observable
final class DownloadCenter: NSObject, WKDownloadDelegate {
    private(set) var items: [DownloadItem] = []
    /// Counts up whenever a download starts, so windows can draw attention to it.
    private(set) var startCount = 0

    var active: [DownloadItem] { items.filter(\.isActive) }
    var overallFraction: Double? {
        let running = active.filter { $0.expected > 0 }
        guard !running.isEmpty else { return nil }
        return Double(running.reduce(0) { $0 + $1.received }) / Double(running.reduce(0) { $0 + $1.expected })
    }

    func track(_ download: WKDownload, from tab: Tab?) {
        let item = DownloadItem(source: download.originalRequest?.url, name: download.originalRequest?.url?.lastPathComponent ?? "Download")
        items.insert(item, at: 0)
        attach(download, to: item)
        item.webView = tab?.webView
        item.isPrivate = tab?.isPrivate == true
        item.page = tab?.url
        startCount += 1
        // A tab that opened only to start a download has nothing to show.
        if let tab, tab.webView?.backForwardList.currentItem == nil, let window = tab.window, tab.failure == nil {
            if window.peek === tab { window.closePeek() } else if window.contains(tab) { window.close(tab, isAgreed: true) }
        }
    }

    private func attach(_ download: WKDownload, to item: DownloadItem) {
        item.download = download
        item.state = .running
        download.delegate = self
        item.observation = download.progress.observe(\.completedUnitCount) { [weak item] progress, _ in
            let received = progress.completedUnitCount, expected = progress.totalUnitCount
            Task { @MainActor in
                item?.received = received
                item?.expected = max(expected, 0)
            }
        }
    }

    private func item(for download: WKDownload) -> DownloadItem? { items.first { $0.download === download } }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let item = item(for: download)
        if let file = item?.file, item?.resumeData != nil { return file }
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
            destination = Self.freeName(for: suggestedFilename, in: Self.folder)
        }
        item?.file = destination
        item?.name = destination.lastPathComponent
        item?.expected = max(response.expectedContentLength, 0)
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

    /// "report.pdf", then "report 2.pdf", and so on. Never replaces a file.
    static func freeName(for suggested: String, in folder: URL) -> URL {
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

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        quarantine(item)
        finish(item, .finished)
        if let path = item.file?.path(percentEncoded: false) {
            if let size = try? FileManager.default.attributesOfItem(atPath: path)[.size] as? Int64 { item.received = size }
            // Makes the Downloads stack in the Dock bounce.
            DistributedNotificationCenter.default().post(name: .init("com.apple.DownloadFileFinished"), object: path)
        }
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
        item.resumeData = resumeData
        item.canResume = resumeData != nil
        if item.state == .cancelled { return finish(item, .cancelled) }
        finish(item, .failed(error.localizedDescription))
    }

    private func finish(_ item: DownloadItem, _ state: DownloadItem.State) {
        item.state = state
        item.download = nil
        item.observation = nil
    }

    func cancel(_ item: DownloadItem) {
        guard let download = item.download else { return }
        item.state = .cancelled
        Task {
            let data = await download.cancel()
            item.resumeData = data
            item.canResume = data != nil
            finish(item, .cancelled)
        }
    }

    func resume(_ item: DownloadItem) {
        guard let data = item.resumeData, let webView = item.webView ?? Browser.shared.activeWindow?.currentTab?.webView else { return }
        item.canResume = false
        item.state = .running
        Task { attach(await webView.resumeDownload(fromResumeData: data), to: item) }
    }

    func remove(_ item: DownloadItem) { if !item.isActive { items.removeAll { $0.id == item.id } } }
    func clearFinished() { items.removeAll { !$0.isActive } }

    func open(_ item: DownloadItem) { if let file = item.file { NSWorkspace.shared.open(file) } }
    func reveal(_ item: DownloadItem) { if let file = item.file { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
}

import AppKit
import Observation
import PontilCore

/// Keeps Pontil up to date. Once a day it reads one small signed file from the newest release on GitHub. A newer
/// version is downloaded, checked, and put in place when Pontil quits. Nothing about the person or the Mac is sent.
@Observable
final class Updater {
    static let shared = Updater()

    enum Stage: Equatable {
        case idle, checking
        case loading(String)
        /// Unpacked, checked and waiting for Pontil to quit.
        case ready(String)
        /// Pontil can't replace itself where it is, such as on the disk image or in a folder of another user.
        case manual(String)
    }

    private(set) var stage = Stage.idle
    /// Set while Pontil quits only to open again as the new version.
    private(set) var restarts = false
    @ObservationIgnored private var lastTry = Date.distantPast
    @ObservationIgnored private let folder = Browser.shared.folder.appending(path: "Update", directoryHint: .isDirectory)

    static var currentVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0" }

    /// The public half of the key that signs releases. A copy built without it never updates itself.
    private static let key: Data? = Bundle.main.url(forResource: "UpdateKey", withExtension: "txt")
        .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        .flatMap { Data(base64Encoded: $0.trimmingCharacters(in: .whitespacesAndNewlines)) }

    /// Releases can be tried from a folder before they are published. They still need the right signature.
    private static var source: URL {
        UserDefaults.standard.string(forKey: "updateFolder").map { URL(filePath: $0, directoryHint: .isDirectory) } ?? Links.releases
    }

    var status: String {
        switch stage {
        case .idle: "You have version \(Self.currentVersion)"
        case .checking: "Checking…"
        case .loading(let version): "Downloading version \(version)…"
        case .ready(let version): "Version \(version) is ready"
        case .manual(let version): "Version \(version) is out"
        }
    }

    /// The words for the button in the sidebar, or nil while there is nothing to do.
    var offer: String? {
        switch stage {
        case .ready: "Restart to Update"
        case .manual(let version): "Get Pontil \(version)"
        default: nil
        }
    }

    // MARK: Looking

    func check(isManual: Bool) async {
        if offer != nil {
            if isManual { act() }
            return
        }
        guard stage == .idle else { return }
        let defaults = UserDefaults.standard
        if !isManual {
            guard Demo.dataFolder == nil, Browser.shared.settings.checksForUpdates,
                defaults.double(forKey: "lastUpdateCheck") < Date.now.timeIntervalSince1970 - 86_400, lastTry.timeIntervalSinceNow < -3_600
            else { return }
            lastTry = .now
        }
        stage = .checking
        do {
            guard let key = Self.key else { throw UpdateProblem.unsigned }
            let update = try Update.read(try await Self.load(Self.source.appending(path: "update.json")), key: key)
            defaults.set(Date.now.timeIntervalSince1970, forKey: "lastUpdateCheck")
            guard update.isNewer(than: Self.currentVersion) else {
                stage = .idle
                if isManual { Self.tell("Pontil is up to date.", "You have version \(Self.currentVersion).") }
                return
            }
            guard update.runs(on: ProcessInfo.processInfo.operatingSystemVersion) else {
                stage = .idle
                if isManual { Self.tell("Pontil \(update.version) needs macOS \(update.system).", "Update macOS first. Until then you can keep using this version.") }
                return
            }
            guard Self.canReplaceItself else {
                stage = .manual(update.version)
                return
            }
            stage = .loading(update.version)
            try await Self.fetch(update, from: Self.source, into: folder)
            stage = .ready(update.version)
        } catch {
            stage = .idle
            if isManual { Self.tell("Pontil couldn't update.", (error as? UpdateProblem)?.errorDescription ?? "Check your connection and try again.") }
        }
    }

    private static func tell(_ message: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.runModal()
    }

    private static var canReplaceItself: Bool {
        let app = Bundle.main.bundleURL, files = FileManager.default
        // An app opened straight from a download runs from a read-only copy at a random place.
        return !app.path().contains("/AppTranslocation/") && files.isWritableFile(atPath: app.path(percentEncoded: false))
            && files.isWritableFile(atPath: app.deletingLastPathComponent().path(percentEncoded: false))
    }

    // MARK: Fetching

    private nonisolated static func request(_ url: URL) -> URLRequest { URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60) }

    @concurrent private nonisolated static func load(_ url: URL) async throws -> Data {
        if url.isFileURL { return try Data(contentsOf: url) }
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: request(url))
        if let response = response as? HTTPURLResponse, response.statusCode != 200 { throw URLError(.badServerResponse) }
        return data
    }

    private nonisolated static func staged(in folder: URL) -> URL {
        // Without ".app" at the end, so macOS doesn't list it as a second Pontil.
        folder.appending(path: "Pontil.waiting", directoryHint: .isDirectory)
    }

    /// Downloads the disk image, compares it with the signed digest, and unpacks the app in it.
    @concurrent private nonisolated static func fetch(_ update: Update, from source: URL, into folder: URL) async throws {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let image = folder.appending(path: update.file), disk = folder.appending(path: "Disk", directoryHint: .isDirectory)
        defer { try? files.removeItem(at: image) }

        if source.isFileURL {
            try files.copyItem(at: source.appending(path: update.file), to: image)
        } else {
            let session = URLSession(configuration: .ephemeral)
            defer { session.finishTasksAndInvalidate() }
            let (temporary, response) = try await session.download(for: request(source.appending(path: update.file)))
            if let response = response as? HTTPURLResponse, response.statusCode != 200 { throw URLError(.badServerResponse) }
            try files.moveItem(at: temporary, to: image)
        }
        guard try update.matches(image) else { throw UpdateProblem.damaged }

        try files.createDirectory(at: disk, withIntermediateDirectories: true)
        let place = disk.path(percentEncoded: false)
        guard await run("/usr/bin/hdiutil", ["attach", "-quiet", "-readonly", "-nobrowse", "-noautoopen", "-mountpoint", place, image.path(percentEncoded: false)])
        else { throw UpdateProblem.notOpened }
        let app = staged(in: folder)
        let isCopied = await run("/usr/bin/ditto", [disk.appending(path: "Pontil.app").path(percentEncoded: false), app.path(percentEncoded: false)])
        if !(await run("/usr/bin/hdiutil", ["detach", "-quiet", place])) { _ = await run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", place]) }
        guard isCopied, isPontil(app, version: update.version) else {
            try? files.removeItem(at: app)
            throw UpdateProblem.damaged
        }
        // macOS marks every file that a browser saves. This one was just checked against the developer's signature,
        // and with the mark, macOS would refuse to open the updated Pontil.
        _ = await run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", app.path(percentEncoded: false)])
    }

    private nonisolated static func isPontil(_ app: URL, version: String) -> Bool {
        guard let data = try? Data(contentsOf: app.appending(path: "Contents/Info.plist")),
            let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
            info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier, info["CFBundleShortVersionString"] as? String == version
        else { return false }
        var code: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code else { return false }
        return SecStaticCodeCheckValidity(code, flags, nil) == errSecSuccess
    }

    private nonisolated static func run(_ tool: String, _ arguments: [String]) async -> Bool {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        return await withCheckedContinuation { continuation in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus == 0) }
            do { try process.run() } catch {
                process.terminationHandler = nil
                continuation.resume(returning: false)
            }
        }
    }

    // MARK: Installing

    func act() {
        switch stage {
        case .ready:
            restarts = true
            NSApp.terminate(nil)
        case .manual: (Browser.shared.regularWindow ?? Browser.shared.openWindow()).open(Links.latestRelease, in: .newTab)
        default: break
        }
    }

    func cancelRestart() { restarts = false }

    /// Runs last while Pontil quits. The new version takes the place of the old one in a single step, so there is
    /// always a whole Pontil. Returns false if Pontil should stay open to tell the person that it didn't work.
    func finish() -> Bool {
        guard case .ready = stage else { return true }
        let app = Bundle.main.bundleURL
        do {
            _ = try FileManager.default.replaceItemAt(app, withItemAt: Self.staged(in: folder), options: .usingNewMetadataOnly)
            try? FileManager.default.removeItem(at: folder)
            stage = .idle
        } catch {
            guard restarts else { return true }
            restarts = false
            Task { self.explainAccess() }
            return false
        }
        if restarts { reopen(app) }
        return true
    }

    private func reopen(_ app: URL) {
        UserDefaults.standard.set(true, forKey: "opensAfterUpdate")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        // Waits until this copy is gone, then opens the new one.
        process.arguments = ["-c", "while /bin/kill -0 \"$0\" 2>/dev/null; do /bin/sleep 0.1; done; /usr/bin/open \"$1\"", String(getpid()), app.path(percentEncoded: false)]
        try? process.run()
    }

    private func explainAccess() {
        let alert = NSAlert()
        alert.messageText = "macOS didn't let Pontil replace itself."
        alert.informativeText = "Turn on Pontil in System Settings › Privacy & Security › App Management, then choose Restart to Update again."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        if alert.runModal() == .alertFirstButtonReturn, let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AppBundles") {
            NSWorkspace.shared.open(url)
        }
    }
}

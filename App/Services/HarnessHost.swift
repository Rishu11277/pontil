import CryptoKit
import Foundation
import Observation
import PontilCore
import Security

/// Installs, finds and starts Claude Code or Codex. Both are their makers' own programs, unchanged, with their own login.
@Observable
final class HarnessHost {
    enum State: Equatable {
        case unknown, missing
        /// How much is done, or nil while that isn't known.
        case installing(Double?)
        case signedOut, signingIn, ready
        case failed(String)
    }

    nonisolated struct Problem: LocalizedError {
        var text: String
        var errorDescription: String? { text }
    }

    let harness: Harness
    private(set) var state = State.unknown
    private(set) var version = ""
    /// Whether Pontil installed it. Otherwise it was there before and takes care of itself.
    private(set) var isOurs = false
    private(set) var models: [ModelHub.Model] = []
    @ObservationIgnored private var program: URL?
    @ObservationIgnored private var features = ""
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var login: Running?
    /// The page for signing in, in case it didn't open by itself.
    private(set) var loginPage: URL?

    init(_ harness: Harness) {
        self.harness = harness
        models = harness == .claude ? [.init(id: "fable", name: "Fable"), .init(id: "opus", name: "Opus"), .init(id: "sonnet", name: "Sonnet"), .init(id: "haiku", name: "Haiku")] : []
    }

    var isInstalled: Bool { [.signedOut, .signingIn, .ready].contains(state) }

    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "Pontil/Harnesses", directoryHint: .isDirectory) }
    private var ourFolder: URL { Self.folder.appending(path: harness.rawValue, directoryHint: .isDirectory) }
    private var ourProgram: URL { ourFolder.appending(path: harness.program) }
    /// An empty place to start it in, so that it finds nothing around it.
    private static func workFolder() throws -> URL {
        let folder = folder.appending(path: "Work", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    // MARK: Finding it

    /// Looks for it and asks it whether someone is signed in.
    func check() async {
        if case .installing = state { return }
        if state == .signingIn { return }
        let home = NSHomeDirectory(), own = ourProgram
        let places = harness.usualPlaces(home: home).map { URL(filePath: $0) }
        guard let found = ([own] + places).first(where: { FileManager.default.isExecutableFile(atPath: $0.path(percentEncoded: false)) }) else {
            (program, state) = (nil, .missing)
            return
        }
        (program, isOurs) = (found, found == own)
        guard let about = await run(["--version"]), about.status == 0 else {
            state = .failed("\(harness.name) doesn't start. Install it again.")
            return
        }
        version = about.output.firstMatch(of: /\d+\.\d+[.\d]*/).map { String($0.0) } ?? ""
        let answer = await run(harness.statusArguments)
        state = harness.isLoggedIn(answer?.output ?? "", status: answer?.status ?? 1) ? .ready : .signedOut
        if harness == .codex { await learnCodex() }
    }

    /// What this version of Codex can switch off, and which models it has.
    private func learnCodex() async {
        features = await run(["features", "list"])?.output ?? ""
        if let list = await run(["debug", "models"])?.output, let start = list.firstIndex(of: "{"), let reply = JSONValue(text: String(list[start...])) {
            models = ModelWire.models(in: reply).map { ModelHub.Model(id: $0.id, name: $0.name) }
        }
    }

    private func environment(toolKey: String = "") -> [String: String] {
        var all = harness.environment(ProcessInfo.processInfo.environment, home: NSHomeDirectory(), toolKey: toolKey)
        // Some versions are scripts that need Node, which then lies right beside them.
        if let program { all["PATH"] = program.deletingLastPathComponent().path(percentEncoded: false) + ":/opt/homebrew/bin:/usr/local/bin:" + (all["PATH"] ?? "") }
        return all
    }

    private func run(_ arguments: [String]) async -> (output: String, status: Int32)? {
        guard let program, let folder = try? Self.workFolder() else { return nil }
        return await Self.run(program, arguments, environment: environment(), in: folder)
    }

    /// Lets a running program be stopped from anywhere.
    private nonisolated struct Running: @unchecked Sendable {
        let process: Process
        func stop() { if process.isRunning { process.terminate() } }
    }

    /// Hands a program its request. That can take as long as the program likes.
    private nonisolated struct Feed: @unchecked Sendable {
        let handle: FileHandle
        func send(_ data: Data) {
            try? handle.write(contentsOf: data)
            try? handle.close()
        }
    }

    /// Runs a command that ends by itself and returns what it printed. It gets 30 seconds, or as many as it needs for large files.
    @concurrent private static func run(_ program: URL, _ arguments: [String], environment: [String: String]? = nil, in folder: URL? = nil, seconds: Double = 30) async -> (output: String, status: Int32)? {
        let process = Process(), pipe = Pipe(), running = Running(process: process)
        process.executableURL = program
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let folder { process.currentDirectoryURL = folder }
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return nil }
        let guardian = Task {
            try await Task.sleep(for: .seconds(seconds))
            running.stop()
        }
        let data = (try? pipe.fileHandleForReading.readToEnd()) ?? Data()
        process.waitUntilExit()
        guardian.cancel()
        return (String(decoding: data, as: UTF8.self), process.terminationStatus)
    }

    // MARK: Installing

    /// Downloads the newest version from its maker, checks who signed it, and puts it into Pontil's own folder.
    func install() {
        guard job == nil else { return }
        state = .installing(nil)
        job = Task {
            do {
                try await fetch()
                state = .unknown
            } catch {
                state = Task.isCancelled ? .unknown : .failed((error as? Problem)?.text ?? "It couldn't be installed: \(error.localizedDescription)")
            }
            job = nil
            if state == .unknown { await check() }
        }
    }

    func cancelInstall() { job?.cancel() }

    func uninstall() async {
        guard isOurs else { return }
        try? FileManager.default.removeItem(at: ourFolder)
        (version, state) = ("", .unknown)
        await check()
    }

    private nonisolated static func json(_ url: URL) async throws -> JSONValue {
        let (data, response) = try await URLSession.shared.data(for: URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30))
        guard (response as? HTTPURLResponse)?.statusCode == 200, let reply = JSONValue(data) else { throw Problem(text: "The list of versions can't be read right now. Try again later.") }
        return reply
    }

    private func fetch() async throws {
        #if !arch(arm64)
            throw Problem(text: "This needs a Mac with Apple silicon.")
        #else
            var listing = try await Self.json(harness.listing)
            if let version = listing["version"]?.text, let exact = harness.macListing(version) { listing = try await Self.json(exact) }
            guard let file = listing["dist"]?["tarball"]?.text.flatMap(URL.init(string:)), file.scheme == "https", file.host() == "registry.npmjs.org", let sum = listing["dist"]?["integrity"]?.text, sum.hasPrefix("sha512-") else {
                throw Problem(text: "The newest version for this Mac can't be found right now.")
            }
            let archive = try await download(file)
            defer { try? FileManager.default.removeItem(at: archive) }
            try Task.checkCancellation()
            state = .installing(nil)
            try await Self.unpack(archive, sum: String(sum.dropFirst(7)), into: ourFolder, harness)
        #endif
    }

    private func download(_ url: URL) async throws -> URL {
        let kept = FileManager.default.temporaryDirectory.appending(path: "pontil-\(UUID().uuidString).tgz")
        let (ending, done) = AsyncThrowingStream<Void, any Error>.makeStream()
        let task = URLSession.shared.downloadTask(with: URLRequest(url: url, timeoutInterval: 120)) { file, response, error in
            do {
                if let error { throw error }
                guard (response as? HTTPURLResponse)?.statusCode == 200, let file else { throw Problem(text: "The download didn't work. Try again later.") }
                try FileManager.default.moveItem(at: file, to: kept)
                done.finish()
            } catch {
                done.finish(throwing: error)
            }
        }
        task.resume()
        let watch = Task {
            while !Task.isCancelled {
                state = .installing(task.progress.fractionCompleted)
                try await Task.sleep(for: .milliseconds(200))
            }
        }
        defer {
            watch.cancel()
            task.cancel()
        }
        for try await _ in ending {}
        try Task.checkCancellation()
        return kept
    }

    @concurrent private static func unpack(_ archive: URL, sum: String, into folder: URL, _ harness: Harness) async throws {
        let data = try Data(contentsOf: archive, options: .alwaysMapped)
        guard Data(SHA512.hash(data: data)).base64EncodedString() == sum else { throw Problem(text: "The download was damaged. Try again.") }
        let files = FileManager.default, fresh = folder.deletingLastPathComponent().appending(path: "\(harness.rawValue)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try files.createDirectory(at: fresh, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: fresh) }
        let result = await run(URL(filePath: "/usr/bin/tar"), ["-xzf", archive.path(percentEncoded: false), "-C", fresh.path(percentEncoded: false)], seconds: 300)
        let program = fresh.appending(path: harness.program)
        guard result?.status == 0, files.isExecutableFile(atPath: program.path(percentEncoded: false)) else { throw Problem(text: "The download couldn't be unpacked.") }
        guard isSigned(program, by: harness.team) else { throw Problem(text: "The program isn't signed by \(harness.maker), so it wasn't installed.") }
        try? files.removeItem(at: folder)
        try files.moveItem(at: fresh, to: folder)
    }

    /// Whether Apple vouches that the program comes unchanged from this developer.
    private nonisolated static func isSigned(_ program: URL, by team: String) -> Bool {
        var code: SecStaticCode?, wanted: SecRequirement?
        let rule = "anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
        guard SecStaticCodeCreateWithPath(program as CFURL, [], &code) == errSecSuccess, let code, SecRequirementCreateWithString(rule as CFString, [], &wanted) == errSecSuccess, let wanted else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate), wanted) == errSecSuccess
    }

    // MARK: Signing in

    /// Starts the program's own login, which opens its maker's page in the browser. Pontil never sees what happens there.
    func signIn(done: @escaping () -> Void = {}) {
        guard let program, state != .signingIn, let folder = try? Self.workFolder() else { return }
        let process = Process(), output = Pipe()
        process.executableURL = program
        process.arguments = harness.loginArguments
        process.environment = environment()
        process.currentDirectoryURL = folder
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = output
        do { try process.run() } catch {
            state = .failed("\(harness.name) doesn't start. Install it again.")
            return
        }
        loginPage = nil
        login = Running(process: process)
        state = .signingIn
        let pieces = Self.pieces(of: output)
        Task {
            var text = ""
            for await piece in pieces {
                text += String(decoding: piece, as: UTF8.self)
                if loginPage == nil, text.hasSuffix("\n") || text.contains(" > ") { loginPage = harness.loginPage(in: text) }
            }
            // The output ends with the program.
            guard login != nil else { return }
            login = nil
            loginPage = nil
            state = .unknown
            await check()
            if state == .ready { done() }
        }
    }

    func cancelSignIn() {
        let running = login
        login = nil
        loginPage = nil
        state = .signedOut
        running?.stop()
    }

    /// What a program prints, as it comes.
    private nonisolated static func pieces(of pipe: Pipe) -> AsyncStream<Data> {
        let (stream, feed) = AsyncStream<Data>.makeStream()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                feed.finish()
            } else {
                feed.yield(data)
            }
        }
        return stream
    }

    // MARK: Working

    /// Starts it with a request and hands over what it says. Ends when it is done, and stops it if the task is cancelled.
    func work(_ prompt: String, model: String, instructions: String, server: URL, toolKey: String, session: String?, isPrivate: Bool, heard: @escaping (Harness.News) -> Void) async throws {
        if program == nil { await check() }
        guard let program, state == .ready else { throw Problem(text: "\(harness.name) isn't ready. Open Settings to install it or to sign in.") }
        var arguments = harness.arguments(model: model, instructions: instructions, server: server, session: session, features: features)
        // A private window leaves nothing behind, not even in the program's own notes.
        if isPrivate { arguments.insert(harness == .claude ? "--no-session-persistence" : "--ephemeral", at: 1) }
        let process = Process(), input = Pipe(), output = Pipe(), errors = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment(toolKey: toolKey)
        process.currentDirectoryURL = try Self.workFolder()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors
        // A program that ends early must not take Pontil with it.
        let writer = input.fileHandleForWriting, words = Data(prompt.utf8), running = Running(process: process)
        _ = fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1)
        let pieces = Self.pieces(of: output), complaints = Self.pieces(of: errors)
        try process.run()
        let feed = Feed(handle: writer)
        Task.detached { feed.send(words) }
        // What it prints beside its answers only matters if it fails.
        let last = Task { () -> String in
            var text = ""
            for await piece in complaints { text = String((text + String(decoding: piece, as: UTF8.self)).suffix(4_000)) }
            return text.split(separator: "\n").last { !$0.localizedCaseInsensitiveContains("warning") }.map(String.init) ?? ""
        }
        var lines = LineBuffer(), isDone = false, failure: String?
        await withTaskCancellationHandler {
            for await piece in pieces {
                for line in lines.add(piece) {
                    for news in harness.news(line) {
                        switch news {
                        case .done: isDone = true
                        case .failed(let reason): failure = reason
                        default: heard(news)
                        }
                    }
                }
            }
        } onCancel: {
            running.stop()
        }
        try Task.checkCancellation()
        if let failure { throw Problem(text: explained(failure)) }
        if !isDone {
            let reason = await last.value
            throw Problem(text: explained(reason.isEmpty ? "\(harness.name) stopped before it was done." : reason))
        }
    }

    private func explained(_ reason: String) -> String {
        if reason.firstMatch(of: /(?i)\/login|log\s?in|logged\sout|unauthorized|401|authenticat/) != nil {
            state = .signedOut
            return "\(harness.name) needs you to sign in again. Open Settings to do that."
        }
        return AgentRules.line(reason, limit: 300)
    }
}

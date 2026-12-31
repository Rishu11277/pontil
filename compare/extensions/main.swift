// Loads popular Chrome extensions into WebKit, as they are and with Pontil's changes, and prints which ones start.
import AppKit
import WebKit

func say(_ text: String) {
    print(text)
    fflush(stdout)
}

func run(_ tool: String, _ arguments: [String]) {
    let process = Process()
    process.executableURL = URL(filePath: tool)
    process.arguments = arguments
    try? process.run()
    process.waitUntilExit()
}

func short(_ error: any Error) -> String { String(error.localizedDescription.replacingOccurrences(of: "\n", with: " ").prefix(170)) }

@MainActor func start(_ folder: URL, id: String) async -> [String] {
    let item: WKWebExtension
    do { item = try await WKWebExtension(resourceBaseURL: folder) } catch { return ["cannot open: " + short(error)] }
    let controller = WKWebExtensionController(configuration: .nonPersistent())
    let context = WKWebExtensionContext(for: item)
    context.uniqueIdentifier = id
    if ExtensionPackage.isID(id), let base = URL(string: "chrome-extension://\(id)/") { context.baseURL = base }
    for permission in item.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
    for pattern in item.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
    do { try controller.load(context) } catch { return ["cannot load: " + short(error)] }
    var problems: [String] = []
    if item.hasBackgroundContent {
        let answer: String? = await withCheckedContinuation { done in
            var isDone = false
            context.loadBackgroundContent { error in
                if !isDone { isDone = true; done.resume(returning: error.map(short)) }
            }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(12))
                if !isDone { isDone = true; done.resume(returning: "no answer from the background script") }
            }
        }
        if let answer { problems.append("background: " + answer) }
    }
    try? await Task.sleep(for: .seconds(2))
    problems += context.errors.map(short).filter { !problems.contains("background: " + $0) }
    try? controller.unload(context)
    return problems
}

@MainActor func all() async {
    let arguments = CommandLine.arguments
    let compat = (try? String(contentsOfFile: arguments[1], encoding: .utf8)) ?? ""
    let lines = ((try? String(contentsOfFile: arguments[2], encoding: .utf8)) ?? "").split(separator: "\n")
    let work = URL.temporaryDirectory.appending(path: "extensions-\(UUID())")
    WKWebExtension.MatchPattern.registerCustomURLScheme("chrome-extension")
    var plain = 0, patched = 0, count = 0
    for line in lines {
        let parts = line.split(separator: " ", maxSplits: 1).map(String.init), name = parts.last ?? "", key = parts[0]
        let item = key.hasPrefix("firefox:") ? StoreItem.firefox(String(key.dropFirst(8))) : .chrome(key)
        let id = item.name
        do {
            let zip = try await item.download().archive
            let first = work.appending(path: id + "-plain"), second = work.appending(path: id), file = work.appending(path: id + ".zip")
            for folder in [first, second] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
            try zip.write(to: file)
            for folder in [first, second] { run("/usr/bin/tar", ["-xf", file.path(), "-C", folder.path()]) }
            let manifest = ExtensionManifest(try Data(contentsOf: first.appending(path: "manifest.json")))
            try ExtensionPatcher.patch(second, compat: compat)
            let before = await start(first, id: id), after = await start(second, id: id)
            count += 1
            if before.isEmpty { plain += 1 }
            if after.isEmpty { patched += 1 }
            say("\(name) \(manifest?.version ?? "") | \(zip.count / 1024) KB | missing: \(manifest?.missing.joined(separator: ",") ?? "?")")
            say("    plain:   \(before.isEmpty ? "starts" : before.joined(separator: " // "))")
            say("    patched: \(after.isEmpty ? "starts" : after.joined(separator: " // "))")
        } catch {
            say("\(name) | \(error)")
        }
    }
    say("RESULT of \(count): \(plain) start as they are, \(patched) with Pontil's changes")
    exit(0)
}

NSApplication.shared.setActivationPolicy(.accessory)
Task { @MainActor in await all() }
NSApplication.shared.run()

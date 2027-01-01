import AppKit
import PontilCore

/// Unpacks extensions and gets them ready for WebKit, away from the main actor.
nonisolated enum Unpacker {
    /// Goes up whenever `Compat.js` or the changes around it do, so that extensions are prepared again.
    private static let generation = "1"
    private static let mark = ".pontil"

    static func isCurrent(_ folder: URL) -> Bool { (try? String(contentsOf: folder.appending(path: mark), encoding: .utf8)) == generation }

    /// Reads a folder, a .zip, a .crx or an .xpi as a .zip.
    @concurrent static func archive(from source: URL) async throws -> Data {
        guard (try? source.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true else {
            do { return try ExtensionPackage.archive(from: Data(contentsOf: source)) } catch ExtensionPackage.Problem.notAPackage {
                throw ExtensionManager.Problem(errorDescription: "Choose an extension folder, a .zip, a .crx or an .xpi file.")
            } catch is ExtensionPackage.Problem {
                throw ExtensionManager.Problem(errorDescription: "This extension file is damaged.")
            }
        }
        guard FileManager.default.fileExists(atPath: source.appending(path: "manifest.json").path(percentEncoded: false)) else {
            throw ExtensionManager.Problem(errorDescription: "This folder has no manifest.json, so it isn't an extension.")
        }
        let file = URL.temporaryDirectory.appending(path: "Pontil-\(UUID()).zip")
        defer { try? FileManager.default.removeItem(at: file) }
        try run("/usr/bin/ditto", ["-c", "-k", "--norsrc", source.path(percentEncoded: false), file.path(percentEncoded: false)])
        return try Data(contentsOf: file)
    }

    @concurrent static func unpack(_ archive: URL, to folder: URL) async throws {
        let files = FileManager.default
        try? files.removeItem(at: folder)
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // This tool refuses names that lead out of the folder.
        try run("/usr/bin/tar", ["-xf", archive.path(percentEncoded: false), "-C", folder.path(percentEncoded: false)])
        if !files.fileExists(atPath: folder.appending(path: "manifest.json").path(percentEncoded: false)) {
            // Downloads from GitHub and others keep everything in one folder inside.
            let inner = try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { !$0.lastPathComponent.hasPrefix("__MACOSX") }
            guard inner.count == 1, let only = inner.first, files.fileExists(atPath: only.appending(path: "manifest.json").path(percentEncoded: false)) else {
                throw ExtensionManager.Problem(errorDescription: "This package has no manifest.json, so it isn't an extension.")
            }
            for item in try files.contentsOfDirectory(at: only, includingPropertiesForKeys: nil) { try files.moveItem(at: item, to: folder.appending(path: item.lastPathComponent)) }
        }
        let compat = try String(contentsOf: Bundle.main.url(forResource: "Compat", withExtension: "js")!, encoding: .utf8)
        try ExtensionPatcher.patch(folder, compat: compat)
        try Data(generation.utf8).write(to: folder.appending(path: mark))
    }

    private static func run(_ tool: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: tool)
        process.arguments = arguments
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        // A complaint about one file's date or owner is no reason to give up. Whether everything needed is there is checked next.
        if process.terminationStatus != 0 { NSLog("Pontil: \(tool) ended with \(process.terminationStatus)") }
    }
}

/// A Safari extension inside an app on this Mac.
nonisolated struct SafariExtension: Identifiable, Sendable {
    let id: String
    let name: String
    let app: URL
    let url: URL
    /// Older kinds are programs for Safari alone, not web extensions.
    let isPortable: Bool

    /// Where the App Store shows them.
    static let store = URL(string: "macappstore://apps.apple.com/story/id1377753262")!

    @concurrent static func find() async -> [SafariExtension] {
        let files = FileManager.default
        func items(_ folder: URL, _ type: String) -> [URL] {
            ((try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == type }
        }
        var apps: [URL] = []
        for folder in [URL(filePath: "/Applications"), URL.homeDirectory.appending(path: "Applications")] {
            apps += items(folder, "app")
            for inner in items(folder, "") { apps += items(inner, "app") }
        }
        var found: [SafariExtension] = []
        for app in apps {
            // Apps made for iPhone and iPad sit in a wrapper.
            let insides = [app.appending(path: "Contents")] + items(app.appending(path: "Wrapper"), "app")
            for inside in insides {
                for url in items(inside.appending(path: "PlugIns"), "appex") {
                    guard let bundle = Bundle(url: url), let id = bundle.bundleIdentifier,
                        let kind = (bundle.infoDictionary?["NSExtension"] as? [String: Any])?["NSExtensionPointIdentifier"] as? String,
                        ["com.apple.Safari.web-extension", "com.apple.Safari.extension"].contains(kind), !found.contains(where: { $0.id == id })
                    else { continue }
                    let name = bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String ?? bundle.infoDictionary?["CFBundleDisplayName"] as? String
                    found.append(.init(id: id, name: name ?? app.deletingPathExtension().lastPathComponent, app: app, url: url, isPortable: kind.hasSuffix("web-extension")))
                }
            }
        }
        return found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

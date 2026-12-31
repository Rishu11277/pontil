import Foundation

/// Prepares an unpacked extension for WebKit.
///
/// Many extensions stop working entirely when one part of Chrome that they mention is missing, even if they hardly need it.
/// A small script that runs before their own code stands in for those parts, so everything else keeps working.
public enum ExtensionPatcher {
    public static let script = "pontil-compat.js"
    static let worker = "pontil-worker.js"

    /// Changes the files in `folder`. `compat` is the stand-in script.
    public static func patch(_ folder: URL, compat: String) throws {
        let file = folder.appending(path: "manifest.json")
        guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: file), options: .json5Allowed) as? [String: Any] else { return }
        let missing = ExtensionManifest(manifest).missing
        let list = String(decoding: try JSONEncoder().encode(missing), as: UTF8.self)
        try Data("globalThis.__pontilMissing = \(list);\n\(compat)".utf8).write(to: folder.appending(path: script))

        if var background = manifest["background"] as? [String: Any] {
            if let original = background["service_worker"] as? String {
                // The new file sits beside the old one, so that relative names in it still lead to the same places.
                let clean = original.hasPrefix("/") ? String(original.dropFirst()) : original
                let place = (clean as NSString).deletingLastPathComponent, name = (clean as NSString).lastPathComponent
                let isModule = background["type"] as? String == "module"
                let first = quoted("/" + script), second = quoted("./" + name)
                let source = isModule ? "import \(first);\nimport \(second);\n" : "importScripts(\(first), \(second));\n"
                let path = place.isEmpty ? worker : place + "/" + worker
                try Data(source.utf8).write(to: folder.appending(path: path))
                background["service_worker"] = path
            }
            if let scripts = background["scripts"] as? [String] { background["scripts"] = [script] + scripts }
            manifest["background"] = background
        }
        try JSONSerialization.data(withJSONObject: manifest, options: [.withoutEscapingSlashes]).write(to: file)

        let tag = "<script src=\"/\(script)\"></script>"
        let files = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey])
        while let page = files?.nextObject() as? URL {
            guard ["html", "htm"].contains(page.pathExtension.lowercased()), var text = try? String(contentsOf: page, encoding: .utf8) else { continue }
            if let head = text.firstMatch(of: /<head(?:\s[^>]*)?>/.ignoresCase()) {
                text.insert(contentsOf: tag, at: head.range.upperBound)
            } else if let start = text.firstMatch(of: /<html(?:\s[^>]*)?>/.ignoresCase()) ?? text.firstMatch(of: /<!doctype[^>]*>/.ignoresCase()) {
                text.insert(contentsOf: tag, at: start.range.upperBound)
            } else {
                text = tag + text
            }
            try Data(text.utf8).write(to: page)
        }
    }

    private static func quoted(_ text: String) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .withoutEscapingSlashes
        return String(decoding: (try? encoder.encode(text)) ?? Data("\"\"".utf8), as: UTF8.self)
    }
}

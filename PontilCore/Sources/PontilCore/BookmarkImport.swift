import Foundation

/// Reads bookmarks from the formats other browsers use.
public enum BookmarkImport {
    /// Chrome, Brave, Arc, Edge, Vivaldi and other Chromium browsers.
    public static func chromium(_ data: Data) throws -> [Bookmark] {
        struct File: Decodable { var roots: [String: Root] }
        struct Node: Decodable {
            var type: String?
            var name: String?
            var url: String?
            var children: [Node]?
        }
        /// Newer files keep plain strings beside the folders. Those decode to nothing.
        struct Root: Decodable {
            var node: Node?
            init(from decoder: any Decoder) throws { node = try? Node(from: decoder) }
        }
        var found: [Bookmark] = []
        func visit(_ node: Node, folder: String?) {
            if let text = node.url, let url = URL(string: text), url.isWeb {
                found.append(Bookmark(url: url, title: node.name ?? url.displayHost, folder: folder))
            }
            for child in node.children ?? [] {
                visit(child, folder: child.children == nil ? folder : child.name)
            }
        }
        let file = try JSONDecoder().decode(File.self, from: data)
        for key in file.roots.keys.sorted() {
            if let node = file.roots[key]?.node { visit(node, folder: nil) }
        }
        return found
    }

    /// Safari's `Bookmarks.plist`.
    public static func safari(_ data: Data) throws -> [Bookmark] {
        guard let root = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var found: [Bookmark] = []
        func visit(_ node: [String: Any], folder: String?) {
            if let text = node["URLString"] as? String, let url = URL(string: text), url.isWeb {
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String
                found.append(Bookmark(url: url, title: title ?? url.displayHost, folder: folder))
            }
            for child in node["Children"] as? [[String: Any]] ?? [] {
                let name = child["Title"] as? String
                let isShelf = ["BookmarksBar", "BookmarksMenu"].contains(name)
                let next = name == "com.apple.ReadingList" ? "Reading List" : isShelf ? nil : name
                visit(child, folder: child["Children"] == nil ? folder : next)
            }
        }
        visit(root, folder: nil)
        return found
    }

    /// The `bookmarks.html` file that every browser can export.
    public static func html(_ text: String) -> [Bookmark] {
        var found: [Bookmark] = []
        var folders: [String] = []
        var pendingFolder: String?
        let token = #/<h3[^>]*>(?<folder>.*?)</h3>|<a\s[^>]*?href="(?<link>[^"]*)"[^>]*>(?<title>.*?)</a>|(?<open><dl\b)|(?<close></dl>)/#
            .ignoresCase().dotMatchesNewlines()
        for match in text.matches(of: token) {
            if let folder = match.folder {
                pendingFolder = decode(folder)
            } else if match.open != nil {
                folders.append(pendingFolder ?? "")
                pendingFolder = nil
            } else if match.close != nil {
                _ = folders.popLast()
            } else if let link = match.link, let url = URL(string: decode(link)), url.isWeb {
                let title = match.title.map(decode) ?? ""
                let folder = folders.last { !$0.isEmpty }
                found.append(Bookmark(url: url, title: title.isEmpty ? url.displayHost : title, folder: folder))
            }
        }
        return found
    }

    private static func decode(_ text: Substring) -> String {
        text.replacing("&lt;", with: "<").replacing("&gt;", with: ">").replacing("&quot;", with: "\"")
            .replacing("&#39;", with: "'").replacing("&amp;", with: "&")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

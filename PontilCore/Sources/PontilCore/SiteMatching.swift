import Foundation

extension SharedSettings {
    /// What the person changed for the site of a page. Files and the pages of extensions always follow the general settings.
    public func site(for url: URL?) -> SiteSettings {
        guard let url, url.isWeb else { return SiteSettings() }
        return sites[url.displayHost] ?? SiteSettings()
    }

    /// Changes one site. A site without any changes is forgotten.
    public mutating func changeSite(_ host: String, _ change: (inout SiteSettings) -> Void) {
        guard !host.isEmpty else { return }
        var site = sites[host] ?? SiteSettings()
        change(&site)
        sites[host] = site.isEmpty ? nil : site
    }

    /// Every site with a setting of its own, including its zoom and whether ads are allowed.
    public var changedSites: [String] { Set(sites.keys).union(zoomBySite.keys).union(allowedSites).sorted() }
    public func isChanged(_ host: String) -> Bool { sites[host] != nil || zoomBySite[host] != nil || allowedSites.contains(host) }

    public mutating func resetSite(_ host: String) {
        sites[host] = nil
        zoomBySite[host] = nil
        allowedSites.remove(host)
    }
}

extension Snippet {
    /// The sites it is for, as plain hosts. A lone `*` stands for every site, and a host covers everything under it too.
    public var hosts: [String] {
        var result: [String] = []
        for part in sites.split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ";" }) {
            guard let host = Self.host(in: String(part)) else { continue }
            if host == "*" { return ["*"] }
            if !result.contains(host) { result.append(host) }
        }
        return result
    }

    /// Also understands whole addresses, and the patterns of user scripts such as `*://*.example.org/*`.
    private static func host(in text: String) -> String? {
        var text = text.lowercased()
        if text == "<all_urls>" { return "*" }
        if let start = text.range(of: "://") { text = String(text[start.upperBound...]) }
        text = String(text.prefix { $0 != "/" })
        if text == "*" { return "*" }
        if text.hasPrefix("*.") { text.removeFirst(2) }
        guard !text.isEmpty, !text.contains("*") else { return nil }
        // The slash says that this is an address. Otherwise “docs.rs” would look like the name of a file.
        return AddressParser.host(in: text + "/")
    }

    public func matches(host: String) -> Bool {
        let host = host.lowercased()
        return !host.isEmpty && hosts.contains { $0 == "*" || host == $0 || host.hasSuffix("." + $0) }
    }

    public func matches(_ url: URL?) -> Bool {
        guard let url, url.isWeb else { return false }
        return matches(host: url.host() ?? "")
    }

    public var isTooLong: Bool { code.utf8.count > Self.longest }

    /// Reads a .css or .js file. User scripts name themselves and their sites in a comment at the top.
    public init(file: String, text: String) {
        var names: [String] = [], places: [String] = []
        for line in text.split(whereSeparator: \.isNewline).prefix(200) {
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let index = words.firstIndex(where: { $0.hasPrefix("@") }), index + 1 < words.count else { continue }
            switch words[index] {
            case "@name": names.append(words[(index + 1)...].joined(separator: " "))
            case "@match", "@include": places.append(String(words[index + 1]))
            default: break
            }
        }
        let isStyle = file.lowercased().hasSuffix(".css")
        let plain = (file as NSString).deletingPathExtension.replacing(".user", with: "")
        self.init(name: names.first ?? plain, kind: isStyle ? .css : .js, sites: places.joined(separator: ", "), code: text)
    }
}

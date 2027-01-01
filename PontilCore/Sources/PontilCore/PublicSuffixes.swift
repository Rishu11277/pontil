import Foundation

/// Knows which endings, such as `com`, `co.uk` and `github.io`, belong to everyone. Nobody may make a passkey for those.
public enum PublicSuffixes {
    private static let rules: Set<Substring> = {
        let file = Bundle.main.url(forResource: "suffixes", withExtension: "txt") ?? Bundle.module.url(forResource: "suffixes", withExtension: "txt")
        guard let file, let text = try? String(contentsOf: file, encoding: .utf8) else { return [] }
        return Set(text.split(separator: "\n").filter { !$0.hasPrefix("#") })
    }()

    /// How many parts of the host belong to everyone.
    private static func count(_ parts: [Substring]) -> Int {
        for index in parts.indices {
            let rest = parts[index...].joined(separator: ".")
            if rules.contains(Substring("!" + rest)) { return parts.count - index - 1 }
            if rules.contains(Substring(rest)) { return parts.count - index }
            if index + 1 < parts.count, rules.contains(Substring("*." + parts[(index + 1)...].joined(separator: "."))) { return parts.count - index }
        }
        return 1
    }

    public static func contains(_ host: String) -> Bool {
        let parts = host.lowercased().split(separator: ".")
        return parts.isEmpty || count(parts) >= parts.count
    }

    /// The part of a host that one owner holds, such as `example.co.uk`. `nil` if all of it belongs to everyone.
    public static func owner(of host: String) -> String? {
        let parts = host.lowercased().split(separator: "."), shared = count(parts)
        return parts.count > shared ? parts.suffix(shared + 1).joined(separator: ".") : nil
    }
}

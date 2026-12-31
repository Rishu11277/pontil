import Foundation

/// Reads a filter list line by line and follows its `!#if` blocks.
enum FilterText {
    /// What Pontil can and cannot do, in the words lists use to ask.
    private static let abilities: [Substring: Bool] = [
        "env_safari": true, "env_webkit": true, "ext_ubol": true, "env_mv3": true, "cap_user_stylesheet": true, "true": true,
    ]

    static func lines(_ text: String, body: (Substring) -> Void) {
        /// For each open block: whether it applies, and whether everything around it does.
        var blocks: [(applies: Bool, isReachable: Bool)] = []
        var isReading = true
        for raw in text.utf8.split(whereSeparator: { $0 == 10 || $0 == 13 }) {
            guard raw.first != nil else { continue }
            let line = trimmed(Substring(raw))
            guard let first = line.utf8.first else { continue }
            if first == UInt8(ascii: "!") {
                guard line.hasPrefix("!#") else { continue }
                if line.hasPrefix("!#if ") {
                    let applies = isTrue(line.dropFirst(5))
                    blocks.append((applies, isReading))
                    isReading = isReading && applies
                } else if line.hasPrefix("!#else"), let block = blocks.last {
                    isReading = block.isReachable && !block.applies
                } else if line.hasPrefix("!#endif"), let block = blocks.popLast() {
                    isReading = block.isReachable
                }
                continue
            }
            if isReading { body(line) }
        }
    }

    private static func isTrue(_ condition: Substring) -> Bool {
        let text = trimmed(condition)
        for (word, isAll) in [("||", false), ("&&", true)] where text.contains(word) {
            let parts = String(text).components(separatedBy: word)
            return isAll ? parts.allSatisfy { isTrue(Substring($0)) } : parts.contains { isTrue(Substring($0)) }
        }
        if text.hasPrefix("!") { return !isTrue(text.dropFirst()) }
        if text.hasPrefix("("), text.hasSuffix(")") { return isTrue(text.dropFirst().dropLast()) }
        return abilities[text] ?? false
    }

    static func trimmed(_ text: Substring) -> Substring {
        var result = text
        while let first = result.utf8.first, first == 32 || first == 9 { result = result.dropFirst() }
        while let last = result.utf8.last, last == 32 || last == 9 { result = result.dropLast() }
        return result
    }

    /// Splits at `separator`, except where a backslash comes before it.
    static func split(_ text: Substring, at separator: Character) -> [Substring] {
        guard text.contains("\\") else { return text.split(separator: separator, omittingEmptySubsequences: false) }
        var parts: [Substring] = [], start = text.startIndex, index = text.startIndex, isEscaped = false
        while index < text.endIndex {
            if text[index] == separator, !isEscaped {
                parts.append(text[start..<index])
                start = text.index(after: index)
            }
            isEscaped = text[index] == "\\" && !isEscaped
            index = text.index(after: index)
        }
        parts.append(text[start...])
        return parts
    }

    static func isHost(_ text: Substring) -> Bool {
        guard let first = text.utf8.first, let last = text.utf8.last, first != 46, last != 46 else { return false }
        return text.utf8.allSatisfy { ($0 >= 97 && $0 <= 122) || ($0 >= 48 && $0 <= 57) || $0 == 45 || $0 == 46 || ($0 >= 65 && $0 <= 90) || $0 == 95 }
    }

    /// A host, or a name on any ending such as `example.*`.
    static func isHostOrFamily(_ text: Substring) -> Bool { isHost(text.hasSuffix(".*") ? text.dropLast(2) : text) }

    static func quoted(_ text: some StringProtocol) -> String {
        var result = "\""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 32: result += String(format: "\\u%04x", scalar.value)
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
    static func array(_ items: [String]) -> String { "[" + items.map { quoted($0) }.joined(separator: ",") + "]" }
}

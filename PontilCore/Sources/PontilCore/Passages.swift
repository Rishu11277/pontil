import Foundation

/// Fits long pages into a small model: it cuts them into passages and keeps the ones that match a question.
public enum Passages {
    /// About how many tokens a text takes. Chinese, Japanese and Korean need about one for each character, other languages one for three or four.
    public static func tokens(_ text: some StringProtocol) -> Int {
        var dense = 0, other = 0
        for scalar in text.unicodeScalars {
            switch scalar.value {
            case 0x1100...0x11FF, 0x2E80...0x9FFF, 0xA960...0xA97F, 0xAC00...0xD7FF, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF: dense += 1
            // Hindi, Arabic, Thai and others fall in between.
            case 0x0590...0x10FF: dense += 1; other += 1
            default: other += 1
            }
        }
        return dense + (other + 2) / 3
    }

    /// Cuts a text at its paragraphs, or at sentences and words where a paragraph is too long by itself.
    public static func split(_ text: String, tokens limit: Int) -> [String] {
        var result: [String] = [], current = "", size = 0
        func close() {
            if !current.isEmpty { result.append(current) }
            (current, size) = ("", 0)
        }
        func add(_ part: Substring, _ separator: String) {
            let count = tokens(part)
            if size + count > limit { close() }
            current += (current.isEmpty ? "" : separator) + part
            size += count
        }
        for paragraph in text.split(separator: "\n") {
            if tokens(paragraph) <= limit {
                add(paragraph, "\n")
                continue
            }
            close()
            for word in paragraph.split(separator: " ") {
                if tokens(word) <= limit { add(word, " "); continue }
                // Some languages don't put spaces between words.
                var rest = word
                while !rest.isEmpty {
                    let piece = rest.prefix(max(limit / 2, 1))
                    add(piece, "")
                    rest = rest.dropFirst(piece.count)
                }
            }
            close()
        }
        close()
        return result
    }

    private static let common: Set<String> = [
        "the", "and", "for", "are", "was", "were", "with", "that", "this", "what", "when", "where", "which", "who", "why", "how", "does", "did", "can", "you", "your", "from",
        "about", "into", "have", "has", "had", "its", "page", "tell", "find", "give", "show", "please", "much", "many", "will", "would", "should", "there", "their", "they",
    ]

    /// Word beginnings, so that “blown” and “blow” or “recipes” and “recipe” count as the same.
    private static func words(_ text: some StringProtocol) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { ($0.count > 2 || $0.contains(where: \.isNumber)) && !common.contains(String($0)) }.map { String($0.prefix(5)) }
    }

    /// How many words two texts have in common.
    public static func shared(_ one: String, _ other: String) -> Int { Set(words(one)).intersection(words(other)).count }

    /// `matching` away from the main actor.
    @concurrent public static func matchingPage(_ question: String, in text: String, tokens limit: Int) async -> String { matching(question, in: text, tokens: limit) }

    /// The passages that fit into `limit` tokens and match the question best, in the order of the page. The start always comes along, because it says
    /// what the page is about. Without a word in common, it is simply the start of the page.
    public static func matching(_ question: String, in text: String, tokens limit: Int) -> String {
        guard tokens(text) > limit else { return text }
        let parts = split(text, tokens: max(min(limit / 6, 260), 40)), wanted = Set(words(question))
        var spread: [String: Int] = [:]
        let found = parts.map { part in
            let counts = Dictionary(words(part).map { ($0, 1) }, uniquingKeysWith: +).filter { wanted.contains($0.key) }
            for word in counts.keys { spread[word, default: 0] += 1 }
            return counts
        }
        // Rare words say more than ones that are all over the page, and the tenth mention adds little.
        let scores = found.map { counts in
            counts.reduce(0.0) { $0 + log(1 + Double(parts.count) / Double(spread[$1.key] ?? 1)) * (Double($1.value) / (Double($1.value) + 1.2)) }
        }
        var chosen: Set<Int> = [0], room = limit - tokens(parts[0])
        let order = parts.indices.dropFirst().sorted { scores[$0] == scores[$1] ? $0 < $1 : scores[$0] > scores[$1] }
        for index in order {
            let size = tokens(parts[index]) + 2
            if size <= room {
                chosen.insert(index)
                room -= size
            }
        }
        var result = "", last = -1
        for index in chosen.sorted() {
            result += result.isEmpty ? parts[index] : (index == last + 1 ? "\n" : "\n[…]\n") + parts[index]
            last = index
        }
        return result
    }
}

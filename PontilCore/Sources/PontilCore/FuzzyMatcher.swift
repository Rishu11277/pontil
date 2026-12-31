import Foundation

/// Scores how well a query matches a candidate. Higher is better; `nil` means no match.
public enum FuzzyMatcher {
    public static func score(_ query: String, in candidate: String) -> Double? {
        let needle = Array(fold(query))
        let hay = Array(fold(candidate))
        guard !needle.isEmpty else { return 0 }
        guard needle.count <= hay.count else { return nil }

        var total = 0.0
        var cursor = 0
        var previous = -2
        var streak = 0.0
        for character in needle {
            guard let found = hay[cursor...].firstIndex(of: character) else { return nil }
            let startsWord = found == 0 || !(hay[found - 1].isLetter || hay[found - 1].isNumber)
            streak = found == previous + 1 ? streak + 1 : 0
            total += 1 + streak * 1.5 + (startsWord ? 3 : 0) - Double(min(found - cursor, 8)) * 0.15
            previous = found
            cursor = found + 1
        }
        let text = String(hay), wanted = String(needle)
        if text == wanted {
            total += 40
        } else if text.hasPrefix(wanted) {
            total += 24
        } else if text.contains(wanted) {
            total += 12
        } else if streak < 1, needle.count > 3, total < Double(needle.count) * 1.6 {
            // Letters scattered across a long title are noise, not a match.
            return nil
        }
        return total - Double(hay.count) * 0.01
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }
}

import Foundation

/// An answer, cut into the parts that look different: paragraphs, lists, headings and code.
public struct Prose: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case paragraph, heading, code, line
        /// A point of a list, with its mark and how deep it is.
        case point(String, Int)
    }

    public struct Block: Sendable, Equatable, Identifiable {
        public var id: Int
        public var kind: Kind
        public var text: String
    }

    public let blocks: [Block]

    public init(_ text: String) {
        var blocks: [Block] = [], paragraph: [String] = [], code: [String]?, table: [String] = []
        func add(_ kind: Kind, _ text: String) { blocks.append(Block(id: blocks.count, kind: kind, text: text)) }
        func close() {
            if !paragraph.isEmpty { add(.paragraph, paragraph.joined(separator: "\n")) }
            if !table.isEmpty { add(.code, Self.aligned(table)) }
            (paragraph, table) = ([], [])
        }
        for line in text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if let lines = code { add(.code, lines.joined(separator: "\n")) } else { close() }
                code = code == nil ? [] : nil
                continue
            }
            if code != nil { code?.append(line); continue }
            if trimmed.hasPrefix("|"), trimmed.hasSuffix("|"), trimmed.count > 2 {
                if !paragraph.isEmpty { close() }
                table.append(trimmed)
                continue
            }
            if !table.isEmpty { close() }
            if trimmed.isEmpty { close(); continue }
            if let match = trimmed.wholeMatch(of: /#{1,6}\s+(.+?)\s*#*/) { close(); add(.heading, String(match.1)); continue }
            if trimmed.wholeMatch(of: /(?:-\s?){3,}|(?:\*\s?){3,}|_{3,}/) != nil { close(); add(.line, ""); continue }
            let depth = min(line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) } / 2, 3)
            if let match = trimmed.wholeMatch(of: /[-*•]\s+(.+)/) { close(); add(.point("•", depth), String(match.1)); continue }
            if let match = trimmed.wholeMatch(of: /(\d{1,3})[.)]\s+(.+)/) { close(); add(.point("\(match.1).", depth), String(match.2)); continue }
            // A line that goes on belongs to the point above it.
            if paragraph.isEmpty, line.hasPrefix("  "), case .point? = blocks.last?.kind { blocks[blocks.count - 1].text += "\n" + trimmed; continue }
            paragraph.append(trimmed.hasPrefix(">") ? String(trimmed.drop { $0 == ">" || $0 == " " }) : trimmed)
        }
        // An answer that is still being written may end in the middle of code.
        if let code { add(.code, code.joined(separator: "\n")) }
        close()
        self.blocks = blocks
    }

    /// A table with its columns under each other, for a typeface where all letters are equally wide.
    private static func aligned(_ rows: [String]) -> String {
        let cells = rows.filter { !$0.allSatisfy { "|-: ".contains($0) } }
            .map { $0.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces).replacing("**", with: "") } }
        var widths: [Int] = []
        for row in cells {
            for (column, cell) in row.enumerated() {
                if column == widths.count { widths.append(0) }
                widths[column] = max(widths[column], cell.count)
            }
        }
        return cells.map { row in
            let padded = row.enumerated().map { column, cell in cell + String(repeating: " ", count: widths[column] - cell.count) }
            return padded.joined(separator: "  ").trimmingCharacters(in: .whitespaces)
        }.joined(separator: "\n")
    }
}

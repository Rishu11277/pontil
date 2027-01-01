import Foundation

/// Puts a translated sentence back into the pieces that a page splits it into, such as a link in the middle.
public enum SentencePieces {
    public struct Piece: Sendable, Equatable {
        /// The original piece that this belongs to, if the translator could tell.
        public var place: Int?
        public var text: String
        public init(_ place: Int?, _ text: String) {
            self.place = place
            self.text = text
        }
    }

    /// `pieces` come in the order of the translation. The result has one text for each of the `count` original pieces.
    public static func arrange(_ pieces: [Piece], count: Int) -> [String] {
        guard count > 0 else { return [] }
        // Languages put words in different orders, but the pieces of a page can't move. Reading on in the right order
        // matters most, as long as no piece ends up empty: an empty link could not be clicked any more.
        let inOrder = place(pieces, count) { max($0, $1) }, used = Set(pieces.compactMap { $0.text.allSatisfy(\.isWhitespace) ? nil : $0.place })
        let isComplete = used.allSatisfy { inOrder.indices.contains($0) && !inOrder[$0].allSatisfy(\.isWhitespace) }
        return isComplete ? inOrder : place(pieces, count) { place, _ in place }
    }

    private static func place(_ pieces: [Piece], _ count: Int, _ choose: (Int, Int) -> Int) -> [String] {
        var result = [String](repeating: "", count: count), last = 0
        for piece in pieces {
            let wanted = piece.place.flatMap { (0..<count).contains($0) ? $0 : nil } ?? last
            last = choose(wanted, last)
            result[last] += piece.text
        }
        return result
    }
}

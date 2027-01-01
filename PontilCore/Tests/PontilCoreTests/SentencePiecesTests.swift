import Foundation
import Testing

@testable import PontilCore

struct SentencePiecesTests {
    @Test func keepsPiecesInPlace() {
        #expect(SentencePieces.arrange([.init(0, "Read "), .init(1, "the report"), .init(2, " today.")], count: 3) == ["Read ", "the report", " today."])
        // The translator couldn't tell where the full stop belongs.
        #expect(SentencePieces.arrange([.init(0, "Read "), .init(1, "it"), .init(nil, ".")], count: 2) == ["Read ", "it."])
        #expect(SentencePieces.arrange([.init(7, "Hello")], count: 1) == ["Hello"])
        #expect(SentencePieces.arrange([], count: 2) == ["", ""] && SentencePieces.arrange([], count: 0).isEmpty)
    }

    @Test func prefersTheRightOrder() {
        // "I have (the book) read" becomes "I read the book": the last word moves forward, and nothing ends up empty.
        #expect(SentencePieces.arrange([.init(0, "I "), .init(2, "read "), .init(1, "the "), .init(2, "book")], count: 3) == ["I ", "the ", "read book"])
        #expect(SentencePieces.arrange([.init(0, "I "), .init(1, "see "), .init(0, "it "), .init(1, "here")], count: 2) == ["I ", "see it here"])
    }

    @Test func aLinkNeverDisappears() {
        #expect(SentencePieces.arrange([.init(1, "the link "), .init(0, "is here")], count: 2) == ["is here", "the link "])
    }
}

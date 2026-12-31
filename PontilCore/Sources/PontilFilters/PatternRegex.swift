/// Rewrites a full regular expression into the small set WebKit's content rules understand.
///
/// WebKit runs its rules as one state machine, which is why blocking is so fast. The price is a plain syntax: no `a|b`,
/// no `{2,5}`, no `\d` and no look-ahead. Most filters can be spelled out in that syntax, sometimes as several patterns.
struct PatternRegex {
    private static let mostVariants = 32
    private static let longestPattern = 900

    private indirect enum Node {
        case atom(String)
        case group([[Node]])
        case optional(Node)
        case any(Node)
        case some(Node)
        case times(Node, Int, Int?)
        case start, end, boundary
    }

    private struct Unsupported: Error {}
    private var input: [Character]
    private var index = 0

    private init(_ text: Substring) { input = Array(text) }

    /// Every pattern that together match what `expression` matches, or nil if WebKit cannot express it.
    static func patterns(for expression: Substring) -> [String]? {
        guard expression.utf8.allSatisfy({ $0 > 32 && $0 < 127 }), !expression.isEmpty else { return nil }
        var parser = PatternRegex(expression)
        guard let branches = try? parser.branches(), parser.index == parser.input.count else { return nil }
        var result: [String] = []
        for branch in branches {
            guard let found = try? spell(branch) else { return nil }
            result += found
        }
        // An anchor is only allowed at the very start or end.
        let isValid = result.allSatisfy { pattern in
            !pattern.isEmpty && pattern != "^" && pattern != "$" && pattern.count <= longestPattern
                && !pattern.dropFirst().contains(startMark) && !pattern.dropLast().contains(endMark)
        }
        guard isValid, result.count <= mostVariants else { return nil }
        return result.map { pattern in
            var text = pattern
            if text.first == startMark { text = "^" + text.dropFirst() }
            if text.last == endMark { text = text.dropLast() + "$" }
            return text
        }
    }

    // Stand-ins for anchors while patterns are being joined, so they cannot be mistaken for escaped characters.
    private static let startMark: Character = "\u{1}", endMark: Character = "\u{2}"

    // MARK: Reading

    private var next: Character? { index < input.count ? input[index] : nil }

    private mutating func branches() throws -> [[Node]] {
        var result: [[Node]] = [[]]
        while let character = next, character != ")" {
            index += 1
            switch character {
            case "|": result.append([])
            case "^": result[result.count - 1].append(.start)
            case "$": result[result.count - 1].append(.end)
            case "(":
                if next == "?" {
                    index += 1
                    guard next == ":" else { throw Unsupported() }
                    index += 1
                }
                let inner = try branches()
                guard next == ")" else { throw Unsupported() }
                index += 1
                result[result.count - 1].append(try quantified(.group(inner)))
            case "[": result[result.count - 1].append(try quantified(.atom(try characterClass())))
            case ".": result[result.count - 1].append(try quantified(.atom(".")))
            case "\\": 
                let node = try escape()
                if case .boundary = node { result[result.count - 1].append(node) } else { result[result.count - 1].append(try quantified(node)) }
            case "*", "+", "?": throw Unsupported()
            case "{", "}", "]": result[result.count - 1].append(try quantified(.atom("\\\(character)")))
            default: result[result.count - 1].append(try quantified(.atom(String(character))))
            }
        }
        return result
    }

    private mutating func escape() throws -> Node {
        guard let character = next else { throw Unsupported() }
        index += 1
        switch character {
        case "d": return .atom("[0-9]")
        case "D": return .atom("[^0-9]")
        case "w": return .atom("[a-zA-Z0-9_]")
        case "W": return .atom("[^a-zA-Z0-9_]")
        case "S": return .atom(".")
        case "b": return .boundary
        case "/", "-", "_", ":", "=", "&", "%", "#", "!", ",", ";", "~", "@", "'", "\"", "<", ">", "`": return .atom(String(character))
        case ".", "*", "+", "?", "(", ")", "[", "]", "{", "}", "|", "^", "$", "\\": return .atom("\\\(character)")
        default: throw Unsupported()
        }
    }

    private mutating func characterClass() throws -> String {
        var text = "["
        if next == "^" {
            text += "^"
            index += 1
        }
        var isEmpty = true
        while let character = next, character != "]" {
            index += 1
            isEmpty = false
            guard character == "\\" else {
                text += character == "[" ? "\\[" : String(character)
                continue
            }
            guard let escaped = next else { throw Unsupported() }
            index += 1
            switch escaped {
            case "d": text += "0-9"
            case "w": text += "a-zA-Z0-9_"
            case "-", "]", "[", "\\", "^", ".", "/", "+", "*", "?", "(", ")", "{", "}", "|", "$": text += "\\\(escaped)"
            case "s": continue
            case _ where escaped.isPunctuation || escaped.isSymbol: text.append(escaped)
            default: throw Unsupported()
            }
        }
        guard next == "]", !isEmpty else { throw Unsupported() }
        index += 1
        return text + "]"
    }

    private mutating func quantified(_ node: Node) throws -> Node {
        var result = node
        switch next {
        case "*": result = .any(node)
        case "+": result = .some(node)
        case "?": result = .optional(node)
        case "{":
            guard let end = input[index...].firstIndex(of: "}") else { return node }
            let parts = String(input[(index + 1)..<end]).split(separator: ",", omittingEmptySubsequences: false)
            guard let least = Int(parts[0]), parts.count <= 2 else { return node }
            let most: Int? = parts.count == 1 ? least : parts[1].isEmpty ? nil : Int(parts[1])
            if parts.count == 2, !parts[1].isEmpty, most == nil { return node }
            result = .times(node, least, most)
            index = end
        default: return node
        }
        index += 1
        // Lazy matching finds the same addresses.
        if next == "?" { index += 1 }
        return result
    }

    // MARK: Writing

    private static func spell(_ nodes: [Node]) throws -> [String] {
        var result = [""]
        for (position, node) in nodes.enumerated() {
            let pieces: [String]
            if case .boundary = node {
                pieces = try boundary(before: position == 0 ? nil : nodes[position - 1], after: position + 1 < nodes.count ? nodes[position + 1] : nil)
            } else {
                pieces = try spell(node)
            }
            guard result.count * pieces.count <= mostVariants else { throw Unsupported() }
            result = result.flatMap { start in pieces.map { start + $0 } }
        }
        return result
    }

    private static func spell(_ node: Node) throws -> [String] {
        switch node {
        case .atom(let text): return [text]
        case .start: return [String(startMark)]
        case .end: return [String(endMark)]
        case .boundary: return [""]
        case .group(let branches):
            var result: [String] = []
            for branch in branches { result += try spell(branch) }
            guard result.count <= mostVariants else { throw Unsupported() }
            return result
        case .optional(let inner):
            let pieces = try spell(inner)
            if pieces.count == 1 { return [try repeatable(pieces[0], inner) + "?"] }
            return [""] + pieces.filter { !$0.isEmpty }
        case .any(let inner): return [try single(inner) + "*"]
        case .some(let inner): return [try single(inner) + "+"]
        case .times(let inner, let least, let most):
            let pieces = try spell(inner)
            guard least <= 64 else { throw Unsupported() }
            if pieces.count == 1 {
                let piece = try repeatable(pieces[0], inner)
                let start = String(repeating: pieces[0], count: least)
                guard let most else { return [start + piece + "*"] }
                // A long optional tail costs WebKit a state for each step, so "up to many" becomes "any number".
                guard most >= least else { throw Unsupported() }
                return [most - least > 10 ? start + piece + "*" : start + String(repeating: piece + "?", count: most - least)]
            }
            guard let most, most <= 4 else { throw Unsupported() }
            var result: [String] = [], current = [""]
            for count in 0...most {
                if count >= least { result += current }
                current = current.flatMap { start in pieces.map { start + $0 } }
                guard result.count + current.count <= mostVariants * 4 else { throw Unsupported() }
            }
            return result
        }
    }

    /// The text to put a quantifier behind.
    private static func repeatable(_ text: String, _ node: Node) throws -> String {
        guard !text.isEmpty, !text.contains(startMark), !text.contains(endMark) else { throw Unsupported() }
        if case .atom = node { return text }
        return "(\(text))"
    }

    private static func single(_ node: Node) throws -> String {
        let pieces = try spell(node)
        if pieces.count == 1 { return try repeatable(pieces[0], node) }
        // `(a|b|[0-9])*` is the same as one set of characters.
        var letters = ""
        for piece in pieces {
            if piece.count == 1, piece != "." { letters += piece == "-" ? "\\-" : piece }
            else if piece.count == 2, piece.hasPrefix("\\") { letters += piece }
            else if piece.hasPrefix("["), !piece.hasPrefix("[^"), piece.firstIndex(of: "]") == piece.indices.last { letters += piece.dropFirst().dropLast() }
            else { throw Unsupported() }
        }
        return "[\(letters)]"
    }

    /// A word boundary next to punctuation says nothing new. At the end it means "anything but a letter, or the end".
    private static func boundary(before: Node?, after: Node?) throws -> [String] {
        func isWord(_ node: Node?) -> Bool? {
            guard case .atom(let text) = node else { return nil }
            if text.count == 1, text != "." { return text.first!.isLetter || text.first!.isNumber || text == "_" }
            if text.hasPrefix("\\") { return false }
            if text.hasPrefix("[^") || text == "." { return nil }
            return text.dropFirst().dropLast().allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" } && !text.hasSuffix("-]") ? true : nil
        }
        if after == nil { return isWord(before) == true ? ["[^a-zA-Z0-9_]", String(endMark)] : [""] }
        if let first = isWord(before), let second = isWord(after), first != second { return [""] }
        throw Unsupported()
    }
}

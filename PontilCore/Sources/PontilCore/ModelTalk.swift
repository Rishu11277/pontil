import Foundation

/// A conversation with a model, kept small enough to send again with every step.
public struct ModelTalk: Sendable, Equatable {
    public private(set) var turns: [ModelTurn] = []

    public init() {}

    public mutating func add(_ turn: ModelTurn) {
        // Two requests in a row are one. Some servers insist on taking turns.
        if case .person(let text) = turn, case .person(let before)? = turns.last {
            turns[turns.count - 1] = .person(before + "\n\n" + text)
            return
        }
        turns.append(turn)
    }

    /// Every call needs an answer, or the next request is refused. Those that a stop cut off get one here.
    public mutating func closeCalls() {
        guard case .model(let text, let calls, _)? = turns.last else { return }
        if !calls.isEmpty { turns.append(.results(calls.map { ToolResult(id: $0.id, text: "The person stopped this before it was done.", isError: true) })) }
        else if text.isEmpty { turns.removeLast() }
    }

    /// Another provider can't read this one's calls and hidden notes, so only the words go along.
    public mutating func forgetProvider() {
        let old = turns
        turns = []
        for turn in old {
            switch turn {
            case .person: add(turn)
            case .model(let text, _, _) where !text.isEmpty:
                if case .model(let before, _, _)? = turns.last { turns[turns.count - 1] = .model(text: before + "\n\n" + text, calls: [], raw: nil) }
                else { turns.append(.model(text: text, calls: [], raw: nil)) }
            default: break
            }
        }
    }

    /// What was said, as plain text, for a program that starts anew. The newest part counts most.
    public func transcript(limit: Int = 12_000) -> String {
        let lines = turns.compactMap { turn -> String? in
            switch turn {
            case .person(let text): "They: \(text)"
            case .model(let text, _, _): text.isEmpty ? nil : "You: \(text)"
            case .results: nil
            }
        }
        var result: [String] = [], room = limit
        for line in lines.reversed() {
            room -= line.count
            if room < 0 { break }
            result.insert(line, at: 0)
        }
        return result.joined(separator: "\n\n")
    }

    private static let gone = "(This was long and is no longer shown. Use the tool again if you still need it.)"

    /// About how many bytes it takes to send.
    public var size: Int {
        turns.reduce(0) { sum, turn in
            switch turn {
            case .person(let text): sum + text.utf8.count
            case .model(let text, _, let raw): sum + (raw?.data.count ?? text.utf8.count)
            case .results(let results): sum + results.reduce(0) { $0 + $1.text.utf8.count + ($1.image == nil ? 0 : 6_000) }
            }
        }
    }

    /// Takes out old pages and screenshots once the conversation is larger than `limit` bytes, and old turns if that isn't enough.
    /// It makes room for a while each time, because every change means that the server has to read everything again.
    /// Returns false if nothing is left to take out.
    @discardableResult
    public mutating func fit(_ limit: Int, keeping recent: Int = 6) -> Bool {
        guard size > limit else { return true }
        let goal = limit * 2 / 3
        for index in turns.indices.dropLast(recent) {
            guard case .results(var results) = turns[index] else { continue }
            for place in results.indices where results[place].text.utf8.count > 600 || results[place].image != nil {
                results[place].text = results[place].text.utf8.count > 600 ? String(results[place].text.prefix(200)) + " … " + Self.gone : results[place].text
                results[place].image = nil
            }
            turns[index] = .results(results)
            if size <= goal { return true }
        }
        // Calls and their results only make sense together, so whole rounds go, oldest first. The latest request always stays.
        while size > goal {
            guard let first = turns.indices.first(where: { if case .model = turns[$0] { turns.count - $0 > 3 } else { false } }) else { break }
            var end = first + 1
            if end < turns.count, case .results = turns[end] { end += 1 }
            turns.removeSubrange(first..<end)
            merge(at: first)
        }
        return size <= limit
    }

    private mutating func merge(at index: Int) {
        guard index > 0, index < turns.count, case .person(let before) = turns[index - 1], case .person(let after) = turns[index] else { return }
        turns.replaceSubrange((index - 1)...index, with: [.person(before + "\n\n" + after)])
    }
}

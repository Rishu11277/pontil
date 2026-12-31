import Foundation

/// A message that the assistant wrote. Pontil itself builds the address that opens it as a draft, so what the person approved is what is in it.
public struct Letter: Sendable, Equatable {
    public var to: [String]
    public var subject: String
    public var body: String

    public init(to: [String], subject: String, body: String) {
        self.to = to
        self.subject = subject
        self.body = body
    }

    /// The email addresses in a text, each of them once.
    public static func addresses(in text: String) -> [String] {
        var seen: Set<String> = []
        return text.matches(of: /[A-Za-z0-9._%+'-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}/).map { String($0.0) }.filter { seen.insert($0.lowercased()).inserted }
    }

    /// Takes out placeholders such as “[Name]”, which small models leave in even when told not to.
    public static func withoutPlaceholders(_ body: String, sender: String) -> String {
        let lines = body.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), filled = lines.indices.filter { !lines[$0].allSatisfy(\.isWhitespace) }
        let end = filled.suffix(3), start = filled.first
        let result = lines.enumerated().compactMap { index, line -> String? in
            guard line.contains("[") else { return line }
            // The sender's own name stands at the end.
            let isSender = end.contains(index) && !sender.isEmpty && line.localizedCaseInsensitiveContains("name")
            if index == start, line.firstMatch(of: /^\s*(?:dear|hi|hello|hey)\b[^\[]*\[[^\]]*\]\s*[,!.:]?\s*$/.ignoresCase()) != nil { return "Hello," }
            if line.wholeMatch(of: /\s*\[[A-Za-z][^\]]{0,40}\]\s*[,.]?\s*/) != nil { return isSender ? sender : nil }
            return line.replacing(/\s?\[[A-Za-z][^\]]{0,40}\]/, with: isSender && index == filled.last ? " " + sender : "")
        }
        return result.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isOutlook(_ request: String) -> Bool {
        request.firstMatch(of: /\b(?:outlook|hotmail|office\s?365)\b/.ignoresCase()) != nil && request.firstMatch(of: /\bgmail\b/.ignoresCase()) == nil
    }

    private static func address(_ base: String, _ items: [(String, String)]) -> URL {
        var parts = URLComponents(string: base)!
        parts.queryItems = (parts.queryItems ?? []) + items.map { URLQueryItem(name: $0.0, value: $0.1) }
        // Mail sites read a plus as a space.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacing("+", with: "%2B")
        return parts.url!
    }

    /// A new email in Gmail, or in Outlook if the person speaks of that.
    public func email(request: String) -> URL {
        Self.isOutlook(request)
            ? Self.address("https://outlook.office.com/mail/deeplink/compose", [("to", to.joined(separator: ";")), ("subject", subject), ("body", body)])
            : Self.address("https://mail.google.com/mail/?view=cm&fs=1&tf=1", [("to", to.joined(separator: ",")), ("su", subject), ("body", body)])
    }

    /// A Microsoft Teams chat with everyone, and the message in its field.
    public var chat: URL { Self.address("https://teams.microsoft.com/l/chat/0/0", [("users", to.joined(separator: ",")), ("message", body)]) }

    /// The person's mail, or a search in it.
    public static func inbox(_ words: String, request: String) -> URL {
        if isOutlook(request) { return URL(string: "https://outlook.office.com/mail/")! }
        let search = words.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return URL(string: "https://mail.google.com/mail/u/0/#" + (search.isEmpty ? "inbox" : "search/\(search)"))!
    }
}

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

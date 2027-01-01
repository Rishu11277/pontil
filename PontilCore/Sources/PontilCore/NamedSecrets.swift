import Foundation

/// Logins that the assistant can use but never sees. A model only gets a name such as `$password_1`. Pontil types what is behind it,
/// only on the site it was given for and only in a field for it, and takes it out of everything the model gets to read.
public struct NamedSecrets: Sendable {
    public enum Kind: String, Sendable, CaseIterable {
        case username, password, code

        public var title: String {
            switch self {
            case .username: "User name"
            case .password: "Password"
            case .code: "Code"
            }
        }
    }

    public struct Entry: Sendable {
        public var name: String
        public var kind: Kind
        /// The part of the address that one owner holds.
        public var site: String
        fileprivate var value: String
    }

    /// What a field on a page is, as far as it matters here.
    public struct Field: Sendable {
        public var type: String
        public var isSearch: Bool
        /// Whether it is a plain one-line field and not an editor.
        public var isLine: Bool
        public init(type: String, isSearch: Bool, isLine: Bool) { (self.type, self.isSearch, self.isLine) = (type, isSearch, isLine) }
    }

    public enum Refusal: Error, Equatable {
        case unknown, otherSite(String), openLine, wrongField(Kind)

        public var reason: String {
            switch self {
            case .unknown: "There is no such name. Ask for the login first."
            case .otherSite(let site): "This belongs to \(site) and is never typed anywhere else."
            case .openLine: "This page isn't encrypted, so logins are not typed here."
            case .wrongField(let kind): kind == .password ? "A password only goes into a password field." : "This field is not for a \(kind.title.lowercased())."
            }
        }
    }

    public private(set) var entries: [Entry] = []

    public init() {}

    /// Keeps a value and returns the name for it.
    public mutating func keep(_ value: String, as kind: Kind, for url: URL) -> String? {
        guard !value.isEmpty, let host = url.host(), url.isWeb else { return nil }
        let site = AgentRules.site(host)
        if let index = entries.firstIndex(where: { $0.kind == kind && $0.site == site }) {
            entries[index].value = value
            return entries[index].name
        }
        let name = "$\(kind.rawValue)_\(entries.count { $0.kind == kind } + 1)"
        entries.append(Entry(name: name, kind: kind, site: site, value: value))
        return name
    }

    public mutating func forget() { entries = [] }

    /// The name that a text consists of. Names inside longer texts don't count, so that nothing around them can be learned.
    public static func name(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.wholeMatch(of: /\$\{?((?:username|password|code)_[0-9]{1,3})\}?/).map { "$" + $0.1 }
    }

    /// What to type, after every check.
    public func value(of name: String, into field: Field, on url: URL?) throws -> String {
        guard let entry = entries.first(where: { $0.name == name }) else { throw Refusal.unknown }
        guard let url, let host = url.host(), AgentRules.site(host) == entry.site else { throw Refusal.otherSite(entry.site) }
        let isHere = host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".localhost")
        guard url.scheme == "https" || isHere else { throw Refusal.openLine }
        let fits = switch entry.kind {
        case .password: field.type == "password"
        case .username: ["text", "email", "tel", "", "username"].contains(field.type)
        case .code: ["text", "tel", "number", "password", ""].contains(field.type)
        }
        guard fits, field.isLine, !field.isSearch else { throw Refusal.wrongField(entry.kind) }
        return entry.value
    }

    /// The values to cover on a screenshot. They go to the page that already has them, and nowhere else.
    public var hidden: [String] { entries.map(\.value).filter { $0.count > 2 } }

    /// Text for the model, without any of the values, also where an address or a form wrote them differently.
    public func covered(_ text: String) -> String {
        var result = text
        // Long ones first, in case one is part of another.
        for entry in entries.sorted(by: { $0.value.count > $1.value.count }) where entry.value.count > 2 {
            let encoded = entry.value.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? entry.value
            let html = entry.value.replacing("&", with: "&amp;").replacing("<", with: "&lt;").replacing(">", with: "&gt;")
            let base64 = Data(entry.value.utf8).base64EncodedString()
            for form in Set([entry.value, encoded, encoded.replacing("%20", with: "+"), html, base64]) where form.count > 2 {
                result = result.replacingOccurrences(of: form, with: "[\(entry.name)]", options: entry.kind == .username ? .caseInsensitive : [])
            }
        }
        return result
    }
}

import Foundation

/// Any JSON. The assistant's models, tools and harnesses all speak it, each in its own shape.
public enum JSONValue: Sendable, Equatable, Codable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: any Decoder) throws {
        let value = try decoder.singleValueContainer()
        if value.decodeNil() { self = .null }
        else if let flag = try? value.decode(Bool.self) { self = .bool(flag) }
        else if let number = try? value.decode(Double.self) { self = .number(number) }
        else if let text = try? value.decode(String.self) { self = .string(text) }
        else if let list = try? value.decode([JSONValue].self) { self = .array(list) }
        else { self = .object(try value.decode([String: JSONValue].self)) }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let flag): try container.encode(flag)
        // Whole numbers go out without a fraction, because some servers insist on it.
        case .number(let number): if let whole = Int(exactly: number) { try container.encode(whole) } else { try container.encode(number) }
        case .string(let text): try container.encode(text)
        case .array(let list): try container.encode(list)
        case .object(let fields): try container.encode(fields)
        }
    }

    public init?(_ data: Data) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data) else { return nil }
        self = value
    }

    public init?(text: String) { self.init(Data(text.utf8)) }

    /// Keys are sorted, so that equal requests are equal and servers can reuse what they already read.
    public var data: Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(self)) ?? Data("null".utf8)
    }

    public var encoded: String { String(decoding: data, as: UTF8.self) }

    // MARK: Reading

    public subscript(_ key: String) -> JSONValue? {
        get { if case .object(let fields) = self { fields[key] } else { nil } }
        set {
            var fields = self.fields ?? [:]
            fields[key] = newValue
            self = .object(fields)
        }
    }

    public subscript(_ index: Int) -> JSONValue? { list.flatMap { $0.indices.contains(index) ? $0[index] : nil } }

    public var fields: [String: JSONValue]? { if case .object(let fields) = self { fields } else { nil } }
    public var list: [JSONValue]? { if case .array(let list) = self { list } else { nil } }

    /// Models now and then write a number where text belongs, or the other way around. Both are understood.
    public var text: String? {
        switch self {
        case .string(let text): text
        case .number(let number): Int(exactly: number).map(String.init) ?? String(number)
        case .bool(let flag): String(flag)
        default: nil
        }
    }

    public var number: Double? {
        switch self {
        case .number(let number): number
        case .string(let text): Double(text.trimmingCharacters(in: .whitespaces))
        default: nil
        }
    }

    public var whole: Int? { number.flatMap { abs($0) < 1e15 ? Int($0) : nil } }

    public var flag: Bool? {
        switch self {
        case .bool(let flag): flag
        case .string(let text): ["true": true, "yes": true, "on": true, "false": false, "no": false, "off": false][text.lowercased()]
        case .number(let number): number == 1 ? true : number == 0 ? false : nil
        default: nil
        }
    }

    /// Several texts. One by itself counts as a list of one, and so does a list that arrives written out as text.
    public var texts: [String] {
        if let list { return list.compactMap(\.text) }
        guard let text, !text.isEmpty else { return [] }
        if text.hasPrefix("["), let list = JSONValue(text: text)?.list { return list.compactMap(\.text) }
        return [text]
    }
}

extension JSONValue: ExpressibleByStringLiteral, ExpressibleByBooleanLiteral, ExpressibleByIntegerLiteral, ExpressibleByFloatLiteral, ExpressibleByArrayLiteral, ExpressibleByDictionaryLiteral {
    public init(stringLiteral value: String) { self = .string(value) }
    public init(booleanLiteral value: Bool) { self = .bool(value) }
    public init(integerLiteral value: Int) { self = .number(Double(value)) }
    public init(floatLiteral value: Double) { self = .number(value) }
    public init(arrayLiteral elements: JSONValue...) { self = .array(elements) }
    public init(dictionaryLiteral elements: (String, JSONValue)...) { self = .object(Dictionary(elements) { _, last in last }) }
}

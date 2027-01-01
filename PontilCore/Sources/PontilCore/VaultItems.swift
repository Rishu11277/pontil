import Foundation

/// A payment card.
public struct Card: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    /// What the person calls it, such as “Groceries”.
    public var label: String
    public var holder: String
    public var number: String
    public var month: Int
    public var year: Int
    /// The short code on the back. Empty unless the person chose to keep it.
    public var code: String

    public init(id: String = UUID().uuidString, label: String = "", holder: String = "", number: String = "", month: Int = 0, year: Int = 0, code: String = "") {
        self.id = id
        self.label = label
        self.holder = holder
        self.number = number.filter(\.isNumber)
        self.month = month
        self.year = year
        self.code = code
    }

    public enum Brand: String, Sendable {
        case visa = "Visa", mastercard = "Mastercard", amex = "American Express", discover = "Discover", diners = "Diners Club", jcb = "JCB", unionPay = "UnionPay", maestro = "Maestro", ruPay = "RuPay",
            other = "Card"
    }

    public var brand: Brand { Self.brand(of: number) }

    public static func brand(of number: String) -> Brand {
        let digits = number.filter(\.isNumber)
        func start(_ count: Int) -> Int { Int(digits.prefix(count)) ?? -1 }
        guard digits.count >= 4 else { return digits.hasPrefix("4") ? .visa : .other }
        if digits.hasPrefix("4") { return .visa }
        if (51...55).contains(start(2)) || (2_221...2_720).contains(start(4)) { return .mastercard }
        if [34, 37].contains(start(2)) { return .amex }
        if [508].contains(start(3)) || [6_069, 6_080, 6_081, 6_521, 6_522, 8_172].contains(start(4)) { return .ruPay }
        if start(4) == 6_011 || (644...649).contains(start(3)) || start(2) == 65 { return .discover }
        if (300...305).contains(start(3)) || [36, 38, 39].contains(start(2)) { return .diners }
        if (3_528...3_589).contains(start(4)) { return .jcb }
        if start(2) == 62 { return .unionPay }
        if start(2) == 50 || (56...58).contains(start(2)) || start(2) == 67 { return .maestro }
        return .other
    }

    /// The last digit of every card number checks the others.
    public static func isValid(_ number: String) -> Bool {
        let digits = number.compactMap(\.wholeNumberValue)
        guard (12...19).contains(digits.count), Set(digits).count > 1 else { return false }
        let sum = digits.reversed().enumerated().reduce(0) { total, item in
            let value = item.offset % 2 == 1 ? item.element * 2 : item.element
            return total + (value > 9 ? value - 9 : value)
        }
        return sum % 10 == 0
    }

    /// “4111 1111 1111 1111”, or “3782 822463 10005” for American Express.
    public static func spaced(_ number: String) -> String {
        let digits = Array(number.filter(\.isNumber)), groups = brand(of: number) == .amex ? [4, 6, 5] : [4, 4, 4, 4, 3]
        var result: [String] = [], start = 0
        for size in groups where start < digits.count {
            result.append(String(digits[start..<min(start + size, digits.count)]))
            start += size
        }
        return result.joined(separator: " ")
    }

    public var ending: String { String(number.suffix(4)) }
    public var title: String { label.isEmpty ? "\(brand.rawValue) •••• \(ending)" : label }
    public var expiry: String { month > 0 && year > 0 ? "\(month < 10 ? "0" : "")\(month)/\(String(year).suffix(2))" : "" }

    public func isExpired(at date: Date = .now) -> Bool {
        guard month > 0, year > 0 else { return false }
        let now = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: date)
        return (year, month) < (now.year ?? 0, now.month ?? 0)
    }

    /// Reads “4/27”, “04 / 2027” or “2027-04”.
    public static func expiry(from text: String) -> (month: Int, year: Int)? {
        let parts = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard parts.count == 2 else {
            let digits = text.filter(\.isNumber)
            guard parts.count == 1, digits.count == 4, let month = Int(digits.prefix(2)), let year = Int(digits.suffix(2)), (1...12).contains(month) else { return nil }
            return (month, 2_000 + year)
        }
        let (month, year) = parts[0] > 999 ? (parts[1], parts[0]) : (parts[0], parts[1])
        guard (1...12).contains(month), (0..<100).contains(year) || (2_000..<2_100).contains(year) else { return nil }
        return (month, year < 100 ? 2_000 + year : year)
    }
}

/// A name and address for forms.
public struct Address: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var name: String
    public var company: String
    public var email: String
    public var phone: String
    public var street: String
    public var street2: String
    public var city: String
    public var region: String
    public var postalCode: String
    /// Two letters, such as `US`.
    public var country: String

    public init(
        id: String = UUID().uuidString, name: String = "", company: String = "", email: String = "", phone: String = "", street: String = "", street2: String = "", city: String = "",
        region: String = "", postalCode: String = "", country: String = ""
    ) {
        self.id = id
        self.name = name
        self.company = company
        self.email = email
        self.phone = phone
        self.street = street
        self.street2 = street2
        self.city = city
        self.region = region
        self.postalCode = postalCode
        self.country = country
    }

    public var isEmpty: Bool { [name, company, email, phone, street, city].allSatisfy(\.isEmpty) }
    public var title: String { [name, company, email].first { !$0.isEmpty } ?? "Address" }
    public var summary: String { [street, city, [region, postalCode].filter { !$0.isEmpty }.joined(separator: " ")].filter { !$0.isEmpty }.joined(separator: ", ") }
}

/// Anything else worth locking away.
public struct SecureNote: Codable, Identifiable, Sendable, Hashable {
    public var id: String
    public var title: String
    public var text: String

    /// Leaves room for encryption within what the server takes for one item.
    public static let longest = 30_000

    public init(id: String = UUID().uuidString, title: String = "", text: String = "") {
        self.id = id
        self.title = title
        self.text = text
    }
}

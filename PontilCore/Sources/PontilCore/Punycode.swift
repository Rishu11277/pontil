import Foundation

/// Spells names such as münchen.de the way links do: xn--mnchen-3ya.de (RFC 3492).
enum Punycode {
    static func host(_ name: String) -> String {
        let plain = (name.removingPercentEncoding ?? name).precomposedStringWithCompatibilityMapping.lowercased()
        return plain.split(separator: ".", omittingEmptySubsequences: false).map { label in
            label.allSatisfy(\.isASCII) ? String(label) : "xn--" + encode(label.unicodeScalars.map(\.value))
        }.joined(separator: ".")
    }

    private static func encode(_ letters: [UInt32]) -> String {
        let digits = Array("abcdefghijklmnopqrstuvwxyz0123456789")
        var result = String(letters.filter { $0 < 128 }.compactMap { value in UnicodeScalar(value).map { Character($0) } })
        let basic = result.count
        if basic > 0 { result.append("-") }
        var next: UInt32 = 128, delta = 0, bias = 72, handled = basic
        while handled < letters.count {
            guard let smallest = letters.filter({ $0 >= next }).min() else { break }
            delta += Int(smallest - next) * (handled + 1)
            next = smallest
            for letter in letters {
                if letter < next { delta += 1 }
                guard letter == next else { continue }
                var rest = delta, step = 36
                while true {
                    let limit = step <= bias ? 1 : step >= bias + 26 ? 26 : step - bias
                    guard rest >= limit else { break }
                    result.append(digits[limit + (rest - limit) % (36 - limit)])
                    rest = (rest - limit) / (36 - limit)
                    step += 36
                }
                result.append(digits[rest])
                bias = adapt(delta, handled + 1, isFirst: handled == basic)
                delta = 0
                handled += 1
            }
            delta += 1
            next += 1
        }
        return result
    }

    private static func adapt(_ delta: Int, _ count: Int, isFirst: Bool) -> Int {
        var delta = isFirst ? delta / 700 : delta / 2, step = 0
        delta += delta / count
        while delta > 455 {
            delta /= 35
            step += 36
        }
        return step + 36 * delta / (delta + 38)
    }
}

import Foundation

/// Evaluates simple arithmetic typed into the address field, such as `12 * (3 + 4)` or `15% of 80`.
public enum Calculator {
    public static func evaluate(_ text: String) -> Double? {
        var input = text.lowercased().replacing("×", with: "*").replacing("÷", with: "/").replacing("−", with: "-")
            .replacing("% of", with: "%*").replacing(",", with: "").filter { !$0.isWhitespace }[...]
        if input.hasSuffix("=") { input = input.dropLast() }
        guard input.contains(where: { "+-*/^%".contains($0) }), input.contains(where: \.isNumber), input.count < 200,
            input.allSatisfy({ $0.isASCII && ($0.isNumber || "+-*/^%().".contains($0)) })
        else { return nil }
        // A plain negative number or a phone-like run of digits and dashes is not a sum.
        if input.wholeMatch(of: /-?[\d.]+|\d+(-\d+){2,}|\d+(\/\d+){2,}/) != nil { return nil }
        var parser = Parser(input: input)
        guard let value = parser.sum(), parser.input.isEmpty, value.isFinite else { return nil }
        return value
    }

    public static func format(_ value: Double) -> String {
        value.formatted(.number.precision(.significantDigits(1...12)).grouping(.automatic))
    }

    private struct Parser {
        var input: Substring
        var depth = 0

        private mutating func take(_ characters: String) -> Character? {
            guard let first = input.first, characters.contains(first) else { return nil }
            input.removeFirst()
            return first
        }

        mutating func sum() -> Double? {
            guard var total = product() else { return nil }
            while let sign = take("+-") {
                guard let next = product() else { return nil }
                total = sign == "+" ? total + next : total - next
            }
            return total
        }

        private mutating func product() -> Double? {
            guard var total = signed() else { return nil }
            while let sign = take("*/") {
                guard let next = signed() else { return nil }
                total = sign == "*" ? total * next : total / next
            }
            return total
        }

        private mutating func signed() -> Double? {
            depth += 1
            defer { depth -= 1 }
            guard depth < 60 else { return nil }
            if take("-") != nil { return signed().map { -$0 } }
            return power()
        }

        private mutating func power() -> Double? {
            guard let base = atom() else { return nil }
            guard take("^") != nil else { return base }
            return signed().map { pow(base, $0) }
        }

        private mutating func atom() -> Double? {
            var value: Double
            if take("(") != nil {
                guard let inner = sum(), take(")") != nil else { return nil }
                value = inner
            } else {
                let digits = input.prefix { $0.isNumber || $0 == "." }
                guard let number = Double(digits) else { return nil }
                input.removeFirst(digits.count)
                value = number
            }
            while take("%") != nil { value /= 100 }
            return value
        }
    }
}

import CryptoKit
import Foundation

/// Finds passwords worth changing, without any of them leaving the Mac.
public enum PasswordCheck {
    public enum Concern: Hashable, Sendable {
        case leaked(Int), reused(Int), weak

        /// The most urgent first.
        public var order: Int {
            switch self {
            case .leaked: 0
            case .reused: 1
            case .weak: 2
            }
        }
        public var text: String {
            switch self {
            case .leaked: "Found in a data leak"
            case .reused(let count): "Used on \(count) sites"
            case .weak: "Easy to guess"
            }
        }
    }

    /// The ones that guessing programs try first.
    private static let common: Set<String> = [
        "password", "passw0rd", "qwerty", "qwertyuiop", "asdfgh", "asdfghjkl", "zxcvbn", "zxcvbnm", "letmein", "welcome", "monkey", "dragon", "football", "baseball", "iloveyou", "sunshine",
        "princess", "superman", "batman", "admin", "login", "master", "shadow", "trustno", "starwars", "whatever", "freedom", "changeme", "secret", "hello", "abc", "abcdef",
    ]

    /// About how many yes-or-no questions it takes to guess a password. Fewer than 50 is not enough.
    public static func strength(_ password: String, near words: [String] = []) -> Double {
        guard !password.isEmpty else { return 0 }
        var letters = password.lowercased()
        // Words that anyone would try count for almost nothing.
        var bits = 0.0
        for word in common.union(words.map { $0.lowercased() }).filter({ $0.count > 2 }).sorted(by: { $0.count > $1.count }) where letters.contains(word) {
            letters = letters.replacing(word, with: "")
            bits += 6
        }
        var kinds = 0.0
        if password.contains(where: \.isLowercase) { kinds += 26 }
        if password.contains(where: \.isUppercase) { kinds += 26 }
        if password.contains(where: \.isNumber) { kinds += 10 }
        if password.contains(where: { !$0.isLetter && !$0.isNumber }) { kinds += 24 }
        // Letters without upper and lower case, such as Hindi or Chinese, come from large alphabets.
        if kinds == 0 { kinds = 100 }
        var last: UInt32?, step: Int64?
        for scalar in letters.unicodeScalars {
            let next = last.map { Int64(scalar.value) - Int64($0) }
            // “aaaa”, “1234” and “dcba” go on the way they began.
            bits += next != nil && next == step && abs(next!) <= 1 ? 1 : log2(kinds)
            step = next
            last = scalar.value
        }
        return bits
    }

    public static func isWeak(_ login: Login) -> Bool {
        let words = login.host.split(separator: ".").map(String.init) + login.username.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return strength(login.password, near: words) < 50
    }

    /// The concerns about each login, by its identifier.
    public static func concerns(_ logins: [Login]) -> [String: [Concern]] {
        let groups = Dictionary(grouping: logins.filter { !$0.password.isEmpty }, by: \.password)
        var result: [String: [Concern]] = [:]
        for (_, group) in groups {
            let sites = Set(group.map { PublicSuffixes.owner(of: $0.host) ?? $0.host }).count
            for login in group {
                var concerns: [Concern] = []
                if sites > 1 { concerns.append(.reused(sites)) }
                if isWeak(login) { concerns.append(.weak) }
                if !concerns.isEmpty { result[login.id] = concerns }
            }
        }
        return result
    }

    // MARK: Leaks

    /// What to ask Have I Been Pwned: the first five letters of the password's fingerprint. Hundreds of passwords share
    /// them, so the answer is a list, and only this Mac knows which line to look for.
    public static func question(for password: String) -> (start: String, rest: String) {
        let hash = Insecure.SHA1.hash(data: Data(password.utf8)).map { String(format: "%02X", $0) }.joined()
        return (String(hash.prefix(5)), String(hash.dropFirst(5)))
    }

    /// How often a password was seen in leaks.
    public static func count(of rest: String, in answer: String) -> Int {
        for line in answer.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":")
            if parts.count == 2, parts[0].uppercased() == rest { return Int(parts[1].trimmingCharacters(in: .whitespaces)) ?? 0 }
        }
        return 0
    }

    // MARK: New ones

    /// Three groups of six, about 100 bits: easy to read aloud, and accepted by nearly every site. Where a site allows
    /// fewer characters, it uses all of them.
    public static func strongPassword(longest: Int = 0) -> String {
        let letters = Array("abcdefghjkmnpqrstuvwxyzABCDEFGHJKMNPQRSTUVWXYZ23456789")
        let isShort = longest > 0 && longest < 20, length = isShort ? max(longest, 4) : 18
        while true {
            let plain = (0..<length).map { _ in letters.randomElement()! }
            guard plain.contains(where: \.isUppercase), plain.contains(where: \.isLowercase), plain.contains(where: \.isNumber) else { continue }
            return isShort ? String(plain) : stride(from: 0, to: length, by: 6).map { String(plain[$0..<$0 + 6]) }.joined(separator: "-")
        }
    }
}

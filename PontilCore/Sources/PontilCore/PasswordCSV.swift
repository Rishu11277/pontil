import Foundation

public struct ImportedLogin: Sendable, Equatable {
    public var host: String
    public var username: String
    public var password: String
}

/// Reads the CSV file that Chrome, Safari, Firefox and most password managers export.
public enum PasswordCSV {
    public static func parse(_ text: String) -> [ImportedLogin] {
        var rows = rows(text)
        guard !rows.isEmpty else { return [] }
        let header = rows.removeFirst().map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased()
        }
        func column(_ names: Set<String>) -> Int? { header.firstIndex(where: names.contains) }
        guard let site = column(["url", "website", "login_uri", "urls"]),
            let user = column(["username", "login_username", "user", "login"]),
            let secret = column(["password", "login_password"])
        else { return [] }
        return rows.compactMap { row in
            guard row.count > max(site, user, secret), !row[secret].isEmpty,
                let host = (URL(string: row[site])?.host() ?? URL(string: "https://\(row[site])")?.host())?.lowercased()
            else { return nil }
            return ImportedLogin(host: host, username: row[user], password: row[secret])
        }
    }

    static func rows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        // "\r\n" is one Character in Swift, so both line endings are covered below.
        var characters = text.makeIterator(), next = characters.next()
        func isBreak(_ character: Character) -> Bool { character == "\n" || character == "\r\n" || character == "\r" }
        while let character = next {
            next = characters.next()
            if quoted {
                if character == "\"" {
                    if next == "\"" {
                        field.append("\"")
                        next = characters.next()
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(character)
                }
            } else if character == "\"" {
                quoted = true
            } else if character == "," {
                row.append(field)
                field = ""
            } else if isBreak(character) {
                row.append(field)
                field = ""
                if row != [""] { rows.append(row) }
                row = []
            } else {
                field.append(character)
            }
        }
        row.append(field)
        if row != [""] { rows.append(row) }
        return rows
    }
}

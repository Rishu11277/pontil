import Foundation

public struct ImportedLogin: Sendable, Equatable {
    public var host: String
    public var username: String
    public var password: String
    public var note: String?
    public var codeKey: String?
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
        let note = column(["note", "notes", "extra"]), code = column(["otpauth", "login_totp", "totp", "otp"])
        func value(_ index: Int?, in row: [String]) -> String? { index.flatMap { $0 < row.count && !row[$0].isEmpty ? row[$0] : nil } }
        return rows.compactMap { row in
            guard row.count > max(site, user, secret), !row[secret].isEmpty,
                let host = (URL(string: row[site])?.host() ?? URL(string: "https://\(row[site])")?.host())?.lowercased()
            else { return nil }
            return ImportedLogin(host: host, username: row[user], password: row[secret], note: value(note, in: row), codeKey: value(code, in: row))
        }
    }

    /// The same format that Chrome writes, with one more column for one-time codes.
    public static func write(_ logins: [Login]) -> String {
        func quoted(_ text: String) -> String { text.contains(where: { ",\"".contains($0) || $0.isNewline }) ? "\"\(text.replacing("\"", with: "\"\""))\"" : text }
        let rows = logins.map { [$0.host, "https://\($0.host)/", $0.username, $0.password, $0.note ?? "", $0.codeKey ?? ""].map(quoted).joined(separator: ",") }
        return (["name,url,username,password,note,otpauth"] + rows).joined(separator: "\r\n") + "\r\n"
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

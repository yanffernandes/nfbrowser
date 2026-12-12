// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import Foundation

/// Password exports from Apple Passwords, Chrome, Firefox, Bitwarden, LastPass and 1Password.
enum CSVPasswordImporter {
    enum Format: String, Sendable {
        case applePasswords = "Apple Passwords"
        case chrome = "Chrome"
        case firefox = "Firefox"
        case bitwarden = "Bitwarden"
        case lastPass = "LastPass"
        case onePassword = "1Password"
    }

    enum Failure: Error { case unreadable, unknownFormat, empty }

    private struct Columns {
        let url: String
        let username: String
        let password: String
    }

    private static let formats: [(Format, Set<String>, Columns)] = [
        (
            .applePasswords,
            ["title", "url", "username", "password", "otpauth"],
            Columns(url: "url", username: "username", password: "password")
        ),
        (
            .bitwarden,
            ["login_uri", "login_username", "login_password"],
            Columns(url: "login_uri", username: "login_username", password: "login_password")
        ),
        (
            .lastPass,
            ["url", "username", "password", "extra", "grouping"],
            Columns(url: "url", username: "username", password: "password")
        ),
        (
            .firefox,
            ["url", "username", "password", "httprealm", "formactionorigin"],
            Columns(url: "url", username: "username", password: "password")
        ),
        (
            .onePassword,
            ["title", "url", "username", "password"],
            Columns(url: "url", username: "username", password: "password")
        ),
        (
            .chrome,
            ["name", "url", "username", "password"],
            Columns(url: "url", username: "username", password: "password")
        )
    ]

    static func read(_ file: URL) -> Swift.Result<(Format, BrowserImportBatch), Failure> {
        guard let data = try? Data(contentsOf: file),
              let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
        else { return .failure(.unreadable) }
        return parse(text)
    }

    static func parse(_ text: String) -> Swift.Result<(Format, BrowserImportBatch), Failure> {
        let table = rows(text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text)
        guard let header = table.first?.map({ $0.trimmingCharacters(in: .whitespaces).lowercased() }) else {
            return .failure(.empty)
        }
        let names = Set(header)
        guard let (format, _, columns) = formats.first(where: { $0.1.isSubset(of: names) }),
              let urlIndex = header.firstIndex(of: columns.url),
              let userIndex = header.firstIndex(of: columns.username),
              let passIndex = header.firstIndex(of: columns.password)
        else { return .failure(.unknownFormat) }
        var batch = BrowserImportBatch()
        var skipped = 0
        for row in table.dropFirst() where row.count > max(urlIndex, userIndex, passIndex) {
            let password = row[passIndex]
            guard !password.isEmpty,
                  let url = URL(string: row[urlIndex].trimmingCharacters(in: .whitespaces)),
                  url.scheme == "https" || url.scheme == "http"
            else {
                skipped += 1
                continue
            }
            batch.logins.append(BrowserImportBatch.Login(
                url: url,
                username: row[userIndex],
                password: password,
                created: nil,
                changed: nil
            ))
        }
        if skipped > 0 {
            batch.problems.append(BrowserImportProblem(
                message: "\(skipped) entries had no website or no password, so they were left out.",
                fix: .none
            ))
        }
        return batch.logins.isEmpty && skipped == 0 ? .failure(.empty) : .success((format, batch))
    }

    /// RFC 4180: quoted fields may hold commas, quotes and line breaks.
    static func rows(_ text: String) -> [[String]] {
        var parsed: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?
        while let char = pending ?? iterator.next() {
            pending = nil
            if quoted {
                if char == "\"" {
                    if let next = iterator.next() {
                        if next == "\"" {
                            field.append("\"")
                        } else {
                            quoted = false
                            pending = next
                        }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(char)
                }
                continue
            }
            switch char {
            case "\"" where field.isEmpty:
                quoted = true
            case ",":
                row.append(field)
                field = ""
            case "\n", "\r":
                row.append(field)
                field = ""
                if !(row.count == 1 && row[0].isEmpty) {
                    parsed.append(row)
                }
                row = []
            default:
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            parsed.append(row)
        }
        return parsed
    }
}

// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import Foundation

/// Firefox and Zen. Profiles come from `profiles.ini`; bookmarks and history from `places.sqlite`.
enum FirefoxBrowserImporter {
    struct Browser: Sendable, Hashable {
        let name: String
        let bundleID: String
        let root: String
    }

    static let browsers: [Browser] = [
        Browser(name: "Firefox", bundleID: "org.mozilla.firefox", root: "Firefox"),
        Browser(name: "Zen", bundleID: "app.zen-browser.zen", root: "zen")
    ]

    static func rootURL(of browser: Browser) -> URL {
        BrowserDataFolders.applicationSupport.appendingPathComponent(browser.root, isDirectory: true)
    }

    static func profiles(of browser: Browser) -> [URL] {
        let root = rootURL(of: browser)
        guard let ini = try? String(contentsOf: root.appendingPathComponent("profiles.ini"), encoding: .utf8)
        else { return [] }
        var paths: [String] = []
        var installDefaults: [String] = []
        var section = ""
        for line in ini.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("[") {
                section = line
                continue
            }
            guard let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq]
            let value = String(line[line.index(after: eq)...])
            if section.hasPrefix("[Install"), key == "Default" {
                installDefaults.append(value)
            }
            if section.hasPrefix("[Profile"), key == "Path" {
                paths.append(value)
            }
        }
        let ordered = installDefaults + paths.filter { !installDefaults.contains($0) }
        return ordered
            .map { $0.hasPrefix("/") ? URL(fileURLWithPath: $0) : root.appendingPathComponent($0) }
            .filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("places.sqlite").path) }
    }

    static func isInstalled(_ browser: Browser) -> Bool {
        !profiles(of: browser).isEmpty
    }

    static func read(
        _ browser: Browser,
        _ choice: ChromiumBrowserImporter.Choice,
        primaryPassword: String = ""
    ) -> BrowserImportBatch {
        var batch = BrowserImportBatch()
        for profile in profiles(of: browser) {
            if choice.contains(.passwords) {
                readLogins(browser, profile, primaryPassword, into: &batch)
            }
            if choice
                .contains(.bookmarks)
            {
                batch.bookmarks += bookmarks(at: profile.appendingPathComponent("places.sqlite"))
            }
            if choice
                .contains(.history)
            {
                batch.history += history(at: profile.appendingPathComponent("places.sqlite"))
            }
            if choice.contains(.cookies) {
                let read = SignInCookieImporter.firefox(at: profile.appendingPathComponent("cookies.sqlite"))
                batch.cookies += read.cookies
                batch.unreadableCookies += read.unreadable
            }
        }
        return batch
    }

    static func counts(_ browser: Browser) -> (passwords: Int, bookmarks: Int, history: Int) {
        var passwords = 0
        var bookmarks = 0
        var history = 0
        for profile in profiles(of: browser) {
            passwords += passwordCount(in: profile)
            let places = profile.appendingPathComponent("places.sqlite")
            guard let db = SQLiteCopyReader(places) else { continue }
            db.rows("SELECT count(*) FROM moz_bookmarks WHERE type = 1") { bookmarks += Int($0.int(0)) }
            db.rows("SELECT count(*) FROM moz_places WHERE last_visit_date IS NOT NULL") { history += Int($0.int(0)) }
        }
        return (passwords, bookmarks, history)
    }

    static func bookmarks(at file: URL) -> [BrowserImportBatch.Bookmark] {
        guard FileManager.default.fileExists(atPath: file.path), let db = SQLiteCopyReader(file) else { return [] }
        var folders: [Int64: (name: String, parent: Int64, isRoot: Bool)] = [:]
        db.rows("SELECT id, title, parent, guid FROM moz_bookmarks WHERE type = 2") { row in
            folders[row.int(0)] = (
                row.string(1),
                row.int(2),
                row.string(3).hasSuffix("_____") || row.int(0) == row.int(2)
            )
        }
        var result: [BrowserImportBatch.Bookmark] = []
        db
            .rows(
                "SELECT p.url, b.title, b.parent FROM moz_bookmarks b JOIN moz_places p ON p.id = b.fk WHERE b.type = 1 ORDER BY b.parent, b.position"
            ) { row in
                guard let url = URL(string: row.string(0)),
                      url.scheme == "http" || url.scheme == "https" else { return }
                let title = row.string(1)
                result.append(BrowserImportBatch.Bookmark(
                    url: url,
                    title: title.isEmpty ? (url.host ?? url.absoluteString) : title,
                    folders: folderPath(row.int(2), folders: folders)
                ))
            }
        return result
    }

    static func history(at file: URL) -> [BrowserImportBatch.Visit] {
        guard FileManager.default.fileExists(atPath: file.path), let db = SQLiteCopyReader(file) else { return [] }
        var result: [BrowserImportBatch.Visit] = []
        let sql = """
        SELECT url, title, visit_count, last_visit_date FROM moz_places
        WHERE hidden = 0 AND last_visit_date IS NOT NULL
        ORDER BY last_visit_date DESC LIMIT 20000
        """
        db.rows(sql) { row in
            guard let url = URL(string: row.string(0)), ImportURL.shouldRecord(url), row.int(3) > 0 else { return }
            result.append(BrowserImportBatch.Visit(
                url: url,
                title: row.string(1),
                count: Int(row.int(2)),
                date: Date(timeIntervalSince1970: Double(row.int(3)) / 1_000_000)
            ))
        }
        return result
    }

    private static func passwordCount(in profile: URL) -> Int {
        if let data = try? Data(contentsOf: profile.appendingPathComponent("logins.json")),
           let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return (file["logins"] as? [Any])?.count ?? 0
        }
        let database = profile.appendingPathComponent("logins.db")
        guard FileManager.default.fileExists(atPath: database.path),
              let db = SQLiteCopyReader(database) else { return 0 }
        var count = 0
        db
            .rows(
                "SELECT (SELECT count(*) FROM loginsL WHERE is_deleted = 0) + (SELECT count(*) FROM loginsM WHERE is_deleted = 0)"
            ) {
                count += Int($0.int(0))
            }
        return count
    }

    private static func readLogins(
        _ browser: Browser,
        _ profile: URL,
        _ primaryPassword: String,
        into batch: inout BrowserImportBatch
    ) {
        let json = profile.appendingPathComponent("logins.json")
        if let data = try? Data(contentsOf: json),
           let file = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let logins = file["logins"] as? [[String: Any]], !logins.isEmpty
        {
            readJSONLogins(browser, profile, logins, primaryPassword, into: &batch)
            return
        }
        let database = profile.appendingPathComponent("logins.db")
        guard FileManager.default.fileExists(atPath: database.path),
              let reader = SQLiteCopyReader(database) else { return }
        var count: Int64 = 0
        reader
            .rows(
                "SELECT (SELECT count(*) FROM loginsL WHERE is_deleted = 0) + (SELECT count(*) FROM loginsM WHERE is_deleted = 0)"
            ) {
                count = $0.int(0)
            }
        guard count > 0 else { return }
        batch.problems.append(BrowserImportProblem(
            message: "\(browser.name) keeps its \(count) passwords in a newer format NF Browser can’t read yet. Export them as a CSV file, then choose that file here.",
            fix: .chooseFile
        ))
    }

    private static func readJSONLogins(
        _ browser: Browser,
        _ profile: URL,
        _ logins: [[String: Any]],
        _ primaryPassword: String,
        into batch: inout BrowserImportBatch
    ) {
        switch FirefoxCrypto.key(in: profile, primaryPassword: primaryPassword) {
        case .failure(.primaryPassword):
            guard !batch.problems.contains(where: { $0.fix == .primaryPassword }) else { return }
            let message = primaryPassword.isEmpty
                ? "\(browser.name) has a primary password. Type it to bring its passwords over."
                : "That isn’t \(browser.name)’s primary password. Check it and try again."
            batch.problems.append(BrowserImportProblem(message: message, fix: .primaryPassword))
        case .failure(.unreadable):
            batch.problems.append(BrowserImportProblem(
                message: "\(browser.name)’s passwords are in a format NF Browser can’t read. Export them as a CSV file, then choose that file here.",
                fix: .chooseFile
            ))
        case let .success(key):
            batch.logins += logins.compactMap { login($0, key: key) }
        }
    }

    private static func login(_ login: [String: Any], key: Data) -> BrowserImportBatch.Login? {
        guard let host = login["hostname"] as? String, let url = URL(string: host),
              let user = (login["encryptedUsername"] as? String).flatMap({ FirefoxCrypto.decryptField($0, key: key) }),
              let password = (login["encryptedPassword"] as? String)
              .flatMap({ FirefoxCrypto.decryptField($0, key: key) }),
              !password.isEmpty
        else { return nil }
        let created = (login["timeCreated"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        let changed = (login["timePasswordChanged"] as? Double).map { Date(timeIntervalSince1970: $0 / 1000) }
        return BrowserImportBatch.Login(
            url: url,
            username: user,
            password: password,
            created: created,
            changed: changed
        )
    }

    private static func folderPath(
        _ id: Int64,
        folders: [Int64: (name: String, parent: Int64, isRoot: Bool)]
    ) -> [String] {
        var names: [String] = []
        var at = id
        var steps = 0
        while let folder = folders[at], !folder.isRoot, steps < 32 {
            names.insert(folder.name.isEmpty ? "Folder" : folder.name, at: 0)
            at = folder.parent
            steps += 1
        }
        return names
    }
}

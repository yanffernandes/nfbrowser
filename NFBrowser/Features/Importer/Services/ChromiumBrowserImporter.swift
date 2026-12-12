// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import Foundation

/// Chrome and the browsers built on it. Each profile has `Login Data`, `Bookmarks` and `History`.
enum ChromiumBrowserImporter {
    struct Browser: Sendable, Hashable {
        let name: String
        let bundleID: String
        let root: String
        let keychainService: String
        let keychainAccount: String
        var profile: String?
        var profileName: String?

        func only(_ folder: String, named display: String) -> Browser {
            var copy = self
            copy.profile = folder
            copy.profileName = display
            return copy
        }
    }

    struct Choice: OptionSet, Sendable {
        let rawValue: Int
        static let passwords = Choice(rawValue: 1)
        static let bookmarks = Choice(rawValue: 2)
        static let history = Choice(rawValue: 4)
        static let cookies = Choice(rawValue: 16)
    }

    static let browsers: [Browser] = [
        Browser(
            name: "Arc",
            bundleID: "company.thebrowser.Browser",
            root: "Arc/User Data",
            keychainService: "Arc Safe Storage",
            keychainAccount: "Arc"
        ),
        Browser(
            name: "Chrome",
            bundleID: "com.google.Chrome",
            root: "Google/Chrome",
            keychainService: "Chrome Safe Storage",
            keychainAccount: "Chrome"
        ),
        Browser(
            name: "Dia",
            bundleID: "company.thebrowser.dia",
            root: "Dia/User Data",
            keychainService: "Dia Safe Storage",
            keychainAccount: "Dia"
        ),
        Browser(
            name: "Edge",
            bundleID: "com.microsoft.edgemac",
            root: "Microsoft Edge",
            keychainService: "Microsoft Edge Safe Storage",
            keychainAccount: "Microsoft Edge"
        ),
        Browser(
            name: "Brave",
            bundleID: "com.brave.Browser",
            root: "BraveSoftware/Brave-Browser",
            keychainService: "Brave Safe Storage",
            keychainAccount: "Brave"
        ),
        Browser(
            name: "Vivaldi",
            bundleID: "com.vivaldi.Vivaldi",
            root: "Vivaldi",
            keychainService: "Vivaldi Safe Storage",
            keychainAccount: "Vivaldi"
        ),
        Browser(
            name: "Opera",
            bundleID: "com.operasoftware.Opera",
            root: "com.operasoftware.Opera",
            keychainService: "Opera Safe Storage",
            keychainAccount: "Opera"
        )
    ]

    static func rootURL(of browser: Browser) -> URL {
        BrowserDataFolders.applicationSupport.appendingPathComponent(browser.root, isDirectory: true)
    }

    static func profiles(of browser: Browser) -> [URL] {
        let root = rootURL(of: browser)
        var names = profileFolderNames(in: root)
        if names.isEmpty {
            names = ["Default"]
        }
        if let only = browser.profile {
            names = names.filter { $0 == only }
        }
        return names.map { root.appendingPathComponent($0, isDirectory: true) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    static func isInstalled(_ browser: Browser) -> Bool {
        !profiles(of: browser).isEmpty
    }

    static func profileNames(of browser: Browser) -> [(folder: String, name: String)] {
        let root = rootURL(of: browser)
        guard let data = try? Data(contentsOf: root.appendingPathComponent("Local State")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let profile = json["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any]
        else { return [] }
        let order = (profile["profiles_order"] as? [String]) ?? cache.keys.sorted()
        let found: [(String, String, String?)] = order.compactMap { folder in
            guard let info = cache[folder] as? [String: Any],
                  FileManager.default.fileExists(atPath: root.appendingPathComponent(folder).path)
            else { return nil }
            let name = (info["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder
            let email = (info["user_name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            return (folder, name, email)
        }
        let counts = Dictionary(grouping: found, by: { $0.1 }).mapValues(\.count)
        return found.map { folder, name, email in
            guard counts[name, default: 0] > 1 else { return (folder, name) }
            return (folder, "\(name) (\(email ?? folder))")
        }
    }

    static func read(_ browser: Browser, _ choice: Choice) -> BrowserImportBatch {
        var batch = BrowserImportBatch()
        let profiles = profiles(of: browser)
        if isLocked(browser, profiles: profiles) {
            batch.problems.append(BrowserImportProblem(
                message: "macOS keeps \(browser.name)’s data private until you allow NF Browser to read it. In System Settings › Privacy & Security › Files and Folders, turn on \(browser.name), then try again.",
                fix: .fullDiskAccess
            ))
            return batch
        }
        let cookieFiles = cookieFiles(profiles, choice: choice)
        let key = decryptionKey(
            browser,
            wantsPasswords: choice.contains(.passwords),
            cookieFiles: cookieFiles,
            into: &batch
        )
        if choice.contains(.passwords), case let .success(key)? = key {
            readPasswords(browser, profiles: profiles, key: key, into: &batch)
        }
        if !cookieFiles.isEmpty, key != .failure(.denied) {
            for file in cookieFiles {
                let read = SignInCookieImporter.chromium(at: file, key: try? key?.get())
                batch.cookies += read.cookies
                batch.unreadableCookies += read.unreadable
            }
        }
        if choice.contains(.bookmarks) {
            for profile in profiles {
                batch.bookmarks += bookmarks(at: profile.appendingPathComponent("Bookmarks"))
            }
        }
        if choice.contains(.history) {
            for profile in profiles {
                batch.history += history(
                    at: profile.appendingPathComponent("History"),
                    limit: browser.name == "Arc" ? nil : 20000
                )
            }
        }
        return batch
    }

    static func counts(_ browser: Browser) -> (passwords: Int, bookmarks: Int, history: Int) {
        var passwords = 0
        var history = 0
        for profile in profiles(of: browser) {
            for file in ["Login Data", "Login Data For Account"] {
                let url = profile.appendingPathComponent(file)
                guard FileManager.default.fileExists(atPath: url.path), let db = SQLiteCopyReader(url) else { continue }
                db.rows("SELECT count(*) FROM logins WHERE blacklisted_by_user = 0") { passwords += Int($0.int(0)) }
            }
            let historyURL = profile.appendingPathComponent("History")
            if FileManager.default.fileExists(atPath: historyURL.path), let db = SQLiteCopyReader(historyURL) {
                db.rows("SELECT count(*) FROM urls WHERE hidden = 0") { history += Int($0.int(0)) }
            }
        }
        let bookmarks = profiles(of: browser)
            .map { self.bookmarks(at: $0.appendingPathComponent("Bookmarks")).count }
            .reduce(0, +)
        return (passwords, bookmarks, history)
    }

    static func bookmarks(at file: URL) -> [BrowserImportBatch.Bookmark] {
        guard let data = try? Data(contentsOf: file),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [] }
        return bookmarks(in: json)
    }

    static func bookmarks(in json: [String: Any]) -> [BrowserImportBatch.Bookmark] {
        guard let roots = json["roots"] as? [String: Any] else { return [] }
        var result: [BrowserImportBatch.Bookmark] = []
        for name in ["bookmark_bar", "other", "synced"] {
            if let root = roots[name] as? [String: Any] {
                walkBookmark(root, path: [], into: &result)
            }
        }
        return result
    }

    static func history(at file: URL, limit: Int? = 20000) -> [BrowserImportBatch.Visit] {
        guard FileManager.default.fileExists(atPath: file.path), let db = SQLiteCopyReader(file) else { return [] }
        var result: [BrowserImportBatch.Visit] = []
        let sql = """
        SELECT url, title, visit_count, last_visit_time FROM urls
        WHERE hidden = 0 ORDER BY last_visit_time DESC
        """ + (limit.map { " LIMIT \(max(0, $0))" } ?? "")
        db.rows(sql) { row in
            guard let url = URL(string: row.string(0)), ImportURL.shouldRecord(url),
                  let date = ChromiumCrypto.date(row.int(3))
            else { return }
            result.append(BrowserImportBatch.Visit(url: url, title: row.string(1), count: Int(row.int(2)), date: date))
        }
        return result
    }

    private static func profileFolderNames(in root: URL) -> [String] {
        guard let data = try? Data(contentsOf: root.appendingPathComponent("Local State")),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let cache = (json["profile"] as? [String: Any])?["info_cache"] as? [String: Any]
        else { return [] }
        return cache.keys.sorted()
    }

    private static func isLocked(_ browser: Browser, profiles: [URL]) -> Bool {
        let files = profiles.flatMap { profile in
            ["Login Data", "Bookmarks", "History"].map { profile.appendingPathComponent($0) }
                + [SignInCookieImporter.chromiumFile(in: profile)]
        }
        if files
            .contains(where: {
                FileManager.default.fileExists(atPath: $0.path) && !FileManager.default.isReadableFile(atPath: $0.path)
            })
        {
            return true
        }
        return profiles.isEmpty && FileManager.default.fileExists(atPath: rootURL(of: browser).path)
    }

    private static func cookieFiles(_ profiles: [URL], choice: Choice) -> [URL] {
        guard choice.contains(.cookies) else { return [] }
        return profiles.map(SignInCookieImporter.chromiumFile(in:))
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private static func decryptionKey(
        _ browser: Browser,
        wantsPasswords: Bool,
        cookieFiles: [URL],
        into batch: inout BrowserImportBatch
    ) -> Swift.Result<Data, ChromiumCrypto.KeyError>? {
        guard wantsPasswords || !cookieFiles.isEmpty else { return nil }
        let key = ChromiumCrypto.safeStorageKey(service: browser.keychainService, account: browser.keychainAccount)
        if case .failure(.denied) = key {
            let both = wantsPasswords && !cookieFiles.isEmpty
            let what = both ? "passwords and sign-ins" : wantsPasswords ? "passwords" : "sign-ins"
            batch.problems.append(BrowserImportProblem(
                message: "\(browser.name)’s \(what) stayed locked. Try again, type your Mac’s password when macOS asks, and click Always Allow.",
                fix: .retry
            ))
        }
        return key
    }

    private static func readPasswords(
        _ browser: Browser,
        profiles: [URL],
        key: Data,
        into batch: inout BrowserImportBatch
    ) {
        var unreadable = 0
        for profile in profiles {
            for file in ["Login Data", "Login Data For Account"] {
                let read = logins(at: profile.appendingPathComponent(file), key: key)
                batch.logins += read.logins
                unreadable += read.unreadable
            }
        }
        guard unreadable > 0 else { return }
        let message = batch.logins.isEmpty
            ? "NF Browser couldn’t open \(browser.name)’s passwords. Quit \(browser.name), then try again."
            : "\(unreadable) passwords from \(browser.name) couldn’t be opened. Quit \(browser.name), then try again."
        batch.problems.append(BrowserImportProblem(message: message, fix: .retry))
    }

    private static func logins(at file: URL, key: Data) -> (logins: [BrowserImportBatch.Login], unreadable: Int) {
        guard FileManager.default.fileExists(atPath: file.path) else { return ([], 0) }
        guard let db = SQLiteCopyReader(file) else { return ([], 1) }
        var withPassword = 0
        db.rows("SELECT count(*) FROM logins WHERE blacklisted_by_user = 0 AND length(password_value) > 0") {
            withPassword = Int($0.int(0))
        }
        var result = readLoginRows(db, key: key, withChanged: true)
        if result.isEmpty {
            result = readLoginRows(db, key: key, withChanged: false)
        }
        return (result, max(0, withPassword - result.count))
    }

    private static func readLoginRows(
        _ db: SQLiteCopyReader,
        key: Data,
        withChanged: Bool
    ) -> [BrowserImportBatch.Login] {
        let columns = "origin_url, username_value, password_value, date_created" +
            (withChanged ? ", date_password_modified" : "")
        var result: [BrowserImportBatch.Login] = []
        db.rows("SELECT \(columns) FROM logins WHERE blacklisted_by_user = 0") { row in
            guard let url = URL(string: row.string(0)),
                  let password = ChromiumCrypto.decryptText(row.data(2), key: key),
                  !password.isEmpty
            else { return }
            var login = BrowserImportBatch.Login(
                url: url,
                username: row.string(1),
                password: password,
                created: ChromiumCrypto.date(row.int(3)),
                changed: nil
            )
            if withChanged {
                login.changed = ChromiumCrypto.date(row.int(4))
            }
            result.append(login)
        }
        return result
    }

    private static func walkBookmark(
        _ node: [String: Any],
        path: [String],
        into result: inout [BrowserImportBatch.Bookmark]
    ) {
        if node["type"] as? String == "url",
           let string = node["url"] as? String,
           let url = URL(string: string),
           url.scheme == "http" || url.scheme == "https"
        {
            result.append(BrowserImportBatch.Bookmark(
                url: url,
                title: node["name"] as? String ?? url.host ?? string,
                folders: path
            ))
        }
        for child in node["children"] as? [[String: Any]] ?? [] {
            let inner: [String]
            if child["type"] as? String == "folder" {
                let name = (child["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "Folder"
                inner = path + [name]
            } else {
                inner = path
            }
            walkBookmark(child, path: inner, into: &result)
        }
    }
}

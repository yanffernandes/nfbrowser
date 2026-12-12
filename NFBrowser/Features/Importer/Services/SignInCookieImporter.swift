// Adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.

import CommonCrypto
import Foundation

/// Cookies another browser kept on this Mac, so the sites you're signed in to can come over.
enum SignInCookieImporter {
    enum SameSite: Sendable, Equatable { case unset, none, lax, strict }

    struct Read: Sendable {
        var cookies: [ImportedCookie] = []
        var unreadable = 0
    }

    enum Outcome { case cookie(ImportedCookie), skipped, unreadable }

    static func note(unreadable: Int, broughtAny: Bool, from browser: String) -> String? {
        guard unreadable > 0 else { return nil }
        return broughtAny
            ? "A few sign-ins from \(browser) couldn’t come over, so some sites may ask you to sign in again."
            : "Sign-ins from \(browser) couldn’t come over, so sites will ask you to sign in again."
    }

    static func hasAny(chromium profiles: [URL]) -> Bool {
        profiles.contains { profile in
            let file = chromiumFile(in: profile)
            guard FileManager.default.fileExists(atPath: file.path),
                  let db = SQLiteCopyReader(file) else { return false }
            var any = false
            db.rows("SELECT 1 FROM cookies LIMIT 1") { _ in any = true }
            return any
        }
    }

    static func hasAny(firefox profiles: [URL]) -> Bool {
        profiles.contains { profile in
            let file = profile.appendingPathComponent("cookies.sqlite")
            guard FileManager.default.fileExists(atPath: file.path),
                  let db = SQLiteCopyReader(file) else { return false }
            var any = false
            db.rows("SELECT 1 FROM moz_cookies WHERE originAttributes = '' LIMIT 1") { _ in any = true }
            return any
        }
    }

    static func chromiumFile(in profile: URL) -> URL {
        let network = profile.appendingPathComponent("Network/Cookies")
        return FileManager.default.fileExists(atPath: network.path) ? network : profile
            .appendingPathComponent("Cookies")
    }

    static func chromium(at file: URL, key: Data?, now: Date = Date()) -> Read {
        guard FileManager.default.fileExists(atPath: file.path) else { return Read() }
        guard let db = SQLiteCopyReader(file) else { return Read(unreadable: 1) }
        var version = 0
        db.rows("SELECT value FROM meta WHERE key = 'version'") { version = Int($0.string(0)) ?? 0 }
        var columns = Set<String>()
        db.rows("PRAGMA table_info(cookies)") { columns.insert($0.string(1)) }
        guard columns.contains("host_key"), columns.contains("encrypted_value") else { return Read() }
        func column(_ name: String, else fallback: String) -> String {
            columns.contains(name) ? name : fallback
        }
        let sql = """
        SELECT host_key, name, value, encrypted_value, path, expires_utc, is_secure, is_httponly,
               \(column("samesite", else: "-1")), \(column("is_persistent", else: "expires_utc != 0")),
               \(column("top_frame_site_key", else: "''"))
        FROM cookies
        """
        var read = Read()
        db.rows(sql) { row in
            switch chromiumCookie(row, key: key, version: version, now: now) {
            case let .cookie(cookie): read.cookies.append(cookie)
            case .skipped: break
            case .unreadable: read.unreadable += 1
            }
        }
        return read
    }

    static func firefox(at file: URL, now: Date = Date()) -> Read {
        guard FileManager.default.fileExists(atPath: file.path) else { return Read() }
        guard let db = SQLiteCopyReader(file) else { return Read(unreadable: 1) }
        var columns = Set<String>()
        db.rows("PRAGMA table_info(moz_cookies)") { columns.insert($0.string(1)) }
        guard columns.contains("host") else { return Read() }
        func column(_ name: String, else fallback: String) -> String {
            columns.contains(name) ? name : fallback
        }
        let sql = """
        SELECT host, name, value, path, expiry, isSecure, isHttpOnly, \(column("sameSite", else: "0")),
               \(column("originAttributes", else: "''")), \(column("isPartitionedAttributeSet", else: "0"))
        FROM moz_cookies
        """
        var read = Read()
        db.rows(sql) { row in
            if case let .cookie(cookie) = firefoxCookie(row, now: now) {
                read.cookies.append(cookie)
            }
        }
        return read
    }

    static func stripDomainHash(_ plain: Data, host: String, version: Int) -> Data? {
        guard version >= 24 else { return plain }
        let length = Int(CC_SHA256_DIGEST_LENGTH)
        guard plain.count >= length, plain.prefix(length) == sha256(Data(host.utf8)) else { return nil }
        return Data(plain.dropFirst(length))
    }

    private static func chromiumCookie(
        _ row: SQLiteCopyReader.Row,
        key: Data?,
        version: Int,
        now: Date
    ) -> Outcome {
        let host = row.string(0)
        let name = row.string(1)
        guard !host.isEmpty, !name.isEmpty else { return .skipped }
        guard row.string(10).isEmpty else { return .skipped }
        let persistent = row.int(9) != 0
        var expires: Date?
        if persistent {
            guard let date = ChromiumCrypto.date(row.int(5)), date > now else { return .skipped }
            expires = date
        }
        let value: String
        let encrypted = row.data(3)
        if encrypted.isEmpty {
            value = row.string(2)
        } else {
            guard let key, var plain = ChromiumCrypto.decryptBytes(encrypted, key: key) else { return .unreadable }
            defer { plain.resetBytes(in: 0 ..< plain.count) }
            guard let stripped = stripDomainHash(plain, host: host, version: version),
                  ChromiumCrypto.isText(stripped)
            else {
                return .unreadable
            }
            value = String(decoding: stripped, as: UTF8.self)
        }
        return .cookie(ImportedCookie(
            domain: host,
            name: name,
            value: value,
            path: row.string(4),
            expires: expires,
            secure: row.int(6) != 0,
            httpOnly: row.int(7) != 0,
            sameSite: sameSite(row.int(8))
        ))
    }

    private static func firefoxCookie(_ row: SQLiteCopyReader.Row, now: Date) -> Outcome {
        let host = row.string(0)
        let name = row.string(1)
        guard !host.isEmpty, !name.isEmpty else { return .skipped }
        guard row.string(8).isEmpty, row.int(9) == 0 else { return .skipped }
        let raw = row.int(4)
        let seconds = raw > 100_000_000_000 ? Double(raw) / 1000 : Double(raw)
        let expires = Date(timeIntervalSince1970: seconds)
        guard expires > now else { return .skipped }
        return .cookie(ImportedCookie(
            domain: host,
            name: name,
            value: row.string(2),
            path: row.string(3),
            expires: expires,
            secure: row.int(5) != 0,
            httpOnly: row.int(6) != 0,
            sameSite: sameSite(row.int(7), firefox: true)
        ))
    }

    private static func sameSite(_ raw: Int64, firefox: Bool = false) -> ImportedCookie.SameSite {
        if firefox {
            return switch raw {
            case 0: .none
            case 1: .lax
            case 2: .strict
            default: .unset
            }
        }
        return switch raw {
        case 0: .none
        case 1: .lax
        case 2: .strict
        default: .unset
        }
    }

    private static func sha256(_ data: Data) -> Data {
        var digest = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        digest.withUnsafeMutableBytes { out in
            data.withUnsafeBytes { input in
                _ = CC_SHA256(
                    input.baseAddress,
                    CC_LONG(data.count),
                    out.baseAddress?.assumingMemoryBound(to: UInt8.self)
                )
            }
        }
        return digest
    }
}

struct ImportedCookie: Sendable {
    enum SameSite: Sendable, Equatable { case unset, none, lax, strict }

    let domain: String
    let name: String
    let value: String
    let path: String
    let expires: Date?
    let secure: Bool
    let httpOnly: Bool
    let sameSite: SameSite

    var site: String {
        domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
    }

    var httpCookie: HTTPCookie? {
        var properties: [HTTPCookiePropertyKey: Any] = [
            .domain: domain,
            .path: path.isEmpty ? "/" : path,
            .name: name,
            .value: value
        ]
        if secure {
            properties[.secure] = "TRUE"
        }
        if httpOnly {
            properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE"
        }
        if let expires {
            properties[.expires] = expires
        }
        switch sameSite {
        case .lax: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
        case .strict: properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
        case .none, .unset: break
        }
        return HTTPCookie(properties: properties)
    }
}

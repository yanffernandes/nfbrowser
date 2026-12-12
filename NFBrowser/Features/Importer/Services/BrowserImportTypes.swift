import Foundation
import SQLite3

// SQLiteCopyReader adapted from Zigzag and modified for NF Browser. Copyright 2026 Zigao Wang.
// Apache-2.0. See Vendor/Zigzag/LICENSE and Vendor/Zigzag/NOTICE.
// The readers fill a batch that `BrowserImportCoordinator` writes into NF Browser's spaces.

struct BrowserImportBatch: Sendable {
    struct Login: Sendable {
        let url: URL
        let username: String
        let password: String
        let created: Date?
        var changed: Date?
    }

    struct Bookmark: Sendable {
        let url: URL
        let title: String
        var folders: [String] = []
    }

    struct Visit: Sendable {
        let url: URL
        let title: String
        let count: Int
        let date: Date
    }

    var logins: [Login] = []
    var bookmarks: [Bookmark] = []
    var history: [Visit] = []
    var cookies: [ImportedCookie] = []
    var unreadableCookies = 0
    var problems: [BrowserImportProblem] = []
}

struct BrowserImportProblem: Sendable, Hashable, Identifiable {
    enum Fix: Sendable, Hashable {
        case retry
        case primaryPassword
        case fullDiskAccess
        case chooseFile
        case none
    }

    let message: String
    let fix: Fix
    var id: String {
        message
    }
}

enum ImportURL {
    static func shouldRecord(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return false }
        return url.host != nil
    }
}

enum BrowserDataFolders {
    static var applicationSupport: URL {
        #if DEBUG
            if let fake {
                return fake
            }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support", isDirectory: true)
    }

    #if DEBUG
        /// Tests point this at made-up profiles so a run never opens a real browser or its Keychain item.
        static let fake: URL? = {
            guard let path = ProcessInfo.processInfo.environment["NFBROWSER_FAKE_BROWSERS"], path.hasPrefix("/") else {
                return nil
            }
            return URL(fileURLWithPath: path, isDirectory: true)
        }()
    #endif
}

/// Reads a browser database through a private copy. The original stays locked while that browser is open.
final class SQLiteCopyReader {
    private var db: OpaquePointer?
    private let folder: URL

    init?(_ source: URL) {
        let fm = FileManager.default
        folder = fm.temporaryDirectory.appendingPathComponent(
            "nfbrowser-import-\(UUID().uuidString)",
            isDirectory: true
        )
        let copy = folder.appendingPathComponent(source.lastPathComponent)
        do {
            try fm.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            try fm.copyItem(at: source, to: copy)
            for suffix in ["-wal", "-shm"] {
                let side = URL(fileURLWithPath: source.path + suffix)
                if fm.fileExists(atPath: side.path) {
                    try? fm.copyItem(at: side, to: URL(fileURLWithPath: copy.path + suffix))
                }
            }
            guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
                try? fm.removeItem(at: folder)
                return nil
            }
        } catch {
            try? fm.removeItem(at: folder)
            return nil
        }
    }

    deinit {
        sqlite3_close(db)
        try? FileManager.default.removeItem(at: folder)
    }

    func rows(_ sql: String, _ row: (Row) -> Void) {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(statement) }
        while sqlite3_step(statement) == SQLITE_ROW {
            row(Row(statement: statement))
        }
    }

    struct Row {
        let statement: OpaquePointer?
        func string(_ index: Int32) -> String {
            sqlite3_column_text(statement, index).map { String(cString: $0) } ?? ""
        }

        func int(_ index: Int32) -> Int64 {
            sqlite3_column_int64(statement, index)
        }

        func data(_ index: Int32) -> Data {
            guard let bytes = sqlite3_column_blob(statement, index) else { return Data() }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, index)))
        }
    }
}

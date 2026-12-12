import Foundation
@testable import NFBrowser
import SQLite3
import SwiftData
import Testing

struct ProfileStorageTests {
    @Test @MainActor func regularWindowsShareAStoreButPrivateWindowsStayIndependent() throws {
        let regular = BrowserProfile.forWindow(isPrivate: false)
        let other = BrowserProfile.forWindow(isPrivate: false)
        let first = BrowserProfile.forWindow(isPrivate: true)
        let second = BrowserProfile.forWindow(isPrivate: true)
        let persistent = try #require(regular.container)
        let ephemeral = try #require(first.container)
        #expect(persistent === other.container)
        #expect(ephemeral !== persistent)
        #expect(ephemeral !== second.container)
    }

    private func withDirectory(_ test: (URL) throws -> Void) throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try test(root)
    }

    @Test func firstLaunchUsesNewDirectoryAndPreservesOrphanedJournal() throws {
        try withDirectory { root in
            let destination = try ModelConfiguration.databaseURL(in: root)
            #expect(destination.lastPathComponent == "NFBrowserData.sqlite")
            #expect(destination.deletingLastPathComponent().lastPathComponent == "NFBrowser")
            let journal = URL(fileURLWithPath: destination.path + "-wal")
            let marker = Data("committed changes".utf8)
            try marker.write(to: journal)
            #expect(throws: CocoaError.self) { try ModelConfiguration.databaseURL(in: root) }
            #expect(try Data(contentsOf: journal) == marker)
            #expect(!FileManager.default.fileExists(atPath: destination.path))
        }
    }

    @Test @MainActor func failedMigrationPreservesSourceAndAllowsRetry() throws {
        try withDirectory { root in
            let source = root.appendingPathComponent("Ora/OraData.sqlite")
            try FileManager.default.createDirectory(
                at: source.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let original = Data("unsupported store".utf8)
            try original.write(to: source)
            var shouldFail = true
            let profile = BrowserProfile {
                if shouldFail {
                    _ = try ModelConfiguration.databaseURL(in: root)
                }
                return try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
            }
            #expect(profile.container == nil)
            #expect(try Data(contentsOf: source) == original)
            let newFile = root.appendingPathComponent("NFBrowser/NFBrowserData.sqlite")
            #expect(!FileManager.default.fileExists(atPath: newFile.path))
            shouldFail = false
            profile.open()
            let container = try #require(profile.container)
            profile.open()
            #expect(profile.container === container)
        }
    }

    @Test func legacySnapshotIncludesUncheckpointedRowsAndNeverReplacesCurrentStore() throws {
        try withDirectory { root in
            let source = root.appendingPathComponent("Ora/OraData.sqlite")
            try FileManager.default.createDirectory(
                at: source.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            var original: OpaquePointer?
            var copy: OpaquePointer?
            defer {
                sqlite3_close(original)
                sqlite3_close(copy)
            }
            try #require(sqlite3_open(source.path, &original) == SQLITE_OK)
            let setup = "PRAGMA journal_mode=WAL; CREATE TABLE pages (id INTEGER); INSERT INTO pages VALUES (42);"
            try #require(sqlite3_exec(original, setup, nil, nil, nil) == SQLITE_OK)
            let current = try ModelConfiguration.databaseURL(in: root)
            try #require(sqlite3_exec(original, "DELETE FROM pages", nil, nil, nil) == SQLITE_OK)
            #expect(try ModelConfiguration.databaseURL(in: root) == current)
            try #require(sqlite3_open_v2(current.path, &copy, SQLITE_OPEN_READONLY, nil) == SQLITE_OK)
            var query: OpaquePointer?
            defer { sqlite3_finalize(query) }
            try #require(sqlite3_prepare_v2(copy, "SELECT id FROM pages", -1, &query, nil) == SQLITE_OK)
            try #require(sqlite3_step(query) == SQLITE_ROW)
            #expect(sqlite3_column_int(query, 0) == 42)
        }
    }
}

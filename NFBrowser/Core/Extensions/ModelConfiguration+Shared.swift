import Foundation
import SQLite3
import SwiftData

extension ModelConfiguration {
    /// Fresh installs and migrated profiles always use the NFBrowser directory.
    static func databaseURL(in appSupport: URL = .applicationSupportDirectory) throws -> URL {
        let manager = FileManager.default
        let directory = appSupport.appendingPathComponent("NFBrowser", isDirectory: true)
        let destination = directory.appendingPathComponent("NFBrowserData.sqlite")
        let legacy = appSupport.appendingPathComponent("Ora/OraData.sqlite")
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        guard !manager.fileExists(atPath: destination.path) else { return destination }

        // A missing main file with surviving sidecars needs recovery, not a new empty database.
        for suffix in ["-shm", "-wal"] where manager.fileExists(atPath: destination.path + suffix) {
            throw CocoaError(.fileReadCorruptFile)
        }
        guard manager.fileExists(atPath: legacy.path) else { return destination }

        let staging = directory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: false)
        defer { try? manager.removeItem(at: staging) }
        let temporary = staging.appendingPathComponent(destination.lastPathComponent)
        try copyLegacyDatabase(from: legacy, to: temporary)
        try manager.moveItem(at: temporary, to: destination)
        return destination
    }

    /// SQLite includes committed WAL changes in the snapshot. Publish it only after both handles close.
    private static func copyLegacyDatabase(from source: URL, to destination: URL) throws {
        var input: OpaquePointer?
        var output: OpaquePointer?
        defer {
            sqlite3_close(output)
            sqlite3_close(input)
        }
        guard sqlite3_open_v2(source.path, &input, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
            throw CocoaError(.fileReadUnknown)
        }
        guard sqlite3_open_v2(destination.path, &output, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil) == SQLITE_OK,
              let backup = sqlite3_backup_init(output, "main", input, "main")
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        let result = sqlite3_backup_step(backup, -1)
        let status = sqlite3_backup_finish(backup)
        guard result == SQLITE_DONE, status == SQLITE_OK,
              sqlite3_exec(output, "PRAGMA journal_mode=DELETE", nil, nil, nil) == SQLITE_OK
        else {
            throw CocoaError(.fileReadCorruptFile)
        }
    }

    static func oraDatabase(isPrivate: Bool = false) throws -> ModelConfiguration {
        if isPrivate {
            return ModelConfiguration(isStoredInMemoryOnly: true)
        }
        return try ModelConfiguration(
            "OraData",
            schema: Schema([TabContainer.self, History.self, Download.self, Folder.self, Tab.self]),
            url: databaseURL()
        )
    }

    static func createNFBrowserContainer(isPrivate: Bool = false) throws -> ModelContainer {
        try createOraContainer(isPrivate: isPrivate)
    }

    static func createOraContainer(isPrivate: Bool = false) throws -> ModelContainer {
        try ModelContainer(
            for: TabContainer.self, History.self, Download.self, Folder.self, Tab.self,
            configurations: oraDatabase(isPrivate: isPrivate)
        )
    }
}

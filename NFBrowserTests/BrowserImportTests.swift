import Foundation
@testable import NFBrowser
import SwiftData
import Testing

struct BrowserImportTests {
    @Test func readsChromeCSVIncludingQuotedCommas() {
        let csv = """
        name,url,username,password
        "Work, main",https://example.com,ada,"p,a"
        skip,not-a-url,ada,secret
        """
        let parsed = CSVPasswordImporter.parse(csv)
        guard case let .success((format, batch)) = parsed else {
            Issue.record("CSV was not recognized")
            return
        }
        #expect(format == .chrome)
        #expect(batch.logins.count == 1)
        #expect(batch.logins[0].username == "ada")
        #expect(batch.logins[0].password == "p,a")
        #expect(batch.logins[0].url.host == "example.com")
        #expect(batch.problems.count == 1)
    }

    @Test func readsChromiumBookmarksWithFolders() {
        let json: [String: Any] = [
            "roots": [
                "bookmark_bar": [
                    "children": [
                        [
                            "type": "folder",
                            "name": "Work",
                            "children": [
                                ["type": "url", "name": "Docs", "url": "https://example.com/docs"]
                            ]
                        ]
                    ]
                ]
            ]
        ]
        let bookmarks = ChromiumBrowserImporter.bookmarks(in: json)
        #expect(bookmarks.count == 1)
        #expect(bookmarks[0].title == "Docs")
        #expect(bookmarks[0].folders == ["Work"])
    }

    @Test func convertsChromiumTime() {
        let epoch = ChromiumCrypto.date(11_644_473_600 * 1_000_000)
        #expect(epoch?.timeIntervalSince1970 == 0)
        #expect(ChromiumCrypto.date(0) == nil)
    }

    @Test func decodesHTMLEntitiesAndNetscapeBookmarks() {
        #expect(SafariBrowserImporter.decodeEntities("Tom &amp; Jerry&#39;s") == "Tom & Jerry's")
        let html = #"<A HREF="https://example.com/a">Alpha</A>"#
        let bookmarks = SafariBrowserImporter.netscapeBookmarks(html: html)
        #expect(bookmarks.count == 1)
        #expect(bookmarks[0].title == "Alpha")
    }

    @Test func readsChromiumHistoryDatabase() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let database = folder.appendingPathComponent("History")
        let sql = """
        CREATE TABLE urls (url TEXT, title TEXT, visit_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
        INSERT INTO urls VALUES ('https://example.com/past', 'Past', 3, 13253760000000000, 0);
        INSERT INTO urls VALUES ('chrome://settings', 'Settings', 1, 13253760000000000, 0);
        """
        let tool = Process()
        tool.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3")
        tool.arguments = [database.path, sql]
        try tool.run()
        tool.waitUntilExit()
        #expect(tool.terminationStatus == 0)

        let visits = ChromiumBrowserImporter.history(at: database)
        #expect(visits.count == 1)
        #expect(visits[0].title == "Past")
        #expect(visits[0].count == 3)
    }

    @Test @MainActor func importsHistoryWithItsOwnDate() throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let space = TabContainer(name: "Work")
        context.insert(space)
        let history = HistoryManager(modelContainer: container, modelContext: context)
        let when = Date(timeIntervalSince1970: 1_700_000_000)
        let visit = try BrowserImportBatch.Visit(
            url: #require(URL(string: "https://example.com/old")),
            title: "Old",
            count: 4,
            date: when
        )
        let inserted = try history.importVisits([visit], container: space)
        #expect(inserted == 1)
        let again = try history.importVisits([visit], container: space)
        #expect(again == 0)
        let stored = history.searchAll(containerId: space.id)
        #expect(stored.count == 1)
        #expect(stored[0].visitCount == 4)
        #expect(stored[0].lastAccessedAt == when)
    }

    @Test @MainActor func pinsImportedBookmarksOnce() async throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let history = HistoryManager(modelContainer: container, modelContext: context)
        var batch = BrowserImportBatch()
        batch.bookmarks = try [
            BrowserImportBatch.Bookmark(
                url: #require(URL(string: "https://example.com")),
                title: "Example",
                folders: ["Work"]
            )
        ]
        let first = await BrowserImportCoordinator.apply(
            batch,
            sourceName: "Chrome",
            choice: .bookmarks,
            activeContainer: nil,
            modelContext: context,
            historyManager: history
        )
        let second = await BrowserImportCoordinator.apply(
            batch,
            sourceName: "Chrome",
            choice: .bookmarks,
            activeContainer: nil,
            modelContext: context,
            historyManager: history
        )
        #expect(first.bookmarks == 1)
        #expect(first.bookmarkSpace == "From Chrome")
        #expect(second.bookmarks == 0)
        let spaces = try context.fetch(FetchDescriptor<TabContainer>())
        let imported = try #require(spaces.first { $0.name == "From Chrome" })
        #expect(imported.tabs.count == 1)
        #expect(imported.tabs[0].type == .pinned)
        #expect(imported.folders.map(\.name) == ["Work"])
    }

    @Test @MainActor func reimportPreservesAMovedBookmarkWithoutDuplicatingItsID() async throws {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(store)
        let history = HistoryManager(modelContainer: store, modelContext: context)
        let home = TabContainer(name: "Personal")
        context.insert(home)
        let url = try #require(URL(string: "https://example.invalid/report"))
        var batch = BrowserImportBatch()
        batch.bookmarks = [.init(url: url, title: "Report", folders: ["Work"])]
        func apply(_ batch: BrowserImportBatch) async -> Int {
            await BrowserImportCoordinator.apply(
                batch, sourceName: "Chrome", choice: .bookmarks, activeContainer: home,
                modelContext: context, historyManager: history
            ).bookmarks
        }

        let initial = await apply(batch)
        try #require(initial == 1)
        let bookmark = try #require(context.fetch(FetchDescriptor<Tab>()).first)
        let originalID = bookmark.id
        bookmark.folder = nil
        bookmark.container = home
        try context.save()

        batch.bookmarks.append(.init(url: url, title: "Report", folders: ["Other"]))
        let added = await apply(batch)
        #expect(added == 1)
        let tabs = try ModelContext(store).fetch(FetchDescriptor<Tab>())
        #expect(tabs.count == 2)
        #expect(tabs.filter { $0.id == originalID }.count == 1)
        #expect(tabs.first { $0.id == originalID }?.container.id == home.id)
        #expect(tabs.contains { $0.id != originalID && $0.folder?.name == "Other" })
    }
}

import Foundation
@testable import NFBrowser
import SwiftData
import Testing

@MainActor
struct ArcSidebarTests {
    private func sidebar() throws -> ArcSidebar {
        let input = """
        {"sidebar":{"containers":[{
          "spaces":["work",{"id":"work","title":"Work","containerIDs":["pinned","pins","unpinned","open"],
            "profile":{"default":true}},
            "home",{"id":"home","title":"Home","containerIDs":[],
            "profile":{"custom":{"_0":{"directoryBasename":"Profile 1"}}}}],
          "items":["pins",{"id":"pins","childrenIds":["list"]},
            "list",{"id":"list","title":"Projects","childrenIds":["nested","bad"],"data":{"list":{}}},
            {"id":"nested","title":"Docs","childrenIds":["pin","list"],"data":{"list":{}}},
            {"id":"pin","title":"Reference","childrenIds":[],
             "data":{"tab":{"savedURL":"https://example.org/","savedTitle":"Example"}}},
            {"id":"bad","childrenIds":[],"data":{"tab":{"savedURL":"javascript:alert(1)"}}},
            {"id":"open","childrenIds":["regular","missing"]},
            {"id":"regular","childrenIds":[],"data":{"tab":{"savedURL":"https://example.org/"}}},
            {"id":"top","childrenIds":["fav"],"data":{"itemContainer":{"containerType":{
             "topApps":{"_0":{"custom":{"directoryBasename":"Profile 1"}}}}}}},
            {"id":"fav","childrenIds":[],"data":{"tab":{"savedURL":"https://example.org/"}}}
          ]}]}}
        """
        return try ArcSidebar(data: Data(input.utf8))
    }

    @Test func reimportPreservesIndependentTabsAndMatchesProfilesByIdentity() throws {
        let database = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(database)
        let source = try sidebar()
        let work = TabContainer(id: ArcSidebar.identifier("space:work"), name: "My work")
        let url = try #require(URL(string: "https://example.org/"))
        context.insert(work)
        let local = Tab(url: url, title: "Local", container: work, type: .normal, order: 1)
        context.insert(local)
        try context.save()

        for _ in 0 ..< 2 {
            let merge = try ArcSidebarMerge(sidebar: source, context: context)
            try merge.apply()
            #expect(merge.importedTabs == 3)
            #expect(merge.importedFolders == 2)
            #expect(merge.skipped == 1)
            #expect(merge.destination(forProfile: "Default")?.id == work.id)
            #expect(merge.destination(forProfile: "Profile 1")?.name == "Home")
        }

        let tabs = try context.fetch(FetchDescriptor<Tab>())
        #expect(tabs.count == 4)
        #expect(tabs.contains { $0.id == local.id && $0.title == "Local" })
        #expect(tabs.first { $0.type == .fav }?.container.name == "Home")
        let pin = try #require(tabs.first { $0.type == .pinned })
        #expect(pin.customTitle == "Reference")
        #expect(pin.folder?.name == "Projects · Docs")
        #expect(pin.container.name == "My work")
        #expect(try context.fetchCount(FetchDescriptor<TabContainer>()) == 2)
        #expect(try context.fetchCount(FetchDescriptor<Folder>()) == 2)

        pin.updateURL(url.appendingPathComponent("current"))
        #expect(pin.restorationURL == pin.url)
        #expect(pin.savedURL == url)
        try pin.updateURL(#require(URL(string: "about:blank")))
        #expect(pin.restorationURL == url)
    }

    @Test func profileLookupDoesNotImportUnselectedTabs() throws {
        let database = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(database)
        let merge = try ArcSidebarMerge(sidebar: sidebar(), context: context)
        try merge.apply(includeTabs: false)
        #expect(merge.destination(forProfile: "Profile 1")?.name == "Home")
        #expect(try context.fetchCount(FetchDescriptor<Tab>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Folder>()) == 0)
    }

    @Test func historyPagesAreLimitedAndIsolatedAfterReimport() async throws {
        let database = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(database)
        let space = TabContainer(name: "Work")
        let other = TabContainer(name: "Home")
        context.insert(space)
        context.insert(other)
        let manager = HistoryManager(modelContainer: database, modelContext: context)
        let site = try #require(URL(string: "https://example.org/"))
        let visits = (0 ..< 3).map { index in
            BrowserImportBatch.Visit(
                url: site.appendingPathComponent(String(index)), title: "Example \(index)",
                count: 2, date: Date(timeIntervalSince1970: Double(index + 1))
            )
        }
        #expect(try manager.importVisits(visits, container: space) == 3)
        #expect(try manager.importVisits(visits, container: space) == 0)
        #expect(try manager.importVisits(visits, container: other) == 3)
        let recent = try await manager.page("", containerId: space.id, limit: 2)
        #expect(recent.map(\.title) == ["Example 2", "Example 1"])
        let found = try await manager.page("example 0", containerId: nil, limit: 10)
        #expect(found.count == 2)
        #expect(found.allSatisfy { $0.visitCount == 2 })
    }

    @Test func repeatedDownloadsKeepDistinctAttemptsWithoutDuplicatingRecords() throws {
        let database = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(database)
        let url = try #require(URL(string: "https://example.org/file.pdf"))
        let attempts = [1, 2].map { state in
            ArcDownloadImportRecord(
                url: url, fileName: "file.pdf", targetPath: "", fileSize: 10,
                downloadedBytes: state == 1 ? 10 : 5, state: state,
                startedAt: Date(timeIntervalSince1970: Double(state)), completedAt: nil
            )
        }
        #expect(try ArcDownloadHistory.merge(attempts, in: context) == 2)
        #expect(try ArcDownloadHistory.merge(attempts, in: context) == 0)
        let downloads = try ModelContext(database).fetch(FetchDescriptor<Download>())
        #expect(downloads.count == 2)
        #expect(downloads.contains { $0.status == .completed && $0.progress == 1 })
        #expect(downloads.contains { $0.status == .cancelled && $0.destinationURL == nil })
    }
}

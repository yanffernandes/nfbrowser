import Foundation
@testable import NFBrowser
import SwiftData
import Testing

@MainActor
struct SpaceDeletionTests {
    private func addHistory(to target: TabContainer, keeping other: TabContainer, in context: ModelContext) throws {
        let history = HistoryManager(modelContainer: context.container, modelContext: context)
        let url = try #require(URL(string: "https://example.org"))
        let visits = (0 ..< 2048).map { index in
            BrowserImportBatch.Visit(
                url: url.appendingPathComponent(String(index)),
                title: "Test",
                count: 1,
                date: .now
            )
        }
        _ = try history.importVisits(Array(visits.prefix(2)), container: other)
        _ = try history.importVisits(visits, container: target)
    }

    @Test func deletingAnImportedSpaceLeavesOtherWindowsAndVisitsIntact() async throws {
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ModelContainer(
            for: TabContainer.self, History.self, Download.self, Folder.self, NFBrowser.Tab.self,
            configurations: ModelConfiguration(url: directory.appendingPathComponent("Test.sqlite"))
        )
        let context = ModelContext(store)
        let manager = TabManager(modelContainer: store, modelContext: context, mediaController: MediaController())
        let keep = try #require(manager.activeContainer)
        let doomed = manager.createContainer(name: "Imported")
        let target = doomed.id
        let other = TabManager(
            modelContainer: store,
            modelContext: ModelContext(store),
            mediaController: MediaController()
        )
        try addHistory(to: doomed, keeping: keep, in: context)
        let url = try #require(URL(string: "https://example.org"))
        let folder = manager.createFolder(name: "Test", in: doomed)
        let tab = Tab(url: url, title: "Test", container: doomed, order: 0, isPrivate: true, folder: folder)
        context.insert(tab)
        try context.save()
        manager.splitTab = tab
        let removed = try await manager.deleteContainer(id: target) { id, _ in
            #expect(id == target)
            #expect(manager.activeContainer?.id == keep.id)
            #expect(other.activeContainer?.id == keep.id)
            #expect(manager.splitTab == nil)
            let duplicate = try await other.deleteContainer(id: id) { _, _ in
                Issue.record("Private data cleanup ran twice")
            }
            let last = try await other.deleteContainer(id: keep.id) { _, _ in
                Issue.record("The only remaining space cannot be deleted")
            }
            #expect(!duplicate)
            #expect(!last)
        }
        #expect(removed)
        #expect(manager.deletingSpaceIDs.isEmpty)
        #expect(other.deletingSpaceIDs.isEmpty)
        let fresh = ModelContext(store)
        #expect(try fresh.fetch(FetchDescriptor<TabContainer>()).map(\.id) == [keep.id])
        let remaining = try fresh.fetch(FetchDescriptor<History>())
        #expect(remaining.count == 2)
        #expect(remaining.allSatisfy { $0.container?.id == keep.id })
        #expect(try fresh.fetchCount(FetchDescriptor<NFBrowser.Tab>()) == 0)
        #expect(try fresh.fetchCount(FetchDescriptor<Folder>()) == 0)
    }

    @Test func cleanupErrorKeepsSpaceAvailableForRetry() async throws {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let context = ModelContext(store)
        let manager = TabManager(modelContainer: store, modelContext: context, mediaController: MediaController())
        let target = manager.createContainer(name: "Test").id
        do {
            try await manager.deleteContainer(id: target) { _, _ in
                throw CocoaError(.userCancelled)
            }
            Issue.record("Expected an error")
        } catch let error as CocoaError {
            #expect(error.code == .userCancelled)
        }
        #expect(manager.deletingSpaceIDs.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<TabContainer>()) == 2)
        let retry = try await manager.deleteContainer(id: target) { _, _ in }
        #expect(retry)
    }
}

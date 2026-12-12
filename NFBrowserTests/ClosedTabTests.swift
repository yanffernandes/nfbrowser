import Foundation
@testable import NFBrowser
import SwiftData
import Testing

@MainActor
struct ClosedTabTests {
    private func manager() throws -> TabManager {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        return TabManager(modelContainer: store, modelContext: ModelContext(store), mediaController: MediaController())
    }

    private func add(
        _ index: Int,
        to manager: TabManager,
        in space: TabContainer,
        folder: Folder? = nil
    ) throws -> Tab {
        let tab = try Tab(
            url: #require(URL(string: "about:blank#\(index)")),
            title: "Page \(index)", container: space, order: index * 10, isPrivate: true, folder: folder
        )
        manager.modelContext.insert(tab)
        try manager.modelContext.save()
        return tab
    }

    @Test func reopeningASpecificEntryRestoresItsSpaceFolderAndPosition() throws {
        let manager = try manager()
        let first = try #require(manager.activeContainer)
        let folder = manager.createFolder(name: "Travel", in: first)
        let original = try add(2, to: manager, in: first, folder: folder)
        let originalID = original.id
        original.customTitle = "Tickets"
        let neighbor = try add(3, to: manager, in: first, folder: folder)
        manager.closeTab(tab: original)
        let second = manager.createContainer(name: "Other")
        let recent = try add(4, to: manager, in: second)
        let recentID = recent.id
        manager.closeTab(tab: recent)
        #expect(manager.recentlyClosedTabs.map(\.id) == [originalID, recentID])
        #expect(manager.recentlyClosedTabs.first?.menuTitle.contains("Tickets") == true)

        manager.restoreClosedTab(id: originalID)
        let restored = try #require(manager.activeTab)
        #expect(restored.id == originalID)
        #expect(restored.displayTitle == "Tickets")
        #expect(restored.container.id == first.id)
        #expect(restored.folder?.id == folder.id)
        #expect(folder.isOpened)
        #expect(restored.order == 20)
        #expect(neighbor.order == 30)
        #expect(first.tabs.filter { $0.id == originalID }.count == 1)
        #expect(folder.tabs.filter { $0.id == originalID }.count == 1)
        #expect(manager.recentlyClosedTabs.map(\.id) == [recentID])

        manager.restoreLastTab()
        #expect(manager.activeTab?.id == recentID)
        #expect(manager.activeContainer?.id == second.id)
        #expect(manager.recentlyClosedTabs.isEmpty)
        manager.restoreClosedTab(id: originalID)
        #expect(manager.activeTab?.id == recentID)
    }

    @Test func aDeletedFolderFallsBackOnlyToTheOriginalSpace() throws {
        let manager = try manager()
        let space = try #require(manager.activeContainer)
        let folder = manager.createFolder(name: "Temporary", in: space)
        let original = try add(1, to: manager, in: space, folder: folder)
        manager.closeTab(tab: original)
        manager.deleteFolder(folder)
        let inserted = try add(1, to: manager, in: space)
        manager.restoreLastTab()
        let restored = try #require(manager.activeTab)
        #expect(restored.folder == nil)
        #expect(restored.container.id == space.id)
        #expect(restored.order != inserted.order)
        #expect(space.folders.isEmpty)
    }

    @Test func theMenuIsBoundedAndClearingItLeavesOtherWindowsAlone() throws {
        let manager = try manager()
        let second = try self.manager()
        let firstSpace = try #require(manager.activeContainer)
        let otherSpace = try #require(second.activeContainer)
        for index in 0 ..< 12 {
            try manager.closeTab(tab: add(index, to: manager, in: firstSpace))
        }
        try second.closeTab(tab: add(1, to: second, in: otherSpace))
        #expect(manager.recentlyClosedTabs.count == 10)
        #expect(manager.recentlyClosedTabs.first?.title == "Page 2")
        manager.clearRecentlyClosedTabs()
        #expect(manager.recentlyClosedTabs.isEmpty)
        #expect(second.recentlyClosedTabs.count == 1)
    }

    @Test func deletingASpaceAlsoRemovesItsClosedTabs() async throws {
        let manager = try manager()
        let keep = try #require(manager.activeContainer)
        let space = manager.createContainer(name: "Temporary")
        try manager.closeTab(tab: add(1, to: manager, in: space))
        #expect(manager.recentlyClosedTabs.count == 1)
        let removed = try await manager.deleteContainer(id: space.id) { _, _ in }
        #expect(removed)
        #expect(manager.recentlyClosedTabs.isEmpty)
        manager.restoreLastTab()
        #expect(manager.activeContainer?.id == keep.id)
        #expect(keep.tabs.isEmpty)
    }

    @Test func forgettingHistoryRespectsSpaceAndProfileAcrossWindows() throws {
        let first = try manager()
        let space = try #require(first.activeContainer)
        let other = first.createContainer(name: "Other")
        let second = TabManager(
            modelContainer: first.modelContainer,
            modelContext: ModelContext(first.modelContainer),
            mediaController: MediaController()
        )
        let isolated = try manager()
        let isolatedSpace = try #require(isolated.activeContainer)
        let history = HistoryManager(modelContainer: first.modelContainer, modelContext: first.modelContext)
        let shared = try #require(second.modelContext.fetch(FetchDescriptor<TabContainer>())
            .first { $0.id == space.id })

        let tab = try add(1, to: first, in: space)
        history.record(title: tab.title, url: tab.url, container: space)
        first.closeTab(tab: tab)
        try first.closeTab(tab: add(1, to: first, in: other))
        try second.closeTab(tab: add(1, to: second, in: shared))
        try second.closeTab(tab: add(2, to: second, in: shared))
        try isolated.closeTab(tab: add(1, to: isolated, in: isolatedSpace))
        let visit = try #require(history.searchAll(containerId: space.id).first)
        #expect(visit.urlString == first.recentlyClosedTabs.first?.url.absoluteString)
        #expect(visit.container?.id == first.recentlyClosedTabs.first?.containerID)
        history.deleteItem(visit)
        #expect(first.recentlyClosedTabs.map(\.containerID) == [other.id])
        #expect(second.recentlyClosedTabs.map(\.title) == ["Page 2"])

        history.clearContainerHistory(space)
        #expect(second.recentlyClosedTabs.isEmpty)
        #expect(first.recentlyClosedTabs.count == 1)
        history.clearAllHistory()
        #expect(first.recentlyClosedTabs.isEmpty)
        #expect(isolated.recentlyClosedTabs.count == 1)
    }
}

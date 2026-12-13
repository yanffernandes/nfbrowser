import Foundation
@testable import NFBrowser
import SwiftData
import Testing
@preconcurrency import WebKit

@MainActor
struct TabSpaceAndSplitTests {
    @MainActor
    private struct Window {
        let manager: TabManager
        let history: HistoryManager
        let downloads: DownloadManager

        init(store: ModelContainer, isPrivate: Bool = false) {
            let context = ModelContext(store)
            manager = TabManager(
                modelContainer: store,
                modelContext: context,
                mediaController: MediaController(),
                isPrivateWindow: isPrivate
            )
            history = HistoryManager(modelContainer: store, modelContext: context)
            downloads = DownloadManager(modelContainer: store, modelContext: context)
            manager.historyManager = history
            manager.downloadManager = downloads
        }

        func openTab(focused: Bool = true) throws -> Tab {
            let url = try #require(URL(string: "about:blank#\(UUID())"))
            return try #require(manager.openTab(
                url: url,
                historyManager: history,
                downloadManager: downloads,
                focusAfterOpening: focused,
                isPrivate: manager.isPrivateWindow
            ))
        }
    }

    private func window(isPrivate: Bool = false) throws -> Window {
        try Window(store: ModelConfiguration.createNFBrowserContainer(isPrivate: true), isPrivate: isPrivate)
    }

    private func dataStore(for tab: Tab) throws -> WKWebsiteDataStore {
        let view = try #require(tab.browserPage?.contentView as? WKWebView)
        return view.configuration.websiteDataStore
    }

    @Test func movingATabToItsOwnSpaceKeepsItsFolderAndPage() throws {
        let window = try window()
        let manager = window.manager
        let tab = try window.openTab()
        defer { tab.destroyWebView() }
        let space = tab.container
        let folder = manager.createFolder(name: "Research", in: space)
        manager.moveTab(tab, to: folder)
        let page = try #require(tab.browserPage)

        manager.moveTabToContainer(tab, toContainer: space)

        #expect(tab.folder?.id == folder.id)
        #expect(tab.browserPage === page)
        #expect(manager.activeTab?.id == tab.id)
    }

    @Test func movingASelectedTabDetachesItsFolderAndUsesTheDestinationStore() throws {
        let window = try window()
        let manager = window.manager
        let source = try #require(manager.activeContainer)
        let target = manager.createContainer(name: "Travel")
        manager.activateContainer(source)
        let fallback = try window.openTab()
        let tab = try window.openTab()
        defer {
            fallback.destroyWebView()
            tab.destroyWebView()
        }
        let folder = manager.createFolder(name: "Research", in: source)
        manager.moveTab(tab, to: folder)
        let previousPage = try #require(tab.browserPage)
        let originalStore = try dataStore(for: tab)
        try #require(originalStore.identifier == source.id)

        manager.moveTabToContainer(tab, toContainer: target)

        #expect(manager.activeContainer?.id == source.id)
        #expect(manager.activeTab?.id == fallback.id)
        #expect(tab.folder == nil)
        #expect(folder.tabs.isEmpty)
        let freshContext = ModelContext(manager.modelContainer)
        let saved = try #require(freshContext.fetch(FetchDescriptor<Tab>()).first { $0.id == tab.id })
        #expect(saved.container.id == target.id)
        #expect(saved.folder == nil)

        manager.activateTab(tab)

        let destinationStore = try dataStore(for: tab)
        #expect(tab.browserPage !== previousPage)
        #expect(destinationStore.identifier == target.id)
    }

    @Test func movingATabRefreshesASecondaryPaneAndFoldersInAnotherWindow() throws {
        let first = try window()
        let source = try #require(first.manager.activeContainer)
        let target = first.manager.createContainer(name: "Work")
        first.manager.activateContainer(source)
        let remaining = try first.openTab()
        let moved = try first.openTab()
        defer {
            remaining.destroyWebView()
            moved.destroyWebView()
        }
        let folder = first.manager.createFolder(name: "Original", in: source)
        first.manager.moveTab(moved, to: folder)

        let other = Window(store: first.manager.modelContainer)
        let manager = other.manager
        let spaces = try manager.modelContext.fetch(FetchDescriptor<TabContainer>())
        let otherSource = try #require(spaces.first { $0.id == source.id })
        let otherTarget = try #require(spaces.first { $0.id == target.id })
        let otherRemaining = try #require(otherSource.tabs.first { $0.id == remaining.id })
        let otherMoved = try #require(otherSource.tabs.first { $0.id == moved.id })
        let otherFolder = try #require(otherMoved.folder)
        defer {
            otherRemaining.destroyWebView()
            otherMoved.destroyWebView()
        }
        try #require(otherTarget.tabs.isEmpty)
        try #require(otherFolder.tabs.map(\.id) == [moved.id])
        manager.activateTab(otherRemaining)
        if otherMoved.browserPage == nil {
            otherMoved.restoreTransientState(
                historyManager: other.history,
                downloadManager: other.downloads,
                tabManager: manager,
                isPrivate: false
            )
        }
        manager.openSplitTab(otherMoved)
        try #require(manager.splitTab?.id == moved.id)

        first.manager.moveTabToContainer(moved, toContainer: target)

        #expect(manager.activeTab?.id == remaining.id)
        #expect(manager.splitTab == nil)
        #expect(otherMoved.browserPage == nil)
        #expect(otherMoved.folder == nil)
        #expect(otherMoved.container.id == target.id)
        #expect(otherSource.tabs.map(\.id) == [remaining.id])
        #expect(otherTarget.tabs.map(\.id) == [moved.id])
        #expect(otherFolder.tabs.isEmpty)

        manager.activateTab(otherMoved)
        let storage = try dataStore(for: otherMoved)
        #expect(storage.identifier == target.id)
    }

    @Test func openingSplitViewBeforeSelectingATabLoadsBothPages() throws {
        let window = try window(isPrivate: true)
        let manager = window.manager
        let main = try window.openTab(focused: false)
        let secondary = try window.openTab(focused: false)
        defer {
            main.destroyWebView()
            secondary.destroyWebView()
        }
        try #require(manager.activeTab == nil)
        manager.openSplitTab(secondary)

        #expect(manager.activeTab?.id == main.id)
        #expect(manager.splitTab?.id == secondary.id)
        #expect(main.browserPage != nil)
        #expect(secondary.browserPage != nil)
    }

    @Test func aSingleColdTabCannotBecomeAnInvisibleSecondaryPane() throws {
        let window = try window(isPrivate: true)
        let manager = window.manager
        let tab = try window.openTab(focused: false)
        defer { tab.destroyWebView() }

        manager.openSplitTab(tab)

        #expect(manager.activeTab?.id == tab.id)
        #expect(manager.splitTab == nil)
        #expect(tab.browserPage != nil)
    }

    @Test func aColdSecondaryTabLoadsPrivatelyWithoutChangingTheSelection() throws {
        let window = try window(isPrivate: true)
        let manager = window.manager
        let main = try window.openTab()
        let secondary = try window.openTab(focused: false)
        defer {
            main.destroyWebView()
            secondary.destroyWebView()
        }
        try #require(secondary.browserPage == nil)

        manager.openSplitTab(secondary)

        #expect(manager.activeTab?.id == main.id)
        #expect(manager.splitTab?.id == secondary.id)
        #expect(secondary.historyManager === window.history)
        #expect(secondary.downloadManager === window.downloads)
        let storage = try dataStore(for: secondary)
        #expect(!storage.isPersistent)
    }

    @Test func splittingAReopenedPrivateWindowUsesItsSessionManagers() throws {
        let first = try window(isPrivate: true)
        let secondary = try first.openTab()
        let main = try first.openTab()
        secondary.destroyWebView()
        main.destroyWebView()
        secondary.lastAccessedAt = .distantPast
        try first.manager.modelContext.save()

        let reopened = Window(store: first.manager.modelContainer, isPrivate: true)
        let manager = reopened.manager
        try #require(manager.activeTab?.id == main.id)
        manager.toggleSplitWithNextTab()

        let pane = try #require(manager.splitTab)
        defer {
            pane.destroyWebView()
            manager.activeTab?.destroyWebView()
        }
        #expect(manager.activeTab?.browserPage != nil)
        #expect(pane.id == secondary.id)
        #expect(manager.activeTab?.id == main.id)
        #expect(pane.historyManager === reopened.history)
        #expect(pane.downloadManager === reopened.downloads)
        let storage = try dataStore(for: pane)
        #expect(!storage.isPersistent)
    }

    @Test func closingTheMainTabPromotesTheSecondaryWithoutDuplicatingIt() throws {
        let window = try window(isPrivate: true)
        let manager = window.manager
        let secondary = try window.openTab()
        defer { secondary.destroyWebView() }
        let main = try window.openTab()
        manager.openSplitTab(secondary)

        manager.closeTab(tab: main)

        #expect(manager.activeTab?.id == secondary.id)
        #expect(manager.splitTab == nil)
    }

    @Test func selectingTheSecondaryClosesTheSplitButSwappingKeepsBothPanes() throws {
        let window = try window(isPrivate: true)
        let manager = window.manager
        let secondary = try window.openTab()
        let main = try window.openTab()
        defer {
            main.destroyWebView()
            secondary.destroyWebView()
        }
        manager.openSplitTab(secondary)

        manager.swapSplitTabs()

        #expect(manager.activeTab?.id == secondary.id)
        #expect(manager.splitTab?.id == main.id)

        manager.activateTab(main)

        #expect(manager.activeTab?.id == main.id)
        #expect(manager.splitTab == nil)
    }
}

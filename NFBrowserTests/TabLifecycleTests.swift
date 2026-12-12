import Foundation
@testable import NFBrowser
import SwiftData
import Testing
@preconcurrency import WebKit

struct TabLifecycleTests {
    @Test @MainActor func tabDisplayTitleReflectsCustomTitleOrFallsBack() throws {
        let container = TabContainer(name: "Test Space")
        let tab = try Tab(
            url: #require(URL(string: "https://example.com")),
            title: "Original Example Title",
            container: container,
            order: 0
        )

        // Baseline: displayTitle should be the page title
        #expect(tab.displayTitle == "Original Example Title")

        // Set custom title
        tab.customTitle = "My Custom Work Tab"
        #expect(tab.displayTitle == "My Custom Work Tab")

        // Whitespace only custom title falls back to page title
        tab.customTitle = "   "
        #expect(tab.displayTitle == "Original Example Title")

        // Empty custom title falls back to page title
        tab.customTitle = ""
        #expect(tab.displayTitle == "Original Example Title")

        // Fallback when both customTitle and title are empty
        tab.title = ""
        tab.customTitle = nil
        #expect(tab.displayTitle == "New Tab")
    }

    @Test @MainActor func tabResetTitleClearsCustomTitle() throws {
        let container = TabContainer(name: "Test Space")
        let tab = try Tab(
            url: #require(URL(string: "https://example.com")),
            title: "Original Example Title",
            customTitle: "Renamed Tab",
            container: container,
            order: 0
        )

        #expect(tab.displayTitle == "Renamed Tab")
        tab.resetTitle()
        #expect(tab.customTitle == nil)
        #expect(tab.displayTitle == "Original Example Title")
    }

    @Test @MainActor func createTabForNewWindowInheritsContainerAndSetsActive() throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let media = MediaController()
        let tabManager = TabManager(modelContainer: container, modelContext: context, mediaController: media)

        let initialTabURL = try #require(URL(string: "https://example.com/initial"))
        let initialTab = try #require(
            tabManager.openTab(
                url: initialTabURL,
                historyManager: HistoryManager(modelContainer: container, modelContext: context),
                isPrivate: true
            )
        )
        let initialContainer = initialTab.container
        let initialCount = initialContainer.tabs.count

        let targetURL = try #require(URL(string: "https://example.com/app/child"))
        let request = BrowserPopupRequest(
            url: targetURL,
            modifierFlags: [],
            enginePayload: WebKitPopupPayload(configuration: WKWebViewConfiguration())
        )

        let page = tabManager.createTabForNewWindow(
            request: request,
            parentTab: initialTab,
            focusAfterOpening: true
        )

        #expect(page != nil)
        let newActiveTab = try #require(tabManager.activeTab)
        #expect(newActiveTab.id != initialTab.id)
        #expect(newActiveTab.url == targetURL)
        #expect(newActiveTab.container.id == initialContainer.id)
        #expect(newActiveTab.isWebViewReady == true)
        #expect(newActiveTab.browserPage != nil)
        #expect(initialContainer.tabs.count == initialCount + 1)
    }

    @Test @MainActor func delegateDidRequestOpenInNewTabOpensTabInsteadOfPeek() throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let media = MediaController()
        let tabManager = TabManager(modelContainer: container, modelContext: context, mediaController: media)

        let historyManager = HistoryManager(modelContainer: container, modelContext: context)
        let downloadManager = DownloadManager(modelContainer: container, modelContext: context)

        let initialTabURL = try #require(URL(string: "https://example.com/initial"))
        let initialTab = try #require(
            tabManager.openTab(
                url: initialTabURL,
                historyManager: historyManager,
                downloadManager: downloadManager,
                isPrivate: true
            )
        )

        let delegate = TabBrowserPageDelegate()
        delegate.tab = initialTab

        let targetURL = try #require(URL(string: "https://example.com/system/newpage"))
        let dummyPage = BrowserEngine.shared.makePage(
            engineKind: .webkit,
            profile: BrowserEngine.shared.makeProfile(identifier: initialTab.container.id, isPrivate: true),
            configuration: BrowserPageConfiguration.oraDefault(userScripts: [], privacySettings: .init()),
            delegate: nil
        )

        delegate.browserPage(dummyPage, didRequestOpenInNewTab: targetURL)

        #expect(tabManager.peekTab == nil)
        let newlyOpenedTab = tabManager.activeTab
        #expect(newlyOpenedTab?.url == targetURL)
        #expect(newlyOpenedTab?.id != initialTab.id)
    }

    @Test @MainActor func delegateBrowserPageDidCloseClosesTab() throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let media = MediaController()
        let tabManager = TabManager(modelContainer: container, modelContext: context, mediaController: media)

        let historyManager = HistoryManager(modelContainer: container, modelContext: context)

        let initialTabURL = try #require(URL(string: "https://example.com/parent"))
        let initialTab = try #require(
            tabManager.openTab(
                url: initialTabURL,
                historyManager: historyManager,
                isPrivate: true
            )
        )

        let popupTabURL = try #require(URL(string: "https://example.com/popup"))
        let popupTab = try #require(
            tabManager.openTab(
                url: popupTabURL,
                historyManager: historyManager,
                insertAfter: initialTab,
                isPrivate: true
            )
        )

        #expect(tabManager.activeTab?.id == popupTab.id)

        let delegate = TabBrowserPageDelegate()
        delegate.tab = popupTab

        let dummyPage = BrowserEngine.shared.makePage(
            engineKind: .webkit,
            profile: BrowserEngine.shared.makeProfile(identifier: popupTab.container.id, isPrivate: true),
            configuration: BrowserPageConfiguration.oraDefault(userScripts: [], privacySettings: .init()),
            delegate: nil
        )

        delegate.browserPageDidClose(dummyPage)

        #expect(tabManager.activeTab?.id != popupTab.id)
        #expect(!initialTab.container.tabs.contains(where: { $0.id == popupTab.id }))
    }

    @Test @MainActor func openTabSupportsAboutBlankWithoutHost() throws {
        let container = try ModelConfiguration.createOraContainer(isPrivate: true)
        let context = ModelContext(container)
        let media = MediaController()
        let tabManager = TabManager(modelContainer: container, modelContext: context, mediaController: media)

        let historyManager = HistoryManager(modelContainer: container, modelContext: context)
        let aboutBlankTab = try tabManager.openTab(
            url: #require(URL(string: "about:blank")),
            historyManager: historyManager,
            isPrivate: true
        )

        #expect(aboutBlankTab != nil)
        #expect(aboutBlankTab?.url == URL(string: "about:blank"))
    }
}

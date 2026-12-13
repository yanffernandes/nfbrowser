import Foundation
@testable import NFBrowser
import SwiftData
import Testing

@MainActor
struct TabNavigationTests {
    private let store: ModelContainer
    private let context: ModelContext
    private let manager: TabManager
    private let history: HistoryManager

    init() throws {
        store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        context = ModelContext(store)
        history = HistoryManager(modelContainer: store, modelContext: context)
        manager = TabManager(
            modelContainer: store, modelContext: context, mediaController: MediaController(), isPrivateWindow: true
        )
    }

    private func openTab() throws -> Tab {
        let url = try #require(URL(string: "about:blank#originalpath"))
        return try #require(manager.openTab(url: url, historyManager: history, isPrivate: true))
    }

    @Test func searchTracksNavigationAndRedirectsAfterSaving() throws {
        let tab = try openTab()
        defer { tab.destroyWebView() }
        let page = try #require(tab.browserPage)
        let delegate = try #require(tab.pageDelegate)
        let start = URL(fileURLWithPath: "/draftpath")
        let end = URL(fileURLWithPath: "/publishedpath")
        let id = tab.id
        delegate.browserPage(page, didUpdateNavigation: BrowserNavigationEvent(
            phase: .started, url: start, title: nil, progress: 0, isLoading: true
        ))
        #expect(manager.search("draftpath").contains { $0.id == id })
        #expect(manager.search("originalpath").isEmpty)

        delegate.browserPage(page, didUpdateNavigation: BrowserNavigationEvent(
            phase: .finished, url: end, title: "Report", progress: 1, isLoading: false
        ))
        try context.save()
        #expect(manager.search("publishedpath").contains { $0.id == id })
        #expect(manager.search("draftpath").isEmpty)
        let saved = try #require(ModelContext(store).fetch(FetchDescriptor<Tab>()).first { $0.id == id })
        #expect(saved.url == end)
        #expect(saved.urlString == end.absoluteString)
    }

    @Test(arguments: [true, false])
    func routeChangeKeepsPinAndUpdatesSearch(withFavicon: Bool) throws {
        let tab = try openTab()
        defer { tab.destroyWebView() }
        let page = try #require(tab.browserPage)
        let delegate = try #require(tab.pageDelegate)
        let original = tab.url
        tab.type = .pinned
        tab.savedURL = original
        let icon = URL(fileURLWithPath: "/icon.png")
        tab.favicon = icon
        let route = try #require(URL(string: "about:blank#settingspage"))
        let payload = URLUpdate(
            href: route.absoluteString,
            title: "Settings",
            favicon: withFavicon ? icon.absoluteString : nil
        )
        let data = try JSONEncoder().encode(payload)
        let json = try #require(String(data: data, encoding: .utf8))
        delegate.browserPage(page, didReceiveScriptMessage: BrowserScriptMessage(name: "listener", body: json))
        try context.save()

        #expect(tab.title == "Settings")
        #expect(tab.url == route)
        #expect(tab.savedURL == original)
        #expect(manager.search("settingspage").contains { $0.id == tab.id })
        #expect(manager.search("originalpath").isEmpty)
    }

    @Test func searchRepairsLegacyURLsWithoutLoadingTabs() throws {
        let location = URL(fileURLWithPath: "/currentlocation")
        let previous = URL(fileURLWithPath: "/previouslocation")
        let space = try #require(manager.activeContainer)
        let tab = Tab(url: location, title: "Archived", container: space, type: .pinned, order: 0)
        tab.savedURL = previous
        tab.setValue(forKey: \.urlString, to: previous.absoluteString)
        context.insert(tab)
        try context.save()
        let before = try #require(ModelContext(store).fetch(FetchDescriptor<Tab>()).first)
        try #require(before.url == location && before.urlString == previous.absoluteString)

        let profile = BrowserProfile { store }
        let reopened = try #require(profile.container)
        let current = TabManager(
            modelContainer: reopened, modelContext: ModelContext(reopened), mediaController: MediaController()
        )
        let matches = current.search("currentlocation")
        #expect(matches.map(\.id) == [tab.id])
        #expect(current.search("previouslocation").isEmpty)
        let repaired = try #require(ModelContext(store).fetch(FetchDescriptor<Tab>()).first)
        #expect(repaired.urlString == location.absoluteString)
        #expect(repaired.savedURL == previous)
        #expect(matches.first?.browserPage == nil)
    }

    @Test func movingALegacyPinIntoASearchedSpaceUpdatesItsAddress() throws {
        let source = try #require(manager.activeContainer)
        let destination = manager.createContainer(name: "Read later")
        let current = URL(fileURLWithPath: "/chaptertwo")
        let original = URL(fileURLWithPath: "/chapterone")
        let tab = Tab(url: current, title: "Story", container: source, type: .pinned, order: 0)
        tab.savedURL = original
        tab.setValue(forKey: \.urlString, to: original.absoluteString)
        context.insert(tab)
        try context.save()
        #expect(manager.search("chaptertwo").isEmpty)

        manager.activateContainer(source)
        manager.moveTabToContainer(tab, toContainer: destination)
        manager.activateContainer(destination)

        #expect(manager.search("chaptertwo").map(\.id) == [tab.id])
        #expect(manager.search("chapterone").isEmpty)
        #expect(tab.savedURL == original)
        #expect(tab.browserPage == nil)
    }

    @Test func historyKeepsTheLocationAndSpaceAtVisitTime() async throws {
        let space = try #require(manager.activeContainer)
        let next = manager.createContainer(name: "Other")
        let url = URL(fileURLWithPath: "/first")
        let tab = Tab(url: url, title: "First", container: space, order: 0, historyManager: history)
        context.insert(tab)
        try context.save()
        tab.updateHistory()
        tab.title = "Next"
        tab.container = next
        for _ in 0 ..< 100 where history.historyRevision == 0 {
            await Task.yield()
        }
        let saved = try #require(context.fetch(FetchDescriptor<History>()).first)
        #expect(saved.title == "First")
        #expect(saved.container?.id == space.id)
    }
}

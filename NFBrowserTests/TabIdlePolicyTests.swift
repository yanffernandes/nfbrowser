import AppKit
@testable import NFBrowser
import SwiftData
import Testing

@MainActor
struct TabIdlePolicyTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let policy = TabIdlePolicy(suspendAfter: 3600, removeAfter: 86400)

    private func manager(_ store: ModelContainer? = nil) throws -> TabManager {
        let profile = try store ?? ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        return TabManager(
            modelContainer: profile,
            modelContext: ModelContext(profile),
            mediaController: MediaController()
        )
    }

    private func add(_ owner: TabManager, age: TimeInterval = 90000, type: TabType = .normal) throws -> Tab {
        let space = try #require(owner.activeContainer)
        let tab = try Tab(
            url: #require(URL(string: "about:blank")), title: "Test tab", container: space,
            type: type, order: space.tabs.count, tabManager: owner, isPrivate: true
        )
        tab.lastAccessedAt = now.addingTimeInterval(-age)
        tab.browserPage = IdleTestPage()
        tab.isWebViewReady = true
        owner.modelContext.insert(tab)
        try owner.modelContext.save()
        return tab
    }

    @Test func suspendingKeepsTheTabAndNeverDoesNotExpireAfterAYear() throws {
        let owner = try manager()
        let space = try #require(owner.activeContainer)
        let tab = try add(owner, age: TabIdlePolicy.never * 2)
        let other = try add(owner, age: 3599)
        let never = TabIdlePolicy(suspendAfter: TabIdlePolicy.never, removeAfter: TabIdlePolicy.never)
        try never.apply(to: [owner], at: now) { _ in .never }
        #expect(tab.isWebViewReady)
        #expect(space.tabs.count == 2)

        let suspendOnly = TabIdlePolicy(suspendAfter: 3600, removeAfter: TabIdlePolicy.never)
        try suspendOnly.apply(to: [owner], at: now) { _ in .never }
        #expect(tab.browserPage == nil)
        #expect(!tab.isWebViewReady)
        #expect(other.isWebViewReady)
        #expect(space.tabs.count == 2)
        #expect(owner.recentlyClosedTabs.isEmpty)
    }

    @Test func onlyIdleNormalTabsExpireAndSpaceRulesStillApply() throws {
        let owner = try manager()
        let space = try #require(owner.activeContainer)
        let favorite = try add(owner, type: .fav)
        let pinned = try add(owner, type: .pinned)
        let recent = try add(owner, age: 5000)
        let recentID = recent.id
        let undated = try add(owner)
        undated.lastAccessedAt = nil
        _ = try add(owner)
        try policy.apply(to: [owner], at: now) { _ in .never }
        #expect(space.tabs.count == 4)
        #expect(owner.recentlyClosedTabs.isEmpty)
        #expect(!recent.isWebViewReady)
        let keep = Set([favorite.id, pinned.id, undated.id])
        let never = TabIdlePolicy(suspendAfter: TabIdlePolicy.never, removeAfter: TabIdlePolicy.never)
        try never.apply(to: [owner], at: now) { id in id == space.id ? .oneHour : .never }
        #expect(Set(space.tabs.map(\.id)) == keep)
        #expect(owner.recentlyClosedTabs.map(\.id) == [recentID])
        #expect(favorite.isWebViewReady)
        #expect(pinned.isWebViewReady)
    }

    @Test func visibleOrBusyInAnyWindowProtectsEveryCopy() throws {
        let first = try manager()
        let tabs = try (0 ..< 9).map { _ in try add(first) }
        let second = try manager(first.modelContainer)
        let otherTabs = try second.modelContext.fetch(FetchDescriptor<Tab>()).sorted { $0.order < $1.order }
        #expect(otherTabs.map(\.id) == tabs.map(\.id))
        second.activeTab = otherTabs[0]
        second.splitTab = otherTabs[1]
        second.peekTab = otherTabs[2]
        otherTabs[3].isPlayingMedia = true
        otherTabs[4].isAgentActive = true
        otherTabs[5].isLoading = true
        otherTabs[6].browserPage = IdleTestPage(capturing: true)
        otherTabs[7].browserPage = IdleTestPage(downloading: true)
        otherTabs[8].lastAccessedAt = now
        try policy.apply(to: [first, second], at: now) { _ in .oneHour }
        #expect(first.activeContainer?.tabs.count == 9)
        for tab in tabs {
            #expect(tab.isWebViewReady)
        }
        #expect(first.recentlyClosedTabs.isEmpty)
        #expect(second.recentlyClosedTabs.isEmpty)
    }

    @Test func anActiveCallBlocksRestartWithoutRequestingDeviceAccess() throws {
        let owner = try manager()
        let call = try add(owner)
        let page = IdleTestPage(capturing: true)
        call.browserPage = page
        let session = UpdateSession(tabs: owner, agent: BrowserAgentTerminalManager(), isPrivate: false)
        #expect(throws: UpdateSession.RestartBlock.capture) { try session.prepare() }
        page.isCapturingMedia = false
        try session.prepare()
    }

    @Test func idleDeletionAcrossWindowsRunsOnlyOnce() throws {
        let first = try manager()
        _ = try add(first)
        let second = try manager(first.modelContainer)
        second.activeTab = nil
        try policy.apply(to: [first, second], at: now) { _ in .oneHour }
        try policy.apply(to: [first, second], at: now) { _ in .oneHour }
        #expect(try ModelContext(first.modelContainer).fetchCount(FetchDescriptor<Tab>()) == 0)
        #expect(first.recentlyClosedTabs.isEmpty)
        #expect(second.recentlyClosedTabs.isEmpty)
    }

    @Test func closingALoadedPinOrFavoriteKeepsItInItsSpace() throws {
        let owner = try manager()
        let space = try #require(owner.activeContainer)
        let pin = try add(owner, type: .pinned)
        let favorite = try add(owner, type: .fav)
        let ids = Set([pin.id, favorite.id])
        let original = try #require(pin.browserPage as? IdleTestPage)
        original.deferMediaClose = true
        owner.activeTab = pin
        owner.closeTab(tab: pin)
        #expect(owner.activeTab?.id == favorite.id)
        owner.closeTab(tab: favorite)
        #expect(owner.activeTab == nil)
        #expect(!pin.isWebViewReady)
        #expect(!favorite.isWebViewReady)
        #expect(pin.isManuallySuspended)
        #expect(favorite.isManuallySuspended)
        #expect(owner.recentlyClosedTabs.isEmpty)
        #expect(Set(space.tabs.map(\.id)) == ids)
        let reloaded = try #require(ModelContext(owner.modelContainer).fetch(FetchDescriptor<TabContainer>()).first)
        #expect(Set(reloaded.tabs.map(\.id)) == ids)

        let replacement = IdleTestPage()
        pin.browserPage = replacement
        original.pendingClose?()
        #expect(original.didTearDown)
        #expect(!replacement.didTearDown)
        #expect(pin.browserPage === replacement)
    }

    @Test func aPrivatePeekStaysPrivateWhenMovedIntoTheSidebar() throws {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        let owner = TabManager(
            modelContainer: store, modelContext: ModelContext(store),
            mediaController: MediaController(), isPrivateWindow: true
        )
        try owner.openPeek(url: #require(URL(string: "about:blank")))
        let peek = try #require(owner.peekTab)
        #expect(peek.isPrivate)
        owner.promotePeekTab()
        #expect(owner.activeTab?.id == peek.id)
        #expect(owner.activeTab?.isPrivate == true)
        #expect(owner.activeContainer?.tabs.filter { $0.id == peek.id }.count == 1)
        owner.closeTab(tab: peek)
    }
}

private final class IdleTestPage: BrowserPage {
    let engineKind = BrowserEngineKind.webkit
    weak var delegate: BrowserPageDelegate?
    let contentView = NSView()
    var window: NSWindow?
    var currentURL: URL?
    var title: String?
    let canGoBack = false
    let canGoForward = false
    let isLoading = false
    var isCapturingMedia: Bool
    var deferMediaClose = false
    var pendingClose: (() -> Void)?
    var didTearDown = false
    let estimatedProgress = 1.0
    var lastCommittedURL: URL?
    let isDownloadNavigation: Bool

    init(capturing: Bool = false, downloading: Bool = false) {
        isCapturingMedia = capturing
        isDownloadNavigation = downloading
    }

    func load(_ request: URLRequest) {}
    func reload() {}
    func goBack() {}
    func goForward() {}
    func stopLoading() {}
    func evaluateJavaScript(_ script: String, completion: ((Any?, Error?) -> Void)?) {
        completion?(nil, nil)
    }

    func takeSnapshot(configuration: BrowserSnapshotConfiguration, completion: @escaping (NSImage?, Error?) -> Void) {
        completion(nil, nil)
    }

    func closeMediaPresentations(completion: @escaping () -> Void) {
        if deferMediaClose {
            pendingClose = completion
        } else {
            completion()
        }
    }

    func teardown() {
        pendingClose = nil
        didTearDown = true
    }

    func bypassSSL(for host: String) {}
}

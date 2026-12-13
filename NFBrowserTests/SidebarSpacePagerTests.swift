import AppKit
@testable import NFBrowser
import SwiftData
import SwiftUI
import Testing

@MainActor
struct SidebarSpacePagerTests {
    private let media = MediaController()
    private let manager: TabManager
    private let history: HistoryManager
    private let downloads: DownloadManager
    private let context: ModelContext

    init() throws {
        let store = try ModelConfiguration.createNFBrowserContainer(isPrivate: true)
        context = ModelContext(store)
        manager = TabManager(modelContainer: store, modelContext: context, mediaController: media)
        history = HistoryManager(modelContainer: store, modelContext: context)
        downloads = DownloadManager(modelContainer: store, modelContext: context)
    }

    @Test func swipeRendersFavoriteWithMediaInTheSidebar() async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Music")
        let start = try favorite(in: first)
        let playing = try favorite(in: second)
        media.receive(event: MediaEventPayload(
            type: "state", wasPlayed: true, state: "playing", volume: 1,
            title: nil, hasNext: nil, hasPrevious: nil
        ), from: playing)
        manager.activateContainer(first)
        let window = makeWindow()
        defer { window.close() }
        let host = mount(sidebar(), in: window)
        try await waitForTile(start, in: host)

        try await swipe(in: host)
        try await waitForTile(playing, in: host)
        #expect(manager.activeContainer?.id == second.id)
    }

    @Test func mouseScrollersStayOutOfTheSpacePagerDuringASwipe() async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Next")
        for index in 2 ..< 8 {
            manager.createContainer(name: "Space \(index)")
        }
        let start = try favorite(in: first)
        let end = try favorite(in: second)
        manager.activateContainer(first)
        let window = makeWindow()
        defer { window.close() }
        let host = mount(sidebar(), in: window)
        try await waitForTile(start, in: host)

        let pager = try #require(find(in: host, matching: { (scroll: NSScrollView) in
            (scroll.documentView?.frame.width ?? 0) > scroll.contentSize.width * 6
        }))
        pager.scrollerStyle = .legacy
        host.layoutSubtreeIfNeeded()
        #expect(!pager.hasHorizontalScroller)
        try await swipe(in: host) {
            #expect(!pager.hasHorizontalScroller)
        }
        try await waitForTile(end, in: host)
        #expect(!pager.hasHorizontalScroller)
    }

    @Test func deletingTheCurrentSpaceKeepsTheSidebarOnItsSurvivingPage() async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Temporary")
        let id = second.id
        let start = try favorite(in: second)
        let destination = try favorite(in: first)
        let window = makeWindow()
        defer { window.close() }
        let host = mount(sidebar(), in: window)
        try await waitForTile(start, in: host)

        let removed = try await manager.deleteContainer(id: id) { _, _ in
            try await self.waitForTile(destination, in: host)
        }
        #expect(removed)
        try await waitForTile(destination, in: host)
        #expect(manager.deletingSpaceIDs.isEmpty)
        #expect(try context.fetchCount(FetchDescriptor<TabContainer>()) == 1)
    }

    @Test func rapidSelectionsSurviveEmptyDataReorderingAndResize() async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Work")
        let third = manager.createContainer(name: "Personal")
        let start = try favorite(in: third)
        let destination = try favorite(in: second)
        let window = makeWindow()
        defer { window.close() }
        let host = mount(sidebar([]), in: window)
        host.rootView = sidebar([first, second, third])
        try await waitForTile(start, in: host)

        for space in [first, third, first, second] {
            withAnimation(InterfaceMotion.standard) { manager.activateContainer(space) }
            host.layoutSubtreeIfNeeded()
        }
        window.setContentSize(NSSize(width: 360, height: 540))
        host.rootView = sidebar([third, first, second])
        try await waitForTile(destination, in: host)
        #expect(manager.activeContainer?.id == second.id)
    }

    @Test(arguments: [true, false])
    func interruptedSwipeDoesNotActivateAnotherSpace(removingTarget: Bool) async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Work")
        let third = manager.createContainer(name: "Personal")
        let start = try favorite(in: first)
        let last = try favorite(in: third)
        manager.activateContainer(first)
        let window = makeWindow()
        defer { window.close() }
        let host = mount(sidebar([first, second, third]), in: window)
        try await waitForTile(start, in: host)

        try await swipe(in: host) {
            if removingTarget {
                host.rootView = sidebar([first, third])
            } else {
                manager.activateContainer(third)
            }
            host.layoutSubtreeIfNeeded()
        }
        try await waitForTile(removingTarget ? start : last, in: host)
        #expect(manager.activeContainer?.id == (removingTarget ? first.id : third.id))
    }

    @Test func delayedPrewarmSkipsInactiveSpacesAndRemovedFavorites() async throws {
        let first = try #require(manager.activeContainer)
        let second = manager.createContainer(name: "Work")
        let skipped = try favorite(in: first)
        let changed = try favorite(in: second)
        let current = try favorite(in: second)
        manager.activateContainer(first)
        manager.activateContainer(second)
        changed.type = .normal
        defer { current.destroyWebView() }

        try await waitUntil { current.isWebViewReady }
        #expect(!skipped.isWebViewReady)
        #expect(!changed.isWebViewReady)
    }

    private func favorite(in space: TabContainer) throws -> NFBrowser.Tab {
        let tab = try Tab(
            url: #require(URL(string: "about:blank")),
            title: "Favorite",
            container: space,
            type: .fav,
            order: space.tabs.count,
            isPrivate: true
        )
        context.insert(tab)
        try context.save()
        return tab
    }

    private func sidebar(_ spaces: [TabContainer]? = nil) -> some View {
        Group {
            if let spaces {
                SidebarSpacePager(containers: spaces)
            } else {
                SidebarView()
            }
        }
        .environmentObject(manager)
        .environmentObject(media)
        .environmentObject(history)
        .environmentObject(downloads)
        .environmentObject(PrivacyMode(isPrivate: false))
        .environmentObject(AppState())
        .environmentObject(ToolbarManager())
        .environmentObject(SidebarManager())
        .environmentObject(DialogManager())
        .environmentObject(ToastManager.shared)
        .environmentObject(CustomKeyboardShortcutManager.shared)
        .modelContext(context)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 280, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        return window
    }

    private func mount<Content: View>(_ view: Content, in window: NSWindow) -> NSHostingView<Content> {
        let host = NSHostingView(rootView: view)
        // As in the app, the surrounding pane determines the size, not the pages.
        host.frame = window.contentLayoutRect
        host.autoresizingMask = [.width, .height]
        window.contentView?.addSubview(host)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func waitForTile(_ tab: NFBrowser.Tab, in host: NSView) async throws {
        try await waitUntil {
            host.layoutSubtreeIfNeeded()
            guard self.manager.activeContainer?.id == tab.container.id,
                  let tile = self.find(in: host, matching: { (tile: ImmediateTabDragView) in
                      tile.dragText?() == tab.id.uuidString
                  }) else { return false }
            return !tile.bounds.isEmpty && tile.visibleRect.contains(tile.bounds)
        }
    }

    private func waitUntil(_ predicate: () -> Bool, location: SourceLocation = #_sourceLocation) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !predicate(), ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(10))
        }
        try #require(predicate(), sourceLocation: location)
    }

    private func find<V: NSView>(in view: NSView, matching predicate: (V) -> Bool) -> V? {
        if let candidate = view as? V, predicate(candidate) {
            return candidate
        }
        for child in view.subviews {
            if let match = find(in: child, matching: predicate) {
                return match
            }
        }
        return nil
    }

    /// Deliver a trackpad gesture directly to this window without sending system-wide events.
    private func swipe(in host: NSView, beforeEnd: () -> Void = {}) async throws {
        let scroll = try #require(find(in: host, matching: { (view: NSScrollView) in
            (view.documentView?.frame.width ?? 0) > view.contentSize.width
        }))
        func send(_ phase: CGScrollPhase, _ delta: Int32) throws {
            let event = try #require(CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2,
                wheel1: 0, wheel2: delta, wheel3: 0
            ))
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventPointDeltaAxis2, value: Int64(delta))
            try scroll.scrollWheel(with: #require(NSEvent(cgEvent: event)))
        }
        try send(.began, -12)
        for _ in 0 ..< 8 {
            try await Task.sleep(for: .milliseconds(16))
            try send(.changed, -25)
        }
        beforeEnd()
        try send(.ended, 0)
    }
}

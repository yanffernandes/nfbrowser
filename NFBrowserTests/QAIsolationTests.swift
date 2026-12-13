import AppKit
@testable import NFBrowser
import SwiftUI
import Testing
@preconcurrency import WebKit

@Suite(.serialized)
@MainActor
struct QAIsolationTests {
    @Test(arguments: [BrowserEngineKind.webkit, .chromium])
    func privateGridUsesTemporaryStorage(engine: BrowserEngineKind) async throws {
        let tab = try makeTab(engine: engine, isPrivate: true)
        let window = grid(tab)
        defer { close(window) }

        switch engine {
        case .webkit:
            let views = try await panes(WKWebView.self, in: window, count: 2)
            #expect(views.allSatisfy { !$0.configuration.websiteDataStore.isPersistent })
        case .chromium:
            let views = try await panes(NFChromiumBrowserView.self, in: window, count: 2)
            try await waitForChromium(views, toLoad: tab.url)
            #expect(views.allSatisfy { !$0.isPersistentProfile })
        }
    }

    @Test func privateComparisonUsesTemporaryStorageInBothEngines() async throws {
        let tab = try makeTab(isPrivate: true)
        tab.qaState.isCrossEngineActive = true
        let window = host(CrossEngineSplitView(tab: tab, onCaptureScreenshot: {}))
        defer { close(window) }

        let webkit = try await panes(WKWebView.self, in: window, count: 1)
        let chromium = try await panes(NFChromiumBrowserView.self, in: window, count: 1)
        try await waitForChromium(chromium, toLoad: tab.url)
        #expect(!webkit[0].configuration.websiteDataStore.isPersistent)
        #expect(!chromium[0].isPersistentProfile)
    }

    @Test func scrollingAndSyncToggleStayWithinTheirGrid() async throws {
        let tab = try makeTab()
        let other = try makeTab()
        let left = grid(tab)
        defer { close(left) }
        let right = grid(other)
        defer { close(right) }

        let pair = try await panes(WKWebView.self, in: left, count: 2)
        let separate = try await panes(WKWebView.self, in: right, count: 2)
        for pane in pair + separate {
            try await prepareDocument(in: pane)
        }

        try await scroll(pair[0], to: 900)
        let firstProgress = try await scrollProgress(in: pair[0])
        try #require(firstProgress > 0)
        try await expectScroll(in: pair[1], near: firstProgress)
        try await Task.sleep(for: .milliseconds(100))
        let unrelated = try await scrollOffset(in: separate[1])
        #expect(unrelated == 0)

        other.qaState.isSyncEnabled = false
        try await scroll(pair[0], to: 1800)
        let secondProgress = try await scrollProgress(in: pair[0])
        try #require(secondProgress > firstProgress)
        try await expectScroll(in: pair[1], near: secondProgress)
        try await scroll(separate[0], to: 900)
        try await Task.sleep(for: .milliseconds(100))
        let disabled = try await scrollOffset(in: separate[1])
        #expect(disabled == 0)
    }

    private func makeTab(engine: BrowserEngineKind = .webkit, isPrivate: Bool = false) throws -> NFBrowser.Tab {
        let url = try #require(URL(string: "data:text/html,qa-preview"))
        return NFBrowser.Tab(
            url: url, title: "QA", container: TabContainer(engine: engine), order: 0, isPrivate: isPrivate
        )
    }

    private func grid(_ tab: NFBrowser.Tab) -> NSWindow {
        tab.qaState.isMultiDeviceActive = true
        tab.qaState.multiDevicePresets = [.mobileM, .mobileL]
        return host(MultiDeviceGridView(tab: tab, onScreenshot: {}))
    }

    private func host(_ root: some View) -> NSWindow {
        let contentView = NSHostingView(rootView: root)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1240, height: 940),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = contentView
        contentView.layoutSubtreeIfNeeded()
        return window
    }

    private func close(_ window: NSWindow) {
        window.contentView = nil
        window.close()
    }

    private func panes<Pane: NSView>(_: Pane.Type, in window: NSWindow, count: Int) async throws -> [Pane] {
        func findPanes(in view: NSView) -> [Pane] {
            if let pane = view as? Pane {
                return [pane]
            }
            return view.subviews.flatMap { findPanes(in: $0) }
        }
        let content = try #require(window.contentView)
        for _ in 0 ..< 80 {
            content.layoutSubtreeIfNeeded()
            let views = findPanes(in: content)
            if views.count == count {
                return views
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let views = findPanes(in: content)
        try #require(views.count == count)
        return views
    }

    private func waitForChromium(_ views: [NFChromiumBrowserView], toLoad url: URL) async throws {
        func finishedLoading(_ view: NFChromiumBrowserView) -> Bool {
            view.hasBrowser && view.currentURL == url && !view.isLoading
        }
        for _ in 0 ..< 140 {
            if views.allSatisfy(finishedLoading) {
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        try #require(views.allSatisfy(finishedLoading))
    }

    private func prepareDocument(in view: WKWebView) async throws {
        for _ in 0 ..< 80 {
            if !view.isLoading, view.url != nil {
                let ready = try await view.evaluateJavaScript("""
                document.body.style.height = '8000px';
                typeof window.__nfSyncScroll === 'function'
                    && document.documentElement.scrollHeight > window.innerHeight
                """) as? Bool
                if ready == true {
                    return
                }
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("The QA pane did not finish loading the scrollable test document.")
    }

    private func scroll(_ view: WKWebView, to offset: Int) async throws {
        _ = try await view.evaluateJavaScript(
            "window.scrollTo(0, \(offset)); window.dispatchEvent(new Event('scroll')); true"
        )
    }

    private func scrollOffset(in view: WKWebView) async throws -> Double {
        let value = try await view.evaluateJavaScript("window.scrollY") as? NSNumber
        return try #require(value).doubleValue
    }

    private func scrollProgress(in view: WKWebView) async throws -> Double {
        let value = try await view.evaluateJavaScript(
            "window.scrollY / (document.documentElement.scrollHeight - window.innerHeight)"
        ) as? NSNumber
        return try #require(value).doubleValue
    }

    private func expectScroll(in view: WKWebView, near progress: Double) async throws {
        let tolerance = 0.01
        for _ in 0 ..< 30 {
            if try await abs(scrollProgress(in: view) - progress) < tolerance {
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let observed = try await scrollProgress(in: view)
        #expect(abs(observed - progress) < tolerance)
    }
}

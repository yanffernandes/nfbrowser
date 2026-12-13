import AppKit
@testable import NFBrowser
import Testing

@MainActor
struct ChromiumLifecycleTests {
    @Test func closingAPaneWhileChromiumStartsReleasesItsHost() async throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        let url = try #require(URL(string: "about:blank"))
        let profile = UUID().uuidString
        func pane() -> NFChromiumBrowserView {
            let view = NFChromiumBrowserView(
                frame: window.contentLayoutRect, profileIdentifier: profile, persistent: false, initialURL: url
            )
            window.contentView = view
            return view
        }
        func waitForPage(_ view: NFChromiumBrowserView) async throws {
            for _ in 0 ..< 160 {
                if view.hasBrowser, view.currentURL == url, !view.isLoading {
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            try #require(view.hasBrowser && view.currentURL == url && !view.isLoading)
        }
        defer {
            window.contentView = nil
            window.close()
        }
        let initial = pane()
        defer { initial.closeBrowser() }
        try await waitForPage(initial)

        weak var closed: NFChromiumBrowserView?
        autoreleasepool {
            let pending = pane()
            closed = pending
            pending.closeBrowser()
            window.contentView = nil
        }

        let replacement = pane()
        defer { replacement.closeBrowser() }
        try await waitForPage(replacement)
        #expect(closed == nil)
    }
}

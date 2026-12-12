import AppKit
@testable import NFBrowser
import Testing

@MainActor
struct BrowserQuitTests {
    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func settingsAloneCannotLeaveQuitWaitingForAReply() {
        let coordinator = BrowserWindowRegistry()
        let settings = makeWindow()
        defer { settings.close() }

        for windows in [[], [settings]] {
            let result = coordinator.requestQuit(in: windows) { _, _ in
                Issue.record("Settings cannot display the browser dialog")
            }
            #expect(result == .terminateNow)
        }
    }

    @Test func externalLinksSkipSettingsAndClosedWindows() {
        let registry = BrowserWindowRegistry()
        let settings = makeWindow()
        let browser = makeWindow()
        defer {
            settings.close()
            browser.close()
        }
        let manager = DialogManager()
        let windows = [settings, browser]
        registry.register(manager, for: browser)
        #expect(registry.frontBrowser(in: windows) === browser)
        registry.unregister(browser)
        #expect(registry.frontBrowser(in: windows) == nil)
    }

    @Test func settingsInFrontSelectsOnlyOneLiveBrowserDialog() {
        let coordinator = BrowserWindowRegistry()
        let settings = makeWindow()
        let browser = makeWindow()
        let other = makeWindow()
        defer {
            settings.close()
            browser.close()
            other.close()
        }
        let primary = DialogManager()
        let secondary = DialogManager()
        coordinator.register(primary, for: browser)
        coordinator.register(secondary, for: other)

        var shown: [NSWindow] = []
        let windows = [settings, browser, other]
        let first = coordinator.requestQuit(in: windows) { host, manager in
            shown.append(host)
            #expect(manager === primary)
        }
        #expect(first == .terminateLater)
        #expect(shown == [browser])

        coordinator.unregister(browser)
        let next = coordinator.requestQuit(in: windows) { host, manager in
            shown.append(host)
            #expect(manager === secondary)
        }
        #expect(next == .terminateLater)
        #expect(shown == [browser, other])
    }
}

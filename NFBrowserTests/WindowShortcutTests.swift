import AppKit
@testable import NFBrowser
import Testing

@MainActor
struct WindowShortcutTests {
    private func window() -> NSWindow {
        let window = NSWindow(contentRect: .zero, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    @Test func onlyTheFocusedWindowCanConsumeAKey() throws {
        let current = window()
        let other = window()
        defer {
            current.close()
            other.close()
        }
        let listener = KeyModifierListener()
        listener.start(in: current)
        defer { listener.stop() }
        var handled = 0
        listener.registerKeyDownHandler { _ in
            handled += 1
            return true
        }
        listener.registerKeyDownHandler { _ in
            Issue.record("Dispatch must stop after a shortcut was handled")
            return true
        }
        let event = try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 1, windowNumber: 0,
            context: nil, characters: "\t", charactersIgnoringModifiers: "\t", isARepeat: false, keyCode: 48
        ))
        #expect(!listener.handleKeyDown(event, keyWindow: nil))
        #expect(!listener.handleKeyDown(event, keyWindow: other))
        #expect(listener.handleKeyDown(event, keyWindow: current))
        listener.stop()
        #expect(!listener.handleKeyDown(event, keyWindow: current))
        #expect(handled == 1)
    }

    @Test func closingOrReappearingReleasesOldCallbacks() {
        let listener = KeyModifierListener()
        let name = Notification.Name(UUID().uuidString)
        var count = 0
        weak var released: NSObject?
        listener.start(in: nil)
        do {
            let owner = NSObject()
            released = owner
            listener.observe(name) { _ in
                _ = owner
                count += 1
            }
            listener.registerKeyDownHandler { _ in
                _ = owner
                return false
            }
        }
        NotificationCenter.default.post(name: name, object: nil)
        #expect(count == 1)
        #expect(released != nil)

        listener.start(in: nil)
        #expect(released == nil)
        listener.observe(name) { _ in count += 1 }
        NotificationCenter.default.post(name: name, object: nil)
        #expect(count == 2)
        listener.stop()
        NotificationCenter.default.post(name: name, object: nil)
        #expect(count == 2)
    }
}

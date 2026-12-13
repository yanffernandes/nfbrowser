import AppKit
@testable import NFBrowser
import SwiftUI
import Testing

@MainActor
struct SidebarInteractionTests {
    @Test(arguments: [SidebarPosition.primary, .secondary])
    func draggingDividerSavesTheActualWidth(position: SidebarPosition) async throws {
        let suite = "org.nflab.tests.resize.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(position.rawValue, forKey: "ui.sidebar.position")
        let manager = SidebarManager(defaults: defaults)
        let window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 1000, height: 460),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = NSHostingView(rootView: SidebarResizeArea(showsHandle: true) { width, _ in
            Color.white.overlay(alignment: position.alignment) { Color.blue.frame(width: width) }
        }.environmentObject(manager))
        host.frame = window.contentLayoutRect
        window.contentView?.addSubview(host)
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .milliseconds(120))
        let start: CGFloat = position == .primary ? 240 : 760
        let target = try #require(window.contentView?.hitTest(CGPoint(x: start, y: 200)))
        // Deliver directly to the real hit target without bringing a test window to the front.
        #expect(target.convert(target.bounds, to: nil).midX == start)
        try await drag(target, from: start, position: position, in: window, defaults: defaults)
        #expect(manager.width(in: 1000) == 75)
        #expect(SidebarManager(defaults: defaults).width(in: 1400) == 75)
        let end = CGPoint(x: start - position.direction * 165, y: 200)
        #expect(window.contentView?.hitTest(end) === target)
        let reset = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown, location: end, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 2, clickCount: 2, pressure: 1
        ))
        target.mouseDown(with: reset)
        #expect(SidebarManager(defaults: defaults).width(in: 1400) == 240)
        try await verifyEdgeRecovery(target: target, manager: manager, window: window)
    }

    private func verifyEdgeRecovery(target: NSView, manager: SidebarManager, window: NSWindow) async throws {
        let position = manager.sidebarPosition
        for edge: CGFloat in [0, 1000] {
            let delta = edge - manager.width(in: 1000)
            manager.finishResize(translation: delta * position.direction, in: 1000)
            try await Task.sleep(for: .milliseconds(50))
            window.contentView?.layoutSubtreeIfNeeded()
            let inset: CGFloat = edge == 0 ? 6 : 994
            let point = CGPoint(x: position == .primary ? inset : 1000 - inset, y: 200)
            let grab = try #require(window.contentView?.hitTest(point))
            #expect(grab === target)
            let reset = try #require(NSEvent.mouseEvent(
                with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 3, clickCount: 2, pressure: 1
            ))
            grab.mouseDown(with: reset)
            #expect(manager.width(in: 1000) == 240)
        }
    }

    private func drag(
        _ target: NSView,
        from start: CGFloat,
        position: SidebarPosition,
        in window: NSWindow,
        defaults: UserDefaults
    ) async throws {
        for (type, delta): (NSEvent.EventType, CGFloat) in [
            (.leftMouseDown, 0), (.leftMouseDragged, -42), (.leftMouseDragged, -100),
            (.leftMouseDragged, -165), (.leftMouseUp, -165)
        ] {
            let event = try #require(NSEvent.mouseEvent(
                with: type,
                location: CGPoint(x: start + position.direction * delta, y: 200),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1,
                clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1
            ))
            switch type {
            case .leftMouseDown: target.mouseDown(with: event)
            case .leftMouseDragged:
                target.mouseDragged(with: event)
                #expect(defaults.object(forKey: "ui.sidebar.width.\(position.rawValue)") == nil)
            case .leftMouseUp: target.mouseUp(with: event)
            default: break
            }
            try await Task.sleep(for: .milliseconds(16))
            window.contentView?.layoutSubtreeIfNeeded()
        }
    }
}

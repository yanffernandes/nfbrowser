import AppKit
import SwiftUI

/// A press becomes a drag only after the pointer has both moved and been held.
/// A short or jittery press stays a click, which is what was dropping tab switches.
enum TabPress {
    static let dragDistance: CGFloat = 18
    static let dragHold: TimeInterval = 0.12

    static func isDrag(
        moved: CGFloat,
        elapsed: TimeInterval,
        stillDown: Bool,
        canDrag: Bool
    ) -> Bool {
        canDrag && stillDown && moved > dragDistance && elapsed >= dragHold
    }
}

/// Click and drag for a sidebar tab.
///
/// SwiftUI's `.onDrag` holds the click until the drag gesture gives up, so selecting
/// a tab waits about a second. This view selects on mouse-up. A drag starts only
/// after a real move while the button is still held.
struct ImmediateTabInteraction: NSViewRepresentable {
    var onClick: () -> Void
    var onDrag: (() -> NSItemProvider)?
    var dragText: (() -> String)?
    var onHover: ((Bool) -> Void)?
    /// Trailing strip that belongs to another control, such as the close button.
    var ignoresTrailing: CGFloat = 0
    /// Top-trailing square that belongs to another control.
    var ignoresTopTrailing: CGFloat = 0

    func makeNSView(context: Context) -> ImmediateTabDragView {
        let view = ImmediateTabDragView()
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        apply(to: view)
        return view
    }

    func updateNSView(_ nsView: ImmediateTabDragView, context: Context) {
        apply(to: nsView)
    }

    func sizeThatFits(
        _ proposal: ProposedViewSize,
        nsView: ImmediateTabDragView,
        context: Context
    ) -> CGSize? {
        let width = Self.finite(proposal.width, fallback: nsView.bounds.width)
        let height = Self.finite(proposal.height, fallback: nsView.bounds.height)
        guard width >= 1, height >= 1 else { return nil }
        return CGSize(width: width, height: height)
    }

    private static func finite(_ value: CGFloat?, fallback: CGFloat) -> CGFloat {
        if let value, value.isFinite, value > 0 {
            return value
        }
        if fallback.isFinite, fallback > 0 {
            return fallback
        }
        return 0
    }

    private func apply(to view: ImmediateTabDragView) {
        view.onClick = onClick
        view.onDrag = onDrag
        view.dragText = dragText
        view.onHover = onHover
        view.ignoresTrailing = ignoresTrailing
        view.ignoresTopTrailing = ignoresTopTrailing
    }
}

final class ImmediateTabDragView: NSView, NSDraggingSource {
    var onClick: (() -> Void)?
    var onDrag: (() -> NSItemProvider)?
    var dragText: (() -> String)?
    var onHover: ((Bool) -> Void)?
    var ignoresTrailing: CGFloat = 0
    var ignoresTopTrailing: CGFloat = 0

    private var trackingArea: NSTrackingArea?
    private var hovering = false

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setHover(true)
    }

    override func mouseExited(with event: NSEvent) {
        setHover(false)
    }

    private func setHover(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        let callback = onHover
        DispatchQueue.main.async { callback?(inside) }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard bounds.contains(local) else { return nil }
        if ignoresTrailing > 0,
           bounds.width > ignoresTrailing + 24,
           local.x >= bounds.maxX - ignoresTrailing
        {
            return nil
        }
        if ignoresTopTrailing > 0, bounds.width > ignoresTopTrailing, bounds.height > ignoresTopTrailing {
            let inTrailing = local.x >= bounds.maxX - ignoresTopTrailing
            let inTop = isFlipped
                ? local.y <= bounds.minY + ignoresTopTrailing
                : local.y >= bounds.maxY - ignoresTopTrailing
            if inTrailing, inTop {
                return nil
            }
        }
        // Right-click and control-click belong to the SwiftUI context menu underneath.
        if let event = NSApp.currentEvent {
            switch event.type {
            case .rightMouseDown, .rightMouseUp, .rightMouseDragged:
                return nil
            case .leftMouseDown where event.modifierFlags.contains(.control):
                return nil
            default:
                break
            }
        }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        let origin = event.locationInWindow
        let started = event.timestamp
        let click = onClick
        let drag = onDrag
        let text = dragText
        guard let window else {
            DispatchQueue.main.async { click?() }
            return
        }

        var dragEvent: NSEvent?
        while true {
            guard let next = window.nextEvent(
                matching: [.leftMouseDragged, .leftMouseUp],
                until: .distantFuture,
                inMode: .eventTracking,
                dequeue: true
            ) else { break }

            // Releasing ends the press. Movement before that is still a click.
            if next.type == .leftMouseUp {
                break
            }

            let moved = hypot(next.locationInWindow.x - origin.x, next.locationInWindow.y - origin.y)
            let elapsed = next.timestamp - started
            let stillDown = (NSEvent.pressedMouseButtons & 1) != 0
            if TabPress.isDrag(moved: moved, elapsed: elapsed, stillDown: stillDown, canDrag: drag != nil) {
                dragEvent = next
                break
            }
            if !stillDown {
                break
            }
        }

        // A press that never became a drag is a click, even if the pointer
        // drifted a little. The tracking loop has already finished, so the
        // sidebar can rebuild without losing the mouse-up.
        if let dragEvent {
            startDrag(with: dragEvent, provider: drag, text: text)
        } else {
            DispatchQueue.main.async { click?() }
        }
    }

    func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .move
    }

    private func startDrag(
        with event: NSEvent,
        provider makeProvider: (() -> NSItemProvider)?,
        text makeText: (() -> String)?
    ) {
        guard let provider = makeProvider?(), let text = makeText?() else { return }
        let writer = TabDragPasteboardWriter(text: text, provider: provider)
        let item = NSDraggingItem(pasteboardWriter: writer)
        item.setDraggingFrame(bounds, contents: dragImage())
        beginDraggingSession(with: [item], event: event, source: self)
    }

    private func dragImage() -> NSImage {
        let image = NSImage(size: bounds.size)
        guard bounds.width > 1, bounds.height > 1,
              let rep = bitmapImageRepForCachingDisplay(in: bounds)
        else { return image }
        cacheDisplay(in: bounds, to: rep)
        image.addRepresentation(rep)
        return image
    }
}

/// SwiftUI drops read a UTF-8 string. `NSItemProvider` is not a pasteboard writer
/// on this SDK, so the drag carries the same id as text and keeps the provider
/// alive until the session ends (that is what clears the drag highlight).
private final class TabDragPasteboardWriter: NSObject, NSPasteboardWriting {
    private let text: String
    private let provider: NSItemProvider

    init(text: String, provider: NSItemProvider) {
        self.text = text
        self.provider = provider
    }

    func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = provider.registeredTypeIdentifiers.map { NSPasteboard.PasteboardType($0) }
        types.append(contentsOf: [
            .string,
            NSPasteboard.PasteboardType("public.text"),
            NSPasteboard.PasteboardType("public.plain-text")
        ])
        return types
    }

    func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        text
    }
}

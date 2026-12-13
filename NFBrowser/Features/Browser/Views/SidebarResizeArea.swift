import SwiftUI

/// A shared divider for docked and floating sidebars. Only a finished gesture writes preferences.
struct SidebarResizeArea<Content: View>: View {
    let showsHandle: Bool
    @ViewBuilder let content: (_ sidebarWidth: CGFloat, _ windowWidth: CGFloat) -> Content

    @EnvironmentObject private var sidebar: SidebarManager
    @State private var translation: CGFloat?
    @State private var isHovered = false

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let width = sidebar.width(in: size.width, translation: translation ?? 0)
            content(width, size.width)
                .frame(width: size.width, height: size.height)
                .overlay(alignment: sidebar.sidebarPosition.alignment) {
                    if showsHandle {
                        // Keep the grab area reachable even when dragged all the way to either edge.
                        let inset = max(0, min(width - 6, size.width - 12))
                        handle(width: width, available: size.width)
                            .offset(x: sidebar.sidebarPosition.direction * inset)
                    }
                }
        }
    }

    private func handle(width: CGFloat, available: CGFloat) -> some View {
        Rectangle()
            .fill(translation != nil || isHovered ? Color.primary.opacity(0.32) : .clear)
            .frame(width: 1)
            .frame(width: 12)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .overlay {
                SidebarDivider(
                    onChange: { translation = $0 },
                    onEnd: { delta in
                        translation = nil
                        sidebar.finishResize(translation: delta, in: available)
                    },
                    onReset: {
                        translation = nil
                        sidebar.resetWidth(in: available)
                    }
                )
            }
            .onDisappear {
                translation = nil
                isHovered = false
            }
            .help("Drag to resize the sidebar. Double-click to reset its width.")
            .accessibilityElement()
            .accessibilityLabel("Sidebar width")
            .accessibilityValue("\(Int(width.rounded())) points")
            .accessibilityAdjustableAction { direction in
                let delta: CGFloat = direction == .increment ? 10 : -10
                sidebar.finishResize(translation: delta * sidebar.sidebarPosition.direction, in: available)
            }
            .accessibilityAction(named: "Reset width") { sidebar.resetWidth(in: available) }
    }
}

/// Claim the thin hit area above both native web views and tab drag targets.
/// Window coordinates don't move as the divider follows the pointer.
private struct SidebarDivider: NSViewRepresentable {
    let onChange: (CGFloat) -> Void
    let onEnd: (CGFloat) -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> DividerView {
        DividerView(frame: .zero)
    }

    func updateNSView(_ view: DividerView, context: Context) {
        view.actions = self
    }

    final class DividerView: NSView {
        var actions: SidebarDivider?
        private var start: CGFloat?

        override var mouseDownCanMoveWindow: Bool {
            false
        }

        override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                start = nil
                actions?.onReset()
            } else {
                start = event.locationInWindow.x
            }
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            actions?.onChange(event.locationInWindow.x - start)
        }

        override func mouseUp(with event: NSEvent) {
            guard let start else { return }
            self.start = nil
            actions?.onEnd(event.locationInWindow.x - start)
        }
    }
}

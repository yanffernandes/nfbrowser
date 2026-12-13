import SwiftUI

struct FloatingSidebarOverlay: View {
    @EnvironmentObject private var sidebarManager: SidebarManager

    @Binding var showFloatingSidebar: Bool
    @Binding var isMouseOverSidebar: Bool

    let isDownloadsOpen: Bool
    let onCoverageChange: (CGFloat) -> Void

    var body: some View {
        let position = sidebarManager.sidebarPosition
        SidebarResizeArea(showsHandle: showFloatingSidebar) { width, available in
            ZStack(alignment: position.alignment) {
                hoverStrip(width: showFloatingSidebar ? max(12, width + 6) : 10)
                if showFloatingSidebar, width > 0 {
                    FloatingSidebar()
                        .frame(width: width)
                        .clipped()
                        .transition(.move(edge: position.edge))
                }
            }
            .frame(maxWidth: .infinity, alignment: position.alignment)
            // Update the web page's mouse shield after the drag, not on each mouse event.
            .onChange(
                of: showFloatingSidebar ? sidebarManager.width(in: available) / max(1, available) : 0,
                initial: true
            ) { _, coverage in
                onCoverageChange(coverage)
            }
        }
    }

    private func hoverStrip(width: CGFloat) -> some View {
        Color.clear
            .frame(width: width)
            .overlay(
                GlobalMouseTrackingArea(
                    mouseEntered: Binding(
                        get: { showFloatingSidebar },
                        set: { newValue in
                            isMouseOverSidebar = newValue
                            if !newValue, isDownloadsOpen {
                                return
                            }
                            showFloatingSidebar = newValue
                        }
                    ),
                    edge: sidebarManager.sidebarPosition == .primary ? .left : .right,
                    padding: 40,
                    slack: 8
                )
            )
    }
}

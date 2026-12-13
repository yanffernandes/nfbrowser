import SwiftUI

struct BrowserSplitView: View {
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var sidebarManager: SidebarManager
    @EnvironmentObject var toastManager: ToastManager
    @EnvironmentObject private var browserAgentTerminal: BrowserAgentTerminalManager

    var body: some View {
        let position = sidebarManager.sidebarPosition
        let hidden = sidebarManager.isSidebarHidden
        SidebarResizeArea(showsHandle: !hidden) { width, available in
            // Keep the page and its terminal mounted when moving or hiding the sidebar.
            contentView()
                .environment(\.needsWindowControls, hidden || SidebarStyle(width: width) == .icons)
                .frame(width: max(1, available - (hidden ? 0 : width)))
                .frame(maxWidth: .infinity, alignment: position == .primary ? .trailing : .leading)
                .overlay(alignment: position.alignment) {
                    if !hidden, width > 0 {
                        SidebarView()
                            .frame(width: width)
                            .clipped()
                            .transition(.move(edge: position.edge))
                    }
                }
                .clipped()
        }
    }

    private func contentView() -> some View {
        HSplit(
            left: {
                BrowserContentContainer {
                    if let activeTab = tabManager.activeTab {
                        BrowserTabSplitContainer(activeTab: activeTab)
                    } else {
                        HomeView()
                    }
                }
            },
            right: {
                BrowserAgentTerminalPanel()
            }
        )
        .hide(browserAgentTerminal.hiddenPanel)
        .fraction(browserAgentTerminal.contentFraction)
        .splitter {
            AgentPanelSplitter()
        }
        .constraints(minPFraction: 0.50, minSFraction: 0.15, priority: .primary)
        .styling(visibleThickness: 1)
        .toast(manager: toastManager)
    }
}

@MainActor
private struct AgentPanelSplitter: SplitDivider {
    var styling: SplitStyling
    @State private var isHovering = false
    @State private var isCursorPushed = false

    init() {
        self.styling = SplitStyling(color: .clear, inset: 0, visibleThickness: 1, invisibleThickness: 14)
    }

    init(styling: SplitStyling) {
        self.styling = styling
    }

    var body: some View {
        ZStack {
            // Invisible wider hit area for easy grabbing
            Color.clear
                .frame(width: 14)

            // Refined, subtle white divider line that brightens on hover
            Rectangle()
                .fill(isHovering ? Color.white.opacity(0.40) : Color.white.opacity(0.12))
                .frame(width: 1)
                .animation(.easeInOut(duration: 0.15), value: isHovering)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
            if hovering, !isCursorPushed {
                NSCursor.resizeLeftRight.push()
                isCursorPushed = true
            } else if !hovering, isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
        .onDisappear {
            if isCursorPushed {
                NSCursor.pop()
                isCursorPushed = false
            }
        }
    }
}

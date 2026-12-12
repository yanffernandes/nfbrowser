import SwiftUI

struct BrowserSplitView: View {
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var toolbarManager: ToolbarManager
    @EnvironmentObject var sidebarManager: SidebarManager
    @EnvironmentObject var toastManager: ToastManager
    @EnvironmentObject private var browserAgentTerminal: BrowserAgentTerminalManager

    private var targetSide: SplitSide {
        sidebarManager.sidebarPosition == .primary ? .primary : .secondary
    }

    private var splitFraction: FractionHolder {
        sidebarManager.sidebarPosition == .primary
            ? sidebarManager.currentFraction
            : sidebarManager.currentFraction.inverted()
    }

    private var minPF: CGFloat {
        sidebarManager.sidebarPosition == .primary ? 0.16 : 0.60
    }

    private var minSF: CGFloat {
        sidebarManager.sidebarPosition == .primary ? 0.60 : 0.16
    }

    private var prioritySide: SplitSide {
        sidebarManager.sidebarPosition == .primary ? .primary : .secondary
    }

    var body: some View {
        HSplit(left: { primaryPane() }, right: { secondaryPane() })
            .hide(sidebarManager.hiddenSidebar)
            .splitter { SidebarSplitter() }
            .fraction(splitFraction)
            .constraints(
                minPFraction: minPF,
                minSFraction: minSF,
                priority: prioritySide
            )
            .styling(visibleThickness: 1)
    }

    private func primaryPane() -> some View {
        paneContent(
            isSidebarPane: sidebarManager.sidebarPosition == .primary,
            isOtherPaneHidden: sidebarManager.hiddenSidebar.side == .secondary
        )
    }

    private func secondaryPane() -> some View {
        paneContent(
            isSidebarPane: sidebarManager.sidebarPosition == .secondary,
            isOtherPaneHidden: sidebarManager.hiddenSidebar.side == .primary
        )
    }

    @ViewBuilder
    private func paneContent(isSidebarPane: Bool, isOtherPaneHidden: Bool) -> some View {
        if isSidebarPane, !isOtherPaneHidden {
            SidebarView()
        } else {
            contentView()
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
private struct SidebarSplitter: SplitDivider {
    public var styling: SplitStyling
    @State private var isHovering = false

    init() {
        self.styling = SplitStyling(color: .clear, inset: 0, visibleThickness: 1, invisibleThickness: 12)
    }

    init(styling: SplitStyling) {
        self.styling = styling
    }

    var body: some View {
        ZStack {
            Color.clear
                .frame(width: 12)

            Rectangle()
                .fill(isHovering ? Color.white.opacity(0.35) : Color.clear)
                .frame(width: 1)
                .animation(.easeInOut(duration: 0.15), value: isHovering)
        }
        .contentShape(Rectangle())
        .onHover { hovering in
            isHovering = hovering
        }
        #if targetEnvironment(macCatalyst) || os(macOS)
        .cursor(NSCursor.resizeLeftRight)
        #endif
    }
}

@MainActor
private struct AgentPanelSplitter: SplitDivider {
    public var styling: SplitStyling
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
            if hovering && !isCursorPushed {
                NSCursor.resizeLeftRight.push()
                isCursorPushed = true
            } else if !hovering && isCursorPushed {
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

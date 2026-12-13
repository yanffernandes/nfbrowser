import AppKit
import Inject
import SwiftUI

struct BrowserView: View {
    @Environment(\.theme) var theme
    @Environment(\.window) private var window: NSWindow?
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var downloadManager: DownloadManager
    @EnvironmentObject private var historyManager: HistoryManager
    @EnvironmentObject private var privacyMode: PrivacyMode
    @EnvironmentObject private var sidebarManager: SidebarManager
    @EnvironmentObject private var toolbarManager: ToolbarManager
    @EnvironmentObject private var browserAgentTerminal: BrowserAgentTerminalManager

    @ObserveInjection var inject

    @State private var isMouseOverURLBar = false
    @State private var showFloatingURLBar = false
    @State private var isMouseOverSidebar = false
    @State private var showFloatingSidebar = false

    // MARK: - Sidebar mouse shield

    private static let removeShieldJS = "document.getElementById('ora-sb-shield')?.remove();"

    @State private var floatingCoverage: CGFloat = 0

    /// Injects/removes a transparent shield div in the web page to block
    /// hover effects and cursor changes behind the floating sidebar.
    private func injectSidebarMouseShield(visible: Bool) {
        guard let activeTab = tabManager.activeTab else { return }
        if visible {
            let side = sidebarManager.sidebarPosition == .primary ? "left" : "right"
            let widthVW = floatingCoverage * 100
            activeTab.evaluateJavaScript(
                """
                var e = document.getElementById('ora-sb-shield');
                if (e) e.remove();
                var d = document.createElement('div');
                d.id = 'ora-sb-shield';
                d.style.position = 'fixed';
                d.style.top = '0';
                d.style.\(side) = '0';
                d.style.width = '\(widthVW)vw';
                d.style.height = '100vh';
                d.style.zIndex = '2147483647';
                d.style.pointerEvents = 'auto';
                d.style.cursor = 'default';
                document.documentElement.appendChild(d);
                """
            )
        } else {
            activeTab.evaluateJavaScript(Self.removeShieldJS)
        }
    }

    var body: some View {
        ZStack(alignment: .top) {
            BrowserSplitView()
                .ignoresSafeArea(.all)
                .background(theme.subtleWindowBackgroundColor)
                .background(
                    BlurEffectView(material: .underWindowBackground, blendingMode: .behindWindow)
                        .ignoresSafeArea(.all)
                )
                .overlay {
                    if appState.showLauncher, tabManager.activeTab != nil {
                        LauncherView()
                    }
                    if appState.isFloatingTabSwitchVisible {
                        FloatingTabSwitcher()
                    }
                    if let peekTab = tabManager.peekTab {
                        PeekOverlayView(tab: peekTab)
                    }
                    if appState.showHistory {
                        HistoryOverlayView()
                    }
                }

            if sidebarManager.isSidebarHidden {
                FloatingSidebarOverlay(
                    showFloatingSidebar: $showFloatingSidebar,
                    isMouseOverSidebar: $isMouseOverSidebar,
                    isDownloadsOpen: downloadManager.isShowingDownloadsHistory,
                    onCoverageChange: { floatingCoverage = $0 }
                )
            }

            if toolbarManager.isToolbarHidden {
                GeometryReader { geometry in
                    let style = SidebarStyle(width: sidebarManager.width(in: geometry.size.width))
                    if sidebarManager.sidebarPosition == .secondary || style == .icons {
                        FloatingURLBar(
                            showFloatingURLBar: $showFloatingURLBar,
                            isMouseOverURLBar: $isMouseOverURLBar
                        )
                    }
                }
            }
        }
        .edgesIgnoringSafeArea(.all)
        .enableInjection()
        .animation(.easeOut(duration: 0.1), value: showFloatingSidebar)
        .onChange(of: floatingCoverage) {
            injectSidebarMouseShield(visible: floatingCoverage > 0)
        }
        .onChange(of: sidebarManager.sidebarPosition) {
            if floatingCoverage > 0 {
                injectSidebarMouseShield(visible: true)
            }
        }
        .onChange(of: sidebarManager.isSidebarHidden) {
            showFloatingSidebar = false
            isMouseOverSidebar = false
            floatingCoverage = 0
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSidebar)) { _ in
            sidebarManager.toggleSidebar()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleSidebarPosition)) { _ in
            sidebarManager.toggleSidebarPosition()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleHistory)) { notification in
            guard let targetWindow = notification.object as? NSWindow,
                  targetWindow === window else { return }
            appState.showHistory.toggle()
        }
        .onReceive(NotificationCenter.default.publisher(for: .toggleAgentTerminal)) { notification in
            guard let targetWindow = notification.object as? NSWindow,
                  targetWindow === window else { return }
            browserAgentTerminal.togglePanel()
        }
        .onChange(of: downloadManager.isShowingDownloadsHistory) { _, isOpen in
            if sidebarManager.isSidebarHidden {
                if isOpen {
                    showFloatingSidebar = true
                } else if !isMouseOverSidebar {
                    showFloatingSidebar = false
                }
            }
        }
        .onChange(of: tabManager.activeTab) { oldTab, newTab in
            if floatingCoverage > 0 {
                oldTab?.evaluateJavaScript(Self.removeShieldJS)
                injectSidebarMouseShield(visible: true)
            }
            if let tab = newTab, !tab.isWebViewReady {
                tab.restoreTransientState(
                    historyManager: historyManager,
                    downloadManager: downloadManager,
                    tabManager: tabManager,
                    isPrivate: privacyMode.isPrivate
                )
            }
        }
        .onAppear {
            browserAgentTerminal.attach(tabManager: tabManager)
            #if DEBUG
                DebugAutomation.run(tabManager: tabManager, agentTerminal: browserAgentTerminal)
            #endif
            if let tab = tabManager.activeTab, !tab.isWebViewReady {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    tab.restoreTransientState(
                        historyManager: historyManager,
                        downloadManager: downloadManager,
                        tabManager: tabManager,
                        isPrivate: privacyMode.isPrivate
                    )
                }
            }
        }
        .onDisappear {
            browserAgentTerminal.stopCurrentSession()
        }
    }
}

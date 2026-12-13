//
//  SidebarHeader.swift
//  ora
//

import SwiftUI

struct SidebarHeader: View {
    @Environment(\.sidebarStyle) private var style
    @Environment(\.theme) private var theme
    @Environment(\.window) private var window: NSWindow?
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var sidebarManager: SidebarManager
    @EnvironmentObject var toolbarManager: ToolbarManager

    private var sidebarIcon: String {
        sidebarManager.sidebarPosition == .secondary ? "sidebar.right" : "sidebar.left"
    }

    var body: some View {
        HStack(spacing: 0) {
            if sidebarManager.sidebarPosition != .secondary, !appState.isFullscreen {
                WindowControls(isFullscreen: appState.isFullscreen)
                    .frame(height: 30)
            }

            if toolbarManager.isToolbarHidden, style == .narrow {
                Spacer(minLength: 0)
                Menu {
                    Button("Hide Sidebar") { sidebarManager.toggleSidebar() }
                    Divider()
                    Button("Back") { tabManager.activeTab?.goBack() }
                        .disabled(tabManager.activeTab?.canGoBack != true)
                    Button("Forward") { tabManager.activeTab?.goForward() }
                        .disabled(tabManager.activeTab?.canGoForward != true)
                    Button("Reload") { tabManager.activeTab?.reload() }
                        .disabled(tabManager.activeTab == nil)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Navigation")
            } else if toolbarManager.isToolbarHidden {
                HStack(spacing: 0) {
                    if sidebarManager.sidebarPosition == .primary {
                        URLBarButton(
                            systemName: sidebarIcon,
                            isEnabled: true,
                            foregroundColor: theme.foreground.opacity(0.7),
                            action: { sidebarManager.toggleSidebar() }
                        )
                        .oraShortcutHelp("Toggle Sidebar", for: KeyboardShortcuts.App.toggleSidebar)
                        Spacer()
                    }

                    URLBarButton(
                        systemName: "chevron.left",
                        isEnabled: tabManager.activeTab?.canGoBack ?? false,
                        foregroundColor: theme.foreground.opacity(0.7),
                        action: {
                            if let activeTab = tabManager.activeTab {
                                activeTab.goBack()
                            }
                        }
                    )
                    .oraShortcutHelp("Go Back", for: KeyboardShortcuts.Navigation.back)

                    URLBarButton(
                        systemName: "chevron.right",
                        isEnabled: tabManager.activeTab?.canGoForward ?? false,
                        foregroundColor: theme.foreground.opacity(0.7),
                        action: {
                            if let activeTab = tabManager.activeTab {
                                activeTab.goForward()
                            }
                        }
                    )
                    .oraShortcutHelp("Go Forward", for: KeyboardShortcuts.Navigation.forward)

                    URLBarButton(
                        systemName: "arrow.clockwise",
                        isEnabled: tabManager.activeTab != nil,
                        foregroundColor: theme.foreground.opacity(0.7),
                        action: {
                            if let activeTab = tabManager.activeTab {
                                activeTab.reload()
                            }
                        }
                    )
                    .oraShortcutHelp("Reload This Page", for: KeyboardShortcuts.Navigation.reload)

                    if sidebarManager.sidebarPosition == .secondary {
                        Spacer()
                        URLBarButton(
                            systemName: sidebarIcon,
                            isEnabled: true,
                            foregroundColor: theme.foreground.opacity(0.7),
                            action: { sidebarManager.toggleSidebar() }
                        )
                        .oraShortcutHelp("Toggle Sidebar", for: KeyboardShortcuts.App.toggleSidebar)
                    }
                }
            }
        }
        .padding(.horizontal, style == .narrow ? 8 : 18)
        .frame(height: 38)
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            window?.toggleMaximized()
        }
    }
}

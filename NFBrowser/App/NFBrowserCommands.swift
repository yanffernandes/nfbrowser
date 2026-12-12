import SwiftUI

struct NFBrowserCommands: Commands {
    typealias OraCommands = NFBrowserCommands
    @AppStorage("AppAppearance") private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage("ui.sidebar.hidden") private var isSidebarHidden: Bool = false
    @AppStorage("ui.sidebar.position") private var sidebarPosition: SidebarPosition = .primary
    @AppStorage("ui.toolbar.hidden") private var isToolbarHidden: Bool = false
    @AppStorage("ui.toolbar.showfullurl") private var showFullURL: Bool = false
    @Environment(\.openWindow) private var openWindow
    @FocusedValue(\.hostsUpdateCard) private var hostsUpdateCard
    @FocusedObject private var focusedTabs: TabManager?

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Window") { openWindow(id: "normal") }
                .keyboardShortcut(KeyboardShortcuts.Window.new.keyboardShortcut)

            Button("New Private Window") { openWindow(id: "private") }
                .keyboardShortcut(KeyboardShortcuts.Window.newPrivate.keyboardShortcut)

            Button("New Tab") {
                NotificationCenter.default.post(name: .showLauncher, object: NSApp.keyWindow)
            }.keyboardShortcut(KeyboardShortcuts.Tabs.new.keyboardShortcut)

            Divider()

            ImportDataButton()

            Button("Welcome…") {
                WelcomeGate.shared.present()
            }

            Divider()

            Button("Close Tab") {
                NotificationCenter.default.post(name: .closeActiveTab, object: NSApp.keyWindow)
            }.keyboardShortcut(KeyboardShortcuts.Tabs.close.keyboardShortcut)

            Button("Close Window") {
                if let keyWindow = NSApp.keyWindow, ["Settings", "Passwords"].contains(keyWindow.title) {
                    keyWindow.performClose(nil)
                }
            }
            .keyboardShortcut("w", modifiers: .command)
            .disabled({
                guard let keyWindow = NSApp.keyWindow else { return true }
                return !["Settings", "Passwords"].contains(keyWindow.title)
            }())
        }

        CommandGroup(after: .undoRedo) {
            Divider()

            Button("Find in Page") {
                NotificationCenter.default.post(name: .findInPage, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Edit.find.keyboardShortcut)

            Divider()

            Button("Copy URL") {
                NotificationCenter.default.post(name: .copyAddressURL, object: nil)
            }
            .keyboardShortcut(KeyboardShortcuts.Address.copyURL.keyboardShortcut)
        }

        CommandGroup(replacing: .sidebar) {
            // APPEARANCE
            Picker("Appearance", selection: Binding(
                get: { AppAppearance(rawValue: appearanceRaw) ?? .system },
                set: { newValue in
                    appearanceRaw = newValue.rawValue
                    NotificationCenter.default.post(
                        name: .setAppearance,
                        object: NSApp.keyWindow,
                        userInfo: ["appearance": newValue.rawValue]
                    )
                }
            )) {
                ForEach(AppAppearance.allCases) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }

            Divider()

            // VISIBILITY
            Button(isSidebarHidden ? "Show Sidebar" : "Hide Sidebar") {
                NotificationCenter.default.post(name: .toggleSidebar, object: nil)
            }
            .keyboardShortcut(KeyboardShortcuts.App.toggleSidebar.keyboardShortcut)

            Button(isToolbarHidden ? "Show Toolbar" : "Hide Toolbar") {
                NotificationCenter.default.post(name: .toggleToolbar, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.App.toggleToolbar.keyboardShortcut)

            Divider()

            // LAYOUT
            Button(sidebarPosition == .primary ? "Right Side Tabs" : "Left Side Tabs") {
                NotificationCenter.default.post(name: .toggleSidebarPosition, object: nil)
            }

            Button(showFullURL ? "Hide Full URL" : "Show Full URL") {
                NotificationCenter.default.post(name: .toggleFullURL, object: NSApp.keyWindow)
            }
            Divider()
        }

        CommandMenu("Navigation") {
            Button("Reload Page") {
                NotificationCenter.default.post(name: .reloadPage, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Navigation.reload.keyboardShortcut)

            Button("Clear Cache & Reload") {
                NotificationCenter.default.post(name: .clearCacheAndReload, object: NSApp.keyWindow)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("Clear Cookies & Reload") {
                NotificationCenter.default.post(name: .clearCookiesAndReload, object: NSApp.keyWindow)
            }
            .keyboardShortcut("r", modifiers: [.command, .option, .shift])

            Divider()

            Button("Back") {
                NotificationCenter.default.post(name: .goBack, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Navigation.back.keyboardShortcut)

            Button("Forward") {
                NotificationCenter.default.post(name: .goForward, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Navigation.forward.keyboardShortcut)
        }

        CommandMenu("History") {
            Button("Show Full History") {
                NotificationCenter.default.post(name: .toggleHistory, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.History.show.keyboardShortcut)

            Menu("Recently Closed") {
                if let focusedTabs {
                    ForEach(focusedTabs.recentlyClosedTabs.reversed()) { item in
                        Button(item.menuTitle) { focusedTabs.restoreClosedTab(id: item.id) }
                    }
                    Divider()
                    Button("Clear List") { focusedTabs.clearRecentlyClosedTabs() }
                }
            }
            .disabled(focusedTabs?.recentlyClosedTabs.isEmpty != false)

            Divider()

            Button("Clear Browsing History...") {
                NotificationCenter.default.post(name: .toggleHistory, object: NSApp.keyWindow)
            }
        }

        CommandMenu("Agent") {
            Button("Toggle Agent Terminal") {
                NotificationCenter.default.post(
                    name: .toggleAgentTerminal,
                    object: NSApp.keyWindow
                )
            }
            .keyboardShortcut("j", modifiers: [.command, .option])
        }

        CommandMenu("Tabs") {
            Button("Toggle Split View") {
                NotificationCenter.default.post(name: .toggleSplitView, object: NSApp.keyWindow)
            }
            .keyboardShortcut("s", modifiers: [.command, .option])

            Button("Reopen Closed Tab") {
                focusedTabs?.restoreLastTab()
            }
            .keyboardShortcut(KeyboardShortcuts.Tabs.restore.keyboardShortcut)
            .disabled(focusedTabs?.recentlyClosedTabs.isEmpty != false)

            Divider()

            Button("Pin Tab") {
                NotificationCenter.default.post(name: .togglePinTab, object: NSApp.keyWindow)
            }.keyboardShortcut(KeyboardShortcuts.Tabs.pin.keyboardShortcut)

            Button("Rename Tab...") {
                NotificationCenter.default.post(name: .renameActiveTab, object: NSApp.keyWindow)
            }.keyboardShortcut(KeyboardShortcuts.Tabs.rename.keyboardShortcut)

            Divider()

            Button("Next Tab") {
                NotificationCenter.default.post(name: .nextTab, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Tabs.next.keyboardShortcut)

            Button("Previous Tab") {
                NotificationCenter.default.post(name: .previousTab, object: NSApp.keyWindow)
            }
            .keyboardShortcut(KeyboardShortcuts.Tabs.previous.keyboardShortcut)

            Divider()

            // Quick Tab Selection (1–9)
            ForEach(1 ... 9, id: \.self) { index in
                Button("Tab \(index)") {
                    NotificationCenter.default.post(
                        name: .selectTabAtIndex,
                        object: NSApp.keyWindow,
                        userInfo: ["index": index]
                    )
                }
                .keyboardShortcut(KeyboardShortcuts.Tabs.keyboardShortcut(for: index))
            }
        }

        CommandMenu("Develop") {
            Button("Toggle Responsive Viewport") {
                NotificationCenter.default.post(name: .toggleResponsiveViewport, object: NSApp.keyWindow)
            }
            .keyboardShortcut("m", modifiers: [.command, .shift])

            Button("Toggle Multi-Device Grid") {
                NotificationCenter.default.post(name: .toggleMultiDeviceGrid, object: NSApp.keyWindow)
            }
            .keyboardShortcut("q", modifiers: [.command, .shift])

            Button("Toggle Cross-Engine Compare") {
                NotificationCenter.default.post(name: .toggleCrossEngine, object: NSApp.keyWindow)
            }
            .keyboardShortcut("e", modifiers: [.command, .option])

            Button("Capture QA Screenshot") {
                NotificationCenter.default.post(name: .captureQAScreenshot, object: NSApp.keyWindow)
            }
            .keyboardShortcut("s", modifiers: [.command, .shift])

            Divider()

            Button("Clear Cache & Reload") {
                NotificationCenter.default.post(name: .clearCacheAndReload, object: NSApp.keyWindow)
            }
            .keyboardShortcut("r", modifiers: [.command, .shift])

            Button("Clear Cookies & Reload") {
                NotificationCenter.default.post(name: .clearCookiesAndReload, object: NSApp.keyWindow)
            }
            .keyboardShortcut("r", modifiers: [.command, .option, .shift])
        }

        CommandMenu("Passwords") {
            Button("Manage Passwords") {
                openPasswordsWindow()
            }
        }

        applicationCommands
    }

    /// Keep each builder within the ten-command limit in the macOS 26 SDK.
    @CommandsBuilder
    private var applicationCommands: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About NF Browser") { showAboutWindow() }
            Button("Check for Updates…") {
                if hostsUpdateCard != true {
                    openWindow(id: "settings")
                }
                UpdateService.shared.checkForUpdates()
            }
        }

        CommandGroup(replacing: .appSettings) {
            Button("Settings...") {
                openWindow(id: "settings")
            }
            .keyboardShortcut(",", modifiers: .command)
        }
    }

    // MARK: - Utility Helpers

    private func showAboutWindow() {
        let alert = NSAlert()
        alert.messageText = "NF Browser"
        alert.informativeText = """
        Version \(getAppVersion())

        A macOS browser by NFLab.

        You can modify and redistribute NF Browser under the GNU GPLv3. It comes without warranty.
        """
        alert.alertStyle = .informational
        alert.addButton(withTitle: "OK")
        guard let credits = Bundle.main.url(
            forResource: "THIRD_PARTY_NOTICES",
            withExtension: "md",
            subdirectory: "Licenses"
        ) else {
            alert.runModal()
            return
        }
        alert.addButton(withTitle: "Show Licenses in Finder")
        if alert.runModal() == .alertSecondButtonReturn {
            NSWorkspace.shared.activateFileViewerSelecting([credits])
        }
    }

    private func getAppVersion() -> String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "Unknown"
        return "\(version) (\(build))"
    }
}

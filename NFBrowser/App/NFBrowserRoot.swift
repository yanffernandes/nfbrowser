import Foundation
import Inject
import SwiftData
import SwiftUI

final class PrivacyMode: ObservableObject {
    @Published var isPrivate: Bool

    init(isPrivate: Bool) {
        self.isPrivate = isPrivate
    }
}

struct NFBrowserRoot: View {
    @StateObject private var profile: BrowserProfile
    @State private var window: NSWindow?
    private let isPrivate: Bool

    init(isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        _profile = StateObject(wrappedValue: BrowserProfile {
            try ModelConfiguration.createNFBrowserContainer(isPrivate: isPrivate)
        })
    }

    var body: some View {
        if let container = profile.container {
            BrowserSessionView(container: container, isPrivate: isPrivate)
        } else {
            ContentUnavailableView {
                Label("Couldn’t open this browser profile", systemImage: "externaldrive.badge.exclamationmark")
            } description: {
                Text("Check available disk space and access to Application Support, then try again. " +
                    "You can also quit and reopen NFBrowser.")
            } actions: {
                Button("Try Again") { profile.open() }
                Button("Quit NFBrowser") { NSApp.terminate(nil) }
            }
            .background(WindowReader(window: $window))
            .onReceive(NotificationCenter.default.publisher(for: .quitRequested)) { note in
                if let window, note.object as? NSWindow === window {
                    NSApp.reply(toApplicationShouldTerminate: true)
                }
            }
        }
    }
}

/// A failed open can be transient. Never remove a store or open a blank profile as a side effect.
@MainActor
final class BrowserProfile: ObservableObject {
    @Published private(set) var container: ModelContainer?
    private let load: () throws -> ModelContainer

    init(load: @escaping () throws -> ModelContainer) {
        self.load = load
        open()
    }

    func open() {
        guard container == nil else { return }
        container = try? load()
    }
}

private struct BrowserSessionView: View {
    @StateObject private var appState = AppState()
    @StateObject private var keyModifierListener = KeyModifierListener()
    @StateObject private var updateService = UpdateService()
    @StateObject private var mediaController: MediaController
    @StateObject private var tabManager: TabManager
    @StateObject private var historyManager: HistoryManager
    @StateObject private var downloadManager: DownloadManager
    @StateObject private var privacyMode: PrivacyMode
    @StateObject private var sidebarManager = SidebarManager()
    @StateObject private var toolbarManager = ToolbarManager()
    @StateObject private var browserAgentTerminal = BrowserAgentTerminalManager()
    @StateObject private var dialogManager = DialogManager()
    private let toastManager = ToastManager.shared

    @ObserveInjection var inject
    @ObservedObject private var welcomeGate = WelcomeGate.shared

    let tabContext: ModelContext
    let historyContext: ModelContext
    let downloadContext: ModelContext
    @State private var window: NSWindow?

    init(container: ModelContainer, isPrivate: Bool) {
        _privacyMode = StateObject(wrappedValue: PrivacyMode(isPrivate: isPrivate))

        let modelContext = ModelContext(container)
        self.tabContext = modelContext
        self.downloadContext = modelContext
        self.historyContext = modelContext
        let historyManagerObj = StateObject(
            wrappedValue: HistoryManager(
                modelContainer: container,
                modelContext: modelContext
            )
        )
        _historyManager = historyManagerObj

        let media = MediaController()
        _mediaController = StateObject(wrappedValue: media)

        _tabManager = StateObject(
            wrappedValue: TabManager(
                modelContainer: container,
                modelContext: modelContext,
                mediaController: media
            )
        )

        _downloadManager = StateObject(
            wrappedValue: DownloadManager(
                modelContainer: container,
                modelContext: modelContext
            )
        )
    }

    var body: some View {
        BrowserView()
            .background(WindowReader(window: $window))
            .background(
                WindowAccessor(
                    isFullscreen: Binding(
                        get: { appState.isFullscreen },
                        set: { newValue in appState.isFullscreen = newValue }
                    )
                )
            )
            .environment(\.window, window)
            .environmentObject(appState)
            .environmentObject(tabManager)
            .environmentObject(historyManager)
            .environmentObject(mediaController)
            .environmentObject(keyModifierListener)
            .environmentObject(CustomKeyboardShortcutManager.shared)
            .environmentObject(AppearanceManager.shared)
            .environmentObject(downloadManager)
            .environmentObject(updateService)
            .environmentObject(privacyMode)
            .environmentObject(sidebarManager)
            .environmentObject(toolbarManager)
            .environmentObject(browserAgentTerminal)
            .environmentObject(dialogManager)
            .environmentObject(toastManager)
            .environmentObject(ExtensionManager.shared)
            .dialogs(manager: dialogManager)
            .modelContext(tabContext)
            .modelContext(historyContext)
            .modelContext(downloadContext)
            .overlay {
                if !privacyMode.isPrivate, welcomeGate.isPresented {
                    WelcomeView(
                        gate: welcomeGate,
                        tabManager: tabManager,
                        historyManager: historyManager,
                        window: window
                    )
                }
            }
            .overlay {
                ZStack {
                    ArcImportController(
                        tabManager: tabManager,
                        historyManager: historyManager,
                        downloadManager: downloadManager,
                        window: window
                    )
                    BrowserImportHost(
                        tabManager: tabManager,
                        historyManager: historyManager,
                        window: window
                    )
                }
                .accessibilityHidden(true)
            }
            .withTheme()
            .enableInjection()
            .onDisappear {
                // A private window's Chromium profiles live in memory; release them with it.
                guard privacyMode.isPrivate else { return }
                let containerIDs = (try? tabContext.fetch(FetchDescriptor<TabContainer>()))?.map(\.id) ?? []
                for containerID in containerIDs {
                    NFChromiumRuntime.shared.discardEphemeralProfile(containerID.uuidString)
                }
            }
            .onAppear {
                downloadManager.toastManager = toastManager
                tabManager.historyManager = historyManager
                tabManager.downloadManager = downloadManager
                tabManager.dialogManager = dialogManager
                ExtensionManager.shared.loadInstalledExtensions()
                Task {
                    let containerIDs = await MainActor.run {
                        (try? tabContext.fetch(FetchDescriptor<TabContainer>()))?.map(\.id) ?? []
                    }
                    await AdBlockService.shared.start(containerIDs: containerIDs)
                }

                // Dialog and Peek keyboard shortcuts (highest priority — checked first)
                keyModifierListener.registerKeyDownHandler { event in
                    // Escape: dismiss peek or top dialog
                    if event.keyCode == 53 {
                        if appState.showHistory {
                            DispatchQueue.main.async { appState.showHistory = false }
                            return true
                        }
                        if tabManager.peekTab != nil {
                            DispatchQueue.main.async { tabManager.closePeek() }
                            return true
                        }
                        if !dialogManager.dialogs.isEmpty {
                            DispatchQueue.main.async { dialogManager.dismissTop() }
                            return true
                        }
                    }
                    // Return: confirm top dialog (only if it carries a confirm action)
                    if event.keyCode == 36, let onConfirm = dialogManager.dialogs.last?.onConfirm {
                        DispatchQueue.main.async {
                            onConfirm()
                            dialogManager.dismissTop()
                        }
                        return true
                    }
                    return false
                }

                keyModifierListener.registerKeyDownHandler { event in
                    guard !appState.isFloatingTabSwitchVisible else { return false }

                    if event.keyCode == 48 {
                        if event.modifierFlags.contains(.control) {
                            DispatchQueue.main.async {
                                appState.isFloatingTabSwitchVisible = true
                            }
                            return true
                        }
                    }
                    return false
                }

                // Cmd+Q quit confirmation
                NotificationCenter.default.addObserver(forName: .quitRequested, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    guard window != nil else {
                        NSApp.reply(toApplicationShouldTerminate: true)
                        return
                    }
                    dialogManager.confirm(
                        title: "Quit NF Browser?",
                        message: "Are you sure you want to quit?",
                        iconImage: Image("NFLabColorLogo"),
                        confirmLabel: "Quit",
                        variant: .destructive,
                        onConfirm: { NSApp.reply(toApplicationShouldTerminate: true) },
                        onCancel: { NSApp.reply(toApplicationShouldTerminate: false) }
                    )
                }

                if SettingsStore.shared.autoUpdateEnabled {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                        updateService.checkForUpdatesInBackground()
                    }
                }
                NotificationCenter.default.addObserver(forName: .showLauncher, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        if tabManager.activeTab != nil {
                            appState.showLauncher.toggle()
                        }
                    }
                }
                NotificationCenter.default.addObserver(forName: .closeActiveTab, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        tabManager.closeActiveTab()
                    }
                }
                NotificationCenter.default.addObserver(forName: .restoreLastTab, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        if let source = note.object as? NSWindow {
                            guard source === window ?? NSApp.keyWindow else { return }
                        }
                        tabManager.restoreLastTab()
                    }
                }
                NotificationCenter.default.addObserver(forName: .toggleSplitView, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        if let source = note.object as? NSWindow {
                            guard source === window ?? NSApp.keyWindow else { return }
                        }
                        withAnimation(InterfaceMotion.standard) {
                            tabManager.toggleSplitWithNextTab()
                        }
                    }
                }
                NotificationCenter.default
                    .addObserver(forName: .toggleResponsiveViewport, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            if let source = note.object as? NSWindow {
                                guard source === window ?? NSApp.keyWindow else { return }
                            }
                            guard let tab = tabManager.activeTab else { return }
                            withAnimation(InterfaceMotion.standard) {
                                if tab.qaState.activePreset == .default {
                                    tab.qaState.selectPreset(.mobileM)
                                } else {
                                    tab.qaState.selectPreset(.default)
                                }
                            }
                        }
                    }
                NotificationCenter.default
                    .addObserver(forName: .toggleMultiDeviceGrid, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            if let source = note.object as? NSWindow {
                                guard source === window ?? NSApp.keyWindow else { return }
                            }
                            guard let tab = tabManager.activeTab else { return }
                            withAnimation(InterfaceMotion.standard) {
                                tab.qaState.toggleMultiDevice()
                            }
                        }
                    }
                NotificationCenter.default.addObserver(forName: .toggleCrossEngine, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        if let source = note.object as? NSWindow {
                            guard source === window ?? NSApp.keyWindow else { return }
                        }
                        guard let tab = tabManager.activeTab else { return }
                        withAnimation(InterfaceMotion.standard) {
                            tab.qaState.toggleCrossEngine()
                        }
                    }
                }
                NotificationCenter.default
                    .addObserver(forName: .captureQAScreenshot, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            if let source = note.object as? NSWindow {
                                guard source === window ?? NSApp.keyWindow else { return }
                            }
                            guard let page = tabManager.activeTab?.browserPage else { return }
                            do {
                                let savedURL = try await FullPageScreenshotService.shared.captureScreenshot(
                                    from: page,
                                    copyToClipboard: true
                                )
                                if savedURL != nil {
                                    toastManager.show("Screenshot saved & copied", icon: .system("camera"))
                                }
                            } catch {
                                toastManager.show(
                                    "Failed to capture screenshot",
                                    icon: .system("exclamationmark.triangle")
                                )
                            }
                        }
                    }
                keyModifierListener.registerKeyDownHandler { event in
                    // Esc exits QA mode if active
                    if event.keyCode == 53 {
                        if let responder = NSApp.keyWindow?.firstResponder,
                           responder is NSTextView || responder is NSTextField
                        {
                            return false
                        }
                        if let tab = tabManager.activeTab, tab.qaState.isViewportActive {
                            withAnimation(InterfaceMotion.standard) {
                                tab.qaState.resetToDefault()
                            }
                            return true
                        }
                    }

                    let chars = event.charactersIgnoringModifiers?.lowercased()
                    guard chars == "z" else { return false }

                    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                    let isCommandZ = flags == [.command]
                    let isControlZ = flags == [.control]

                    if isCommandZ || isControlZ {
                        if let responder = NSApp.keyWindow?.firstResponder,
                           responder is NSTextView || responder is NSTextField
                        {
                            return false
                        }
                        tabManager.restoreLastTab()
                        return true
                    }
                    return false
                }
                NotificationCenter.default.addObserver(forName: .findInPage, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        if let activeTab = tabManager.activeTab {
                            appState.showFinderIn = activeTab.id
                        }
                    }
                }
                NotificationCenter.default.addObserver(forName: .toggleFullURL, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    toolbarManager.showFullURL.toggle()
                }
                NotificationCenter.default.addObserver(forName: .toggleToolbar, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    withAnimation(InterfaceMotion.standard) {
                        toolbarManager.isToolbarHidden.toggle()
                    }
                }
                NotificationCenter.default.addObserver(forName: .reloadPage, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        tabManager.activeTab?.reload()
                    }
                }
                NotificationCenter.default.addObserver(forName: .goBack, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        tabManager.activeTab?.goBack()
                    }
                }
                NotificationCenter.default.addObserver(forName: .goForward, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        tabManager.activeTab?.goForward()
                    }
                }
                NotificationCenter.default.addObserver(forName: .togglePinTab, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        if let tab = tabManager.activeTab {
                            tabManager.togglePinTab(tab)
                        }
                    }
                }
                NotificationCenter.default.addObserver(forName: .renameActiveTab, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        tabManager.activeTab?.promptRename()
                    }
                }
                NotificationCenter.default.addObserver(forName: .nextTab, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    appState.isFloatingTabSwitchVisible = true
                }
                NotificationCenter.default.addObserver(forName: .previousTab, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    appState.isFloatingTabSwitchVisible = true
                }
                NotificationCenter.default.addObserver(forName: .setAppearance, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    if let raw = note.userInfo?["appearance"] as? String,
                       let mode = AppAppearance(rawValue: raw)
                    {
                        AppearanceManager.shared.appearance = mode
                    }
                }
                NotificationCenter.default.addObserver(forName: .checkForUpdates, object: nil, queue: .main) { note in
                    guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                    updateService.checkForUpdates()
                }
                NotificationCenter.default.addObserver(forName: .selectTabAtIndex, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                        if let index = note.userInfo?["index"] as? Int {
                            tabManager.selectTabAtIndex(index)
                        }
                    }
                }
                NotificationCenter.default.addObserver(forName: .openURL, object: nil, queue: .main) { note in
                    Task { @MainActor in
                        let targetWindow = window ?? NSApp.keyWindow
                        if let sender = note.object as? NSWindow {
                            guard sender === targetWindow else { return }
                        } else {
                            guard NSApp.keyWindow === targetWindow else { return }
                        }
                        guard let url = note.userInfo?["url"] as? URL else { return }
                        tabManager.openTab(
                            url: url,
                            historyManager: historyManager,
                            downloadManager: downloadManager,
                            focusAfterOpening: true,
                            isPrivate: privacyMode.isPrivate
                        )
                    }
                }

                NotificationCenter.default
                    .addObserver(forName: .spacePrivacySettingsChanged, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            guard let containerId = note.userInfo?["containerId"] as? UUID else { return }
                            tabManager.refreshPrivacySettings(for: containerId)
                        }
                    }

                // Clear cache and reload
                NotificationCenter.default
                    .addObserver(forName: .clearCacheAndReload, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }
                            if let activeTab = tabManager.activeTab {
                                let host = activeTab.url.host ?? ""
                                let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                                PrivacyService
                                    .clearCacheForHost(
                                        for: domain,
                                        container: activeTab.container
                                    ) { [weak toastManager] in
                                        DispatchQueue.main.async {
                                            activeTab.reload()
                                            toastManager?.show("Cache cleared for \(domain)", icon: .system("trash"))
                                        }
                                    }
                            }
                        }
                    }

                // Clear cookies and reload
                NotificationCenter.default
                    .addObserver(forName: .clearCookiesAndReload, object: nil, queue: .main) { note in
                        Task { @MainActor in
                            guard note.object as? NSWindow === window ?? NSApp.keyWindow else { return }

                            if let activeTab = tabManager.activeTab {
                                let host = activeTab.url.host ?? ""
                                let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                                PrivacyService
                                    .clearCookiesForHost(
                                        for: host,
                                        container: activeTab.container
                                    ) { [weak toastManager] in
                                        DispatchQueue.main.async {
                                            activeTab.reload()
                                            toastManager?.show("Cookies cleared for \(domain)", icon: .system("trash"))
                                        }
                                    }
                            }
                        }
                    }
            }
    }
}

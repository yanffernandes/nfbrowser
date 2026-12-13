import SwiftData
import SwiftUI
@preconcurrency import WebKit

// MARK: - Tab Manager

struct ClosedTabSnapshot: Identifiable {
    let id: UUID
    let containerID: UUID
    let folderID: UUID?
    let menuTitle: String
    let url: URL
    let savedURL: URL?
    let title: String
    let customTitle: String?
    let favicon: URL?
    let faviconLocalFile: URL?
    let createdAt: Date
    let lastAccessedAt: Date?
    let type: TabType
    let order: Int
    let backgroundColorHex: String
    let isPrivate: Bool

    init(tab: Tab) {
        id = tab.id
        containerID = tab.container.id
        folderID = tab.folder?.id
        let displayTitle = tab.displayTitle.split(whereSeparator: \.isNewline).joined(separator: " ")
        let shortTitle = displayTitle.count > 65 ? String(displayTitle.prefix(64)) + "…" : displayTitle
        menuTitle = "\(shortTitle)  ·  \(tab.container.name)"
        url = tab.url
        savedURL = tab.savedURL
        title = tab.title
        customTitle = tab.customTitle
        favicon = tab.favicon
        faviconLocalFile = tab.faviconLocalFile
        createdAt = tab.createdAt
        lastAccessedAt = tab.lastAccessedAt
        type = tab.type
        order = tab.order
        backgroundColorHex = tab.backgroundColorHex
        isPrivate = tab.isPrivate
    }
}

@MainActor
class TabManager: ObservableObject {
    private static let windows = NSHashTable<TabManager>.weakObjects()
    @Published private(set) var deletingSpaceIDs: Set<UUID> = []
    @Published var activeContainer: TabContainer?
    @Published var activeTab: Tab?
    @Published var peekTab: Tab?
    @Published var splitTab: Tab?
    weak var historyManager: HistoryManager?
    weak var downloadManager: DownloadManager?
    weak var dialogManager: DialogManager?
    let modelContainer: ModelContainer
    let modelContext: ModelContext
    let mediaController: MediaController
    let isPrivateWindow: Bool

    func promptRename(for tab: Tab) {
        dialogManager?.show { [weak self] id in
            RenameTabModal(
                tab: tab,
                dismiss: {
                    self?.dialogManager?.dismiss(id: id)
                }
            )
        }
    }

    var recentTabs: [Tab] {
        guard let container = activeContainer else { return [] }
        return Array(container.tabs
            .sorted { ($0.lastAccessedAt ?? Date.distantPast) > ($1.lastAccessedAt ?? Date.distantPast) }
            .prefix(SettingsStore.shared.maxRecentTabs)
        )
    }

    /// Note: Could be made injectable via init parameter if preferred
    let tabSearchingService: TabSearchingProviding
    private var checkedSearchSpaces = Set<UUID>()

    private static var cleanupTimer: Timer?
    private var prewarmTask: Task<Void, Never>?
    @Published private(set) var recentlyClosedTabs: [ClosedTabSnapshot] = []
    private let maxRecentlyClosedTabs = 10
    private var accessStampItem: DispatchWorkItem?
    private var accessStampTabID: UUID?

    init(
        modelContainer: ModelContainer,
        modelContext: ModelContext,
        mediaController: MediaController,
        isPrivateWindow: Bool = false,
        tabSearchingService: TabSearchingProviding = TabSearchingService()
    ) {
        self.modelContainer = modelContainer
        self.modelContext = modelContext
        self.mediaController = mediaController
        self.isPrivateWindow = isPrivateWindow
        self.tabSearchingService = tabSearchingService
        self.modelContext.undoManager = nil
        deletingSpaceIDs = siblingWindows.first?.deletingSpaceIDs ?? []
        Self.windows.add(self)
        initializeActiveContainerAndTab()

        Self.startCleanupTimer()
    }

    deinit {
        prewarmTask?.cancel()
        accessStampItem?.cancel()
    }

    // MARK: - Tab actions

    func search(_ text: String) -> [Tab] {
        if !text.isEmpty, let activeContainer, checkedSearchSpaces.insert(activeContainer.id).inserted {
            let stale = activeContainer.tabs.filter { $0.urlString != $0.url.absoluteString }
            if !stale.isEmpty {
                for tab in stale {
                    tab.updateURL(tab.url)
                }
                try? modelContext.save()
            }
        }
        return tabSearchingService.search(
            text,
            activeContainer: activeContainer,
            modelContext: modelContext
        )
    }

    func openFromEngine(
        engineName: SearchEngineID,
        query: String,
        historyManager: HistoryManager,
        isPrivate: Bool
    ) {
        if let url = SearchEngineService().getSearchURLForEngine(
            engineName: engineName,
            query: query
        ) {
            openTab(url: url, historyManager: historyManager, isPrivate: isPrivate)
        }
    }

    func isActive(_ tab: Tab) -> Bool {
        if let activeTab = self.activeTab {
            return activeTab.id == tab.id
        }
        return false
    }

    func togglePinTab(_ tab: Tab) {
        if tab.type == .pinned {
            tab.type = .normal
            tab.savedURL = nil
        } else {
            tab.type = .pinned
            tab.savedURL = tab.url
        }

        try? modelContext.save()
    }

    func toggleFavTab(_ tab: Tab) {
        if tab.type == .fav {
            tab.type = .normal
            tab.savedURL = nil
        } else {
            tab.type = .fav
            tab.savedURL = tab.url
        }

        try? modelContext.save()
    }

    // MARK: - Spaces

    func moveTabToContainer(_ tab: Tab, toContainer: TabContainer) {
        let source = tab.container
        guard source.id != toContainer.id,
              !deletingSpaceIDs.contains(source.id),
              !deletingSpaceIDs.contains(toContainer.id)
        else { return }

        let oldFolder = tab.folder
        tab.folder = nil
        tab.container = toContainer
        tab.updateURL(tab.url)
        do {
            try modelContext.save()
        } catch {
            tab.container = source
            tab.folder = oldFolder
            return
        }

        resetMovedTab(tab, from: source)
        for window in siblingWindows where window !== self {
            window.refreshMovedTab(tab.id, from: source.id, to: toContainer.id, oldFolderID: oldFolder?.id)
        }
    }

    private func initializeActiveContainerAndTab() {
        // Ensure containers are fetched
        let containers = fetchContainers()

        // Get the last accessed container
        if let lastAccessedContainer = containers.first {
            activeContainer = lastAccessedContainer
            // Get the last accessed tab from the active container
            if let lastAccessedTab = lastAccessedContainer.tabs
                .sorted(by: { ($0.lastAccessedAt ?? Date.distantPast) > ($1.lastAccessedAt ?? Date.distantPast) })
                .first
            {
                activeTab = lastAccessedTab
                activeTab?.maybeIsActive = true
            }
        } else {
            let newContainer = createContainer()
            activeContainer = newContainer
        }
        if let target = activeContainer {
            prewarmTabs(in: target)
        }
        warmFavicons(for: containers)
    }

    func prewarmTabs(in container: TabContainer) {
        let containerID = container.id
        prewarmTask?.cancel()
        prewarmTask = Task { @MainActor [weak self] in
            // Stagger page creation, resolving the live selection after each delay.
            for _ in 0 ..< 6 {
                try? await Task.sleep(for: .milliseconds(300))
                guard !Task.isCancelled, let self, let current = activeContainer, current.id == containerID,
                      let tab = current.tabs.first(where: {
                          !$0.isWebViewReady && !$0.isManuallySuspended && ($0.type == .fav || $0.type == .pinned)
                      })
                else { return }
                restoreTabPageIfNeeded(tab)
            }
        }
    }

    private func warmFavicons(for containers: [TabContainer]) {
        Task(priority: .utility) {
            for container in containers {
                for tab in container.tabs {
                    let hasLocalFile = tab.faviconLocalFile
                        .map { FileManager.default.fileExists(atPath: $0.path) } ?? false
                    let host = tab.url.host ?? ""
                    let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
                    guard !domain.isEmpty else { continue }

                    let domainURL = FaviconService.shared.persistentURL(forDomain: domain)
                    let hasDomainFile = FileManager.default.fileExists(atPath: domainURL.path)

                    if !hasLocalFile, hasDomainFile {
                        await MainActor.run {
                            tab.faviconLocalFile = domainURL
                        }
                        continue
                    }

                    if !hasLocalFile, !hasDomainFile {
                        if let faviconURL = tab.favicon, FaviconService.shared.isLikelyImageURL(faviconURL) {
                            let saveURL = FaviconService.shared.persistentURL(forTabId: tab.id)
                            FaviconService.shared.downloadAndCacheFavicon(
                                from: faviconURL,
                                domain: domain,
                                localFileURL: saveURL
                            ) { [weak tab, weak self] image in
                                guard image != nil, let tab else { return }
                                Task { @MainActor in
                                    tab.faviconLocalFile = saveURL
                                    try? self?.modelContext.save()
                                }
                            }
                        } else {
                            await MainActor.run {
                                tab.setFavicon()
                            }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    func createContainer(
        name: String = "Default",
        emoji: String = "",
        iconSystemName: String = "",
        engine: BrowserEngineKind = .webkit
    ) -> TabContainer {
        let newContainer = TabContainer(
            name: name,
            emoji: emoji,
            iconSystemName: iconSystemName,
            engine: engine
        )
        modelContext.insert(newContainer)
        activeContainer = newContainer
        self.activeTab = nil
        try? modelContext.save()
        //        _ = fetchContainers() // Refresh containers
        return newContainer
    }

    func renameContainer(_ container: TabContainer, name: String, emoji: String, iconSystemName: String = "") {
        container.name = name
        container.emoji = emoji
        container.iconSystemName = iconSystemName
        try? modelContext.save()
        objectWillChange.send()
    }

    private var siblingWindows: [TabManager] {
        Self.windows.allObjects.filter { $0.modelContainer === modelContainer }
    }

    /// Resolve the ID again when the dialog is confirmed. The space may already be
    /// pending in another window, or it may now be the last one.
    @discardableResult
    func deleteContainer(
        id: UUID,
        clearPrivateData: @MainActor (UUID, BrowserEngineKind) async throws -> Void = { id, engine in
            try PasswordManagerService.shared.deleteEntries(for: id)
            await PrivacyService.clearAllWebsiteData(for: id, engineKind: engine)
        }
    ) async throws -> Bool {
        let spaces = fetchContainers()
        guard spaces.count > 1, let space = spaces.first(where: { $0.id == id }) else { return false }
        let engine = space.engineKind
        let windows = siblingWindows
        for window in windows where window.modelContext.hasChanges {
            try window.modelContext.save()
        }
        for window in windows {
            window.prepareForContainerDeletion(id)
        }
        defer {
            for window in siblingWindows {
                window.deletingSpaceIDs.remove(id)
                window.historyManager?.historyRevision += 1
            }
        }

        try await clearPrivateData(id, engine)
        try await SpaceDeletion.removeRecords(for: id, in: modelContainer)
        SettingsStore.shared.removeContainerSettings(for: id)
        return true
    }

    func activateContainer(_ container: TabContainer, activateLastAccessedTab: Bool = true) {
        guard !deletingSpaceIDs.contains(container.id) else { return }
        activeContainer = container
        let now = Date()
        container.lastAccessedAt = now
        let latest = container.tabs.max { ($0.lastAccessedAt ?? .distantPast) < ($1.lastAccessedAt ?? .distantPast) }
        activeTab?.maybeIsActive = false
        let selection = activateLastAccessedTab && latest?.isWebViewReady == true ? latest : nil
        if let selection, splitTab?.id == selection.id {
            closeSplitTab()
        }
        activeTab = selection
        activeTab?.maybeIsActive = true
        activeTab?.lastAccessedAt = now

        prewarmTabs(in: container)
        try? modelContext.save()
    }
}

extension TabManager {
    func reorderTabs(from: Tab, toTab: Tab) {
        from.container.reorderTabs(from: from, to: toTab)
        try? modelContext.save()
    }

    func switchSections(from: Tab, toTab: Tab) {
        from.switchSections(from: from, to: toTab)
        try? modelContext.save()
    }

    func closeTab(tab: Tab, shouldTrackForRestore: Bool = true) {
        if splitTab?.id == tab.id {
            closeSplitTab()
        }
        selectReplacementTab(for: tab.id, in: tab.container)
        if self.peekTab?.id == tab.id {
            self.peekTab = nil
        }
        if shouldTrackForRestore, tab.type == .normal {
            trackRecentlyClosedTab(tab)
        }

        tab.maybeIsActive = false
        tab.closePage()
        mediaController.removeSession(for: tab.id)
        if tab.type == .normal {
            tab.container.tabs.removeAll { $0.id == tab.id }
            self.modelContext.delete(tab)
        } else {
            tab.isManuallySuspended = true
        }
        NotificationCenter.default.post(name: .tabClosedOrChanged, object: nil)
        try? self.modelContext.save()
        self.activeTab?.maybeIsActive = true
    }

    func closeActiveTab() {
        if let tab = activeTab {
            closeTab(tab: tab)
        } else {
            NSApp.keyWindow?.close()
        }
    }

    func restoreLastTab() {
        guard let id = recentlyClosedTabs.last?.id else { return }
        restoreClosedTab(id: id)
    }

    func clearRecentlyClosedTabs() {
        recentlyClosedTabs.removeAll()
    }

    static func forgetClosedTabs(in profile: ModelContainer, spaceID: UUID? = nil, urlString: String? = nil) {
        for window in windows.allObjects where window.modelContainer === profile {
            window.recentlyClosedTabs.removeAll { item in
                (spaceID == nil || spaceID == item.containerID) &&
                    (urlString == nil || item.url.absoluteString == urlString)
            }
        }
    }

    func restoreClosedTab(id: UUID) {
        guard let index = recentlyClosedTabs.lastIndex(where: { $0.id == id }) else { return }
        let snapshot = recentlyClosedTabs.remove(at: index)
        // Reopening in another space could load a URL with the wrong account.
        guard !deletingSpaceIDs.contains(snapshot.containerID),
              let container = fetchContainer(id: snapshot.containerID),
              !container.tabs.contains(where: { $0.id == id })
        else { return }
        let folder = container.folders.first { $0.id == snapshot.folderID }
        folder?.isOpened = true
        if container.tabs.contains(where: { $0.type == snapshot.type && $0.order == snapshot.order }) {
            shiftRestoredTabOrders(in: container, restoring: snapshot)
        }

        let restoredTab = Tab(
            id: snapshot.id,
            url: snapshot.url,
            title: snapshot.title,
            customTitle: snapshot.customTitle,
            favicon: snapshot.favicon,
            container: container,
            type: snapshot.type,
            order: snapshot.order,
            tabManager: self,
            isPrivate: snapshot.isPrivate || isPrivateWindow,
            folder: folder
        )
        restoredTab.customTitle = snapshot.customTitle
        restoredTab.savedURL = snapshot.savedURL
        restoredTab.faviconLocalFile = snapshot.faviconLocalFile
        restoredTab.createdAt = snapshot.createdAt
        restoredTab.lastAccessedAt = snapshot.lastAccessedAt
        restoredTab.backgroundColorHex = snapshot.backgroundColorHex

        modelContext.insert(restoredTab)
        if !container.tabs.contains(where: { $0.id == id }) {
            container.tabs.append(restoredTab)
        }
        activateTab(restoredTab)
        try? modelContext.save()
    }

    func togglePiP(_ currentTab: Tab?, _ oldTab: Tab?) {
        guard currentTab?.id != oldTab?.id, SettingsStore.shared.autoPiPEnabled else { return }
        DispatchQueue.main.async {
            currentTab?.evaluateJavaScript("window.__oraTriggerPiP(true)")
            oldTab?.evaluateJavaScript("window.__oraTriggerPiP()")
        }
    }

    func activateTab(_ tab: Tab) {
        guard !deletingSpaceIDs.contains(tab.container.id) else { return }
        if splitTab?.id == tab.id {
            closeSplitTab()
        }
        let previousTab = activeTab
        guard previousTab?.id != tab.id else { return }

        // The page and the selection change on this turn. The access stamp is a
        // store write, so it waits until after the frame instead of blocking the click.
        activeTab?.maybeIsActive = false
        activeTab = tab
        activeTab?.maybeIsActive = true
        activeContainer = tab.container

        restoreTabPageIfNeeded(tab)

        togglePiP(tab, previousTab)
        tab.updateHeaderColor()
        scheduleAccessStamp(for: tab)
    }

    func restoreTabPageIfNeeded(_ tab: Tab) {
        guard tab.browserPage == nil else { return }
        tab.restoreTransientState(
            historyManager: tab.historyManager ?? historyManager ?? HistoryManager(
                modelContainer: modelContainer,
                modelContext: modelContext
            ),
            downloadManager: tab.downloadManager ?? downloadManager ?? DownloadManager(
                modelContainer: modelContainer,
                modelContext: modelContext
            ),
            tabManager: self,
            isPrivate: tab.isPrivate || isPrivateWindow
        )
    }

    private func scheduleAccessStamp(for tab: Tab) {
        accessStampTabID = tab.id
        accessStampItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.flushAccessStamp()
        }
        accessStampItem = item
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: item)
    }

    func saveForRestart() throws {
        flushAccessStamp()
        if modelContext.hasChanges {
            try modelContext.save()
        }
    }

    private func flushAccessStamp() {
        accessStampItem?.cancel()
        accessStampItem = nil
        guard let tabID = accessStampTabID, let tab = activeTab, tab.id == tabID else {
            accessStampTabID = nil
            return
        }
        accessStampTabID = nil
        let now = Date()
        tab.lastAccessedAt = now
        tab.container.lastAccessedAt = now
        try? modelContext.save()
    }

    /// One pass per profile, independent of the number of browser windows.
    private static func startCleanupTimer() {
        guard cleanupTimer == nil else { return }
        cleanupTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            Task { @MainActor in
                let windows = Self.windows.allObjects
                guard !windows.isEmpty else {
                    cleanupTimer?.invalidate()
                    cleanupTimer = nil
                    return
                }
                let settings = SettingsStore.shared
                let policy = TabIdlePolicy(
                    suspendAfter: settings.tabAliveTimeout,
                    removeAfter: settings.tabRemovalTimeout
                )
                let profiles = Dictionary(grouping: windows) { ObjectIdentifier($0.modelContainer) }
                for group in profiles.values {
                    // A failed fetch in any window skips this profile until the next pass.
                    try? policy.apply(to: group, at: Date(), spaceRule: settings.autoClearTabsAfter)
                }
            }
        }
        cleanupTimer?.tolerance = 5
    }

    func hasMediaCapture() throws -> Bool {
        if [activeTab, splitTab, peekTab].contains(where: { $0?.browserPage?.isCapturingMedia == true }) {
            return true
        }
        return try modelContext.fetch(FetchDescriptor<Tab>()).contains { $0.browserPage?.isCapturingMedia == true }
    }

    /// Activate a tab by its persistent id. If the tab is in a
    /// different container, also activate that container.
    func activateTab(id: UUID) {
        let allContainers = fetchContainers()
        for container in allContainers {
            if let tab = container.tabs.first(where: { $0.id == id }) {
                activateContainer(container)
                activateTab(tab)
                return
            }
        }
    }

    func selectTabAtIndex(_ index: Int) {
        guard let container = activeContainer else { return }

        // Match the sidebar ordering: favorites, then pinned, then normal tabs
        // All sorted by order in descending order
        let favoriteTabs = container.tabs
            .filter { $0.type == .fav }
            .sorted(by: { $0.order > $1.order })

        let pinnedTabs = container.tabs
            .filter { $0.type == .pinned }
            .sorted(by: { $0.order > $1.order })

        let normalTabs = container.tabs
            .filter { $0.type == .normal }
            .sorted(by: { $0.order > $1.order })

        // Combine all tabs in the same order as the sidebar
        let allTabs = favoriteTabs + pinnedTabs + normalTabs

        // Handle special case: Command+9 selects the last tab
        let targetIndex = (index == 9) ? allTabs.count - 1 : index - 1

        // Validate index is within bounds
        guard targetIndex >= 0, targetIndex < allTabs.count else { return }

        let targetTab = allTabs[targetIndex]
        activateTab(targetTab)
    }

    private func fetchContainers() -> [TabContainer] {
        do {
            let descriptor = FetchDescriptor<TabContainer>(sortBy: [SortDescriptor(\.lastAccessedAt, order: .reverse)])
            return try modelContext.fetch(descriptor).filter { !deletingSpaceIDs.contains($0.id) }
        } catch {
            // Failed to fetch containers
        }
        return []
    }

    func refreshPrivacySettings(for containerId: UUID) {
        rebuildLoadedPages(for: containerId)
    }

    /// Recreates the pages of a Space's loaded tabs so they pick up its current
    /// privacy settings and browser engine.
    func rebuildLoadedPages(for containerId: UUID) {
        guard let container = fetchContainer(id: containerId) else { return }

        let loadedTabs = container.tabs.filter(\.isWebViewReady)
        guard !loadedTabs.isEmpty else { return }

        for tab in loadedTabs {
            tab.refreshBrowserPageForPrivacySettings()
        }
    }

    private func trackRecentlyClosedTab(_ tab: Tab) {
        recentlyClosedTabs.removeAll { $0.id == tab.id }
        recentlyClosedTabs.append(ClosedTabSnapshot(tab: tab))
        if recentlyClosedTabs.count > maxRecentlyClosedTabs {
            recentlyClosedTabs.removeFirst(recentlyClosedTabs.count - maxRecentlyClosedTabs)
        }
    }

    private func shiftRestoredTabOrders(in container: TabContainer, restoring snapshot: ClosedTabSnapshot) {
        for tab in container.tabs where tab.type == snapshot.type && tab.order >= snapshot.order {
            tab.order += 1
        }
    }
}

private extension TabManager {
    func fetchContainer(id: UUID) -> TabContainer? {
        let descriptor = FetchDescriptor<TabContainer>(
            predicate: #Predicate { $0.id == id }
        )

        do {
            return try modelContext.fetch(descriptor).first
        } catch {
            return nil
        }
    }

    func refreshMovedTab(_ id: UUID, from sourceID: UUID, to destinationID: UUID, oldFolderID: UUID?) {
        // SwiftData refreshes registered models when fetched, including each cached inverse separately.
        let descriptor = FetchDescriptor<Tab>(predicate: #Predicate { $0.id == id })
        let tab = (try? modelContext.fetch(descriptor).first) ?? [activeTab, splitTab].compactMap { $0 }
            .first { $0.id == id }
        let source = fetchContainer(id: sourceID)
        _ = fetchContainer(id: destinationID)
        if let oldFolderID {
            let folder = FetchDescriptor<Folder>(predicate: #Predicate { $0.id == oldFolderID })
            _ = try? modelContext.fetch(folder)
        }
        if let tab {
            resetMovedTab(tab, from: source)
        }
    }

    func resetMovedTab(_ tab: Tab, from source: TabContainer?) {
        let oldPage = tab.browserPage
        tab.closePage()
        oldPage?.stopLoading()
        mediaController.removeSession(for: tab.id)

        tab.passwordCoordinator?.clearAutofillState()
        tab.passwordCoordinator?.tab = nil
        tab.passwordCoordinator = nil
        tab.hasNavigationError = false
        tab.navigationError = nil
        tab.failedURL = nil
        tab.hoveredLinkURL = nil
        tab.qaState.isMultiDeviceActive = false
        tab.qaState.isCrossEngineActive = false

        if splitTab?.id == tab.id {
            closeSplitTab()
        }
        selectReplacementTab(for: tab.id, in: source)
    }

    func selectReplacementTab(for id: UUID, in container: TabContainer?) {
        guard activeTab?.id == id else { return }
        let candidates = container?.tabs.filter { !$0.isDeleted && $0.id != id && !$0.isManuallySuspended } ?? []
        let latestLoaded = candidates.filter(\.isWebViewReady).max {
            ($0.lastAccessedAt ?? .distantPast) < ($1.lastAccessedAt ?? .distantPast)
        }
        if let replacement = latestLoaded ?? candidates.first {
            activateTab(replacement)
        } else {
            activeTab?.maybeIsActive = false
            activeTab = nil
        }
    }

    func prepareForContainerDeletion(_ id: UUID) {
        deletingSpaceIDs.insert(id)
        recentlyClosedTabs.removeAll { $0.containerID == id }
        if peekTab?.container.id == id {
            peekTab?.destroyWebView()
            peekTab = nil
        }
        if splitTab?.container.id == id {
            splitTab = nil
        }
        if activeContainer?.id == id {
            activeTab?.maybeIsActive = false
            activeTab = nil
            activeContainer = nil
            if let fallback = fetchContainers().first {
                activateContainer(fallback)
            }
        }
        guard let container = fetchContainer(id: id) else { return }
        for tab in container.tabs {
            if tab.isWebViewReady {
                tab.destroyWebView()
            }
            mediaController.removeSession(for: tab.id)
        }
    }
}

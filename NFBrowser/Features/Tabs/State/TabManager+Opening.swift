import SwiftData
import SwiftUI
@preconcurrency import WebKit

extension TabManager {
    func addTab(
        title: String = "Untitled",
        // Will Always Work
        url: URL = URL(string: "about:blank")!,
        container: TabContainer,
        favicon: URL? = nil,
        historyManager: HistoryManager? = nil,
        downloadManager: DownloadManager? = nil,
        isPrivate: Bool
    ) -> Tab {
        let cleanHost: String? = {
            guard let host = url.host else { return nil }
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }()
        let newTab = Tab(
            url: url,
            title: cleanHost ?? "New Tab",
            favicon: favicon,
            container: container,
            type: .normal,
            isPlayingMedia: false,
            order: container.tabs.count + 1,
            historyManager: historyManager,
            downloadManager: downloadManager,
            tabManager: self,
            isPrivate: isPrivate
        )
        modelContext.insert(newTab)
        container.tabs.append(newTab)
        activeTab?.maybeIsActive  = false
        activeTab = newTab
        activeTab?.maybeIsActive  = true
        newTab.lastAccessedAt = Date()
        container.lastAccessedAt = Date()

        // Initialize the WebView for the new active tab
        newTab.restoreTransientState(
            historyManager: historyManager ?? self.historyManager ?? HistoryManager(
                modelContainer: modelContainer,
                modelContext: modelContext
            ),
            downloadManager: downloadManager ?? self.downloadManager ?? DownloadManager(
                modelContainer: modelContainer,
                modelContext: modelContext
            ),
            tabManager: self,
            isPrivate: isPrivate
        )

        try? modelContext.save()
        return newTab
    }

    @discardableResult
    func openTab(
        url: URL,
        historyManager: HistoryManager,
        downloadManager: DownloadManager? = nil,
        insertAfter: Tab? = nil,
        focusAfterOpening: Bool = true,
        isPrivate: Bool,
        loadSilently: Bool = false
    ) -> Tab? {
        guard let container = insertAfter?.container ?? activeContainer else { return nil }

        let host = url.host
        let faviconURL = host.flatMap { FaviconService.shared.faviconURL(for: $0) }
        let cleanHost = initialTabTitle(for: url)

        let newOrder: Int
        let parentTab = insertAfter ?? (focusAfterOpening ? nil : activeTab)
        if let parentTab, parentTab.container.id == container.id, parentTab.type == .normal {
            // Shift down tabs below the parent tab so the new tab is placed directly below it
            for tab in container.tabs where tab.type == .normal && tab.order < parentTab.order {
                tab.order -= 1
            }
            newOrder = parentTab.order - 1
        } else if !focusAfterOpening {
            // Place at the bottom of open normal tabs
            let minOrder = container.tabs.filter { $0.type == .normal }.map(\.order).min() ?? 1
            newOrder = minOrder - 1
        } else {
            // Place at the top of open normal tabs
            let maxOrder = container.tabs.filter { $0.type == .normal }.map(\.order).max() ?? 0
            newOrder = maxOrder + 1
        }

        let newTab = Tab(
            url: url,
            title: cleanHost,
            favicon: faviconURL,
            container: container,
            type: .normal,
            isPlayingMedia: false,
            order: newOrder,
            historyManager: historyManager,
            downloadManager: downloadManager,
            tabManager: self,
            isPrivate: isPrivate
        )
        modelContext.insert(newTab)
        container.tabs.append(newTab)

        if focusAfterOpening {
            activateTab(newTab)
        }
        if focusAfterOpening || loadSilently {
            // Initialize the WebView for the new tab (loads in background if not focused)
            newTab.restoreTransientState(
                historyManager: historyManager,
                downloadManager: downloadManager ?? self.downloadManager ?? DownloadManager(
                    modelContainer: modelContainer,
                    modelContext: modelContext
                ),
                tabManager: self,
                isPrivate: isPrivate
            )
        }

        container.lastAccessedAt = Date()
        try? modelContext.save()
        return newTab
    }

    @discardableResult
    func createTabForNewWindow(
        request: BrowserPopupRequest,
        parentTab: Tab,
        focusAfterOpening: Bool = true
    ) -> BrowserPage? {
        createTabForNewWindow(
            popupRequest: request,
            targetURL: request.url,
            parentTab: parentTab,
            focusAfterOpening: focusAfterOpening
        )
    }

    @discardableResult
    private func createTabForNewWindow(
        popupRequest: BrowserPopupRequest,
        targetURL: URL? = nil,
        parentTab: Tab,
        focusAfterOpening: Bool = true
    ) -> BrowserPage? {
        let container = parentTab.container
        let targetURL = targetURL ?? URL(string: "about:blank")!
        let host = targetURL.host
        let cleanHost = initialTabTitle(for: targetURL)
        let faviconURL = host.flatMap { FaviconService.shared.faviconURL(for: $0) }

        // Shift down tabs below the parent tab so the new tab is placed directly below it
        let newOrder: Int
        if parentTab.type == .normal {
            for tab in container.tabs where tab.type == .normal && tab.order < parentTab.order {
                tab.order -= 1
            }
            newOrder = parentTab.order - 1
        } else {
            let maxOrder = container.tabs.filter { $0.type == .normal }.map(\.order).max() ?? 0
            newOrder = maxOrder + 1
        }

        let newTab = Tab(
            url: targetURL,
            title: cleanHost,
            favicon: faviconURL,
            container: container,
            type: .normal,
            isPlayingMedia: false,
            order: newOrder,
            historyManager: parentTab.historyManager,
            downloadManager: parentTab.downloadManager,
            tabManager: self,
            isPrivate: parentTab.isPrivate
        )
        modelContext.insert(newTab)
        container.tabs.append(newTab)

        let engine = BrowserEngine.shared
        let engineKind = container.engineKind
        let profile = engine.makeProfile(
            engineKind: engineKind,
            identifier: container.id,
            isPrivate: parentTab.isPrivate
        )
        let privacySettings = SettingsStore.shared.privacySettings(for: container.id)
        let userScripts = OraBrowserScripts.userScripts() + BrowserPrivacyService.privacyScripts(for: privacySettings)
        let page = engine.makePage(
            engineKind: engineKind,
            profile: profile,
            configuration: BrowserPageConfiguration.oraDefault(
                engineKind: engineKind,
                userScripts: userScripts,
                privacySettings: privacySettings
            ),
            popupRequest: popupRequest,
            delegate: nil
        )

        newTab.browserPage = page
        newTab.setupBrowserPageDelegate(for: page)
        newTab.isWebViewReady = true
        newTab.syncBackgroundColorFromHex()

        if focusAfterOpening {
            activateTab(newTab)
        }

        container.lastAccessedAt = Date()
        try? modelContext.save()
        return page
    }

    func duplicateTab(_ tab: Tab) {
        guard let historyManager = tab.historyManager else { return }
        let duplicated = openTab(
            url: tab.url,
            historyManager: historyManager,
            downloadManager: tab.downloadManager,
            insertAfter: tab,
            focusAfterOpening: false,
            isPrivate: tab.isPrivate,
            loadSilently: true
        )
        duplicated?.customTitle = tab.customTitle
    }

    private func initialTabTitle(for url: URL) -> String {
        if url.isFileURL {
            return url.lastPathComponent.isEmpty ? "Local File" : url.lastPathComponent
        }
        if let host = url.host {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return url.scheme == "about" ? "Nova aba" : url.absoluteString
    }
}

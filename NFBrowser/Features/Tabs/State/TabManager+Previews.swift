import SwiftData
import SwiftUI

extension TabManager {
    func openSplitTab(_ tab: Tab) {
        guard tab.id != activeTab?.id else { return }
        splitTab = tab
    }

    func closeSplitTab() {
        splitTab = nil
    }

    func swapSplitTabs() {
        guard let currentSplit = splitTab, let currentActive = activeTab else { return }
        splitTab = currentActive
        activateTab(currentSplit)
    }

    func toggleSplitWithNextTab() {
        if splitTab != nil {
            splitTab = nil
            return
        }
        guard let currentTab = activeTab, let container = activeContainer else { return }
        let otherTabs = container.tabs.filter { $0.id != currentTab.id }
        if let nextTab = otherTabs.first {
            openSplitTab(nextTab)
        }
    }

    // MARK: - Peek (Floating Preview)

    func openPeek(url: URL) {
        guard let container = activeContainer else { return }

        if let existing = peekTab {
            existing.stopMedia {
                DispatchQueue.main.async {
                    existing.destroyWebView()
                }
            }
        }

        let cleanHost = url.host?.replacingOccurrences(of: "www.", with: "") ?? "New Tab"
        let faviconURL = URL(string: "https://\(cleanHost)/favicon.ico")

        let hManager = self.historyManager ?? HistoryManager(modelContainer: modelContainer, modelContext: modelContext)
        let dManager = self.downloadManager ?? DownloadManager(
            modelContainer: modelContainer,
            modelContext: modelContext
        )

        let newTab = Tab(
            url: url,
            title: cleanHost,
            favicon: faviconURL,
            container: container,
            type: .normal,
            isPlayingMedia: false,
            order: 0,
            historyManager: hManager,
            downloadManager: dManager,
            tabManager: self,
            isPrivate: false
        )

        newTab.restoreTransientState(
            historyManager: hManager,
            downloadManager: dManager,
            tabManager: self,
            isPrivate: false
        )

        withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
            self.peekTab = newTab
        }
    }

    func closePeek() {
        guard let tab = peekTab else { return }
        withAnimation(.easeOut(duration: 0.18)) {
            self.peekTab = nil
        }
        tab.stopMedia {
            DispatchQueue.main.async {
                tab.destroyWebView()
            }
        }
    }

    func promotePeekTab() {
        guard let tab = peekTab, let container = activeContainer else { return }

        let parentTab = activeTab
        let newOrder: Int
        if let parentTab, parentTab.container.id == container.id, parentTab.type == .normal {
            for sibling in container.tabs where sibling.type == .normal && sibling.order < parentTab.order {
                sibling.order -= 1
            }
            newOrder = parentTab.order - 1
        } else {
            let minOrder = container.tabs.filter { $0.type == .normal }.map(\.order).min() ?? 1
            newOrder = minOrder - 1
        }

        tab.order = newOrder
        tab.container = container
        modelContext.insert(tab)
        container.tabs.append(tab)
        try? modelContext.save()

        withAnimation(.easeOut(duration: 0.18)) {
            self.peekTab = nil
        }
        self.activateTab(tab)
    }
}

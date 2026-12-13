import Foundation
import SwiftData

/// A space can request earlier removal. Suspending a page never removes its sidebar entry.
struct TabIdlePolicy {
    private typealias Page = (owner: TabManager, tab: Tab)
    static let never: TimeInterval = 365 * 24 * 60 * 60
    let suspendAfter: TimeInterval
    let removeAfter: TimeInterval

    @MainActor
    func apply(to windows: [TabManager], at now: Date, spaceRule: (UUID) -> AutoClearTabsAfter) throws {
        guard let profile = windows.first?.modelContainer,
              windows.allSatisfy({ $0.modelContainer === profile && $0.deletingSpaceIDs.isEmpty })
        else { return }

        // Windows have independent contexts and page objects, even for the same persistent tab.
        var busy = Set<UUID>()
        var copies: [UUID: [Page]] = [:]
        var timeouts: [UUID: TimeInterval] = [:]
        for window in windows {
            for case let tab? in [window.activeTab, window.splitTab, window.peekTab] {
                busy.insert(tab.id)
            }
            let spaces = try window.modelContext.fetch(FetchDescriptor<TabContainer>())
            for space in spaces {
                if timeouts[space.id] == nil {
                    timeouts[space.id] = spaceRule(space.id).seconds ?? .infinity
                }
                for tab in space.tabs where !tab.isDeleted {
                    guard tab.type == .normal, !tab.hasOngoingActivity else {
                        busy.insert(tab.id)
                        continue
                    }
                    copies[tab.id, default: []].append((window, tab))
                }
            }
        }

        for (id, pages) in copies where !busy.contains(id) {
            maintain(pages, at: now, timeouts: timeouts)
        }
    }

    @MainActor
    private func maintain(_ pages: [Page], at now: Date, timeouts: [UUID: TimeInterval]) {
        guard let newest = pages.max(by: {
            ($0.tab.lastAccessedAt ?? $0.tab.createdAt) < ($1.tab.lastAccessedAt ?? $1.tab.createdAt)
        }) else { return }
        let tab = newest.tab
        let idle = now.timeIntervalSince(tab.lastAccessedAt ?? tab.createdAt)
        let expiredGlobally = removeAfter < Self.never && idle >= removeAfter
        let expiredInSpace = idle >= (timeouts[tab.container.id] ?? .infinity)
        if expiredGlobally || expiredInSpace, pages.allSatisfy({ $0.tab.lastAccessedAt != nil }) {
            for other in pages where other.tab !== tab {
                other.tab.destroyWebView()
                other.owner.mediaController.removeSession(for: tab.id)
            }
            newest.owner.closeTab(tab: tab, shouldTrackForRestore: !expiredGlobally)
        } else if suspendAfter < Self.never, idle >= suspendAfter {
            for page in pages where page.tab.isWebViewReady {
                page.tab.destroyWebView()
                page.owner.mediaController.removeSession(for: tab.id)
            }
        }
    }
}

private extension Tab {
    var hasOngoingActivity: Bool {
        isPlayingMedia || isAgentActive || isLoading || browserPage?.isLoading == true ||
            browserPage?.isDownloadNavigation == true || browserPage?.isCapturingMedia == true
    }
}

import SwiftUI

struct ContainerView: View {
    let container: TabContainer
    let selectedContainer: String
    let containers: [TabContainer]

    @Environment(\.theme) private var theme
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var toolbarManager: ToolbarManager
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var privacyMode: PrivacyMode
    @EnvironmentObject var toastManager: ToastManager
    @State private var draggedItem: UUID?

    var body: some View {
        let ordered = container.tabs.sorted { $0.order > $1.order }
        let normalTabs = ordered.filter { $0.type == .normal }
        VStack(alignment: .leading, spacing: 12) {
            if toolbarManager.isToolbarHidden {
                SidebarURLDisplay()
            }
            if !privacyMode.isPrivate {
                // Space Header: Name and Engine Badge
                HStack(alignment: .center, spacing: 8) {
                    Text(container.name)
                        .font(.system(size: 24, weight: .light))
                        .foregroundColor(theme.foreground)
                        .lineLimit(1)

                    Spacer(minLength: 8)

                    // Engine Badge
                    HStack(spacing: 4) {
                        Image(systemName: container.engineKind.iconSystemName)
                            .font(.system(size: 9, weight: .medium))
                        Text(container.engineKind.displayName)
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(
                        container.engineKind == .chromium
                            ? Color.blue.opacity(0.18)
                            : theme.mutedBackground
                    )
                    .foregroundColor(
                        container.engineKind == .chromium
                            ? Color.blue
                            : theme.mutedForeground
                    )
                    .clipShape(Capsule())
                }
                .padding(.top, 2)

                FavTabsGrid(
                    tabs: ordered.filter { $0.type == .fav },
                    draggedItem: $draggedItem,
                    onDrag: dragTab,
                    selectedContainerId: selectedContainer,
                    onSelect: selectTab,
                    onFavoriteToggle: toggleFavorite,
                    onClose: removeTab,
                    onDuplicate: duplicateTab,
                    onMoveToContainer: moveTab
                )
            } else {
                VStack(alignment: .center, spacing: 8) {
                    Text("Private Browsing")
                        .font(.title2)
                        .fontWeight(.semibold)
                        .foregroundColor(.primary)

                    Text("Your activity is not being saved")
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .center)
                .padding()
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.gray.opacity(0.1))
                )
                .padding(.horizontal)
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if !privacyMode.isPrivate {
                        PinnedTabsList(
                            tabs: ordered.filter { $0.type == .pinned && $0.folder == nil },
                            draggedItem: $draggedItem,
                            onDrag: dragTab,
                            onSelect: selectTab,
                            onPinToggle: togglePin,
                            onFavoriteToggle: toggleFavorite,
                            onClose: removeTab,
                            onDuplicate: duplicateTab,
                            onMoveToContainer: moveTab,
                            containers: containers
                        )
                    }
                    SidebarTabSectionHeader(
                        title: "Open tabs",
                        count: normalTabs.count
                    )
                    NormalTabsList(
                        container: container,
                        tabs: normalTabs,
                        draggedItem: $draggedItem,
                        onDrag: dragTab,
                        onSelect: selectTab,
                        onPinToggle: togglePin,
                        onFavoriteToggle: toggleFavorite,
                        onClose: removeTab,
                        onDuplicate: duplicateTab,
                        onMoveToContainer: moveTab,
                        onAddNewTab: addNewTab,
                        containers: containers
                    )
                }
            }
        }
    }

    private func addNewTab() {
        appState.showLauncher = true
    }

    private func removeTab(_ tab: Tab) {
        tabManager.closeTab(tab: tab)
    }

    private func togglePin(_ tab: Tab) {
        tabManager.togglePinTab(tab)
    }

    private func toggleFavorite(_ tab: Tab) {
        tabManager.toggleFavTab(tab)
    }

    private func selectTab(_ tab: Tab) {
        tabManager.activateTab(tab)
    }

    private func moveTab(
        _ tab: Tab,
        _ newContainer: TabContainer
    ) {
        guard tab.container.id != newContainer.id else { return }
        tabManager.moveTabToContainer(tab, toContainer: newContainer)
        guard tab.container.id == newContainer.id else {
            toastManager.show("Couldn’t move the tab to \(newContainer.name).", type: .error)
            return
        }
        toastManager.show(
            "Moved to \(newContainer.name)",
            icon: .system("arrow.right.arrow.left")
        )
    }

    private func dragTab(_ tabId: UUID) -> NSItemProvider {
        draggedItem = tabId
        let provider = TabItemProvider(object: tabId.uuidString as NSString)
        provider.didEnd = {
            draggedItem = nil
        }
        return provider
    }

    private func dropTab(_ tabId: String) {
        draggedItem = nil
    }

    private func duplicateTab(_ tab: Tab) {
        tabManager.duplicateTab(tab)
    }
}

struct SidebarTabSectionHeader: View {
    let title: String
    let count: Int

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
            Spacer(minLength: 8)
            Text(count.formatted())
                .font(.system(size: 11, weight: .medium).monospacedDigit())
        }
        .foregroundStyle(theme.mutedForeground)
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 22)
        .accessibilityElement(children: .combine)
    }
}

class TabItemProvider: NSItemProvider {
    var didEnd: (() -> Void)?
    deinit {
        didEnd?()
    }
}

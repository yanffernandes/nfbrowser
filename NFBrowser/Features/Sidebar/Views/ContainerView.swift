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
    @Environment(\.sidebarStyle) private var style
    @EnvironmentObject private var dialogManager: DialogManager
    @EnvironmentObject var toastManager: ToastManager
    @State private var draggedItem: UUID?

    var body: some View {
        let ordered = container.tabs.sorted { $0.order > $1.order }
        let normalTabs = ordered.filter { $0.type == .normal }
        VStack(alignment: .leading, spacing: 12) {
            if toolbarManager.isToolbarHidden {
                SidebarURLDisplay()
            }
            if privacyMode.isPrivate {
                if style == .icons {
                    Image(systemName: "lock.fill")
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Private Browsing")
                } else {
                    VStack(spacing: 6) {
                        Text("Private Browsing").font(.headline)
                        Text("Your activity is not being saved").font(.callout).foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.center)
                    .padding(8)
                    .frame(maxWidth: .infinity)
                    .background(theme.sidebarField, in: RoundedRectangle(cornerRadius: 12))
                }
            } else {
                spaceHeader
                if style == .standard {
                    favorites(ordered)
                }
            }

            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    if !privacyMode.isPrivate {
                        if style != .standard {
                            favorites(ordered)
                        }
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

    private var spaceHeader: some View {
        Button {
            dialogManager.editSpace(container, in: tabManager)
        } label: {
            HStack(spacing: 6) {
                if style == .icons {
                    Image(systemName: container.systemImage)
                        .font(.system(size: 16, weight: .semibold))
                        .frame(maxWidth: .infinity)
                } else {
                    Text(container.name)
                        .font(.system(size: style == .standard ? 23 : 17, weight: .light))
                        .foregroundStyle(theme.foreground)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if style == .standard {
                        Label(container.engineKind.displayName, systemImage: container.engineKind.iconSystemName)
                            .font(.system(size: 10, weight: .semibold))
                            .fixedSize()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(theme.mutedBackground, in: Capsule())
                    }
                    Image(systemName: "paintpalette")
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 22, height: 26)
                }
            }
            .foregroundStyle(.secondary)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Edit \(container.name) • \(container.engineKind.displayName)")
        .accessibilityLabel("Edit space \(container.name)")
    }

    @ViewBuilder
    private func favorites(_ ordered: [Tab]) -> some View {
        let tabs = ordered.filter { $0.type == .fav }
        if style != .icons || !tabs.isEmpty {
            FavTabsGrid(
                tabs: tabs,
                draggedItem: $draggedItem,
                onDrag: dragTab,
                selectedContainerId: selectedContainer,
                onSelect: selectTab,
                onFavoriteToggle: toggleFavorite,
                onClose: removeTab,
                onDuplicate: duplicateTab,
                onMoveToContainer: moveTab
            )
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
    @Environment(\.sidebarStyle) private var style
    let title: String
    let count: Int

    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 6) {
            if style == .icons {
                Divider().frame(maxWidth: .infinity, maxHeight: 1)
            } else {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text(count.formatted())
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        }
        .foregroundStyle(theme.mutedForeground)
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: style == .icons ? 4 : 22)
        .accessibilityElement(children: .combine)
    }
}

class TabItemProvider: NSItemProvider {
    var didEnd: (() -> Void)?
    deinit {
        didEnd?()
    }
}

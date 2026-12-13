import SwiftData
import SwiftUI

struct FolderItemView: View {
    let folder: Folder
    @Binding var draggedItem: UUID?
    let onDrag: (UUID) -> NSItemProvider
    let onSelect: (Tab) -> Void
    let onPinToggle: (Tab) -> Void
    let onFavoriteToggle: (Tab) -> Void
    let onClose: (Tab) -> Void
    let onDuplicate: (Tab) -> Void
    let onMoveToContainer: (Tab, TabContainer) -> Void
    let onAddNewTabInFolder: (Folder) -> Void
    let containers: [TabContainer]

    @EnvironmentObject private var tabManager: TabManager
    @Environment(\.sidebarStyle) private var style
    @Environment(\.theme) private var theme
    @State private var isHovering = false
    @State private var isRenaming = false
    @State private var newFolderName = ""

    private var sortedTabs: [Tab] {
        folder.tabs
            .filter { $0.type != .fav }
            .sorted(by: { $0.order > $1.order })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // Folder header row
            HStack(spacing: 8) {
                if style == .icons, !isRenaming {
                    Image(systemName: folder.isOpened ? "folder.fill" : "folder")
                        .frame(maxWidth: .infinity)
                } else {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.mutedForeground)
                        .rotationEffect(.degrees(folder.isOpened ? 90 : 0))
                        .frame(width: 16, height: 16)

                    if isRenaming {
                        TextField("Folder name", text: $newFolderName, onCommit: {
                            tabManager.renameFolder(folder, to: newFolderName)
                            isRenaming = false
                        })
                        .textFieldStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                    } else {
                        Text(folder.name)
                            .font(.system(size: 13))
                            .foregroundColor(theme.foreground)
                            .lineLimit(1)
                    }

                    Spacer()

                    if !sortedTabs.isEmpty {
                        Text("\(sortedTabs.count)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.mutedForeground)
                    }
                }
            }
            .help(folder.name)
            .padding(.leading, style == .icons ? 0 : 6)
            .padding(.trailing, style == .icons ? 0 : 28)
            .frame(height: 30)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovering ? theme.sidebarHover : Color.clear)
            )
            .contentShape(Rectangle())
            .overlay {
                if !isRenaming {
                    ImmediateTabInteraction(
                        onClick: {
                            withAnimation(InterfaceMotion.standard) {
                                tabManager.toggleFolder(folder)
                            }
                        },
                        onHover: { hovering in
                            if isHovering != hovering {
                                isHovering = hovering
                            }
                        },
                        ignoresTrailing: isHovering && style != .icons ? 28 : 0
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .trailing) {
                Button(action: { onAddNewTabInFolder(folder) }) {
                    Image(systemName: "plus")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.secondary)
                        .frame(width: 28, height: 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(isHovering && style != .icons ? 1 : 0)
                .allowsHitTesting(isHovering && style != .icons)
                .help("New Tab in “\(folder.name)”")
            }
            .contextMenu {
                Button(action: { onAddNewTabInFolder(folder) }) {
                    Label("New Tab in Folder", systemImage: "plus")
                }

                Button(action: {
                    newFolderName = folder.name
                    isRenaming = true
                }) {
                    Label("Rename Folder...", systemImage: "pencil")
                }

                Divider()

                Button(action: {
                    tabManager.deleteFolder(folder, closeContainedTabs: false)
                }) {
                    Label("Delete Folder (Keep Tabs)", systemImage: "folder.badge.minus")
                }

                Button(role: .destructive, action: {
                    tabManager.deleteFolder(folder, closeContainedTabs: true)
                }) {
                    Label("Close All Tabs and Delete", systemImage: "trash")
                }
            }

            // Tabs inside folder when open
            if folder.isOpened {
                VStack(spacing: 2) {
                    ForEach(sortedTabs) { tab in
                        TabItem(
                            tab: tab,
                            isSelected: tabManager.isActive(tab),
                            isDragging: draggedItem == tab.id,
                            onTap: { onSelect(tab) },
                            onDrag: { onDrag(tab.id) },
                            onPinToggle: { onPinToggle(tab) },
                            onFavoriteToggle: { onFavoriteToggle(tab) },
                            onClose: { onClose(tab) },
                            onDuplicate: { onDuplicate(tab) },
                            onMoveToContainer: { onMoveToContainer(tab, $0) },
                            availableContainers: containers
                        )
                        .padding(.leading, style == .icons ? 0 : 14)
                    }
                }
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

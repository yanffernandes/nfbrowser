import AppKit
import SwiftData
import SwiftUI

struct FavTabItem: View {
    let tab: Tab
    let isSelected: Bool
    let isDragging: Bool
    let onTap: () -> Void
    let onDrag: () -> NSItemProvider
    let onFavoriteToggle: () -> Void
    let onClose: () -> Void
    let onDuplicate: () -> Void
    let onMoveToContainer: (TabContainer) -> Void

    @Environment(\.theme) private var theme
    @EnvironmentObject private var mediaController: MediaController
    @Query var containers: [TabContainer]
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var historyManager: HistoryManager
    @EnvironmentObject var downloadManager: DownloadManager
    @EnvironmentObject var privacyMode: PrivacyMode
    @State private var isHovering = false
    @State private var lastClickTime: Date? = nil

    private func handleTap() {
        let now = Date()
        if let last = lastClickTime, now.timeIntervalSince(last) < NSEvent.doubleClickInterval {
            lastClickTime = nil
            tab.promptRename()
        } else {
            lastClickTime = now
            onTap()
            if !tab.isWebViewReady {
                tab.restoreTransientState(
                    historyManager: historyManager,
                    downloadManager: downloadManager,
                    tabManager: tabManager,
                    isPrivate: privacyMode.isPrivate
                )
            }
        }
    }

    var body: some View {
        ZStack {
            FavIcon(
                isWebViewReady: tab.isWebViewReady,
                favicon: tab.favicon,
                faviconLocalFile: tab.faviconLocalFile,
                textColor: theme.foreground,
                domain: tab.url.host,
                isPlayingMedia: false,
                fallbackSystemImage: tab.url.isFileURL ? "doc.text" : "globe",
                size: 18
            )
            .frame(width: 18, height: 18)

            if let session = mediaController.session(for: tab.id), session.isPlaying {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        TabAudioMark(
                            muted: session.volume <= 0.001,
                            color: .white,
                            size: 8,
                            badge: true
                        )
                    }
                }
                .padding(2)
                .allowsHitTesting(false)
            }
        }
        .onAppear {
            if tabManager.isActive(tab) {
                tab
                    .restoreTransientState(
                        historyManager: historyManager,
                        downloadManager: downloadManager,
                        tabManager: tabManager,
                        isPrivate: privacyMode.isPrivate
                    )
            }
        }
        .foregroundColor(theme.foreground)
        .frame(height: 36)
        .frame(maxWidth: .infinity)
        .opacity(isDragging ? 0.0 : 1.0)
        .background(backgroundColor)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(
                    isDragging
                        ? theme.invertedSolidWindowBackgroundColor.opacity(0.25)
                        : isSelected ? theme.sidebarCardEdge : .clear,
                    lineWidth: 1
                )
        )
        .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
        .animation(InterfaceMotion.hover(isHovering), value: isHovering)
        .animation(InterfaceMotion.standard, value: isSelected)
        .background(PreciseHoverArea(isHovered: $isHovering))
        .overlay(
            ImmediateTabInteraction(
                onClick: handleTap,
                onDrag: onDrag,
                dragText: { tab.id.uuidString },
                onHover: { hovering in
                    if isHovering != hovering {
                        isHovering = hovering
                    }
                },
                ignoresTopTrailing: isHovering ? 22 : 0
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        .overlay(alignment: .topTrailing) {
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(theme.foreground)
                    .frame(width: 14, height: 14)
                    .background(theme.sidebarCard, in: Circle())
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .opacity(isHovering ? 1 : 0)
            .allowsHitTesting(isHovering)
            .help("Close Tab")
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, handleTap)
        .help(tab.displayTitle)
        .contextMenu {
            Button(action: {
                tab.promptRename()
            }) {
                Label("Rename Tab", systemImage: "pencil")
            }

            if tab.customTitle != nil {
                Button(action: {
                    tab.resetTitle()
                }) {
                    Label("Reset to Original Title", systemImage: "arrow.counterclockwise")
                }
            }

            Divider()

            Button(action: onFavoriteToggle) {
                Label("Remove from Favorites", systemImage: "star.slash")
            }

            Button(action: onDuplicate) {
                Label("Duplicate Tab", systemImage: "doc.on.doc")
            }

            // Divider()

            //      Menu("Move to Container") {
            //        ForEach(containers) { container in
            //            if container.id != tabManager.activeContainer?.id {
            //            Button(action: { onMoveToContainer(container) }) {
            //              Label(container.title, systemImage: container.icon)
            //            }
            //          }
            //        }
            //      }

            Divider()

            Button(role: .destructive, action: onClose) {
                Label("Close Tab", systemImage: "xmark")
            }
        }
    }

    private var backgroundColor: Color {
        if isDragging {
            return theme.sidebarField.opacity(0.4)
        } else if isSelected {
            return theme.sidebarCard
        } else if isHovering {
            return theme.sidebarHover
        }
        return theme.sidebarField
    }
}

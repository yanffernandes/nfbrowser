import AppKit
import Inject
import SwiftData
import SwiftUI

struct SidebarView: View {
    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var downloadManager: DownloadManager
    @EnvironmentObject var appState: AppState
    @EnvironmentObject var privacyMode: PrivacyMode
    @EnvironmentObject var media: MediaController
    @EnvironmentObject var sidebarManager: SidebarManager
    @EnvironmentObject private var dialogManager: DialogManager
    @EnvironmentObject var toolbarManager: ToolbarManager

    @ObservedObject private var colors = SpaceColorStore.shared

    private var spaceID: UUID? {
        privacyMode.isPrivate ? nil : tabManager.activeContainer?.id
    }

    private var spaceColor: SpaceColor {
        spaceID.map { colors.color(for: $0) } ?? .automatic
    }

    @Query var rawContainers: [TabContainer]

    private var containers: [TabContainer] {
        rawContainers.filter { !tabManager.deletingSpaceIDs.contains($0.id) }.sorted(by: TabContainer.stableSort)
    }

    @ObserveInjection var inject

    /// Downloads transition state
    @State private var dragOffset: CGFloat = 0

    private var isShowingDownloads: Bool {
        downloadManager.isShowingDownloadsHistory
    }

    private var shouldShowMediaWidget: Bool {
        let activeId = tabManager.activeTab?.id
        let others = media.visibleSessions.filter { session in
            guard let activeId else { return true }
            return session.tabID != activeId
        }
        return media.isVisible && !others.isEmpty
    }

    private var isFirstSpace: Bool {
        guard let activeID = tabManager.activeContainer?.id else { return false }
        return containers.first?.id == activeID
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let progress = transitionProgress(for: width)
            let downloadsInFront = progress >= 0.5
            let style = SidebarStyle(width: width)

            ZStack(alignment: .leading) {
                // Spaces content - pushes back and blurs out when downloads is shown
                spacesContent(style: style)
                    .environment(\.sidebarStyle, style)
                    .frame(width: width)
                    .offset(x: width * 0.12 * progress)
                    .scaleEffect(CGFloat(1.0) - 0.06 * progress, anchor: .center)
                    .opacity(CGFloat(1.0) - 0.5 * progress)
                    .allowsHitTesting(!downloadsInFront)
                    .disabled(downloadsInFront)
                    .accessibilityHidden(downloadsInFront)

                // Downloads history - slides in from leading edge
                DownloadsHistoryView()
                    .frame(width: width)
                    .clipped()
                    .offset(x: -width + width * progress)
                    .shadow(color: .black.opacity(0.08 * Double(progress)), radius: 8, x: 4, y: 0)
                    .allowsHitTesting(downloadsInFront)
                    .disabled(!downloadsInFront)
                    .accessibilityHidden(!downloadsInFront)
            }
            .clipped()
            // Swipe-to-dismiss gesture on the whole sidebar when downloads is showing
            .simultaneousGesture(downloadsNavigationGesture(width: width))
        }
        .withTheme()
        .environment(\.colorScheme, spaceColor.sidebarScheme(for: colorScheme))
        .background(spaceColor.fill(for: spaceID, scheme: colorScheme))
        .animation(InterfaceMotion.standard, value: tabManager.activeContainer?.id)
        .enableInjection()
    }

    /// Computes transition progress (0 = spaces visible, 1 = downloads visible)
    /// incorporating both the boolean state and any interactive drag offset.
    private func transitionProgress(for width: CGFloat) -> CGFloat {
        let base: CGFloat = isShowingDownloads ? 1.0 : 0.0
        // dragOffset > 0 means dragging right (toward spaces), < 0 means dragging left (toward downloads)
        let dragContribution = -dragOffset / max(width, 1)
        return min(1, max(0, base + dragContribution))
    }

    // MARK: - Gesture

    /// Handles swipe-to-dismiss (right swipe when in downloads) and
    /// swipe-to-enter (left swipe from first container).
    private func downloadsNavigationGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 30)
            .onChanged { value in
                if isShowingDownloads {
                    // Swipe right to dismiss downloads
                    if value.translation.width > 0 {
                        dragOffset = value.translation.width
                    }
                } else if isFirstSpace {
                    // Swipe left from first container to show downloads
                    if value.translation.width < 0 {
                        dragOffset = value.translation.width
                    }
                }
            }
            .onEnded { value in
                let threshold = width * 0.25
                if isShowingDownloads {
                    if value.translation.width > threshold
                        || value.predictedEndTranslation.width > threshold * 2
                    {
                        withAnimation(InterfaceMotion.standard) {
                            downloadManager.isShowingDownloadsHistory = false
                            dragOffset = 0
                        }
                    } else {
                        withAnimation(InterfaceMotion.standard) {
                            dragOffset = 0
                        }
                    }
                } else if isFirstSpace {
                    if -value.translation.width > threshold
                        || -value.predictedEndTranslation.width > threshold * 2
                    {
                        withAnimation(InterfaceMotion.standard) {
                            downloadManager.isShowingDownloadsHistory = true
                            dragOffset = 0
                        }
                    } else {
                        withAnimation(InterfaceMotion.standard) {
                            dragOffset = 0
                        }
                    }
                } else {
                    dragOffset = 0
                }
            }
    }

    // MARK: - Spaces Content

    private func spacesContent(style: SidebarStyle) -> some View {
        let spaces = containers
        return VStack(alignment: .leading, spacing: 0) {
            if style == .icons {
                Spacer().frame(height: 4)
            } else if sidebarManager.sidebarPosition == .secondary, !toolbarManager.isToolbarHidden {
                Spacer().frame(height: 8)
            } else if appState.isFullscreen, !toolbarManager.isToolbarHidden {
                Spacer().frame(height: 8)
            } else {
                SidebarHeader()
            }
            SidebarSpacePager(containers: spaces)

            if shouldShowMediaWidget {
                mediaControls(style: style)
            }

            if !privacyMode.isPrivate {
                if style == .icons {
                    compactSpaceMenu(spaces)
                } else {
                    HStack(spacing: 4) {
                        DownloadsWidget()
                        ContainerSwitcher(orderedContainers: spaces, onContainerSelected: onContainerSelected)
                        NewContainerButton()
                    }
                    .padding(.horizontal, style == .narrow ? 4 : 10)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(
            EdgeInsets(
                top: 4,
                leading: 0,
                bottom: 10,
                trailing: 0
            )
        )
    }

    @ViewBuilder
    private func mediaControls(style: SidebarStyle) -> some View {
        if style == .standard {
            GlobalMediaPlayer()
                .environmentObject(media)
                .padding(.horizontal, 10)
                .transition(.move(edge: .bottom).combined(with: .opacity))
        } else if let playing = media.visibleSessions.first(where: { $0.tabID != tabManager.activeTab?.id }) {
            Button {
                media.togglePlayPause(playing.tabID)
            } label: {
                Image(systemName: playing.isPlaying ? "pause.fill" : "play.fill")
                    .frame(width: 28, height: 28)
                    .background(theme.sidebarField, in: Circle())
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity)
            .help(playing.title)
            .accessibilityLabel(playing.isPlaying ? "Pause" : "Play")
            .contextMenu {
                Button("Go to playing tab") { tabManager.activateTab(id: playing.tabID) }
            }
        }
    }

    private func compactSpaceMenu(_ spaces: [TabContainer]) -> some View {
        Menu {
            ForEach(spaces, id: \.id) { space in
                Button { onContainerSelected(container: space) } label: {
                    Label(space.name, systemImage: space.systemImage)
                }
            }
            Divider()
            Button("New Space…") { dialogManager.editSpace(in: tabManager) }
            Button("Downloads") { downloadManager.isShowingDownloadsHistory = true }
        } label: {
            Image(systemName: "square.stack")
                .frame(width: 28, height: 28)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(maxWidth: .infinity)
        .help("Switch spaces or open downloads")
        .accessibilityLabel("Spaces and downloads")
    }

    private func onContainerSelected(container: TabContainer) {
        guard container.id != tabManager.activeContainer?.id else { return }
        tabManager.activateContainer(container)
    }
}

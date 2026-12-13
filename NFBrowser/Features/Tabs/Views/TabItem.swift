import AppKit
import SwiftUI

struct LocalFavIcon: View {
    let faviconLocalFile: URL?
    let textColor: Color
    var fallbackSystemImage: String = "globe"
    var size: CGFloat = 16

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .cornerRadius(4)
            } else {
                Image(systemName: fallbackSystemImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .foregroundColor(textColor)
            }
        }
        .task(id: faviconLocalFile) { loadFavicon() }
    }

    private func loadFavicon() {
        guard let localURL = faviconLocalFile else { return }
        if let cached = FaviconService.shared.cachedFavicon(for: nil, localFileURL: localURL) {
            self.image = cached
            return
        }
        guard FileManager.default.fileExists(atPath: localURL.path) else { return }

        DispatchQueue.global(qos: .utility).async {
            if let loadedImage = NSImage(contentsOfFile: localURL.path) {
                DispatchQueue.main.async {
                    self.image = loadedImage
                }
            }
        }
    }
}

struct FavIcon: View {
    var isWebViewReady: Bool = false
    let favicon: URL?
    let faviconLocalFile: URL?
    let textColor: Color
    var domain: String?
    var isPlayingMedia: Bool = false
    var fallbackSystemImage: String = "globe"
    var size: CGFloat = 16

    @Environment(\.colorScheme) private var colorScheme
    @State private var loadedImage: NSImage?

    var body: some View {
        HStack(spacing: 4) {
            iconView
                .frame(width: size, height: size)

            if isPlayingMedia {
                Image(systemName: "speaker.wave.2.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 8, height: 8)
                    .foregroundColor(textColor.opacity(0.8))
            }
        }
        .frame(width: isPlayingMedia ? (size + 12) : size, height: size)
        .onAppear {
            checkFastCache()
        }
        .task(id: iconIdentity) {
            await resolveFavicon()
        }
    }

    private var iconIdentity: String {
        "\(faviconLocalFile?.path ?? "")|\(favicon?.absoluteString ?? "")|\(domain ?? "")"
    }

    private var isMonochromeDarkIcon: Bool {
        guard colorScheme == .dark, let loadedImage else { return false }
        return FaviconInk.isDarkMonochrome(loadedImage)
    }

    @ViewBuilder
    private var iconView: some View {
        if let loadedImage {
            if isMonochromeDarkIcon {
                Image(nsImage: loadedImage)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
                    .colorInvert()
            } else {
                Image(nsImage: loadedImage)
                    .renderingMode(.original)
                    .resizable()
                    .scaledToFit()
                    .frame(width: size, height: size)
            }
        } else if let favicon, FaviconService.shared.isLikelyImageURL(favicon) {
            AsyncImage(url: favicon) { phase in
                switch phase {
                case let .success(image):
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(width: size, height: size)
                default:
                    fallbackImageView
                }
            }
        } else {
            fallbackImageView
        }
    }

    private var fallbackImageView: some View {
        Image(systemName: fallbackSystemImage)
            .resizable()
            .scaledToFit()
            .frame(width: size, height: size)
            .foregroundColor(textColor)
    }

    private func checkFastCache() {
        if loadedImage == nil {
            if let cached = FaviconService.shared.cachedFavicon(
                for: domain,
                faviconURL: favicon,
                localFileURL: faviconLocalFile
            ) {
                self.loadedImage = cached
            }
        }
    }

    private func resolveFavicon() async {
        if let cached = FaviconService.shared.cachedFavicon(
            for: domain,
            faviconURL: favicon,
            localFileURL: faviconLocalFile
        ) {
            await MainActor.run {
                self.loadedImage = cached
            }
            return
        }

        if let remoteURL = favicon, FaviconService.shared.isLikelyImageURL(remoteURL) {
            FaviconService.shared.downloadAndCacheFavicon(
                from: remoteURL,
                domain: domain,
                localFileURL: faviconLocalFile
            ) { image in
                if let image {
                    Task { @MainActor in
                        self.loadedImage = image
                    }
                }
            }
        } else if let domain, !domain.isEmpty {
            FaviconService.shared.fetchFaviconSync(for: "https://\(domain)") { image in
                if let image {
                    Task { @MainActor in
                        self.loadedImage = image
                    }
                }
            }
        }
    }
}

struct TabItem: View {
    @Environment(\.sidebarStyle) private var style
    let tab: Tab
    let isSelected: Bool
    let isDragging: Bool
    let onTap: () -> Void
    let onDrag: () -> NSItemProvider
    let onPinToggle: () -> Void
    let onFavoriteToggle: () -> Void
    let onClose: () -> Void
    let onDuplicate: () -> Void
    let onMoveToContainer: (TabContainer) -> Void
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var historyManager: HistoryManager
    @EnvironmentObject var downloadManager: DownloadManager
    @EnvironmentObject var privacyMode: PrivacyMode
    let availableContainers: [TabContainer]

    @Environment(\.theme) private var theme
    @EnvironmentObject private var mediaController: MediaController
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
        }
    }

    private var showsCloseButton: Bool {
        style != .icons && (isHovering || isSelected)
    }

    var body: some View {
        HStack(spacing: 8) {
            FavIcon(
                isWebViewReady: tab.isWebViewReady,
                favicon: tab.favicon,
                faviconLocalFile: tab.faviconLocalFile,
                textColor: textColor,
                domain: tab.url.host,
                fallbackSystemImage: tab.url.isFileURL ? "doc.text" : "globe",
                size: 16
            )
            if style != .icons {
                tabTitle
                if tab.isAgentActive {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [.purple, .blue],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .transition(.scale.combined(with: .opacity))
                }
                Spacer(minLength: 4)
                audioMark
            }
        }
        .padding(.leading, style == .icons ? 0 : 6)
        .padding(.trailing, style == .icons ? 0 : 28)
        .frame(height: 30)
        .frame(maxWidth: .infinity, alignment: style == .icons ? .center : .leading)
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
        .opacity(isDragging ? 0.0 : 1.0)
        .background(backgroundColor, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? theme.sidebarCardEdge : .clear, lineWidth: 1)
        )
        .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 2, y: 1)
        .overlay(
            isDragging ?
                ConditionallyConcentricRectangle(cornerRadius: 6)
                .stroke(
                    theme.invertedSolidWindowBackgroundColor.opacity(0.25),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 5])
                )
                : nil
        )
        .background(
            PreciseHoverArea(isHovered: $isHovering)
        )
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
                ignoresTrailing: showsCloseButton ? 28 : 0
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        )
        .overlay(alignment: .trailing) {
            actionButton
                .opacity(showsCloseButton ? 1 : 0)
                .allowsHitTesting(showsCloseButton)
                .animation(InterfaceMotion.hover(isHovering), value: isHovering)
        }
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(.default, handleTap)
        .contextMenu { contextMenuItems }
        .animation(InterfaceMotion.standard, value: isDragging)
        .animation(InterfaceMotion.hover(isHovering), value: isHovering)
        .animation(InterfaceMotion.standard, value: isSelected)
        .geometryGroup()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(tab.displayTitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(tab.displayTitle)
    }

    @ViewBuilder
    private var audioMark: some View {
        if let session = mediaController.session(for: tab.id), session.isPlaying {
            TabAudioMark(muted: session.volume <= 0.001, color: textColor)
        }
    }

    private var tabTitle: some View {
        Text(tab.displayTitle)
            .font(.system(size: 13))
            .foregroundColor(textColor)
            .lineLimit(1)
    }

    private var backgroundColor: Color {
        if isDragging {
            return theme.sidebarCard.opacity(0.4)
        } else if isSelected {
            return theme.sidebarCard
        } else if isHovering {
            return theme.sidebarHover
        }
        return .clear
    }

    private var textColor: Color {
        theme.foreground
    }

    @ViewBuilder
    private var actionButton: some View {
        if tab.type == .pinned, !tab.isWebViewReady {
            ActionButton(icon: "pin.slash", color: textColor, action: onPinToggle).help("Unpin Tab")
        } else {
            ActionButton(icon: "xmark", color: textColor, action: onClose).help("Close Tab")
        }
    }

    @ViewBuilder
    private var contextMenuItems: some View {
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

        Button(action: onPinToggle) {
            Label(
                tab.type == .pinned ? "Unpin Tab" : "Pin Tab",
                systemImage: tab.type == .pinned ? "pin.slash" : "pin"
            )
        }

        Button(action: onFavoriteToggle) {
            Label(
                tab.type == .fav ? "Remove from Favorites" : "Add to Favorites",
                systemImage: tab.type == .fav ? "star.slash" : "star"
            )
        }

        Button(action: onDuplicate) {
            Label("Duplicate Tab", systemImage: "doc.on.doc")
        }
        .disabled(!tab.isWebViewReady)

        Button(action: {
            withAnimation(.easeInOut(duration: 0.2)) {
                if tabManager.splitTab?.id == tab.id {
                    tabManager.closeSplitTab()
                } else {
                    tabManager.openSplitTab(tab)
                }
            }
        }) {
            Label(
                tabManager.splitTab?.id == tab.id ? "Close from Split View" : "Open in Split View",
                systemImage: "rectangle.split.2x1"
            )
        }

        Divider()

        if !tab.container.folders.isEmpty || tab.folder != nil {
            Menu("Folder") {
                if let currentFolder = tab.folder {
                    Button(action: {
                        tabManager.moveTab(tab, to: nil)
                    }) {
                        Label("Remove from “\(currentFolder.name)”", systemImage: "folder.badge.minus")
                    }
                    Divider()
                }

                ForEach(tab.container.folders) { folder in
                    if folder.id != tab.folder?.id {
                        Button(action: {
                            tabManager.moveTab(tab, to: folder)
                        }) {
                            Label(folder.name, systemImage: "folder")
                        }
                    }
                }
            }
        }

        if availableContainers.count > 1 {
            Divider()

            Menu("Move to Container") {
                ForEach(availableContainers) { container in
                    if tab.container.id != container.id {
                        Button(action: { onMoveToContainer(container) }) {
                            Label(container.name, systemImage: container.systemImage)
                        }
                    }
                }
            }

            Divider()
        }

        Button(role: .destructive, action: onClose) {
            Label("Close Tab", systemImage: "xmark")
        }
    }
}

struct ActionButton: View {
    let icon: String
    let color: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .bold))
                .foregroundColor(isHovering ? .white : color.opacity(0.85))
                .frame(width: 20, height: 20)
                .background(
                    Circle()
                        .fill(isHovering ? Color.white.opacity(0.24) : Color.clear)
                )
                .clipShape(Circle())
                .frame(width: 28, height: 30)
                .contentShape(Rectangle())
                .animation(.easeInOut(duration: 0.12), value: isHovering)
        }
        .buttonStyle(TactileBarButtonStyle())
        .onHover { isHovering = $0 }
    }
}

struct TabAudioMark: View {
    var muted: Bool
    var color: Color
    var size: CGFloat = 11
    var badge: Bool = false

    var body: some View {
        Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(badge ? Color.white : color.opacity(0.92))
            .frame(width: badge ? size + 6 : size + 3, height: badge ? size + 6 : size + 3)
            .background {
                if badge {
                    Circle().fill(Color.black.opacity(0.72))
                }
            }
            .accessibilityLabel(muted ? "Muted" : "Playing audio")
    }
}

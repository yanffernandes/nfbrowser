import AppKit
import SwiftUI

struct ContainerSwitcher: View {
    let orderedContainers: [TabContainer]
    let onContainerSelected: (TabContainer) -> Void

    @Environment(\.theme) private var theme
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.window) private var window: NSWindow?
    @EnvironmentObject var tabManager: TabManager
    @EnvironmentObject var dialogManager: DialogManager

    @State private var hoveredContainer: UUID?

    private let minButtonWidth: CGFloat = 22
    private let itemSpacing: CGFloat = 3

    var body: some View {
        GeometryReader { geometry in
            let availableWidth = geometry.size.width
            let count = orderedContainers.count
            let totalSpacing = CGFloat(max(0, count - 1)) * itemSpacing
            let totalRequiredWidth = CGFloat(count) * minButtonWidth + totalSpacing
            let needsScroll = count > 0 && totalRequiredWidth > availableWidth

            if needsScroll {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: itemSpacing) {
                            ForEach(orderedContainers, id: \.id) { container in
                                containerButton(for: container)
                                    .frame(width: 26, height: 28)
                                    .id(container.id)
                            }
                        }
                        .frame(height: 28)
                    }
                    .scrollIndicators(.never, axes: .horizontal)
                    .onAppear {
                        if let activeId = tabManager.activeContainer?.id {
                            proxy.scrollTo(activeId, anchor: .center)
                        }
                    }
                    .onChange(of: tabManager.activeContainer?.id) { _, newId in
                        if let newId {
                            withAnimation(InterfaceMotion.standard) {
                                proxy.scrollTo(newId, anchor: .center)
                            }
                        }
                    }
                }
            } else if count == 1 {
                HStack {
                    if let first = orderedContainers.first {
                        containerButton(for: first)
                            .frame(maxWidth: 44, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                HStack(spacing: itemSpacing) {
                    ForEach(orderedContainers, id: \.id) { container in
                        containerButton(for: container)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(0)
        .frame(height: 28)
    }

    @ViewBuilder
    private func containerButton(for container: TabContainer) -> some View {
        let isActive = tabManager.activeContainer?.id == container.id
        let isHovered = hoveredContainer == container.id

        Button(action: {
            onContainerSelected(container)
        }) {
            Image(systemName: container.systemImage)
                .font(.system(size: isActive ? 13 : 12, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? theme.foreground : theme.mutedForeground)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .grayscale(!isActive && !isHovered ? 0.35 : 0)
                .opacity(!isActive ? 0.65 : 1)
                .background(
                    isHovered
                        ? theme.invertedSolidWindowBackgroundColor.opacity(0.12)
                        : isActive
                        ? theme.invertedSolidWindowBackgroundColor.opacity(0.18)
                        : .clear
                )
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    isActive
                        ? RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(theme.invertedSolidWindowBackgroundColor.opacity(0.15), lineWidth: 1)
                        : nil
                )
                .overlay(alignment: .bottom) {
                    if isActive {
                        Capsule()
                            .fill(SpaceWash.accent(for: container.id, scheme: colorScheme))
                            .frame(width: 12, height: 3)
                            .padding(.bottom, 2)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
        .buttonStyle(TactileBarButtonStyle())
        .help(container.name)
        .accessibilityLabel(container.name)
        .animation(InterfaceMotion.hover(isHovered), value: isHovered)
        .animation(InterfaceMotion.standard, value: isActive)
        .onHover { isHovering in
            hoveredContainer = isHovering ? container.id : nil
        }
        .contextMenu {
            Menu("Ícone") {
                ForEach(SpaceIcon.groups) { group in
                    Section(group.title) {
                        ForEach(group.icons) { icon in
                            Button {
                                tabManager.renameContainer(
                                    container,
                                    name: container.name,
                                    emoji: container.emoji,
                                    iconSystemName: icon.name
                                )
                            } label: {
                                HStack {
                                    Label(icon.label, systemImage: icon.name)
                                    if container.systemImage == icon.name {
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    }
                }
            }

            Divider()

            Button("Import from Another Browser…") {
                let host = window ?? NSApp.keyWindow ?? NSApp.mainWindow
                NotificationCenter.default.post(name: .importBrowserData, object: host)
            }

            Button("Edit Space") {
                dialogManager.show { id in
                    EditContainerModal(
                        container: container,
                        dismiss: { dialogManager.dismiss(id: id) }
                    )
                    .environmentObject(tabManager)
                }
            }
            Button("Delete Space") {
                let id = container.id
                let name = container.name
                dialogManager.confirm(
                    title: "Delete \"\(name)\"?",
                    message: "Permanently delete this space’s tabs, folders, history, site data and saved passwords?",
                    icon: .spaceCards,
                    confirmLabel: "Delete Space",
                    variant: .destructive
                ) {
                    Task { await removeSpace(id, name: name) }
                }
            }
            .disabled(orderedContainers.count < 2)
        }
    }

    @MainActor
    private func removeSpace(_ id: UUID, name: String) async {
        let progress = ToastManager.shared.show("Deleting \(name)…", type: .info, duration: 60)
        defer { ToastManager.shared.dismiss(id: progress) }
        do {
            if try await tabManager.deleteContainer(id: id) {
                ToastManager.shared.show("Deleted \(name)")
            }
        } catch {
            ToastManager.shared.show("Couldn’t finish deleting \(name). Please try again.", type: .error)
        }
    }
}

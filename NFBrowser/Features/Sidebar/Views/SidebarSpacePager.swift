import SwiftUI

/// Keep every page in the window's SwiftUI environment, including media and SwiftData.
struct SidebarSpacePager: View {
    let containers: [TabContainer]
    @EnvironmentObject private var tabManager: TabManager
    @State private var visibleID: UUID?
    @State private var swipeOrigin: UUID?

    private var activeID: UUID? {
        guard let id = tabManager.activeContainer?.id, containers.contains(where: { $0.id == id }) else {
            return nil
        }
        return id
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 0) {
                ForEach(containers, id: \.id) { container in
                    ContainerView(
                        container: container,
                        selectedContainer: container.name,
                        containers: containers
                    )
                    .padding(.horizontal, 8)
                    .containerRelativeFrame(.horizontal)
                }
            }
            .scrollTargetLayout()
        }
        // Space buttons already indicate the page. A connected mouse can override .hidden.
        .scrollIndicators(.never, axes: .horizontal)
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $visibleID, anchor: .center)
        .onChange(of: tabManager.activeContainer?.id) { alignToSelection() }
        .onChange(of: containers.map(\.id), initial: true) { alignToSelection() }
        .onScrollPhaseChange { _, phase in
            // Only a completed user swipe can change the selection. Resizes and
            // programmatic jumps can scroll past several unrelated spaces.
            if phase == .interacting {
                swipeOrigin = activeID
            } else if phase == .idle {
                defer { swipeOrigin = nil }
                guard let origin = swipeOrigin, origin == activeID,
                      let visibleID, visibleID != origin,
                      let target = containers.first(where: { $0.id == visibleID })
                else {
                    visibleID = activeID
                    return
                }
                tabManager.activateContainer(target)
            }
        }
    }

    private func alignToSelection() {
        // A new selection or a reordered list invalidates any pending gesture.
        swipeOrigin = nil
        visibleID = activeID
    }
}

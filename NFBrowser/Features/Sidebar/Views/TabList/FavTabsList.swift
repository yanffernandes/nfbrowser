import AppKit
import SwiftUI

struct FavTabsGrid: View {
    @Environment(\.theme) var theme
    @EnvironmentObject var tabManager: TabManager
    let tabs: [Tab]
    @Binding var draggedItem: UUID?
    let onDrag: (UUID) -> NSItemProvider
    let selectedContainerId: String
    let onSelect: (Tab) -> Void
    let onFavoriteToggle: (Tab) -> Void
    let onClose: (Tab) -> Void
    let onDuplicate: (Tab) -> Void
    let onMoveToContainer:
        (
            Tab,
            TabContainer
        ) -> Void

    private static let gap: CGFloat = 6
    private static let tile: CGFloat = 36

    var body: some View {
        FavTileLayout(showsPlaceholder: tabs.isEmpty, gap: Self.gap, tile: Self.tile) {
            cells
        }
        .onDrop(
            of: [.text],
            delegate: SectionDropDelegate(
                items: tabs,
                draggedItem: $draggedItem,
                targetSection: .fav,
                tabManager: tabManager
            )
        )
    }

    @ViewBuilder
    private var cells: some View {
        if tabs.isEmpty {
            EmptyFavTabItem()
                .onDrop(
                    of: [.text],
                    delegate: SectionDropDelegate(
                        items: tabs,
                        draggedItem: $draggedItem,
                        targetSection: .fav,
                        tabManager: tabManager
                    )
                )
        } else {
            ForEach(tabs) { tab in
                FavTabItem(
                    tab: tab,
                    isSelected: tabManager.isActive(tab),
                    isDragging: draggedItem == tab.id,
                    onTap: { onSelect(tab) },
                    onDrag: { onDrag(tab.id) },
                    onFavoriteToggle: { onFavoriteToggle(tab) },
                    onClose: { onClose(tab) },
                    onDuplicate: { onDuplicate(tab) },
                    onMoveToContainer: { onMoveToContainer(tab, $0) }
                )
                .onDrop(
                    of: [.text],
                    delegate: TabDropDelegate(
                        item: tab,
                        draggedItem: $draggedItem,
                        targetSection: .fav
                    )
                )
            }
        }
    }
}

/// Tiles in even columns, sized from the width the sidebar actually offers.
private struct FavTileLayout: Layout {
    var showsPlaceholder: Bool
    var gap: CGFloat
    var tile: CGFloat

    private func columns(for width: CGFloat, count: Int) -> Int {
        let width = width.isFinite ? max(width, 1) : 240
        if width < 78 {
            return 1
        }
        func fitting(_ tile: CGFloat) -> Int {
            let raw = (width + gap) / (tile + gap)
            guard raw.isFinite else { return 2 }
            return min(max(Int(raw), 2), 6)
        }
        let roomy = fitting(56)
        let tight = max(roomy, fitting(46))
        guard count > roomy else { return roomy }
        if let whole = (roomy ... tight).first(where: { count % $0 == 0 }) {
            return whole
        }
        return (roomy ... tight).first { count % $0 != 1 } ?? roomy
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let proposed = proposal.width ?? 240
        let width = proposed.isFinite ? max(1, proposed) : 240
        let columns = columns(for: width, count: subviews.count)
        let rows = max(1, (max(subviews.count, 1) + columns - 1) / columns)
        let height = CGFloat(rows) * tile + CGFloat(max(0, rows - 1)) * gap
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        if showsPlaceholder, let only = subviews.first {
            only.place(
                at: CGPoint(x: bounds.minX, y: bounds.minY),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: tile)
            )
            return
        }
        let columns = max(columns(for: bounds.width, count: subviews.count), 1)
        let tileWidth = max(1, floor((bounds.width - gap * CGFloat(columns - 1)) / CGFloat(columns)))
        let proposal = ProposedViewSize(width: tileWidth, height: tile)
        for (index, subview) in subviews.enumerated() {
            let column = index % columns
            let row = index / columns
            let origin = CGPoint(
                x: bounds.minX + CGFloat(column) * (tileWidth + gap),
                y: bounds.minY + CGFloat(row) * (tile + gap)
            )
            subview.place(at: origin, anchor: .topLeading, proposal: proposal)
        }
    }
}

import SwiftUI

struct EmptyPinnedTabs: View {
    @Environment(\.theme) var theme
    @State private var isTargeted = false

    var body: some View {
        Text("Drop a tab here to pin it")
            .font(.system(size: 12))
            .foregroundStyle(theme.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 6)
            .padding(.vertical, 6)
            .background(
                isTargeted ? theme.sidebarHover : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .onHover { isTargeted = $0 }
    }
}

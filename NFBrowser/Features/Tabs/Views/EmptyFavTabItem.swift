import SwiftUI

struct EmptyFavTabItem: View {
    @Environment(\.theme) var theme
    @State private var isTargeted = false

    var body: some View {
        Text("Drag a tab here")
            .font(.system(size: 12))
            .foregroundStyle(theme.mutedForeground)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 2)
            .frame(height: 36)
            .opacity(isTargeted ? 1 : 0.8)
            .onHover { isTargeted = $0 }
    }
}

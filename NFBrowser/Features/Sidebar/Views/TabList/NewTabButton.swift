import SwiftUI

struct NewTabButton: View {
    let addNewTab: () -> Void

    @State private var isHovering = false
    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: addNewTab) {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 12, weight: .medium))
                    .frame(width: 16, height: 16)

                Text("New Tab")
                    .font(.system(size: 13))
            }
            .foregroundColor(isHovering ? theme.foreground : theme.mutedForeground)
            .padding(.leading, 6)
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
            .background(
                isHovering ? theme.sidebarHover : .clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .animation(InterfaceMotion.hover(isHovering), value: isHovering)
            .geometryGroup()
        }
        .buttonStyle(TactileBarButtonStyle())
        .onHover { isHovering = $0 }
    }
}

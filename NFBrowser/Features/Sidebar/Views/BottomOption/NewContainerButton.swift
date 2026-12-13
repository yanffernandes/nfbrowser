import AppKit
import SwiftUI

struct NewContainerButton: View {
    @State private var isHovering = false

    @Environment(\.theme) private var theme
    @EnvironmentObject var dialogManager: DialogManager
    @EnvironmentObject var tabManager: TabManager

    var body: some View {
        Button(action: {
            dialogManager.editSpace(in: tabManager)
        }) {
            HStack {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isHovering ? theme.foreground : .secondary)
            }
            .frame(width: 28, height: 28)
            .background(isHovering ? theme.invertedSolidWindowBackgroundColor.opacity(0.12) : .clear)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .animation(.easeInOut(duration: 0.12), value: isHovering)
        }
        .buttonStyle(TactileBarButtonStyle())
        .help("New Space")
        .accessibilityLabel("New Space")
        .onHover { isHovering = $0 }
    }
}

struct EngineOptionButton: View {
    let engine: BrowserEngineKind
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: engine.iconSystemName)
                    .font(.system(size: 12, weight: .medium))
                Text(engine.displayName)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
            .background(backgroundColor)
            .foregroundColor(foregroundColor)
            .cornerRadius(7)
            .overlay(borderOverlay)
            .animation(InterfaceMotion.standard, value: isSelected)
        }
        .buttonStyle(TactileCardButtonStyle())
    }

    private var backgroundColor: Color {
        isSelected ? theme.accent.opacity(0.18) : theme.mutedBackground.opacity(0.6)
    }

    private var foregroundColor: Color {
        isSelected ? theme.accent : theme.foreground
    }

    private var borderOverlay: some View {
        RoundedRectangle(cornerRadius: 7)
            .stroke(
                isSelected ? theme.accent : theme.border.opacity(0.5),
                lineWidth: isSelected ? 1 : 0.5
            )
    }
}

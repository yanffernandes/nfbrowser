import SwiftUI

struct SpaceColorPicker: View {
    let spaceID: UUID
    @Binding var selection: SpaceColor
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Sidebar color")
                Spacer()
                Text(selection.label)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .font(.system(size: 13))
            HStack(spacing: 6) {
                swatch(.automatic, color: selectionForAutomatic)
                ForEach(SpaceColor.Preset.allCases, id: \.self) { preset in
                    swatch(.preset(preset), color: preset.swatch)
                }
                Spacer(minLength: 0)
                ColorPicker("Custom", selection: customColor, supportsOpacity: false)
                    .font(.callout)
                    .fixedSize()
                    .help("Choose a custom sidebar color")
            }
        }
    }

    private var selectionForAutomatic: Color {
        SpaceWash.accent(for: spaceID, scheme: scheme)
    }

    private var customColor: Binding<Color> {
        Binding(
            get: { selection.fill(for: spaceID, scheme: scheme) },
            set: { color in
                if let hex = color.toHex() {
                    selection = .custom(hex)
                }
            }
        )
    }

    private func swatch(_ value: SpaceColor, color: Color) -> some View {
        let selected = selection == value
        return Button {
            selection = value
        } label: {
            Circle()
                .fill(color)
                .frame(width: 22, height: 22)
                .overlay {
                    if value == .automatic {
                        Image(systemName: "wand.and.stars")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(scheme == .dark ? .black : .white)
                    }
                }
                .frame(width: 28, height: 28)
                .overlay(Circle().strokeBorder(selected ? Color.primary : .clear, lineWidth: 1.5))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(value.label)
        .accessibilityLabel(value.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

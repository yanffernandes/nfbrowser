import SwiftUI

extension DialogManager {
    @MainActor
    func editSpace(_ space: TabContainer? = nil, in manager: TabManager) {
        let draft = SpaceDraft(space)
        show { [weak self] id in
            EditContainerModal(draft: draft) { self?.dismiss(id: id) }
                .environmentObject(manager)
        }
    }
}

struct EditContainerModal: View {
    @State var draft: SpaceDraft
    let dismiss: () -> Void

    @Environment(\.theme) private var theme
    @EnvironmentObject private var tabManager: TabManager
    @State private var saveError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(draft.isNew ? "Create a new Space" : "Edit Space")
                .font(.system(size: 20, weight: .semibold))
            ViewThatFits(in: .vertical) {
                editor(compact: false).fixedSize(horizontal: false, vertical: true)
                editor(compact: true).fixedSize(horizontal: false, vertical: true)
                ScrollView { editor(compact: true).padding(.horizontal, 2) }
            }
            if let saveError {
                Text(saveError).font(.callout).foregroundStyle(theme.destructive)
            }
            HStack {
                OraButton(label: "Cancel", variant: .secondary, keyboardShortcut: "esc", action: dismiss)
                Spacer()
                OraButton(
                    label: "Save",
                    isDisabled: draft.trimmedName.isEmpty,
                    keyboardShortcut: "return",
                    action: save
                )
                .keyboardShortcut(.defaultAction)
            }
        }
        .frame(width: ContainerConstants.UI.newContainerDialogWidth)
        .padding(20)
        .background {
            RoundedRectangle(cornerRadius: 16)
                .fill(theme.popoverBackground)
                .shadow(color: .black.opacity(0.25), radius: 20, y: 8)
        }
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(theme.border, lineWidth: 0.5))
        .padding(.vertical, 10)
    }

    private func editor(compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: compact ? 8 : 16) {
            SpacePreview(
                id: draft.id,
                name: draft.trimmedName.isEmpty ? "New Space" : draft.trimmedName,
                icon: draft.systemImage,
                engine: draft.engine,
                color: draft.color
            )
            ContainerForm(name: $draft.name, iconSystemName: $draft.icon, onSubmit: save)
            SpaceColorPicker(spaceID: draft.id, selection: $draft.color)
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                if !compact {
                    Text("Browser Engine")
                        .font(.system(size: 13))
                }
                HStack(spacing: 8) {
                    ForEach(BrowserEngineKind.allCases) { engine in
                        EngineOptionButton(
                            engine: engine,
                            isSelected: draft.engine == engine,
                            action: { draft.engine = engine }
                        )
                    }
                }
                if !compact {
                    Text(draft.engine.shortDescription)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                if draft.isNew, !compact {
                    Text("Spaces keep their own history, logins and engine data.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func save() {
        guard !draft.trimmedName.isEmpty else { return }
        do {
            try draft.save(in: tabManager)
            dismiss()
        } catch SpaceDraft.SaveError.unavailable {
            saveError = "This space is no longer available."
        } catch {
            saveError = "Couldn’t save this space. Please try again."
        }
    }
}

struct SpacePreview: View {
    let id: UUID
    let name: String
    let icon: String
    let engine: BrowserEngineKind
    let color: SpaceColor
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .medium))
            Text(name)
                .font(.system(size: 21, weight: .light))
                .lineLimit(1)
            Spacer(minLength: 4)
            Label(engine.displayName, systemImage: engine.iconSystemName)
                .font(.system(size: 11, weight: .medium))
                .fixedSize()
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.primary.opacity(0.12), in: Capsule())
        }
        .padding(16)
        .foregroundStyle(color.sidebarScheme(for: scheme) == .dark ? Color.white : .black)
        .background(color.fill(for: id, scheme: scheme), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}

import Foundation
import SwiftData

/// Keep the editor independent of a live SwiftData object: another window can delete a space.
@MainActor
struct SpaceDraft {
    let id: UUID
    let isNew: Bool
    var name: String
    var icon: String
    var engine: BrowserEngineKind
    var color: SpaceColor

    init(_ space: TabContainer? = nil) {
        id = space?.id ?? UUID()
        isNew = space == nil
        name = space?.name ?? ""
        icon = space?.iconSystemName ?? ""
        engine = space?.engineKind ?? .webkit
        color = SpaceColorStore.shared.color(for: id)
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var systemImage: String {
        SpaceIcon.options.contains { $0.name == icon } ? icon : SpaceIcon.systemImage(for: name)
    }

    enum SaveError: Error {
        case invalidName
        case unavailable
    }

    func save(in manager: TabManager) throws {
        guard !trimmedName.isEmpty else { throw SaveError.invalidName }
        guard !manager.isPrivateWindow, !manager.deletingSpaceIDs.contains(id) else { throw SaveError.unavailable }
        let context = manager.modelContext
        let spaceID = id
        let descriptor = FetchDescriptor<TabContainer>(predicate: #Predicate { $0.id == spaceID })
        let existing = try context.fetch(descriptor).first
        if isNew {
            guard existing == nil else { throw SaveError.unavailable }
            let space = TabContainer(id: id, name: trimmedName, iconSystemName: icon, engine: engine)
            context.insert(space)
            do {
                try context.save()
            } catch {
                context.delete(space)
                throw error
            }
            manager.activateContainer(space)
        } else {
            guard let space = existing else { throw SaveError.unavailable }
            let previous = (space.name, space.iconSystemName, space.engineKind)
            space.name = trimmedName
            space.iconSystemName = icon
            space.engineKind = engine
            do {
                try context.save()
            } catch {
                (space.name, space.iconSystemName, space.engineKind) = previous
                throw error
            }
            if previous.2 != engine {
                manager.rebuildLoadedPages(for: id)
            }
            manager.objectWillChange.send()
        }
        SpaceColorStore.shared.set(color, for: id)
    }
}

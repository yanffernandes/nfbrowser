import Foundation
import SwiftData

enum SpaceDeletion {
    /// Keep all persistent objects on the executor that fetched them. Deleting
    /// only the visits off-thread leaves the window's cached inverse out of date.
    static func removeRecords(for id: UUID, in store: ModelContainer) async throws {
        try await Task.detached(priority: .userInitiated) {
            let context = ModelContext(store)
            let request = FetchDescriptor<TabContainer>(predicate: #Predicate { $0.id == id })
            guard let space = try context.fetch(request).first else { return }

            // SwiftData's batch delete cannot nullify this required inverse.
            // Detach the collection once instead of rebuilding it for every visit.
            let visits = space.history
            space.history = []
            for visit in visits {
                context.delete(visit)
            }
            for tab in Array(space.tabs) {
                context.delete(tab)
            }
            for folder in Array(space.folders) {
                context.delete(folder)
            }
            // Commit the children first. Tabs and folders require a live parent.
            try context.save()
            context.delete(space)
            try context.save()
        }.value
    }
}

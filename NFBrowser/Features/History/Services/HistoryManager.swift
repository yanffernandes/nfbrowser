import Foundation
import os.log
import SwiftData

private let logger = Logger(subsystem: "com.orabrowser.ora", category: "HistoryManager")

@MainActor
class HistoryManager: ObservableObject {
    let modelContainer: ModelContainer
    let modelContext: ModelContext

    @Published var historyRevision: Int = 0

    init(modelContainer: ModelContainer, modelContext: ModelContext) {
        self.modelContainer = modelContainer
        self.modelContext = modelContext
    }

    func record(
        title: String,
        url: URL,
        faviconURL: URL? = nil,
        faviconLocalFile: URL? = nil,
        container: TabContainer
    ) {
        let urlString = url.absoluteString
        let containerId = container.id

        // Keep history entries scoped to a space so visits from different spaces
        // do not overwrite each other or become unreachable from space filters.
        let descriptor = FetchDescriptor<History>(
            predicate: #Predicate { history in
                history.urlString == urlString && history.container?.id == containerId
            },
            sortBy: [.init(\.lastAccessedAt, order: .reverse)]
        )

        if let existing = try? modelContext.fetch(descriptor).first {
            existing.visitCount += 1
            existing.lastAccessedAt = Date() // update last visited time
            if !title.isEmpty {
                existing.title = title
            }
        } else {
            let now = Date()
            let defaultFaviconURL = FaviconService.shared.faviconURL(for: url.host ?? "")
            let resolvedFaviconURL = faviconURL ?? defaultFaviconURL ?? url
            let effectiveTitle = title.isEmpty ? (url.host ?? url.absoluteString) : title
            modelContext.insert(History(
                url: url,
                title: effectiveTitle,
                faviconURL: resolvedFaviconURL,
                faviconLocalFile: faviconLocalFile,
                createdAt: now,
                lastAccessedAt: now,
                visitCount: 1,
                container: container
            ))
        }

        try? modelContext.save()
        historyRevision += 1
    }

    /// Pages brought over from another browser. A URL already in this space stays, unless the imported visit is newer.
    func importVisits(_ visits: [BrowserImportBatch.Visit], container: TabContainer) throws -> Int {
        let containerId = container.id
        let existing = try modelContext.fetch(
            FetchDescriptor<History>(predicate: #Predicate { $0.container?.id == containerId })
        )
        var byURL = Dictionary(existing.map { ($0.urlString, $0) }, uniquingKeysWith: { first, _ in first })
        var inserted: [History] = []

        for visit in visits where ImportURL.shouldRecord(visit.url) {
            let key = visit.url.absoluteString
            if let current = byURL[key] {
                if visit.count > current.visitCount {
                    current.visitCount = visit.count
                }
                guard visit.date > current.lastAccessedAt else { continue }
                current.lastAccessedAt = visit.date
                if !visit.title.isEmpty {
                    current.title = visit.title
                }
                continue
            }

            let host = visit.url.host ?? ""
            let favicon = FaviconService.shared.faviconURL(for: host) ?? visit.url
            let title = visit.title.isEmpty ? (visit.url.host ?? visit.url.absoluteString) : visit.title
            let entry = History(
                url: visit.url,
                title: title,
                faviconURL: favicon,
                createdAt: visit.date,
                lastAccessedAt: visit.date,
                visitCount: max(visit.count, 1),
                container: nil
            )
            modelContext.insert(entry)
            byURL[key] = entry
            inserted.append(entry)
        }

        // Update the inverse relationship once. Appending through each row rebuilds
        // the space's full history array for every visit in a large import.
        if !inserted.isEmpty {
            container.history.append(contentsOf: inserted)
        }
        try modelContext.save()
        historyRevision += 1
        return inserted.count
    }

    func search(_ text: String, activeContainerId: UUID) -> [History] {
        searchAll(text, containerId: activeContainerId)
    }

    private nonisolated static func matches(
        _ text: String, containerId: UUID?, limit: Int? = nil
    ) -> FetchDescriptor<History> {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var descriptor = FetchDescriptor<History>(sortBy: [SortDescriptor(\.lastAccessedAt, order: .reverse)])
        if let containerId {
            if query.isEmpty {
                descriptor.predicate = #Predicate { $0.container?.id == containerId }
            } else {
                descriptor.predicate = #Predicate { entry in
                    entry.container?.id == containerId &&
                        (entry.urlString.localizedStandardContains(query) || entry.title
                            .localizedStandardContains(query))
                }
            }
        } else if !query.isEmpty {
            descriptor.predicate = #Predicate {
                $0.urlString.localizedStandardContains(query) || $0.title.localizedStandardContains(query)
            }
        }
        descriptor.fetchLimit = limit
        return descriptor
    }

    /// Search in a background context. Only persistent IDs cross context boundaries.
    func page(_ text: String, containerId: UUID?, limit: Int) async throws -> [History] {
        guard limit > 0 else { return [] }
        let store = modelContainer
        let ids = try await Task.detached(priority: .userInitiated) {
            let context = ModelContext(store)
            var request = Self.matches(text, containerId: containerId, limit: limit)
            request.includePendingChanges = false
            return try context.fetchIdentifiers(request)
        }.value
        try Task.checkCancellation()
        return ids.compactMap { modelContext.model(for: $0) as? History }
    }

    func searchAll(_ text: String = "", containerId: UUID? = nil) -> [History] {
        do {
            return try modelContext.fetch(Self.matches(text, containerId: containerId))
        } catch {
            logger.error("Error fetching history: \(String(describing: error), privacy: .public)")
            return []
        }
    }

    func deleteItem(_ item: History) {
        TabManager.forgetClosedTabs(in: modelContainer, spaceID: item.container?.id, urlString: item.urlString)
        modelContext.delete(item)
        try? modelContext.save()
        historyRevision += 1
    }

    func clearContainerHistory(_ container: TabContainer) {
        let containerId = container.id
        let descriptor = FetchDescriptor<History>(
            predicate: #Predicate { $0.container?.id == containerId }
        )

        do {
            let histories = try modelContext.fetch(descriptor)

            for history in histories {
                modelContext.delete(history)
            }

            try modelContext.save()
            TabManager.forgetClosedTabs(in: modelContainer, spaceID: containerId)
            historyRevision += 1
        } catch {
            logger.error("Failed to clear history for container \(container.id): \(error.localizedDescription)")
        }
    }

    func clearAllHistory() {
        let descriptor = FetchDescriptor<History>()
        do {
            let histories = try modelContext.fetch(descriptor)
            for history in histories {
                modelContext.delete(history)
            }
            try modelContext.save()
            TabManager.forgetClosedTabs(in: modelContainer)
            historyRevision += 1
        } catch {
            logger.error("Failed to clear all history: \(error.localizedDescription)")
        }
    }
}

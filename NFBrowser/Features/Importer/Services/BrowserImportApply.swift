import Foundation
import SwiftData

extension BrowserImportCoordinator {
    static func apply(
        _ batch: BrowserImportBatch,
        sourceName: String,
        choice: ChromiumBrowserImporter.Choice,
        activeContainer: TabContainer?,
        modelContext: ModelContext,
        historyManager: HistoryManager
    ) async -> Summary {
        var summary = Summary(source: sourceName)
        summary.problems = batch.problems
        let home = activeContainer ?? bookmarkSpace(named: sourceName, in: modelContext)
        summary.homeSpace = home.name

        if choice.contains(.bookmarks), !batch.bookmarks.isEmpty {
            importBookmarks(batch.bookmarks, context: modelContext, summary: &summary)
        }
        if choice.contains(.history), !batch.history.isEmpty {
            do {
                summary.history = try historyManager.importVisits(batch.history, container: home)
            } catch {
                summary.problems.append(.init(message: "Could not save browsing history.", fix: .retry))
            }
            if sourceName != "Arc", batch.history.count >= 20000 {
                summary.notes.append("Only the latest 20,000 pages of history came over.")
            }
        }
        if choice.contains(.passwords), !batch.logins.isEmpty {
            let records = batch.logins.map {
                PasswordImportRecord(
                    url: $0.url,
                    username: $0.username,
                    password: $0.password,
                    createdAt: $0.created ?? Date(),
                    lastUsedAt: $0.changed
                )
            }
            let saved = PasswordManagerService.shared.importCredentials(records, containerID: home.id)
            summary.passwords = saved.imported
            summary.skippedPasswords = saved.skipped
            if saved.failed > 0 {
                summary.notes.append("Keychain could not save \(saved.failed) passwords.")
            }
        }
        if choice.contains(.cookies), !batch.cookies.isEmpty {
            summary.signedInSites = await importCookies(batch.cookies, into: home)
        }
        if let note = SignInCookieImporter.note(
            unreadable: batch.unreadableCookies,
            broughtAny: summary.signedInSites > 0,
            from: sourceName
        ) {
            summary.notes.append(note)
        }
        try? modelContext.save()
        return summary
    }

    static func bookmarkSpace(named source: String, in context: ModelContext) -> TabContainer {
        let name = "From \(source)"
        let id = ArcImportIdentity.stableUUID(for: "nfbrowser:import:space:\(source)")
        let existing = (try? context.fetch(FetchDescriptor<TabContainer>())) ?? []
        if let space = existing.first(where: { $0.id == id }) {
            return space
        }
        let space = TabContainer(id: id, name: name, iconSystemName: "bookmark.fill")
        space.lastAccessedAt = .distantPast
        context.insert(space)
        return space
    }

    private static func importBookmarks(
        _ bookmarks: [BrowserImportBatch.Bookmark],
        context: ModelContext,
        summary: inout Summary
    ) {
        let space = bookmarkSpace(named: summary.source, in: context)
        summary.bookmarkSpace = space.name
        do {
            let added = try addBookmarks(bookmarks, from: summary.source, to: space, context: context)
            try context.save()
            summary.bookmarks = added
        } catch {
            summary.problems.append(.init(message: "Could not save bookmarks.", fix: .retry))
        }
    }

    private static func addBookmarks(
        _ bookmarks: [BrowserImportBatch.Bookmark],
        from source: String,
        to space: TabContainer,
        context: ModelContext
    ) throws -> Int {
        var descriptor = FetchDescriptor<Tab>()
        descriptor.propertiesToFetch = [\.id]
        var known = try Set(context.fetch(descriptor).map(\.id))
        var folders = Dictionary(space.folders.map { ($0.name, $0) }, uniquingKeysWith: { first, _ in first })
        var added = 0
        var order = (space.tabs.map(\.order).max() ?? 0) + 1
        for bookmark in bookmarks where ImportURL.shouldRecord(bookmark.url) {
            let folderName = bookmark.folders.joined(separator: " · ")
            let key = "nfbrowser:import:pin:\(source):\(folderName):\(bookmark.url.absoluteString)"
            let id = ArcImportIdentity.stableUUID(for: key)
            guard known.insert(id).inserted else { continue }
            let folder = folderName.isEmpty ? nil : folder(
                named: folderName,
                in: space,
                cache: &folders,
                context: context
            )
            let tab = Tab(
                id: id,
                url: bookmark.url,
                title: bookmark.title,
                favicon: bookmark.url.host.flatMap { FaviconService.shared.faviconURL(for: $0) },
                container: space,
                type: .pinned,
                order: order,
                folder: folder
            )
            order += 1
            context.insert(tab)
            space.tabs.append(tab)
            if let folder {
                folder.tabs.append(tab)
            }
            if added < 40 {
                tab.setFavicon()
            }
            added += 1
        }
        return added
    }

    private static func folder(
        named name: String,
        in space: TabContainer,
        cache: inout [String: Folder],
        context: ModelContext
    ) -> Folder {
        if let existing = cache[name] {
            return existing
        }
        let folder = Folder(name: name, isOpened: false, container: space)
        context.insert(folder)
        space.folders.append(folder)
        cache[name] = folder
        return folder
    }

    private static func importCookies(_ cookies: [ImportedCookie], into container: TabContainer) async -> Int {
        let profile = BrowserEngine.shared.makeProfile(
            engineKind: container.engineKind,
            identifier: container.id,
            isPrivate: false
        )
        var seen = Set<String>()
        if container.engineKind == .webkit {
            let existing = await profile.dataStore.httpCookieStore.allCookies()
            for cookie in existing {
                seen.insert(cookieKey(cookie.name, cookie.domain, cookie.path))
            }
        }
        var ready: [HTTPCookie] = []
        var sites = Set<String>()
        for cookie in cookies {
            let key = cookieKey(cookie.name, cookie.domain, cookie.path)
            guard seen.insert(key).inserted, let http = cookie.httpCookie else { continue }
            ready.append(http)
            sites.insert(cookie.site)
        }
        var index = 0
        while index < ready.count {
            let end = min(index + 200, ready.count)
            _ = await profile.importCookies(Array(ready[index ..< end]))
            index = end
            await Task.yield()
        }
        return sites.count
    }

    private static func cookieKey(_ name: String, _ domain: String, _ path: String) -> String {
        let host = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return "\(name)\u{0}\(host)\u{0}\(path.isEmpty ? "/" : path)"
    }
}

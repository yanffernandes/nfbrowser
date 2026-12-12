import Foundation
import SwiftData

/// Match Arc IDs, not URLs. Two tabs with the same URL may belong to different spaces or folders.
@MainActor
final class ArcSidebarMerge {
    private let sidebar: ArcSidebar
    private let context: ModelContext
    private var spaces: [UUID: TabContainer]
    private var tabs: [UUID: Tab]
    private var folders: [UUID: Folder]
    private var visited = Set<String>()
    private var destinations: [String: TabContainer] = [:]
    private(set) var importedTabs = 0
    private(set) var importedFolders = 0
    private(set) var skipped = 0

    init(sidebar: ArcSidebar, context: ModelContext) throws {
        self.sidebar = sidebar
        self.context = context
        spaces = try Self.index(context.fetch(FetchDescriptor<TabContainer>()), by: \.id)
        tabs = try Self.index(context.fetch(FetchDescriptor<Tab>()), by: \.id)
        folders = try Self.index(context.fetch(FetchDescriptor<Folder>()), by: \.id)
    }

    private static func index<T>(_ values: [T], by id: KeyPath<T, UUID>) -> [UUID: T] {
        Dictionary(values.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
    }

    func apply(includeTabs: Bool = true) throws {
        for (index, space) in sidebar.spaces.enumerated() {
            let title = space.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let destination = upsertSpace(
                key: "space:\(space.id)",
                name: title.isEmpty ? "Arc Space \(index + 1)" : title
            )
            if let profile = space.profile?.directoryBasename, destinations[profile] == nil {
                destinations[profile] = destination
            }
        }
        for section in sidebar.sections {
            guard let root = sidebar.items[section.rootID], !root.childrenIds.isEmpty else { continue }
            let space = destination(for: section, root: root)
            guard includeTabs else { continue }
            var order = max(sidebar.items.count, space.tabs.map(\.order).max() ?? 0)
            var stack = root.childrenIds.reversed().map { ($0, nil as Folder?) }
            while let (id, parent) = stack.popLast() {
                guard visited.insert(id).inserted, let item = sidebar.items[id] else { continue }
                if let tab = item.data?.tab {
                    merge(tab, item: item, into: space, folder: parent, type: section.type, order: order)
                    order -= 1
                } else {
                    let folder = item.data?.list == nil ? parent : mergeFolder(item, into: space, parent: parent)
                    stack += item.childrenIds.reversed().map { ($0, folder) }
                }
            }
        }
        try context.save()
    }

    func destination(forProfile profile: String) -> TabContainer? {
        destinations[profile] ?? spaces[ArcSidebar.identifier("profile:\(profile)")]
    }

    func addProfile(_ profile: String, name: String) -> TabContainer {
        if let existing = destination(forProfile: profile) {
            return existing
        }
        let space = upsertSpace(key: "profile:\(profile)", name: name)
        destinations[profile] = space
        return space
    }

    private func destination(for section: ArcSidebar.Section, root: ItemObject) -> TabContainer {
        if let sourceID = section.spaceID, let destination = spaces[ArcSidebar.identifier("space:\(sourceID)")] {
            return destination
        }
        guard let profile = section.profile else {
            return upsertSpace(key: "root", name: "Other Arc favorites")
        }
        if let known = destination(forProfile: profile) {
            return known
        }

        // Older versions put favorites with no corresponding space into a fallback.
        // Only reuse one when all of its tabs belong exclusively to this profile.
        let ids = Set(root.childrenIds.map { ArcSidebar.identifier("tab:\($0)") })
        let assigned = Set(destinations.values.map(\.id) + sidebar.spaces
            .map { ArcSidebar.identifier("space:\($0.id)") })
        let previous = spaces.values.filter {
            !assigned.contains($0.id) && !$0.tabs.isEmpty && $0.tabs.allSatisfy { ids.contains($0.id) }
        }
        if previous.count == 1, let space = previous.first {
            destinations[profile] = space
            return space
        }
        return addProfile(profile, name: "Arc · \(profile)")
    }

    private func upsertSpace(key: String, name: String) -> TabContainer {
        let id = ArcSidebar.identifier(key)
        if let existing = spaces[id] {
            return existing
        }
        let space = TabContainer(id: id, name: name)
        space.lastAccessedAt = .distantPast
        context.insert(space)
        spaces[id] = space
        return space
    }

    private func mergeFolder(_ source: ItemObject, into space: TabContainer, parent: Folder?) -> Folder {
        let id = ArcSidebar.identifier("folder:\(source.id)")
        let title = source.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = [parent?.name, title.isEmpty ? "Folder" : title].compactMap { $0 }.joined(separator: " · ")
        let folder = folders[id] ?? Folder(id: id, name: name, container: space)
        if folders[id] == nil {
            context.insert(folder)
            folders[id] = folder
        }
        folder.name = name
        if folder.container.id != space.id {
            folder.container = space
        }
        importedFolders += 1
        return folder
    }

    private func merge(
        _ source: TabData,
        item: ItemObject,
        into space: TabContainer,
        folder: Folder?,
        type: TabType,
        order: Int
    ) {
        guard let raw = source.savedURL, let url = URL(string: raw), ImportURL.shouldRecord(url) else {
            skipped += 1
            return
        }
        let id = ArcSidebar.identifier("tab:\(item.id)")
        let title = source.savedTitle ?? url.host ?? "New Tab"
        let tab: Tab
        if let existing = tabs[id] {
            tab = existing
            if tab.container.id != space.id {
                tab.container = space
            }
            if !tab.isWebViewReady, type == .normal || tab.savedURL != url {
                tab.url = url
                tab.urlString = url.absoluteString
                tab.title = title
            }
        } else {
            tab = Tab(id: id, url: url, title: title, container: space, type: type, order: order)
            context.insert(tab)
            tabs[id] = tab
        }
        if let title = item.title, !title.isEmpty, tab.customTitle == nil {
            tab.customTitle = title
        }
        if tab.folder?.id != folder?.id {
            tab.folder = folder
        }
        tab.order = order
        tab.type = type
        tab.savedURL = type == .normal ? nil : url
        importedTabs += 1
    }
}

import Foundation

struct ArcRoot: Decodable {
    let sidebar: Sidebar
}

struct Sidebar: Decodable {
    let containers: [Container]
}

private struct ArcCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?

    init(_ stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

struct ArcProfileReference: Decodable {
    let directoryBasename: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: ArcCodingKey.self)
        directoryBasename = Self.findDirectoryBasename(in: container)
    }

    private static func findDirectoryBasename(
        in container: KeyedDecodingContainer<ArcCodingKey>
    ) -> String? {
        if let name = try? container.decode(String.self, forKey: ArcCodingKey("directoryBasename")) {
            return name
        }
        if (try? container.decode(Bool.self, forKey: ArcCodingKey("default"))) == true {
            return "Default"
        }
        for key in container.allKeys {
            guard let nested = try? container.nestedContainer(keyedBy: ArcCodingKey.self, forKey: key),
                  let name = findDirectoryBasename(in: nested)
            else {
                continue
            }
            return name
        }
        return nil
    }
}

struct Container: Decodable {
    let global: EmptyPayload?
    let spaces: [SpaceItem]?
    let items: [Item]?
    let topAppsContainerIDs: [TopAppsContainerID]?

    enum CodingKeys: String, CodingKey {
        case global
        case spaces
        case items
        case topAppsContainerIDs
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        global = try container.decodeIfPresent(EmptyPayload.self, forKey: .global)
        spaces = try container.decodeIfPresent([SpaceItem].self, forKey: .spaces)
        items = try container.decodeIfPresent([Item].self, forKey: .items)
        topAppsContainerIDs = try container.decodeIfPresent([TopAppsContainerID].self, forKey: .topAppsContainerIDs)
    }
}

struct EmptyPayload: Decodable {}

enum SpaceItem: Decodable {
    case id(String)
    case custom(CustomInfo)

    struct CustomInfo: Decodable {
        let customInfo: IconWrapper?
        let title: String?
        let id: String
        let containerIDs: [String]
        let profile: ArcProfileReference?
    }

    struct IconWrapper: Decodable {
        let iconType: IconType
    }

    struct IconType: Decodable {
        // swiftlint:disable:next identifier_name
        let emoji_v2: String?
        let emoji: Int?
        let icon: String?
    }

    init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let id = try? singleValue.decode(String.self)
        {
            self = .id(id)
        } else {
            self = try .custom(CustomInfo(from: decoder))
        }
    }
}

enum Item: Decodable {
    case id(String)
    case object(ItemObject)

    init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let id = try? singleValue.decode(String.self)
        {
            self = .id(id)
        } else {
            self = try .object(ItemObject(from: decoder))
        }
    }
}

struct ItemObject: Decodable {
    let id: String
    let originatingDevice: String?
    let createdAt: Double?
    let title: String?
    let data: ItemData?
    let parentID: String?
    let isUnread: Bool?
    let childrenIds: [String]
}

struct ItemData: Decodable {
    let tab: TabData?
    let easel: EaselData?
    let list: EmptyPayload?
    let itemContainer: ItemContainerData?
}

struct TabData: Decodable {
    let savedURL: String?
    let savedTitle: String?
    let savedMuteStatus: String?
    let activeTabBeforeCreationID: String?
    let timeLastActiveAt: Double?
}

struct EaselData: Decodable {
    let creatorID: String?
    let easelID: String?
    let shareStatus: String?
    let title: String?
    let timeLastActiveAt: Double?
}

struct ItemContainerData: Decodable {
    let containerType: ContainerType?

    struct ContainerType: Decodable {
        let spaceItems: [String: String]?
        let topApps: ArcProfileReference?
    }
}

enum TopAppsContainerID: Decodable {
    case id(String)
    case object(TopAppsObject)

    init(from decoder: Decoder) throws {
        if let singleValue = try? decoder.singleValueContainer(),
           let id = try? singleValue.decode(String.self)
        {
            self = .id(id)
        } else {
            self = try .object(TopAppsObject(from: decoder))
        }
    }
}

struct TopAppsObject: Decodable {
    let id: String?
    // Add more fields as needed based on actual JSON structure
}

/// The paired "pinned"/"unpinned" roots represent different sections of one space.
/// The children of a list inherit its section, even when the list is nested.
struct ArcSidebar {
    struct Section {
        let rootID: String
        let spaceID: String?
        let profile: String?
        let type: TabType
    }

    let spaces: [SpaceItem.CustomInfo]
    let items: [String: ItemObject]
    let sections: [Section]

    init(data: Data) throws {
        let groups = try JSONDecoder().decode(ArcRoot.self, from: data).sidebar.containers
        let spaces = groups.flatMap { $0.spaces ?? [] }.compactMap { item -> SpaceItem.CustomInfo? in
            guard case let .custom(info) = item else { return nil }
            return info
        }
        let objects = groups.flatMap { $0.items ?? [] }.compactMap { item -> ItemObject? in
            guard case let .object(object) = item else { return nil }
            return object
        }
        self.spaces = spaces
        items = Dictionary(objects.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sections: [Section] = []
        for space in spaces {
            var type: TabType = .normal
            for name in space.containerIDs {
                switch name {
                case "pinned": type = .pinned
                case "unpinned": type = .normal
                default:
                    sections.append(Section(
                        rootID: name, spaceID: space.id, profile: space.profile?.directoryBasename, type: type
                    ))
                    type = .normal
                }
            }
        }
        let favorites = Set(groups.flatMap { $0.topAppsContainerIDs ?? [] }.compactMap { entry -> String? in
            if case let .id(value) = entry {
                return value
            }
            return nil
        })
        for object in objects {
            let top = object.data?.itemContainer?.containerType?.topApps
            guard top != nil || favorites.contains(object.id) else { continue }
            sections.append(Section(
                rootID: object.id, spaceID: nil, profile: top?.directoryBasename, type: .fav
            ))
        }
        self.sections = sections
    }

    static func load() throws -> ArcSidebar {
        let url = BrowserDataFolders.applicationSupport.appendingPathComponent("Arc/StorableSidebar.json")
        return try ArcSidebar(data: Data(contentsOf: url))
    }

    static func identifier(_ component: String) -> UUID {
        ArcImportIdentity.stableUUID(for: "com.orabrowser.app:arc-import:\(component)")
    }
}

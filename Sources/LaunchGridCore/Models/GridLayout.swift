import Foundation

public struct GridLayout: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pages: [GridPage]

    public init(schemaVersion: Int = GridLayout.currentSchemaVersion, pages: [GridPage] = []) {
        self.schemaVersion = schemaVersion
        self.pages = pages
    }
}

public struct GridPage: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var items: [GridItem]

    public init(id: UUID = UUID(), items: [GridItem] = []) {
        self.id = id
        self.items = items
    }
}

public struct FolderItem: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var appKeys: [String]

    public init(id: UUID = UUID(), name: String, appKeys: [String]) {
        self.id = id
        self.name = name
        self.appKeys = appKeys
    }
}

public enum GridItem: Equatable, Identifiable, Sendable {
    case app(key: String)
    case folder(FolderItem)

    public var id: String {
        switch self {
        case .app(let key):
            return "app:\(key)"
        case .folder(let folder):
            return "folder:\(folder.id.uuidString)"
        }
    }
}

extension GridItem: Codable {
    private enum CodingKeys: String, CodingKey {
        case type
        case key
        case id
        case name
        case appKeys
    }

    private enum ItemType: String, Codable {
        case app
        case folder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let type = try container.decode(ItemType.self, forKey: .type)
        switch type {
        case .app:
            let key = try container.decode(String.self, forKey: .key)
            self = .app(key: key)
        case .folder:
            let id = try container.decode(UUID.self, forKey: .id)
            let name = try container.decode(String.self, forKey: .name)
            let appKeys = try container.decode([String].self, forKey: .appKeys)
            self = .folder(FolderItem(id: id, name: name, appKeys: appKeys))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .app(let key):
            try container.encode(ItemType.app, forKey: .type)
            try container.encode(key, forKey: .key)
        case .folder(let folder):
            try container.encode(ItemType.folder, forKey: .type)
            try container.encode(folder.id, forKey: .id)
            try container.encode(folder.name, forKey: .name)
            try container.encode(folder.appKeys, forKey: .appKeys)
        }
    }
}

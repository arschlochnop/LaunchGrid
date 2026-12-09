import Foundation

/// Records the previous location of an app that disappeared from disk so an in-place update or
/// reinstall can restore it to its exact slot and folder instead of appending it to the last page.
public struct RemovedAppPlacement: Codable, Equatable, Sendable {
    public var appKey: String
    public var removedAt: Date
    public var pageID: UUID
    public var pageIndex: Int
    public var itemIndex: Int
    public var previousItemID: String?
    public var nextItemID: String?
    public var folderID: UUID?
    public var folderName: String?
    public var indexInFolder: Int?
    public var previousFolderAppKey: String?
    public var nextFolderAppKey: String?

    public init(
        appKey: String,
        removedAt: Date,
        pageID: UUID,
        pageIndex: Int,
        itemIndex: Int,
        previousItemID: String? = nil,
        nextItemID: String? = nil,
        folderID: UUID? = nil,
        folderName: String? = nil,
        indexInFolder: Int? = nil,
        previousFolderAppKey: String? = nil,
        nextFolderAppKey: String? = nil
    ) {
        self.appKey = appKey
        self.removedAt = removedAt
        self.pageID = pageID
        self.pageIndex = pageIndex
        self.itemIndex = itemIndex
        self.previousItemID = previousItemID
        self.nextItemID = nextItemID
        self.folderID = folderID
        self.folderName = folderName
        self.indexInFolder = indexInFolder
        self.previousFolderAppKey = previousFolderAppKey
        self.nextFolderAppKey = nextFolderAppKey
    }
}

public struct GridLayout: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pages: [GridPage]
    /// Optional short-lived tombstones for recently missing apps; omitted from JSON when empty.
    public var recentlyRemoved: [RemovedAppPlacement]

    public init(
        schemaVersion: Int = GridLayout.currentSchemaVersion,
        pages: [GridPage] = [],
        recentlyRemoved: [RemovedAppPlacement] = []
    ) {
        self.schemaVersion = schemaVersion
        self.pages = pages
        self.recentlyRemoved = recentlyRemoved
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case pages
        case recentlyRemoved
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? GridLayout.currentSchemaVersion
        self.pages = try container.decodeIfPresent([GridPage].self, forKey: .pages) ?? []
        self.recentlyRemoved = try container.decodeIfPresent([RemovedAppPlacement].self, forKey: .recentlyRemoved) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(pages, forKey: .pages)
        if !recentlyRemoved.isEmpty {
            try container.encode(recentlyRemoved, forKey: .recentlyRemoved)
        }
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

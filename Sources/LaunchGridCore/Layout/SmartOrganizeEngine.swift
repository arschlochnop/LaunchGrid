import Foundation

public enum SmartOrganizeScope: String, CaseIterable, Equatable, Identifiable, Sendable {
    /// Only organize top-level apps not yet in any folder (default).
    case ungroupedOnly
    /// Re-organize all top-level apps and unlocked auto-generated folders (manual & locked folders are untouched).
    case allUnlocked

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ungroupedOnly:
            return "仅整理未归类应用"
        case .allUnlocked:
            return "全量重新归组"
        }
    }
}

public struct PlannedFolderGroup: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let category: AppCategory
    public let name: String
    public let appKeys: [String]
    /// If non-nil, these apps will be appended into an existing unlocked auto-generated folder.
    public let targetExistingFolderID: UUID?

    public init(
        id: UUID = UUID(),
        category: AppCategory,
        name: String,
        appKeys: [String],
        targetExistingFolderID: UUID? = nil
    ) {
        self.id = id
        self.category = category
        self.name = name
        self.appKeys = appKeys
        self.targetExistingFolderID = targetExistingFolderID
    }
}

public struct SmartOrganizePlan: Equatable, Sendable {
    public let scope: SmartOrganizeScope
    public let groups: [PlannedFolderGroup]
    public let remainingFlatAppKeys: [String]

    public var totalGroupedAppsCount: Int {
        groups.reduce(0) { $0 + $1.appKeys.count }
    }

    public init(
        scope: SmartOrganizeScope,
        groups: [PlannedFolderGroup],
        remainingFlatAppKeys: [String]
    ) {
        self.scope = scope
        self.groups = groups
        self.remainingFlatAppKeys = remainingFlatAppKeys
    }
}

/// Pure smart-organization planner and executor for LaunchGridCore.
/// Rules:
/// - Manual folders (`sourceCategory == nil`) and locked auto folders (`isLocked == true`) are never modified.
/// - Categories with fewer than `minimumGroupSize` (3) ungrouped apps remain flat (unless appending into an existing unlocked auto folder).
/// - Groups exceeding `maxAppsPerFolder` (16) are split sequentially (`"分类名"`, `"分类名 2"`, ...).
/// - Each new folder is placed at the position of its earliest member in the layout; remaining items keep relative order.
public enum SmartOrganizeEngine {
    public static let minimumGroupSize = 3
    public static let maxAppsPerFolder = 16

    /// Builds an interactive preview plan without mutating `layout`.
    public static func makePlan(
        from layout: GridLayout,
        appsByKey: [String: AppItem],
        scope: SmartOrganizeScope = .ungroupedOnly
    ) -> SmartOrganizePlan {
        let flatItems = flattenItems(in: layout, scope: scope)

        // Track existing unlocked auto folders in `.ungroupedOnly` mode so new ungrouped apps can join them.
        var existingAutoFolderByCategory: [AppCategory: FolderItem] = [:]
        if scope == .ungroupedOnly {
            for item in flatItems {
                if case .folder(let folder) = item,
                   !folder.isProtectedFromAutoOrganize,
                   let cat = folder.sourceCategory,
                   folder.appKeys.count < maxAppsPerFolder,
                   existingAutoFolderByCategory[cat] == nil {
                    existingAutoFolderByCategory[cat] = folder
                }
            }
        }

        // Collect eligible top-level apps in exact layout order, grouped by category.
        var orderedCategories: [AppCategory] = []
        var appsByCategory: [AppCategory: [String]] = [:]

        for item in flatItems {
            if case .app(let key) = item, let app = appsByKey[key] {
                if appsByCategory[app.category] == nil {
                    orderedCategories.append(app.category)
                }
                appsByCategory[app.category, default: []].append(key)
            }
        }

        var plannedGroups: [PlannedFolderGroup] = []
        var flatRemaining: [String] = []

        for category in orderedCategories {
            var keys = appsByCategory[category] ?? []
            guard !keys.isEmpty else { continue }

            // In ungroupedOnly mode, first fill any existing unlocked auto folder for this category.
            if let existingFolder = existingAutoFolderByCategory[category] {
                let remainingCapacity = max(0, maxAppsPerFolder - existingFolder.appKeys.count)
                if remainingCapacity > 0 {
                    let toAppend = Array(keys.prefix(remainingCapacity))
                    keys.removeFirst(toAppend.count)
                    plannedGroups.append(
                        PlannedFolderGroup(
                            id: existingFolder.id,
                            category: category,
                            name: existingFolder.name,
                            appKeys: toAppend,
                            targetExistingFolderID: existingFolder.id
                        )
                    )
                }
            }

            if keys.count >= minimumGroupSize {
                let chunks = splitIntoChunks(keys, maxSize: maxAppsPerFolder)
                let existingChunkOffset = existingAutoFolderByCategory[category] != nil ? 1 : 0
                for (idx, chunk) in chunks.enumerated() {
                    let seq = idx + existingChunkOffset
                    let folderName = seq == 0 ? category.displayName : "\(category.displayName) \(seq + 1)"
                    plannedGroups.append(
                        PlannedFolderGroup(
                            category: category,
                            name: folderName,
                            appKeys: chunk,
                            targetExistingFolderID: nil
                        )
                    )
                }
            } else {
                flatRemaining.append(contentsOf: keys)
            }
        }

        return SmartOrganizePlan(
            scope: scope,
            groups: plannedGroups,
            remainingFlatAppKeys: flatRemaining
        )
    }

    /// Applies `plan` respecting any user unchecked folders or apps from the preview panel.
    public static func apply(
        plan: SmartOrganizePlan,
        to layout: GridLayout,
        itemsPerPage: Int,
        excludedGroupIDs: Set<UUID> = [],
        excludedAppKeys: Set<String> = []
    ) -> GridLayout {
        let capacity = max(1, itemsPerPage)
        let workingItems = flattenItems(in: layout, scope: plan.scope)

        // Filter groups according to user checkboxes in preview.
        var activeNewGroups: [PlannedFolderGroup] = []
        var appendMap: [UUID: [String]] = [:]
        var consumedKeys: Set<String> = []

        for group in plan.groups {
            guard !excludedGroupIDs.contains(group.id) else { continue }
            let selectedKeys = group.appKeys.filter { !excludedAppKeys.contains($0) }
            guard !selectedKeys.isEmpty else { continue }

            if let existingID = group.targetExistingFolderID {
                appendMap[existingID, default: []].append(contentsOf: selectedKeys)
                consumedKeys.formUnion(selectedKeys)
            } else if selectedKeys.count >= minimumGroupSize {
                let filteredGroup = PlannedFolderGroup(
                    id: group.id,
                    category: group.category,
                    name: group.name,
                    appKeys: selectedKeys,
                    targetExistingFolderID: nil
                )
                activeNewGroups.append(filteredGroup)
                consumedKeys.formUnion(selectedKeys)
            }
        }

        // Map each new group's earliest member key -> FolderItem so the folder lands at that exact slot.
        var replacementAtEarliestKey: [String: FolderItem] = [:]
        for group in activeNewGroups {
            guard let earliestKey = group.appKeys.first else { continue }
            replacementAtEarliestKey[earliestKey] = FolderItem(
                id: group.id,
                name: group.name,
                appKeys: group.appKeys,
                sourceCategory: group.category,
                isLocked: false
            )
        }

        var resultItems: [GridItem] = []
        resultItems.reserveCapacity(workingItems.count)

        for item in workingItems {
            switch item {
            case .app(let key):
                if let folder = replacementAtEarliestKey[key] {
                    resultItems.append(.folder(folder))
                } else if !consumedKeys.contains(key) {
                    resultItems.append(.app(key: key))
                }
            case .folder(var folder):
                if let additions = appendMap[folder.id], !additions.isEmpty {
                    for addKey in additions where !folder.appKeys.contains(addKey) {
                        folder.appKeys.append(addKey)
                    }
                }
                resultItems.append(.folder(folder))
            }
        }

        // Paginate cleanly into `itemsPerPage` pages so remaining icons shift up in order.
        var pages: [GridPage] = []
        var index = 0
        while index < resultItems.count {
            let end = min(index + capacity, resultItems.count)
            pages.append(GridPage(items: Array(resultItems[index..<end])))
            index = end
        }

        return GridLayout(
            schemaVersion: GridLayout.currentSchemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    // MARK: - Helpers

    private static func flattenItems(in layout: GridLayout, scope: SmartOrganizeScope) -> [GridItem] {
        var flat: [GridItem] = []
        for page in layout.pages {
            for item in page.items {
                switch item {
                case .app:
                    flat.append(item)
                case .folder(let folder):
                    if scope == .allUnlocked && !folder.isProtectedFromAutoOrganize {
                        // Unpack unlocked auto-generated folder back into top-level candidates in place.
                        for key in folder.appKeys {
                            flat.append(.app(key: key))
                        }
                    } else {
                        flat.append(.folder(folder))
                    }
                }
            }
        }
        return flat
    }

    private static func splitIntoChunks(_ keys: [String], maxSize: Int) -> [[String]] {
        let limit = max(1, maxSize)
        guard keys.count > limit else { return [keys] }
        let bucketCount = (keys.count + limit - 1) / limit
        let baseSize = keys.count / bucketCount
        let remainder = keys.count % bucketCount

        var chunks: [[String]] = []
        chunks.reserveCapacity(bucketCount)
        var offset = 0
        for i in 0..<bucketCount {
            let size = baseSize + (i < remainder ? 1 : 0)
            chunks.append(Array(keys[offset..<(offset + size)]))
            offset += size
        }
        return chunks
    }
}

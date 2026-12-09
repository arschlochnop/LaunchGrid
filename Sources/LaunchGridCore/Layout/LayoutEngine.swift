import Foundation

public enum LayoutEngine {
    /// Grace window during which a temporarily missing app (e.g. during update or reinstall)
    /// retains its previous slot and folder placement so it restores in place when it returns.
    public static let defaultRemovalGraceInterval: TimeInterval = 300

    /// Builds a fresh paginated layout sorted by app order.
    public static func buildDefaultLayout(
        apps: [AppItem],
        hiddenKeys: Set<String> = [],
        itemsPerPage: Int
    ) -> GridLayout {
        let capacity = max(1, itemsPerPage)
        let visibleApps = apps.filter { !hiddenKeys.contains($0.id) }
        guard !visibleApps.isEmpty else {
            return GridLayout(pages: [])
        }

        var pages: [GridPage] = []
        var index = 0
        while index < visibleApps.count {
            let end = min(index + capacity, visibleApps.count)
            let items = visibleApps[index..<end].map { GridItem.app(key: $0.id) }
            pages.append(GridPage(items: items))
            index = end
        }
        return GridLayout(pages: pages)
    }

    /// Reconciles a persisted layout against the currently installed and visible apps.
    /// - Removes uninstalled or hidden apps and records short-lived slot tombstones for apps missing from disk.
    /// - Dissolves empty folders (while preserving folder metadata in tombstones for in-place restoration).
    /// - Restores recently removed apps to their exact previous slot/folder when they reappear within `removalGraceInterval`.
    /// - Deduplicates repeated app keys.
    /// - Appends truly newly installed apps to the last page (creating new pages if needed).
    /// - Reflows pages that exceed `itemsPerPage`.
    public static func reconcile(
        layout: GridLayout,
        installedApps: [AppItem],
        hiddenKeys: Set<String> = [],
        itemsPerPage: Int,
        now: Date = Date(),
        removalGraceInterval: TimeInterval = defaultRemovalGraceInterval,
        autoGroupNewApps: Bool = false
    ) -> GridLayout {
        let capacity = max(1, itemsPerPage)
        let installedKeySet = Set(installedApps.map(\.id))
        let visibleAppMap = Dictionary(
            uniqueKeysWithValues: installedApps
                .filter { !hiddenKeys.contains($0.id) }
                .map { ($0.id, $0) }
        )

        // 1. Retain unexpired tombstones from prior scans.
        var tombstonesByKey: [String: RemovedAppPlacement] = [:]
        if removalGraceInterval > 0 {
            for record in layout.recentlyRemoved {
                let age = now.timeIntervalSince(record.removedAt)
                if age >= 0 && age <= removalGraceInterval {
                    tombstonesByKey[record.appKey] = record
                }
            }
        }

        // 2. Capture exact placement of any apps that just disappeared from disk (update/reinstall/uninstall).
        if removalGraceInterval > 0 {
            for (pageIndex, page) in layout.pages.enumerated() {
                for (itemIndex, item) in page.items.enumerated() {
                    let prevItemID = itemIndex > 0 ? page.items[itemIndex - 1].id : nil
                    let nextItemID = itemIndex + 1 < page.items.count ? page.items[itemIndex + 1].id : nil

                    switch item {
                    case .app(let key):
                        if !installedKeySet.contains(key) {
                            tombstonesByKey[key] = RemovedAppPlacement(
                                appKey: key,
                                removedAt: now,
                                pageID: page.id,
                                pageIndex: pageIndex,
                                itemIndex: itemIndex,
                                previousItemID: prevItemID,
                                nextItemID: nextItemID
                            )
                        }
                    case .folder(let folder):
                        for (appIndex, key) in folder.appKeys.enumerated() {
                            if !installedKeySet.contains(key) {
                                let prevKey = appIndex > 0 ? folder.appKeys[appIndex - 1] : nil
                                let nextKey = appIndex + 1 < folder.appKeys.count ? folder.appKeys[appIndex + 1] : nil
                                tombstonesByKey[key] = RemovedAppPlacement(
                                    appKey: key,
                                    removedAt: now,
                                    pageID: page.id,
                                    pageIndex: pageIndex,
                                    itemIndex: itemIndex,
                                    previousItemID: prevItemID,
                                    nextItemID: nextItemID,
                                    folderID: folder.id,
                                    folderName: folder.name,
                                    folderSourceCategory: folder.sourceCategory,
                                    folderIsLocked: folder.isLocked,
                                    indexInFolder: appIndex,
                                    previousFolderAppKey: prevKey,
                                    nextFolderAppKey: nextKey
                                )
                            }
                        }
                    }
                }
            }
        }

        // 3. Filter surviving visible items and dissolve empty folders.
        var seenKeys: Set<String> = []
        var cleanedPages: [GridPage] = []

        for page in layout.pages {
            var cleanedItems: [GridItem] = []
            for item in page.items {
                switch item {
                case .app(let key):
                    if visibleAppMap[key] != nil, seenKeys.insert(key).inserted {
                        cleanedItems.append(.app(key: key))
                        tombstonesByKey.removeValue(forKey: key)
                    }
                case .folder(let folder):
                    var validKeys: [String] = []
                    for key in folder.appKeys {
                        if visibleAppMap[key] != nil, seenKeys.insert(key).inserted {
                            validKeys.append(key)
                            tombstonesByKey.removeValue(forKey: key)
                        }
                    }
                    if !validKeys.isEmpty {
                        cleanedItems.append(
                            .folder(
                                FolderItem(
                                    id: folder.id,
                                    name: folder.name,
                                    appKeys: validKeys,
                                    sourceCategory: folder.sourceCategory,
                                    isLocked: folder.isLocked
                                )
                            )
                        )
                    }
                }
            }
            if !cleanedItems.isEmpty {
                cleanedPages.append(GridPage(id: page.id, items: cleanedItems))
            }
        }

        // 4. Reflow pages that exceed current capacity while keeping explicit page boundaries.
        cleanedPages = reflowOverflow(pages: cleanedPages, itemsPerPage: capacity)

        // 5. Partition unplaced visible apps into recently-removed restorations vs truly new installs.
        let unplacedApps = installedApps.filter { app in
            !hiddenKeys.contains(app.id) && !seenKeys.contains(app.id)
        }

        var restoring: [(app: AppItem, placement: RemovedAppPlacement)] = []
        var trulyNewApps: [AppItem] = []
        for app in unplacedApps {
            if let placement = tombstonesByKey[app.id] {
                restoring.append((app, placement))
            } else {
                trulyNewApps.append(app)
            }
        }

        // Restore in original layout order so multi-app updates / dissolved folders preserve exact order.
        restoring.sort { lhs, rhs in
            if lhs.placement.pageIndex != rhs.placement.pageIndex {
                return lhs.placement.pageIndex < rhs.placement.pageIndex
            }
            if lhs.placement.itemIndex != rhs.placement.itemIndex {
                return lhs.placement.itemIndex < rhs.placement.itemIndex
            }
            return (lhs.placement.indexInFolder ?? -1) < (rhs.placement.indexInFolder ?? -1)
        }

        for entry in restoring {
            restoreApp(entry.app.id, using: entry.placement, into: &cleanedPages)
            tombstonesByKey.removeValue(forKey: entry.app.id)
        }

        if !restoring.isEmpty {
            cleanedPages = reflowOverflow(pages: cleanedPages, itemsPerPage: capacity)
            cleanedPages.removeAll { $0.items.isEmpty }
        }

        // 6. Place truly newly installed apps: into an unlocked auto-generated folder for their category
        //    if `autoGroupNewApps` is enabled and one with spare capacity exists, otherwise append to last page.
        for app in trulyNewApps {
            if autoGroupNewApps,
               insertIntoUnlockedAutoFolder(appKey: app.id, category: app.category, in: &cleanedPages) {
                continue
            }
            if cleanedPages.isEmpty {
                cleanedPages.append(GridPage(items: [.app(key: app.id)]))
            } else if cleanedPages[cleanedPages.count - 1].items.count < capacity {
                cleanedPages[cleanedPages.count - 1].items.append(.app(key: app.id))
            } else {
                cleanedPages.append(GridPage(items: [.app(key: app.id)]))
            }
        }

        let remainingTombstones = tombstonesByKey.values.sorted {
            if $0.removedAt != $1.removedAt {
                return $0.removedAt < $1.removedAt
            }
            return $0.appKey < $1.appKey
        }

        return GridLayout(
            schemaVersion: GridLayout.currentSchemaVersion,
            pages: cleanedPages,
            recentlyRemoved: remainingTombstones
        )
    }

    /// Produces a read-only display projection of `canonicalLayout` for a given screen's `itemsPerPage`
    /// and `hiddenKeys`, without mutating or losing hidden items' slots or big-screen page boundaries.
    public static func visibleLayout(
        from canonicalLayout: GridLayout,
        hiddenKeys: Set<String>,
        itemsPerPage: Int
    ) -> GridLayout {
        let capacity = max(1, itemsPerPage)
        var projectedPages: [GridPage] = []

        for page in canonicalLayout.pages {
            var visibleItems: [GridItem] = []
            for item in page.items {
                switch item {
                case .app(let key):
                    if !hiddenKeys.contains(key) {
                        visibleItems.append(.app(key: key))
                    }
                case .folder(let folder):
                    let visibleApps = folder.appKeys.filter { !hiddenKeys.contains($0) }
                    if !visibleApps.isEmpty {
                        visibleItems.append(
                            .folder(
                                FolderItem(
                                    id: folder.id,
                                    name: folder.name,
                                    appKeys: visibleApps,
                                    sourceCategory: folder.sourceCategory,
                                    isLocked: folder.isLocked
                                )
                            )
                        )
                    }
                }
            }
            if !visibleItems.isEmpty {
                projectedPages.append(GridPage(id: page.id, items: visibleItems))
            }
        }

        projectedPages = reflowOverflow(pages: projectedPages, itemsPerPage: capacity)
        return GridLayout(schemaVersion: canonicalLayout.schemaVersion, pages: projectedPages)
    }

    /// Moves a top-level item directly before or after an anchor item in canonical layout,
    /// preserving hidden neighbors and canonical page boundaries.
    public static func moveItemRelativeToAnchor(
        in layout: GridLayout,
        itemID: String,
        anchorID: String,
        placeAfter: Bool,
        itemsPerPage: Int
    ) -> GridLayout {
        guard itemID != anchorID,
              let sourceLoc = locateItem(id: itemID, in: layout),
              locateItem(id: anchorID, in: layout) != nil else {
            return layout
        }

        var pages = layout.pages
        let moving = pages[sourceLoc.pageIndex].items.remove(at: sourceLoc.itemIndex)

        guard let anchorLoc = locateItem(id: anchorID, in: GridLayout(pages: pages)) else {
            return layout
        }
        let targetIdx = placeAfter ? anchorLoc.itemIndex + 1 : anchorLoc.itemIndex
        pages[anchorLoc.pageIndex].items.insert(moving, at: min(targetIdx, pages[anchorLoc.pageIndex].items.count))

        pages = reflowOverflow(pages: pages, itemsPerPage: max(1, itemsPerPage))
        pages.removeAll { $0.items.isEmpty }
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Moves an item within the same page or across pages, reflowing overflows and dropping empty pages.
    public static func moveItem(
        in layout: GridLayout,
        fromPage: Int,
        fromIndex: Int,
        toPage: Int,
        toIndex: Int,
        itemsPerPage: Int
    ) -> GridLayout {
        var pages = layout.pages
        guard pages.indices.contains(fromPage),
              pages[fromPage].items.indices.contains(fromIndex) else {
            return layout
        }

        let capacity = max(1, itemsPerPage)
        let moving = pages[fromPage].items.remove(at: fromIndex)

        let targetPage = max(0, toPage)
        while targetPage >= pages.count {
            pages.append(GridPage(items: []))
        }

        let clampedIndex = min(max(0, toIndex), pages[targetPage].items.count)
        pages[targetPage].items.insert(moving, at: clampedIndex)

        pages = reflowOverflow(pages: pages, itemsPerPage: capacity)
        pages.removeAll { $0.items.isEmpty }
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Computes the default folder name when two apps are manually merged:
    /// uses the shared category display name if both belong to the same category, otherwise "新建文件夹".
    public static func suggestedFolderName(
        for first: AppCategory,
        and second: AppCategory
    ) -> String {
        first == second ? first.displayName : "新建文件夹"
    }

    /// Merges `draggedAppKey` onto `targetAppKey` to create a new folder in place of `targetAppKey`.
    public static func createFolder(
        in layout: GridLayout,
        draggedAppKey: String,
        ontoAppKey targetAppKey: String,
        defaultName: String = "新建文件夹"
    ) -> (layout: GridLayout, folderID: UUID?) {
        guard draggedAppKey != targetAppKey else {
            return (layout, nil)
        }

        var pages = layout.pages
        guard let draggedLocation = findTopLevelApp(key: draggedAppKey, in: pages),
              findTopLevelApp(key: targetAppKey, in: pages) != nil else {
            return (layout, nil)
        }

        pages[draggedLocation.pageIndex].items.remove(at: draggedLocation.itemIndex)

        guard let targetLocation = findTopLevelApp(key: targetAppKey, in: pages) else {
            return (layout, nil)
        }

        let folder = FolderItem(
            id: UUID(),
            name: defaultName,
            appKeys: [targetAppKey, draggedAppKey]
        )
        pages[targetLocation.pageIndex].items[targetLocation.itemIndex] = .folder(folder)
        pages.removeAll { $0.items.isEmpty }

        return (
            GridLayout(
                schemaVersion: layout.schemaVersion,
                pages: pages,
                recentlyRemoved: layout.recentlyRemoved
            ),
            folder.id
        )
    }

    /// Moves a top-level app into an existing folder.
    public static func addAppToFolder(
        in layout: GridLayout,
        appKey: String,
        folderID: UUID
    ) -> GridLayout {
        var pages = layout.pages
        guard let appLocation = findTopLevelApp(key: appKey, in: pages),
              findFolder(id: folderID, in: pages) != nil else {
            return layout
        }

        pages[appLocation.pageIndex].items.remove(at: appLocation.itemIndex)

        guard let folderLoc = findFolder(id: folderID, in: pages),
              case .folder(var folder) = pages[folderLoc.pageIndex].items[folderLoc.itemIndex] else {
            return layout
        }

        if !folder.appKeys.contains(appKey) {
            folder.appKeys.append(appKey)
            if folder.sourceCategory != nil {
                folder.isLocked = true
            }
        }
        pages[folderLoc.pageIndex].items[folderLoc.itemIndex] = .folder(folder)
        pages.removeAll { $0.items.isEmpty }
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Removes an app from a folder and places it back on the grid. Dissolves the folder automatically if empty.
    public static func removeAppFromFolder(
        in layout: GridLayout,
        appKey: String,
        folderID: UUID,
        targetPageIndex: Int? = nil,
        targetItemIndex: Int? = nil,
        itemsPerPage: Int
    ) -> GridLayout {
        var pages = layout.pages
        guard let folderLoc = findFolder(id: folderID, in: pages),
              case .folder(var folder) = pages[folderLoc.pageIndex].items[folderLoc.itemIndex],
              let keyIdx = folder.appKeys.firstIndex(of: appKey) else {
            return layout
        }

        folder.appKeys.remove(at: keyIdx)
        if folder.sourceCategory != nil {
            folder.isLocked = true
        }
        if folder.appKeys.isEmpty {
            pages[folderLoc.pageIndex].items.remove(at: folderLoc.itemIndex)
        } else {
            pages[folderLoc.pageIndex].items[folderLoc.itemIndex] = .folder(folder)
        }

        let insertPage = max(0, targetPageIndex ?? folderLoc.pageIndex)
        while insertPage >= pages.count {
            pages.append(GridPage(items: []))
        }
        let defaultIdx = min(folderLoc.itemIndex + (folder.appKeys.isEmpty ? 0 : 1), pages[insertPage].items.count)
        let insertIdx = min(max(0, targetItemIndex ?? defaultIdx), pages[insertPage].items.count)
        pages[insertPage].items.insert(.app(key: appKey), at: insertIdx)

        pages = reflowOverflow(pages: pages, itemsPerPage: max(1, itemsPerPage))
        pages.removeAll { $0.items.isEmpty }
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Renames a folder if found. Empty names are ignored.
    public static func renameFolder(
        in layout: GridLayout,
        folderID: UUID,
        newName: String
    ) -> GridLayout {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return layout }

        var pages = layout.pages
        guard let loc = findFolder(id: folderID, in: pages),
              case .folder(var folder) = pages[loc.pageIndex].items[loc.itemIndex] else {
            return layout
        }
        if folder.name != trimmed {
            folder.name = trimmed
            if folder.sourceCategory != nil {
                folder.isLocked = true
            }
        }
        pages[loc.pageIndex].items[loc.itemIndex] = .folder(folder)
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Reorders an app inside an existing folder.
    public static func reorderAppInFolder(
        in layout: GridLayout,
        folderID: UUID,
        fromIndex: Int,
        toIndex: Int
    ) -> GridLayout {
        var pages = layout.pages
        guard let loc = findFolder(id: folderID, in: pages),
              case .folder(var folder) = pages[loc.pageIndex].items[loc.itemIndex],
              folder.appKeys.indices.contains(fromIndex) else {
            return layout
        }
        let clampedTarget = min(max(0, toIndex), folder.appKeys.count - 1)
        guard fromIndex != clampedTarget else { return layout }
        let moving = folder.appKeys.remove(at: fromIndex)
        folder.appKeys.insert(moving, at: clampedTarget)
        pages[loc.pageIndex].items[loc.itemIndex] = .folder(folder)
        return GridLayout(
            schemaVersion: layout.schemaVersion,
            pages: pages,
            recentlyRemoved: layout.recentlyRemoved
        )
    }

    /// Finds a folder by ID anywhere in the layout.
    public static func folder(withID folderID: UUID, in layout: GridLayout) -> FolderItem? {
        for page in layout.pages {
            for item in page.items {
                if case .folder(let folder) = item, folder.id == folderID {
                    return folder
                }
            }
        }
        return nil
    }

    /// Finds the page index and item index of a top-level item by its stable `GridItem.id`.
    public static func locateItem(id: String, in layout: GridLayout) -> (pageIndex: Int, itemIndex: Int)? {
        for (pIdx, page) in layout.pages.enumerated() {
            for (iIdx, item) in page.items.enumerated() {
                if item.id == id {
                    return (pIdx, iIdx)
                }
            }
        }
        return nil
    }

    /// Collects all app keys present across all pages and folders, in layout order.
    public static func allAppKeys(in layout: GridLayout) -> [String] {
        var result: [String] = []
        for page in layout.pages {
            for item in page.items {
                switch item {
                case .app(let key):
                    result.append(key)
                case .folder(let folder):
                    result.append(contentsOf: folder.appKeys)
                }
            }
        }
        return result
    }

    // MARK: - Private helpers

    private static func restoreApp(
        _ appKey: String,
        using placement: RemovedAppPlacement,
        into pages: inout [GridPage]
    ) {
        if let folderID = placement.folderID {
            if let loc = findFolder(id: folderID, in: pages),
               case .folder(var folder) = pages[loc.pageIndex].items[loc.itemIndex] {
                if !folder.appKeys.contains(appKey) {
                    let insertIndex: Int
                    if let prevKey = placement.previousFolderAppKey,
                       let prevIdx = folder.appKeys.firstIndex(of: prevKey) {
                        insertIndex = prevIdx + 1
                    } else if let nextKey = placement.nextFolderAppKey,
                              let nextIdx = folder.appKeys.firstIndex(of: nextKey) {
                        insertIndex = nextIdx
                    } else {
                        insertIndex = min(max(0, placement.indexInFolder ?? folder.appKeys.count), folder.appKeys.count)
                    }
                    folder.appKeys.insert(appKey, at: insertIndex)
                    pages[loc.pageIndex].items[loc.itemIndex] = .folder(folder)
                }
                return
            }

            // Folder had dissolved while its members were temporarily missing; recreate it in place.
            let recreated = FolderItem(
                id: folderID,
                name: placement.folderName ?? "新建文件夹",
                appKeys: [appKey],
                sourceCategory: placement.folderSourceCategory,
                isLocked: placement.folderIsLocked ?? false
            )
            insertTopLevelItem(.folder(recreated), using: placement, into: &pages)
            return
        }

        insertTopLevelItem(.app(key: appKey), using: placement, into: &pages)
    }

    private static func insertIntoUnlockedAutoFolder(
        appKey: String,
        category: AppCategory,
        in pages: inout [GridPage]
    ) -> Bool {
        for pIdx in pages.indices {
            for iIdx in pages[pIdx].items.indices {
                if case .folder(var folder) = pages[pIdx].items[iIdx],
                   folder.sourceCategory == category,
                   !folder.isLocked,
                   folder.appKeys.count < SmartOrganizeEngine.maxAppsPerFolder {
                    if !folder.appKeys.contains(appKey) {
                        folder.appKeys.append(appKey)
                        pages[pIdx].items[iIdx] = .folder(folder)
                    }
                    return true
                }
            }
        }
        return false
    }

    private static func insertTopLevelItem(
        _ item: GridItem,
        using placement: RemovedAppPlacement,
        into pages: inout [GridPage]
    ) {
        if let prevID = placement.previousItemID,
           let prevLoc = locateItem(id: prevID, in: GridLayout(pages: pages)) {
            pages[prevLoc.pageIndex].items.insert(item, at: prevLoc.itemIndex + 1)
            return
        }

        if let nextID = placement.nextItemID,
           let nextLoc = locateItem(id: nextID, in: GridLayout(pages: pages)) {
            pages[nextLoc.pageIndex].items.insert(item, at: nextLoc.itemIndex)
            return
        }

        if let pageIdx = pages.firstIndex(where: { $0.id == placement.pageID }) {
            let idx = min(max(0, placement.itemIndex), pages[pageIdx].items.count)
            pages[pageIdx].items.insert(item, at: idx)
            return
        }

        if pages.indices.contains(placement.pageIndex) {
            let idx = min(max(0, placement.itemIndex), pages[placement.pageIndex].items.count)
            pages[placement.pageIndex].items.insert(item, at: idx)
            return
        }

        // The original page had emptied and been pruned; recreate it at its original position.
        let insertPageIdx = min(max(0, placement.pageIndex), pages.count)
        pages.insert(GridPage(id: placement.pageID, items: [item]), at: insertPageIdx)
    }

    private static func reflowOverflow(pages: [GridPage], itemsPerPage: Int) -> [GridPage] {
        let capacity = max(1, itemsPerPage)
        var result = pages
        var i = 0
        while i < result.count {
            if result[i].items.count > capacity {
                let overflow = Array(result[i].items[capacity...])
                result[i].items = Array(result[i].items[..<capacity])
                if i + 1 < result.count {
                    result[i + 1].items.insert(contentsOf: overflow, at: 0)
                } else {
                    result.append(GridPage(items: overflow))
                }
            }
            i += 1
        }
        return result
    }

    private static func findTopLevelApp(
        key: String,
        in pages: [GridPage]
    ) -> (pageIndex: Int, itemIndex: Int)? {
        for (pIdx, page) in pages.enumerated() {
            for (iIdx, item) in page.items.enumerated() {
                if case .app(let existingKey) = item, existingKey == key {
                    return (pIdx, iIdx)
                }
            }
        }
        return nil
    }

    private static func findFolder(
        id: UUID,
        in pages: [GridPage]
    ) -> (pageIndex: Int, itemIndex: Int)? {
        for (pIdx, page) in pages.enumerated() {
            for (iIdx, item) in page.items.enumerated() {
                if case .folder(let folder) = item, folder.id == id {
                    return (pIdx, iIdx)
                }
            }
        }
        return nil
    }
}

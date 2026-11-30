import Foundation

public enum LayoutEngine {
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
    /// - Removes uninstalled or hidden apps.
    /// - Dissolves empty folders.
    /// - Deduplicates repeated app keys.
    /// - Appends newly installed apps to the last page (creating new pages if needed).
    /// - Reflows pages that exceed `itemsPerPage`.
    public static func reconcile(
        layout: GridLayout,
        installedApps: [AppItem],
        hiddenKeys: Set<String> = [],
        itemsPerPage: Int
    ) -> GridLayout {
        let capacity = max(1, itemsPerPage)
        let visibleAppMap = Dictionary(
            uniqueKeysWithValues: installedApps
                .filter { !hiddenKeys.contains($0.id) }
                .map { ($0.id, $0) }
        )

        var seenKeys: Set<String> = []
        var cleanedPages: [GridPage] = []

        for page in layout.pages {
            var cleanedItems: [GridItem] = []
            for item in page.items {
                switch item {
                case .app(let key):
                    if visibleAppMap[key] != nil, seenKeys.insert(key).inserted {
                        cleanedItems.append(.app(key: key))
                    }
                case .folder(let folder):
                    var validKeys: [String] = []
                    for key in folder.appKeys {
                        if visibleAppMap[key] != nil, seenKeys.insert(key).inserted {
                            validKeys.append(key)
                        }
                    }
                    if !validKeys.isEmpty {
                        cleanedItems.append(
                            .folder(FolderItem(id: folder.id, name: folder.name, appKeys: validKeys))
                        )
                    }
                }
            }
            if !cleanedItems.isEmpty {
                cleanedPages.append(GridPage(id: page.id, items: cleanedItems))
            }
        }

        // Reflow pages that exceed current capacity while keeping explicit page boundaries for non-overflowing pages.
        cleanedPages = reflowOverflow(pages: cleanedPages, itemsPerPage: capacity)

        // Append newly installed apps (not yet placed anywhere in layout) in deterministic order.
        let newApps = installedApps.filter { app in
            !hiddenKeys.contains(app.id) && !seenKeys.contains(app.id)
        }

        for app in newApps {
            if cleanedPages.isEmpty {
                cleanedPages.append(GridPage(items: [.app(key: app.id)]))
            } else if cleanedPages[cleanedPages.count - 1].items.count < capacity {
                cleanedPages[cleanedPages.count - 1].items.append(.app(key: app.id))
            } else {
                cleanedPages.append(GridPage(items: [.app(key: app.id)]))
            }
        }

        return GridLayout(schemaVersion: GridLayout.currentSchemaVersion, pages: cleanedPages)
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
                            .folder(FolderItem(id: folder.id, name: folder.name, appKeys: visibleApps))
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
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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

        return (GridLayout(schemaVersion: layout.schemaVersion, pages: pages), folder.id)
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
        }
        pages[folderLoc.pageIndex].items[folderLoc.itemIndex] = .folder(folder)
        pages.removeAll { $0.items.isEmpty }
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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
        folder.name = trimmed
        pages[loc.pageIndex].items[loc.itemIndex] = .folder(folder)
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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
        return GridLayout(schemaVersion: layout.schemaVersion, pages: pages)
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

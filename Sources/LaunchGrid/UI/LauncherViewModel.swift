import AppKit
import Foundation
import LaunchGridCore
import Observation

@MainActor
@Observable
final class LauncherViewModel {
    private(set) var allApps: [AppItem] = []
    private(set) var appsByKey: [String: AppItem] = [:]
    private(set) var layout: GridLayout = GridLayout()
    private(set) var settings: AppSettings
    private(set) var dimensions: GridDimensions
    private(set) var isScanning: Bool = false
    private(set) var iconWarmupRevision: Int = 0
    private(set) var hotKeyStatus: HotKeyStatus = .unregistered

    var searchQuery: String = "" {
        didSet {
            if oldValue != searchQuery {
                if !searchQuery.isEmpty, openFolderID != nil {
                    openFolderID = nil
                }
                updateSearchSelection()
            }
        }
    }

    var currentPage: Int = 0
    /// Live horizontal offset during trackpad swipe gesture (in points).
    var pageSwipeOffset: CGFloat = 0
    /// Keyboard-selected index on the current page (or within search results when searching).
    var selectedIndex: Int? = nil
    /// Currently open folder overlay ID, if any.
    var openFolderID: UUID? = nil
    /// Tracks whether a folder name field is currently being edited (prevents global Return/Esc from closing launcher).
    var isEditingFolderName: Bool = false

    let iconCache: IconCache
    private let store: LayoutStore
    private let scanner: AppScanner
    private var watcher: DirectoryWatcher?
    private var hasLoadedPersistedLayout = false
    private var lastScreenSize: CGSize

    var onRequestClose: (() -> Void)?
    var onAppLaunched: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onHotKeyConfigChanged: ((HotKeyConfig) -> HotKeyStatus)?
    var onRequestMoveToTrash: ((AppItem) -> Void)?

    init(
        store: LayoutStore = LayoutStore(),
        iconCache: IconCache = .shared
    ) {
        self.store = store
        self.iconCache = iconCache
        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings

        let screenFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
        self.lastScreenSize = screenFrame.size
        self.dimensions = GridDimensions.calculate(
            screenWidth: Double(screenFrame.width),
            screenHeight: Double(screenFrame.height),
            settings: loadedSettings
        )

        var excluded: Set<String> = ["com.launchgrid.app"]
        if let myBundleID = Bundle.main.bundleIdentifier {
            excluded.insert(myBundleID)
        }
        self.scanner = AppScanner(
            searchDirectories: AppScanner.defaultDirectories,
            maxSubdirectoryDepth: 1,
            excludedBundleIdentifiers: excluded
        )

        setupWatcher()
    }

    // MARK: - Computed state

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var searchResults: [AppItem] {
        guard isSearching else { return [] }
        let hidden = Set(settings.hiddenAppKeys)
        let visibleApps = allApps.filter { !hidden.contains($0.id) }
        return AppSearchEngine.search(query: searchQuery, in: visibleApps)
    }

    var pageCount: Int {
        max(1, layout.pages.count)
    }

    var currentPageItems: [LaunchGridCore.GridItem] {
        guard layout.pages.indices.contains(currentPage) else { return [] }
        return layout.pages[currentPage].items
    }

    var openFolder: FolderItem? {
        guard let openFolderID else { return nil }
        return LayoutEngine.folder(withID: openFolderID, in: layout)
    }

    var hiddenAppKeysSet: Set<String> {
        Set(settings.hiddenAppKeys)
    }

    // MARK: - Lifecycle & Scanning

    func initialLoadAndWarmup() async {
        await refreshApps()
    }

    func refreshApps() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let scanner = self.scanner
        let scanned = await Task.detached(priority: .userInitiated) {
            scanner.scan()
        }.value

        self.allApps = scanned
        self.appsByKey = Dictionary(uniqueKeysWithValues: scanned.map { ($0.id, $0) })

        let baseLayout: GridLayout
        if !hasLoadedPersistedLayout {
            baseLayout = store.loadLayout() ?? self.layout
            hasLoadedPersistedLayout = true
        } else {
            baseLayout = self.layout
        }

        let reconciled = LayoutEngine.reconcile(
            layout: baseLayout,
            installedApps: scanned,
            hiddenKeys: hiddenAppKeysSet,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(reconciled, persist: true)

        // Prewarm current page icons immediately, then remaining icons in background
        let currentPageKeys = Set(currentPageItems.flatMap { item -> [String] in
            switch item {
            case .app(let key): return [key]
            case .folder(let folder): return Array(folder.appKeys.prefix(9))
            }
        })
        let priorityApps = scanned.filter { currentPageKeys.contains($0.id) }
        let remainingApps = scanned.filter { !currentPageKeys.contains($0.id) }

        let cache = self.iconCache
        await Task.detached(priority: .userInitiated) {
            await cache.prewarm(apps: priorityApps)
        }.value
        self.iconWarmupRevision &+= 1

        if !remainingApps.isEmpty {
            Task.detached(priority: .utility) { [weak self] in
                await cache.prewarm(apps: remainingApps)
                await MainActor.run {
                    self?.iconWarmupRevision &+= 1
                }
            }
        }
    }

    func updateScreenSize(_ size: CGSize) {
        lastScreenSize = size
        let nextDimensions = GridDimensions.calculate(
            screenWidth: Double(size.width),
            screenHeight: Double(size.height),
            settings: settings
        )
        guard nextDimensions != dimensions else { return }
        dimensions = nextDimensions
        let reconciled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: allApps,
            hiddenKeys: hiddenAppKeysSet,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(reconciled, persist: false)
    }

    func prepareForShow(screenSize: CGSize) {
        updateScreenSize(screenSize)
        searchQuery = ""
        pageSwipeOffset = 0
        selectedIndex = nil
        openFolderID = nil
        isEditingFolderName = false
        if currentPage >= pageCount {
            currentPage = max(0, pageCount - 1)
        }
    }

    // MARK: - Settings Mutations

    func updateHotKeyStatus(_ status: HotKeyStatus) {
        self.hotKeyStatus = status
    }

    func updateHotKey(_ config: HotKeyConfig) {
        settings.hotKey = config
        try? store.saveSettings(settings)
        if let onHotKeyConfigChanged {
            hotKeyStatus = onHotKeyConfigChanged(config)
        }
    }

    func updateIconSize(_ iconSize: Double) {
        let clamped = min(max(iconSize, 56), 120)
        guard abs(settings.iconSize - clamped) > 0.1 else { return }
        settings.iconSize = clamped
        try? store.saveSettings(settings)
        recalculateDimensions()
    }

    func updateGridMode(_ mode: GridDimensionsMode) {
        guard settings.gridMode != mode else { return }
        settings.gridMode = mode
        try? store.saveSettings(settings)
        recalculateDimensions()
        let reconciled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: allApps,
            hiddenKeys: hiddenAppKeysSet,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(reconciled, persist: true)
    }

    func setAppHidden(_ key: String, hidden: Bool) {
        var set = hiddenAppKeysSet
        if hidden {
            set.insert(key)
        } else {
            set.remove(key)
        }
        settings.hiddenAppKeys = Array(set).sorted()
        try? store.saveSettings(settings)

        let reconciled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: allApps,
            hiddenKeys: set,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(reconciled, persist: true)
    }

    func showAllHiddenApps() {
        guard !settings.hiddenAppKeys.isEmpty else { return }
        settings.hiddenAppKeys = []
        try? store.saveSettings(settings)

        let reconciled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: allApps,
            hiddenKeys: [],
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(reconciled, persist: true)
    }

    func resetLayout() {
        openFolderID = nil
        isEditingFolderName = false
        let fresh = LayoutEngine.buildDefaultLayout(
            apps: allApps,
            hiddenKeys: hiddenAppKeysSet,
            itemsPerPage: dimensions.itemsPerPage
        )
        currentPage = 0
        applyLayoutUpdate(fresh, persist: true)
    }

    // MARK: - Drag & Drop and Folder Operations

    func moveTopLevelItem(itemID: String, toPage: Int, toIndex: Int) {
        guard let loc = LayoutEngine.locateItem(id: itemID, in: layout) else { return }
        let updated = LayoutEngine.moveItem(
            in: layout,
            fromPage: loc.pageIndex,
            fromIndex: loc.itemIndex,
            toPage: toPage,
            toIndex: toIndex,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(updated, persist: true)
        if let newLoc = LayoutEngine.locateItem(id: itemID, in: updated) {
            currentPage = newLoc.pageIndex
        }
    }

    @discardableResult
    func mergeAppsIntoFolder(draggedAppKey: String, ontoAppKey targetAppKey: String) -> UUID? {
        let result = LayoutEngine.createFolder(
            in: layout,
            draggedAppKey: draggedAppKey,
            ontoAppKey: targetAppKey,
            defaultName: "新建文件夹"
        )
        guard let folderID = result.folderID else { return nil }
        applyLayoutUpdate(result.layout, persist: true)
        return folderID
    }

    func addAppToFolder(appKey: String, folderID: UUID) {
        let updated = LayoutEngine.addAppToFolder(
            in: layout,
            appKey: appKey,
            folderID: folderID
        )
        applyLayoutUpdate(updated, persist: true)
    }

    func openFolder(_ id: UUID) {
        guard LayoutEngine.folder(withID: id, in: layout) != nil else { return }
        openFolderID = id
        isEditingFolderName = false
    }

    func closeFolder() {
        openFolderID = nil
        isEditingFolderName = false
    }

    func renameFolder(id: UUID, newName: String) {
        let updated = LayoutEngine.renameFolder(in: layout, folderID: id, newName: newName)
        applyLayoutUpdate(updated, persist: true)
    }

    func reorderAppInFolder(folderID: UUID, fromIndex: Int, toIndex: Int) {
        let updated = LayoutEngine.reorderAppInFolder(
            in: layout,
            folderID: folderID,
            fromIndex: fromIndex,
            toIndex: toIndex
        )
        applyLayoutUpdate(updated, persist: true)
    }

    func removeAppFromFolder(
        appKey: String,
        folderID: UUID,
        targetPageIndex: Int? = nil,
        targetItemIndex: Int? = nil
    ) {
        let updated = LayoutEngine.removeAppFromFolder(
            in: layout,
            appKey: appKey,
            folderID: folderID,
            targetPageIndex: targetPageIndex ?? currentPage,
            targetItemIndex: targetItemIndex,
            itemsPerPage: dimensions.itemsPerPage
        )
        applyLayoutUpdate(updated, persist: true)
    }

    // MARK: - Launching

    func launchApp(_ app: AppItem) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
        onAppLaunched?()
    }

    func revealInFinder(_ app: AppItem) {
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
        onAppLaunched?()
    }

    func requestMoveToTrash(_ app: AppItem) {
        guard AppActionPolicy.canMoveToTrash(url: app.url) else { return }
        onRequestMoveToTrash?(app)
    }

    func didTrashApp(_ app: AppItem) async {
        iconCache.invalidate(key: app.id)
        await refreshApps()
    }

    func launchSelectedOrFirst() {
        if openFolderID != nil {
            if let folder = openFolder,
               let firstKey = folder.appKeys.first,
               let app = appsByKey[firstKey] {
                launchApp(app)
            }
            return
        }

        if isSearching {
            let results = searchResults
            guard !results.isEmpty else { return }
            let idx = min(max(0, selectedIndex ?? 0), results.count - 1)
            launchApp(results[idx])
            return
        }

        let items = currentPageItems
        guard !items.isEmpty else { return }
        let idx = min(max(0, selectedIndex ?? 0), items.count - 1)
        switch items[idx] {
        case .app(let key):
            if let app = appsByKey[key] {
                launchApp(app)
            }
        case .folder(let folder):
            openFolder(folder.id)
        }
    }

    // MARK: - Paging & Keyboard Navigation

    func goToPage(_ target: Int) {
        let clamped = min(max(0, target), pageCount - 1)
        currentPage = clamped
        pageSwipeOffset = 0
        if selectedIndex != nil {
            selectedIndex = currentPageItems.isEmpty ? nil : 0
        }
    }

    func nextPage() {
        guard !isSearching, openFolderID == nil, currentPage < pageCount - 1 else { return }
        goToPage(currentPage + 1)
    }

    func previousPage() {
        guard !isSearching, openFolderID == nil, currentPage > 0 else { return }
        goToPage(currentPage - 1)
    }

    func handleArrowKey(_ direction: ArrowDirection) {
        guard openFolderID == nil else { return }
        if isSearching {
            moveSelectionInSearch(direction)
        } else {
            moveSelectionInGrid(direction)
        }
    }

    enum ArrowDirection {
        case left, right, up, down
    }

    // MARK: - Private Helpers

    private func recalculateDimensions() {
        dimensions = GridDimensions.calculate(
            screenWidth: Double(lastScreenSize.width),
            screenHeight: Double(lastScreenSize.height),
            settings: settings
        )
    }

    private func applyLayoutUpdate(_ nextLayout: GridLayout, persist: Bool) {
        self.layout = nextLayout
        if currentPage >= max(1, nextLayout.pages.count) {
            currentPage = max(0, nextLayout.pages.count - 1)
        }
        if let openID = openFolderID, LayoutEngine.folder(withID: openID, in: nextLayout) == nil {
            openFolderID = nil
            isEditingFolderName = false
        }
        if persist {
            try? store.saveLayout(nextLayout)
        }
    }

    private func updateSearchSelection() {
        if isSearching {
            selectedIndex = searchResults.isEmpty ? nil : 0
        } else {
            selectedIndex = nil
        }
    }

    private func moveSelectionInSearch(_ direction: ArrowDirection) {
        let count = searchResults.count
        guard count > 0 else {
            selectedIndex = nil
            return
        }
        let cols = dimensions.columns
        let current = selectedIndex ?? 0
        let next: Int
        switch direction {
        case .left:
            next = max(0, current - 1)
        case .right:
            next = min(count - 1, current + 1)
        case .up:
            next = max(0, current - cols)
        case .down:
            next = min(count - 1, current + cols)
        }
        selectedIndex = next
    }

    private func moveSelectionInGrid(_ direction: ArrowDirection) {
        let items = currentPageItems
        guard !items.isEmpty else { return }

        guard let current = selectedIndex else {
            switch direction {
            case .left:
                previousPage()
            case .right:
                nextPage()
            case .down:
                selectedIndex = 0
            case .up:
                selectedIndex = items.count - 1
            }
            return
        }

        let cols = dimensions.columns
        switch direction {
        case .left:
            if current > 0 {
                selectedIndex = current - 1
            } else if currentPage > 0 {
                currentPage -= 1
                selectedIndex = max(0, currentPageItems.count - 1)
            }
        case .right:
            if current + 1 < items.count {
                selectedIndex = current + 1
            } else if currentPage + 1 < pageCount {
                currentPage += 1
                selectedIndex = 0
            }
        case .up:
            if current - cols >= 0 {
                selectedIndex = current - cols
            }
        case .down:
            if current + cols < items.count {
                selectedIndex = current + cols
            } else if current / cols < (items.count - 1) / cols {
                selectedIndex = items.count - 1
            }
        }
    }

    // MARK: - Directory Watcher

    private func setupWatcher() {
        let watcher = DirectoryWatcher(directories: AppScanner.defaultDirectories) { [weak self] in
            Task { @MainActor [weak self] in
                await self?.refreshApps()
            }
        }
        watcher.start()
        self.watcher = watcher
    }
}

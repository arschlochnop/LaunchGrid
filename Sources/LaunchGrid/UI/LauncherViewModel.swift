import AppKit
import Foundation
import LaunchGridCore
import Observation

/// State of the in-launcher "move to Trash" confirmation overlay.
struct TrashConfirmationState: Equatable {
    let app: AppItem
    var phase: TrashConfirmationPhase
    var errorMessage: String?
}

/// Ephemeral undo toast shown after hiding an app from a context menu.
struct HiddenAppUndoToast: Equatable {
    let appKey: String
    let displayName: String
}

@MainActor
@Observable
final class LauncherViewModel {
    private(set) var allApps: [AppItem] = []
    private(set) var appsByKey: [String: AppItem] = [:]
    /// Read-only display projection for the current monitor and hidden app filters.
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
                    closeFolder()
                }
                updateSearchSelection()
            }
        }
    }

    var currentPage: Int = 0
    /// Active category filter pill below the search bar (never mutates `layout.json`).
    private(set) var selectedCategoryFilter: LauncherCategoryFilter = .all
    /// Precomputed list of non-empty category filters updated on scan or hidden-app changes.
    private(set) var availableCategoryFilters: [LauncherCategoryFilter] = [.all]
    /// Live horizontal offset during trackpad/wheel swipe gesture (in points).
    var pageSwipeOffset: CGFloat = 0
    /// Keyboard-selected index on the current page (or within search results when searching).
    var selectedIndex: Int? = nil
    /// Currently open folder overlay ID, if any.
    var openFolderID: UUID? = nil
    /// Keyboard-selected index inside the currently open folder (4-column grid).
    var folderSelectedIndex: Int? = nil
    /// Tracks whether a folder name field is currently being edited (prevents global Return/Esc interception).
    var isEditingFolderName: Bool = false
    /// App awaiting "move to Trash" confirmation. While non-nil the overlay is modal: the window
    /// controller swallows every key, scroll and swipe, and the launcher does not auto-hide.
    private(set) var trashConfirmation: TrashConfirmationState?
    /// Brief toast allowing one-click undo immediately after hiding an app via right-click menu.
    private(set) var hideUndoToast: HiddenAppUndoToast?
    /// Available layout snapshots created before Smart Organize runs (newest first, up to 5).
    private(set) var layoutSnapshots: [LayoutSnapshot] = []
    /// Local launch frequency and recency records stored separately in `usage-stats.json`.
    private(set) var usageSnapshot: AppUsageSnapshot

    let iconCache: IconCache
    private let store: LayoutStore
    private let usageStore: UsageStore
    private let excludedBundleIdentifiers: Set<String>
    private var watcher: DirectoryWatcher?
    private var workspaceLaunchObserver: NSObjectProtocol?
    private var hideUndoDismissTask: Task<Void, Never>?

    /// Persisted canonical layout preserving hidden apps' exact slots and primary-screen page structure.
    private var canonicalLayout: GridLayout = GridLayout()
    private var hasLoadedPersistedLayout = false
    private var pendingRefresh = false
    private var lastScreenSize: CGSize
    private var canonicalScreenSize: CGSize

    var onRequestClose: (() -> Void)?
    var onAppLaunched: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onRequestOpenSmartOrganize: (() -> Void)?
    var onHotKeyConfigChanged: ((HotKeyConfig) -> HotKeyStatus)?
    var onHotCornerChanged: ((HotCorner) -> Void)?
    var onRestorePanelFocus: (() -> Void)?

    init(
        store: LayoutStore = LayoutStore(),
        iconCache: IconCache = .shared
    ) {
        self.store = store
        self.usageStore = UsageStore(baseDirectory: store.baseDirectory)
        self.usageSnapshot = usageStore.load()
        self.iconCache = iconCache
        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings

        let primaryFrame = NSScreen.screens.first?.frame ?? NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
        self.canonicalScreenSize = primaryFrame.size
        self.lastScreenSize = primaryFrame.size
        self.dimensions = GridDimensions.calculate(
            screenWidth: Double(primaryFrame.width),
            screenHeight: Double(primaryFrame.height),
            settings: loadedSettings
        )

        var excluded: Set<String> = ["com.launchgrid.app"]
        if let myBundleID = Bundle.main.bundleIdentifier {
            excluded.insert(myBundleID)
        }
        self.excludedBundleIdentifiers = excluded
        self.layoutSnapshots = store.listSnapshots()

        setupWatcher()
        setupWorkspaceLaunchObserver()
    }

    isolated deinit {
        if let observer = workspaceLaunchObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            workspaceLaunchObserver = nil
        }
    }

    private func makeScanner() -> AppScanner {
        let categorizer = AppCategorizer(
            dataDirectory: store.baseDirectory,
            rawUserOverrides: settings.categoryOverrides
        )
        return AppScanner(
            searchDirectories: AppScanner.defaultDirectories,
            maxSubdirectoryDepth: 1,
            excludedBundleIdentifiers: excludedBundleIdentifiers,
            categorizer: categorizer
        )
    }

    // MARK: - Computed state

    var isSearching: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var isFilteringByCategory: Bool {
        selectedCategoryFilter != .all
    }

    /// True whenever the launcher should render the flat grid (either searching or viewing a category tab).
    var isShowingFlatGrid: Bool {
        isSearching || isFilteringByCategory
    }

    var visibleApps: [AppItem] {
        let hidden = hiddenAppKeysSet
        return allApps.filter { !hidden.contains($0.id) }
    }

    var flatGridApps: [AppItem] {
        guard isShowingFlatGrid else { return [] }
        return CategoryFilterEngine.filteredApps(
            from: visibleApps,
            filter: selectedCategoryFilter,
            query: searchQuery,
            usageRecords: usageSnapshot.records
        )
    }

    var usageRecordCount: Int {
        usageSnapshot.records.count
    }

    var searchResults: [AppItem] {
        flatGridApps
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

    var dataDirectoryURL: URL {
        store.baseDirectory
    }

    private var canonicalItemsPerPage: Int {
        GridDimensions.calculate(
            screenWidth: Double(canonicalScreenSize.width),
            screenHeight: Double(canonicalScreenSize.height),
            settings: settings
        ).itemsPerPage
    }

    // MARK: - Lifecycle & Scanning

    func initialLoadAndWarmup() async {
        await refreshApps()
    }

    /// Scans application directories and coalesces concurrent triggers so no FSEvent change during a scan is dropped.
    func refreshApps() async {
        if isScanning {
            pendingRefresh = true
            return
        }
        isScanning = true
        defer { isScanning = false }

        repeat {
            pendingRefresh = false
            await performSingleRefresh()
        } while pendingRefresh
    }

    private func performSingleRefresh() async {
        let scanner = makeScanner()
        let scanned = await Task.detached(priority: .userInitiated) {
            scanner.scan()
        }.value

        self.allApps = scanned
        self.appsByKey = Dictionary(uniqueKeysWithValues: scanned.map { ($0.id, $0) })

        let baseCanonical: GridLayout
        if !hasLoadedPersistedLayout {
            baseCanonical = store.loadLayout() ?? self.canonicalLayout
            hasLoadedPersistedLayout = true
        } else {
            baseCanonical = self.canonicalLayout
        }

        // Reconcile canonical layout WITHOUT stripping hidden apps so un-hiding restores exact slots
        let reconciledCanonical = LayoutEngine.reconcile(
            layout: baseCanonical,
            installedApps: scanned,
            hiddenKeys: [],
            itemsPerPage: canonicalItemsPerPage,
            autoGroupNewApps: settings.autoGroupNewApps
        )
        applyCanonicalUpdate(reconciledCanonical, persist: true)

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

    /// Updates the display projection for the target monitor without mutating or persisting canonical layout.
    func updateScreenSize(_ size: CGSize) {
        lastScreenSize = size
        let nextDimensions = GridDimensions.calculate(
            screenWidth: Double(size.width),
            screenHeight: Double(size.height),
            settings: settings
        )
        guard nextDimensions != dimensions else { return }
        dimensions = nextDimensions
        rebuildDisplayLayout()
    }

    func prepareForShow(screenSize: CGSize) {
        updateScreenSize(screenSize)
        selectedCategoryFilter = .all
        searchQuery = ""
        pageSwipeOffset = 0
        selectedIndex = nil
        openFolderID = nil
        folderSelectedIndex = nil
        isEditingFolderName = false
        dismissHideUndoToast()
        // Drop an unanswered confirmation, but keep an in-flight move or an unread error so the
        // outcome is never lost by hiding and reopening the launcher.
        if trashConfirmation?.phase == .confirming {
            trashConfirmation = nil
        }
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

    func updateHotCorner(_ corner: HotCorner) {
        guard settings.hotCorner != corner else { return }
        settings.hotCorner = corner
        try? store.saveSettings(settings)
        onHotCornerChanged?(corner)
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

        // When user explicitly changes fixed grid dimensions, reflow canonical layout accordingly
        let reconciled = LayoutEngine.reconcile(
            layout: canonicalLayout,
            installedApps: allApps,
            hiddenKeys: [],
            itemsPerPage: canonicalItemsPerPage
        )
        applyCanonicalUpdate(reconciled, persist: true)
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
        // Canonical layout retains original position; just re-project visible display layout!
        rebuildDisplayLayout()
        if openFolderID != nil && openFolder == nil {
            closeFolder()
        }
    }

    func hideAppWithUndo(_ app: AppItem) {
        setAppHidden(app.id, hidden: true)
        hideUndoDismissTask?.cancel()
        hideUndoToast = HiddenAppUndoToast(appKey: app.id, displayName: app.displayName)
        hideUndoDismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard !Task.isCancelled else { return }
            self?.hideUndoToast = nil
        }
    }

    func undoHideApp() {
        guard let toast = hideUndoToast else { return }
        dismissHideUndoToast()
        setAppHidden(toast.appKey, hidden: false)
    }

    func dismissHideUndoToast() {
        hideUndoDismissTask?.cancel()
        hideUndoDismissTask = nil
        hideUndoToast = nil
    }

    func showAllHiddenApps() {
        guard !settings.hiddenAppKeys.isEmpty else { return }
        settings.hiddenAppKeys = []
        try? store.saveSettings(settings)
        rebuildDisplayLayout()
    }

    func updateAutoGroupNewApps(_ enabled: Bool) {
        guard settings.autoGroupNewApps != enabled else { return }
        settings.autoGroupNewApps = enabled
        try? store.saveSettings(settings)
    }

    func refreshLayoutSnapshots() {
        layoutSnapshots = store.listSnapshots()
    }

    func makeSmartOrganizePlan(scope: SmartOrganizeScope) -> SmartOrganizePlan {
        SmartOrganizeEngine.makePlan(
            from: canonicalLayout,
            appsByKey: appsByKey,
            scope: scope
        )
    }

    func applySmartOrganize(
        plan: SmartOrganizePlan,
        excludedGroupIDs: Set<UUID> = [],
        excludedAppKeys: Set<String> = []
    ) {
        closeFolder()
        let reason = plan.scope == .ungroupedOnly ? "智能整理前（未归类）" : "智能整理前（全量）"
        _ = try? store.saveSnapshot(canonicalLayout, reason: reason)
        layoutSnapshots = store.listSnapshots()

        let organized = SmartOrganizeEngine.apply(
            plan: plan,
            to: canonicalLayout,
            itemsPerPage: canonicalItemsPerPage,
            excludedGroupIDs: excludedGroupIDs,
            excludedAppKeys: excludedAppKeys
        )
        selectedCategoryFilter = .all
        currentPage = 0
        applyCanonicalUpdate(organized, persist: true)
    }

    func restoreLayoutSnapshot(_ snapshot: LayoutSnapshot) {
        closeFolder()
        let reconciled = LayoutEngine.reconcile(
            layout: snapshot.layout,
            installedApps: allApps,
            hiddenKeys: [],
            itemsPerPage: canonicalItemsPerPage,
            autoGroupNewApps: false
        )
        selectedCategoryFilter = .all
        currentPage = 0
        applyCanonicalUpdate(reconciled, persist: true)
    }

    func resetLayout() {
        closeFolder()
        let fresh = LayoutEngine.buildDefaultLayout(
            apps: allApps,
            hiddenKeys: [],
            itemsPerPage: canonicalItemsPerPage
        )
        currentPage = 0
        applyCanonicalUpdate(fresh, persist: true)
    }

    /// Reloads settings and layout from disk (e.g. immediately after importing a backup JSON).
    func reloadFromStore() {
        closeFolder()
        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings
        if let onHotKeyConfigChanged {
            hotKeyStatus = onHotKeyConfigChanged(loadedSettings.hotKey)
        }
        onHotCornerChanged?(loadedSettings.hotCorner)
        recalculateDimensions()

        let loadedCanonical = store.loadLayout() ?? GridLayout()
        hasLoadedPersistedLayout = true
        let reconciled = LayoutEngine.reconcile(
            layout: loadedCanonical,
            installedApps: allApps,
            hiddenKeys: [],
            itemsPerPage: canonicalItemsPerPage
        )
        applyCanonicalUpdate(reconciled, persist: true)
    }

    // MARK: - Drag & Drop and Folder Operations

    func moveTopLevelItemRelativeToAnchor(
        itemID: String,
        anchorID: String,
        placeAfter: Bool
    ) {
        let updated = LayoutEngine.moveItemRelativeToAnchor(
            in: canonicalLayout,
            itemID: itemID,
            anchorID: anchorID,
            placeAfter: placeAfter,
            itemsPerPage: canonicalItemsPerPage
        )
        applyCanonicalUpdate(updated, persist: true)
        if let displayLoc = LayoutEngine.locateItem(id: itemID, in: layout) {
            currentPage = displayLoc.pageIndex
        }
    }

    func moveTopLevelItem(itemID: String, toPage: Int, toIndex: Int) {
        guard let loc = LayoutEngine.locateItem(id: itemID, in: canonicalLayout) else { return }
        let updated = LayoutEngine.moveItem(
            in: canonicalLayout,
            fromPage: loc.pageIndex,
            fromIndex: loc.itemIndex,
            toPage: toPage,
            toIndex: toIndex,
            itemsPerPage: canonicalItemsPerPage
        )
        applyCanonicalUpdate(updated, persist: true)
        if let displayLoc = LayoutEngine.locateItem(id: itemID, in: layout) {
            currentPage = displayLoc.pageIndex
        }
    }

    func moveTopLevelItemToNewTrailingPage(itemID: String) {
        let newCanonicalPage = canonicalLayout.pages.count
        moveTopLevelItem(itemID: itemID, toPage: newCanonicalPage, toIndex: 0)
    }

    @discardableResult
    func mergeAppsIntoFolder(draggedAppKey: String, ontoAppKey targetAppKey: String) -> UUID? {
        let folderName: String
        if let draggedApp = appsByKey[draggedAppKey],
           let targetApp = appsByKey[targetAppKey] {
            folderName = LayoutEngine.suggestedFolderName(for: draggedApp.category, and: targetApp.category)
        } else {
            folderName = "新建文件夹"
        }
        let result = LayoutEngine.createFolder(
            in: canonicalLayout,
            draggedAppKey: draggedAppKey,
            ontoAppKey: targetAppKey,
            defaultName: folderName
        )
        guard let folderID = result.folderID else { return nil }
        applyCanonicalUpdate(result.layout, persist: true)
        return folderID
    }

    func addAppToFolder(appKey: String, folderID: UUID) {
        let updated = LayoutEngine.addAppToFolder(
            in: canonicalLayout,
            appKey: appKey,
            folderID: folderID
        )
        applyCanonicalUpdate(updated, persist: true)
    }

    func openFolder(_ id: UUID, selectFirst: Bool = false) {
        guard let folder = LayoutEngine.folder(withID: id, in: layout), !folder.appKeys.isEmpty else { return }
        openFolderID = id
        folderSelectedIndex = selectFirst ? 0 : nil
        isEditingFolderName = false
    }

    func closeFolder() {
        openFolderID = nil
        folderSelectedIndex = nil
        isEditingFolderName = false
    }

    func renameFolder(id: UUID, newName: String) {
        let updated = LayoutEngine.renameFolder(in: canonicalLayout, folderID: id, newName: newName)
        applyCanonicalUpdate(updated, persist: true)
    }

    func reorderAppInFolder(folderID: UUID, fromAppKey: String, toAppKey: String) {
        guard let canonicalFolder = LayoutEngine.folder(withID: folderID, in: canonicalLayout),
              let fromIdx = canonicalFolder.appKeys.firstIndex(of: fromAppKey),
              let toIdx = canonicalFolder.appKeys.firstIndex(of: toAppKey) else {
            return
        }
        let updated = LayoutEngine.reorderAppInFolder(
            in: canonicalLayout,
            folderID: folderID,
            fromIndex: fromIdx,
            toIndex: toIdx
        )
        applyCanonicalUpdate(updated, persist: true)
    }

    func removeAppFromFolder(
        appKey: String,
        folderID: UUID
    ) {
        let updated = LayoutEngine.removeAppFromFolder(
            in: canonicalLayout,
            appKey: appKey,
            folderID: folderID,
            itemsPerPage: canonicalItemsPerPage
        )
        applyCanonicalUpdate(updated, persist: true)
    }

    // MARK: - Launching & Context Actions

    func launchApp(_ app: AppItem) {
        recordAppLaunch(appKey: app.id)
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
        onAppLaunched?()
    }

    @discardableResult
    func launchSearchResult(at index: Int) -> Bool {
        guard isSearching, openFolderID == nil else { return false }
        let results = flatGridApps
        guard results.indices.contains(index) else { return false }
        launchApp(results[index])
        return true
    }

    func recordAppLaunch(appKey: String, now: Date = Date()) {
        let updated = AppUsageScorer.recordingLaunch(of: appKey, in: usageSnapshot, now: now)
        guard updated.didRecord else { return }
        usageSnapshot = updated.snapshot
        let snapshotToSave = updated.snapshot
        let store = self.usageStore
        Task.detached(priority: .utility) {
            try? store.save(snapshotToSave)
        }
    }

    func clearUsageHistory() {
        usageSnapshot = .empty
        try? usageStore.clear()
    }

    func revealInFinder(_ app: AppItem) {
        NSWorkspace.shared.activateFileViewerSelecting([app.url])
        onAppLaunched?()
    }

    /// Opens the in-launcher confirmation overlay. System apps are protected and never get one.
    func requestMoveToTrash(_ app: AppItem) {
        guard AppActionPolicy.canMoveToTrash(url: app.url) else { return }
        guard trashConfirmation == nil else { return }
        trashConfirmation = TrashConfirmationState(app: app, phase: .confirming, errorMessage: nil)
    }

    /// Closes the overlay without deleting. Ignored once the move is in flight.
    func cancelTrashConfirmation() {
        guard trashConfirmation?.phase == .confirming else { return }
        trashConfirmation = nil
        onRestorePanelFocus?()
    }

    /// Moves the pending app to the Trash. Only valid while waiting for confirmation, so a
    /// repeated click or key press cannot start a second move.
    func confirmMoveToTrash() {
        guard var confirmation = trashConfirmation, confirmation.phase == .confirming else { return }
        let app = confirmation.app
        guard AppActionPolicy.canMoveToTrash(url: app.url) else {
            trashConfirmation = nil
            onRestorePanelFocus?()
            return
        }

        confirmation.phase = .trashing
        trashConfirmation = confirmation

        NSWorkspace.shared.recycle([app.url]) { [weak self] _, error in
            let outcome = AppActionPolicy.classifyTrashError(error)
            Task { @MainActor [weak self] in
                await self?.finishMoveToTrash(app: app, outcome: outcome)
            }
        }
    }

    /// Closes the error message shown after a failed move.
    func dismissTrashError() {
        guard trashConfirmation?.phase == .failed else { return }
        trashConfirmation = nil
        onRestorePanelFocus?()
    }

    private func finishMoveToTrash(app: AppItem, outcome: TrashOperationOutcome) async {
        switch outcome {
        case .failed(let message):
            trashConfirmation = TrashConfirmationState(
                app: app,
                phase: .failed,
                errorMessage: message
            )
            onRestorePanelFocus?()
        case .userCancelled:
            if trashConfirmation?.app.id == app.id {
                trashConfirmation = nil
            }
            onRestorePanelFocus?()
        case .succeeded:
            if trashConfirmation?.app.id == app.id {
                trashConfirmation = nil
            }
            await didTrashApp(app)
            onRestorePanelFocus?()
        }
    }

    func didTrashApp(_ app: AppItem) async {
        iconCache.invalidate(app: app)
        await refreshApps()
    }

    func launchSelectedOrFirst() {
        if let folder = openFolder {
            let apps = folder.appKeys.compactMap { appsByKey[$0] }
            guard !apps.isEmpty else { return }
            let idx = min(max(0, folderSelectedIndex ?? 0), apps.count - 1)
            launchApp(apps[idx])
            return
        }

        if isShowingFlatGrid {
            let results = flatGridApps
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
            openFolder(folder.id, selectFirst: true)
        }
    }

    // MARK: - Category Filtering (Read-Only View)

    func selectCategoryFilter(_ filter: LauncherCategoryFilter) {
        let resolved: LauncherCategoryFilter = availableCategoryFilters.contains(filter) ? filter : .all
        guard selectedCategoryFilter != resolved else { return }
        if openFolderID != nil {
            closeFolder()
        }
        selectedCategoryFilter = resolved
        pageSwipeOffset = 0
        if isSearching {
            selectedIndex = flatGridApps.isEmpty ? nil : 0
        } else {
            selectedIndex = nil
        }
    }

    func cycleCategoryFilter(backwards: Bool) {
        let next = CategoryFilterEngine.nextFilter(
            from: selectedCategoryFilter,
            in: availableCategoryFilters,
            backwards: backwards
        )
        selectCategoryFilter(next)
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
        guard !isShowingFlatGrid, openFolderID == nil, currentPage < pageCount - 1 else { return }
        goToPage(currentPage + 1)
    }

    func previousPage() {
        guard !isShowingFlatGrid, openFolderID == nil, currentPage > 0 else { return }
        goToPage(currentPage - 1)
    }

    func handleArrowKey(_ direction: ArrowDirection) {
        if openFolderID != nil {
            moveSelectionInOpenFolder(direction)
            return
        }
        if isShowingFlatGrid {
            moveSelectionInFlatGrid(direction)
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

    private func applyCanonicalUpdate(_ nextCanonical: GridLayout, persist: Bool) {
        self.canonicalLayout = nextCanonical
        if persist {
            try? store.saveLayout(nextCanonical)
        }
        rebuildDisplayLayout()
    }

    private func rebuildDisplayLayout() {
        let projected = LayoutEngine.visibleLayout(
            from: canonicalLayout,
            hiddenKeys: hiddenAppKeysSet,
            itemsPerPage: dimensions.itemsPerPage
        )
        self.layout = projected
        self.availableCategoryFilters = CategoryFilterEngine.availableFilters(
            for: visibleApps,
            includeFrequent: true
        )
        if !availableCategoryFilters.contains(selectedCategoryFilter) {
            selectedCategoryFilter = .all
        }
        if currentPage >= max(1, projected.pages.count) {
            currentPage = max(0, projected.pages.count - 1)
        }
        if let openID = openFolderID {
            if let folder = LayoutEngine.folder(withID: openID, in: projected), !folder.appKeys.isEmpty {
                if let idx = folderSelectedIndex {
                    folderSelectedIndex = min(idx, folder.appKeys.count - 1)
                }
            } else {
                closeFolder()
            }
        }
    }

    private func updateSearchSelection() {
        if isSearching {
            selectedIndex = flatGridApps.isEmpty ? nil : 0
        } else {
            selectedIndex = nil
        }
    }

    private func moveSelectionInOpenFolder(_ direction: ArrowDirection) {
        guard let folder = openFolder else { return }
        let count = folder.appKeys.compactMap { appsByKey[$0] }.count
        guard count > 0 else {
            folderSelectedIndex = nil
            return
        }
        let cols = 4
        guard let current = folderSelectedIndex else {
            folderSelectedIndex = (direction == .up || direction == .left) ? (count - 1) : 0
            return
        }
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
        folderSelectedIndex = next
    }

    private func moveSelectionInFlatGrid(_ direction: ArrowDirection) {
        let count = flatGridApps.count
        guard count > 0 else {
            selectedIndex = nil
            return
        }
        let cols = dimensions.columns
        guard let current = selectedIndex else {
            selectedIndex = (direction == .up || direction == .left) ? (count - 1) : 0
            return
        }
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

    /// Observes system-wide app launches (Dock, Spotlight, Finder, other launchers, and LaunchGrid)
    /// using public NSWorkspace notifications without requiring any macOS permissions.
    private func setupWorkspaceLaunchObserver() {
        workspaceLaunchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didLaunchApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let runningApp = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            let bundleID = runningApp?.bundleIdentifier
            let bundleURL = runningApp?.bundleURL
            let pid = runningApp?.processIdentifier
            Task { @MainActor [weak self] in
                self?.handleWorkspaceAppLaunch(bundleIdentifier: bundleID, bundleURL: bundleURL, pid: pid)
            }
        }
    }

    private func handleWorkspaceAppLaunch(bundleIdentifier: String?, bundleURL: URL?, pid: pid_t?) {
        if let pid, pid == ProcessInfo.processInfo.processIdentifier {
            return
        }
        if let bundleIdentifier, excludedBundleIdentifiers.contains(bundleIdentifier) {
            return
        }

        if let canonicalPath = bundleURL?.resolvingSymlinksInPath().standardizedFileURL.path,
           let matchedByURL = allApps.first(where: { $0.url.standardizedFileURL.path == canonicalPath }) {
            recordAppLaunch(appKey: matchedByURL.id)
            return
        }

        if let bundleIdentifier {
            if let exact = appsByKey[bundleIdentifier] {
                recordAppLaunch(appKey: exact.id)
                return
            }
            if let matchedByBundle = allApps.first(where: { $0.bundleIdentifier == bundleIdentifier }) {
                recordAppLaunch(appKey: matchedByBundle.id)
            }
        }
    }
}

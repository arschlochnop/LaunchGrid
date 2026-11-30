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
                updateSearchSelection()
            }
        }
    }

    var currentPage: Int = 0
    /// Live horizontal offset during trackpad swipe gesture (in points).
    var pageSwipeOffset: CGFloat = 0
    /// Keyboard-selected index on the current page (or within search results when searching).
    var selectedIndex: Int? = nil

    let iconCache: IconCache
    private let store: LayoutStore
    private let scanner: AppScanner
    private var watcher: DirectoryWatcher?

    var onRequestClose: (() -> Void)?
    var onAppLaunched: (() -> Void)?
    var onRequestOpenSettings: (() -> Void)?
    var onHotKeyConfigChanged: ((HotKeyConfig) -> HotKeyStatus)?

    init(
        store: LayoutStore = LayoutStore(),
        iconCache: IconCache = .shared
    ) {
        self.store = store
        self.iconCache = iconCache
        let loadedSettings = store.loadSettings()
        self.settings = loadedSettings

        let screenFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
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

    var currentPageItems: [GridItem] {
        guard layout.pages.indices.contains(currentPage) else { return [] }
        return layout.pages[currentPage].items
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

        let baseLayout = store.loadLayout() ?? self.layout
        let reconciled = LayoutEngine.reconcile(
            layout: baseLayout,
            installedApps: scanned,
            hiddenKeys: Set(settings.hiddenAppKeys),
            itemsPerPage: dimensions.itemsPerPage
        )
        self.layout = reconciled
        if currentPage >= max(1, reconciled.pages.count) {
            currentPage = max(0, reconciled.pages.count - 1)
        }
        try? store.saveLayout(reconciled)

        // Prewarm current page icons immediately, then remaining icons in background
        let currentPageKeys = Set(currentPageItems.compactMap { item -> String? in
            if case .app(let key) = item { return key }
            return nil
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
            hiddenKeys: Set(settings.hiddenAppKeys),
            itemsPerPage: dimensions.itemsPerPage
        )
        layout = reconciled
        currentPage = min(currentPage, max(0, reconciled.pages.count - 1))
    }

    func prepareForShow(screenSize: CGSize) {
        updateScreenSize(screenSize)
        searchQuery = ""
        pageSwipeOffset = 0
        selectedIndex = nil
        if currentPage >= pageCount {
            currentPage = max(0, pageCount - 1)
        }
    }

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

    // MARK: - Launching

    func launchApp(_ app: AppItem) {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: app.url, configuration: config) { _, _ in }
        onAppLaunched?()
    }

    func launchSelectedOrFirst() {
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
        if case .app(let key) = items[idx], let app = appsByKey[key] {
            launchApp(app)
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
        guard !isSearching, currentPage < pageCount - 1 else { return }
        goToPage(currentPage + 1)
    }

    func previousPage() {
        guard !isSearching, currentPage > 0 else { return }
        goToPage(currentPage - 1)
    }

    func handleArrowKey(_ direction: ArrowDirection) {
        if isSearching {
            moveSelectionInSearch(direction)
        } else {
            moveSelectionInGrid(direction)
        }
    }

    enum ArrowDirection {
        case left, right, up, down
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

        // If nothing is selected yet:
        // Left/Right turns pages directly (classic Launchpad feel); Down/Up enters grid selection.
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

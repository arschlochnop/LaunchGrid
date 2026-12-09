import Foundation

/// Filter tab shown below the launcher search bar.
/// `frequent` is wired into the enum ahead of Phase 5 and omitted from `availableFilters` until enabled.
public enum LauncherCategoryFilter: Equatable, Hashable, Identifiable, Sendable {
    case all
    case frequent
    case category(AppCategory)

    public var id: String {
        switch self {
        case .all:
            return "all"
        case .frequent:
            return "frequent"
        case .category(let cat):
            return cat.rawValue
        }
    }

    public var displayName: String {
        switch self {
        case .all:
            return "全部"
        case .frequent:
            return "常用"
        case .category(let cat):
            return cat.displayName
        }
    }
}

/// Pure, layout-preserving category filter and cycling logic for LaunchGridCore.
public enum CategoryFilterEngine {
    /// Returns the ordered list of category filter pills to show:
    /// `.all`, optional `.frequent` (Phase 5), followed by every `AppCategory` that has at least one visible app.
    public static func availableFilters(
        for visibleApps: [AppItem],
        includeFrequent: Bool = false
    ) -> [LauncherCategoryFilter] {
        var presentCategories: Set<AppCategory> = []
        presentCategories.reserveCapacity(AppCategory.allCases.count)
        for app in visibleApps {
            presentCategories.insert(app.category)
        }

        var result: [LauncherCategoryFilter] = [.all]
        if includeFrequent {
            result.append(.frequent)
        }
        for category in AppCategory.allCases where presentCategories.contains(category) {
            result.append(.category(category))
        }
        return result
    }

    /// Cycles forward (`Tab`) or backward (`Shift+Tab`) through `filters` with wrap-around.
    public static func nextFilter(
        from current: LauncherCategoryFilter,
        in filters: [LauncherCategoryFilter],
        backwards: Bool = false
    ) -> LauncherCategoryFilter {
        guard !filters.isEmpty else { return .all }
        guard let idx = filters.firstIndex(of: current) else {
            return filters[0]
        }
        let delta = backwards ? -1 : 1
        let nextIdx = (idx + delta + filters.count) % filters.count
        return filters[nextIdx]
    }

    /// Returns the filtered (and optionally searched) flat app list without mutating `GridLayout`.
    public static func filteredApps(
        from visibleApps: [AppItem],
        filter: LauncherCategoryFilter,
        query: String,
        usageRecords: [String: AppUsageRecord] = [:],
        now: Date = Date()
    ) -> [AppItem] {
        let base: [AppItem]
        switch filter {
        case .all:
            base = visibleApps
        case .frequent:
            base = AppUsageScorer.topFrequentApps(
                from: visibleApps,
                records: usageRecords,
                now: now
            )
        case .category(let category):
            base = visibleApps.filter { $0.category == category }
        }

        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return base
        }
        let scores = usageRecords.isEmpty
            ? [:]
            : AppUsageScorer.frecencyScores(from: usageRecords, now: now)
        return AppSearchEngine.search(query: trimmed, in: base, usageScores: scores)
    }

    /// Resolves what `Esc` should do in non-modal launcher state (no Trash overlay and no open folder):
    /// if a non-`all` category filter is active, reset to `.all`; otherwise dismiss the launcher.
    public enum EscapeAction: Equatable, Sendable {
        case resetCategoryFilterToAll
        case dismissLauncher
    }

    public static func escapeAction(for currentFilter: LauncherCategoryFilter) -> EscapeAction {
        currentFilter == .all ? .dismissLauncher : .resetCategoryFilterToAll
    }
}

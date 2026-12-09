import Foundation
import Testing
@testable import LaunchGridCore

@Suite("分类过滤视图与网格行距适配")
struct CategoryFilterTests {
    private func makeApp(id: String, name: String, category: AppCategory) -> AppItem {
        let py = PinyinConverter.convert(name)
        return AppItem(
            id: id,
            bundleIdentifier: id,
            url: URL(fileURLWithPath: "/Applications/\(name).app"),
            displayName: name,
            englishName: name,
            fileName: name,
            pinyinFull: py.full,
            pinyinInitials: py.initials,
            pinyinSyllables: py.syllables,
            category: category
        )
    }

    @Test("可用分类标签：默认不含「常用」，仅展示实际有应用的分类并保持统一顺序")
    func availableFiltersOnlyIncludesPopulatedCategories() {
        let apps = [
            makeApp(id: "com.test.safari", name: "Safari", category: .browser),
            makeApp(id: "com.test.vscode", name: "VS Code", category: .development),
            makeApp(id: "com.test.claude", name: "Claude", category: .aiTools)
        ]

        let phase3Filters = CategoryFilterEngine.availableFilters(for: apps, includeFrequent: false)
        #expect(phase3Filters == [.all, .category(.aiTools), .category(.development), .category(.browser)])
        #expect(!phase3Filters.contains(.frequent))

        let withFrequent = CategoryFilterEngine.availableFilters(for: apps, includeFrequent: true)
        #expect(withFrequent.prefix(2) == [.all, .frequent])
    }

    @Test("Tab 与 Shift+Tab 循环切换分类标签")
    func tabAndShiftTabCyclingWrapsCleanly() {
        let filters: [LauncherCategoryFilter] = [.all, .category(.aiTools), .category(.development)]

        #expect(CategoryFilterEngine.nextFilter(from: .all, in: filters, backwards: false) == .category(.aiTools))
        #expect(CategoryFilterEngine.nextFilter(from: .category(.development), in: filters, backwards: false) == .all)
        #expect(CategoryFilterEngine.nextFilter(from: .all, in: filters, backwards: true) == .category(.development))
        #expect(CategoryFilterEngine.nextFilter(from: .category(.aiTools), in: filters, backwards: true) == .all)
    }

    @Test("分类过滤与分类内搜索不泄露其他分类，清空搜索后仍保留当前分类结果")
    func categoryScopedFilteringAndSearch() {
        let apps = [
            makeApp(id: "com.test.vscode", name: "Visual Studio Code", category: .development),
            makeApp(id: "com.test.xcode", name: "Xcode", category: .development),
            makeApp(id: "com.test.codex", name: "Codex", category: .aiTools)
        ]

        // 选中「开发」分类
        let devOnly = CategoryFilterEngine.filteredApps(from: apps, filter: .category(.development), query: "")
        #expect(devOnly.map(\.id) == ["com.test.vscode", "com.test.xcode"])

        // 在「开发」分类内搜 "code"，不应混入「AI 工具」里的 Codex
        let devSearch = CategoryFilterEngine.filteredApps(from: apps, filter: .category(.development), query: "code")
        #expect(Set(devSearch.map(\.id)) == ["com.test.vscode", "com.test.xcode"])
        #expect(!devSearch.contains { $0.id == "com.test.codex" })

        // 清空搜索后仍停留在该分类
        let cleared = CategoryFilterEngine.filteredApps(from: apps, filter: .category(.development), query: "   ")
        #expect(cleared.map(\.id) == ["com.test.vscode", "com.test.xcode"])
    }

    @Test("Esc 策略：非「全部」时先回到「全部」，已在「全部」时才收起启动器")
    func escapePolicyResetsToAllBeforeDismissing() {
        #expect(CategoryFilterEngine.escapeAction(for: .category(.development)) == .resetCategoryFilterToAll)
        #expect(CategoryFilterEngine.escapeAction(for: .frequent) == .resetCategoryFilterToAll)
        #expect(CategoryFilterEngine.escapeAction(for: .all) == .dismissLauncher)
    }

    @Test("加入分类栏后各屏幕尺寸的行数与行距不挤压图标区")
    func gridRowsAndSpacingAccommodateCategoryBar() {
        let settings = AppSettings.default

        // 13" MacBook Air (1440x900) 改为 4 行避免 5 行挤压
        let mba13 = GridDimensions.calculate(screenWidth: 1440, screenHeight: 900, settings: settings)
        #expect(mba13.rows == 4)
        #expect(GridDimensions.recommendedRowSpacing(canvasHeight: 900, rows: mba13.rows, iconSize: mba13.iconSize) >= 24)

        // 14" MacBook Pro (1512x982) 仍为 5x7 且行距充足
        let mbp14 = GridDimensions.calculate(screenWidth: 1512, screenHeight: 982, settings: settings)
        #expect(mbp14.rows == 5 && mbp14.columns == 7)
        #expect(GridDimensions.recommendedRowSpacing(canvasHeight: 982, rows: mbp14.rows, iconSize: mbp14.iconSize) >= 16)

        // 1080p 外接屏 (1920x1080) 5x7 行距宽松
        let fhd = GridDimensions.calculate(screenWidth: 1920, screenHeight: 1080, settings: settings)
        #expect(fhd.rows == 5 && fhd.columns == 7)
        #expect(GridDimensions.recommendedRowSpacing(canvasHeight: 1080, rows: fhd.rows, iconSize: fhd.iconSize) >= 25)
    }
}

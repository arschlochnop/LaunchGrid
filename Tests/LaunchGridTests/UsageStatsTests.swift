import Foundation
import Testing
@testable import LaunchGridCore

@Suite("使用频次统计、衰减打分与常用标签")
struct UsageStatsTests {
    private func makeApp(_ id: String, name: String, category: AppCategory = .other) -> AppItem {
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

    @Test("次数 + 时间衰减纯函数：零次为 0、次数越多分越高、越久前衰减越低")
    func frecencyScoringCountAndTimeDecay() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        let zero = AppUsageScorer.frecencyScore(for: AppUsageRecord(launchCount: 0, lastLaunchedAt: now), now: now)
        #expect(zero == 0)

        let onceToday = AppUsageScorer.frecencyScore(for: AppUsageRecord(launchCount: 1, lastLaunchedAt: now), now: now)
        let tenToday = AppUsageScorer.frecencyScore(for: AppUsageRecord(launchCount: 10, lastLaunchedAt: now), now: now)
        let tenTwoWeeksAgo = AppUsageScorer.frecencyScore(
            for: AppUsageRecord(launchCount: 10, lastLaunchedAt: now.addingTimeInterval(-14 * 86_400)),
            now: now
        )
        let fiftyThreeMonthsAgo = AppUsageScorer.frecencyScore(
            for: AppUsageRecord(launchCount: 50, lastLaunchedAt: now.addingTimeInterval(-90 * 86_400)),
            now: now
        )

        #expect(onceToday > 0)
        #expect(tenToday > onceToday)
        #expect(tenToday > tenTwoWeeksAgo)
        #expect(tenToday > fiftyThreeMonthsAgo)
    }

    @Test("启动计数去重：短窗口内重复触发不双计数，间隔后正常累加")
    func launchRecordingDeduplicatesRapidTriggers() {
        let t0 = Date(timeIntervalSince1970: 1_760_000_000)
        let r1 = AppUsageScorer.recordingLaunch(of: "com.test.app", in: .empty, now: t0, dedupInterval: 2.0)
        #expect(r1.didRecord == true)
        #expect(r1.snapshot.records["com.test.app"]?.launchCount == 1)

        // 0.5 秒后重复通知（例如 LaunchGrid 点击启动与 NSWorkspace 通知同时到达）应去重
        let r2 = AppUsageScorer.recordingLaunch(of: "com.test.app", in: r1.snapshot, now: t0.addingTimeInterval(0.5), dedupInterval: 2.0)
        #expect(r2.didRecord == false)
        #expect(r2.snapshot.records["com.test.app"]?.launchCount == 1)

        // 3 秒后再次启动应正常累加
        let r3 = AppUsageScorer.recordingLaunch(of: "com.test.app", in: r2.snapshot, now: t0.addingTimeInterval(3.0), dedupInterval: 2.0)
        #expect(r3.didRecord == true)
        #expect(r3.snapshot.records["com.test.app"]?.launchCount == 2)
    }

    @Test("UsageStore 独立文件读写与清除，不触碰 layout.json")
    func usageStorePersistenceAndClear() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("LaunchGridUsageTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmpDir) }

        let usageStore = UsageStore(baseDirectory: tmpDir)
        let layoutStore = LayoutStore(baseDirectory: tmpDir)
        #expect(usageStore.usageFileURL.lastPathComponent == "usage-stats.json")
        #expect(usageStore.usageFileURL != layoutStore.layoutFileURL)

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let snapshot = AppUsageSnapshot(records: [
            "com.test.a": AppUsageRecord(launchCount: 12, lastLaunchedAt: now),
            "com.test.b": AppUsageRecord(launchCount: 3, lastLaunchedAt: now.addingTimeInterval(-3600))
        ])
        try usageStore.save(snapshot)
        #expect(!fm.fileExists(atPath: layoutStore.layoutFileURL.path))
        #expect(usageStore.load() == snapshot)

        try usageStore.clear()
        #expect(usageStore.load().records.isEmpty)
    }

    @Test("「常用」标签按频次从高到低展示，且支持在「常用」内搜索")
    func frequentTabRankingAndScopedSearch() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let apps = [
            makeApp("a", name: "Alpha", category: .development),
            makeApp("b", name: "Beta", category: .browser),
            makeApp("c", name: "Gamma", category: .aiTools),
            makeApp("d", name: "Delta", category: .office)
        ]
        let records: [String: AppUsageRecord] = [
            "c": AppUsageRecord(launchCount: 25, lastLaunchedAt: now),
            "a": AppUsageRecord(launchCount: 6, lastLaunchedAt: now),
            "b": AppUsageRecord(launchCount: 15, lastLaunchedAt: now.addingTimeInterval(-60 * 86_400))
        ]

        let frequent = CategoryFilterEngine.filteredApps(
            from: apps,
            filter: .frequent,
            query: "",
            usageRecords: records,
            now: now
        )
        // d 未启动过不出现；c (25次今天) > a (6次今天) > b (15次60天前)
        #expect(frequent.map(\.id) == ["c", "a", "b"])

        let searchedInFrequent = CategoryFilterEngine.filteredApps(
            from: apps,
            filter: .frequent,
            query: "a",
            usageRecords: records,
            now: now
        )
        #expect(!searchedInFrequent.contains { $0.id == "d" })
        #expect(searchedInFrequent.contains { $0.id == "a" })
    }
}

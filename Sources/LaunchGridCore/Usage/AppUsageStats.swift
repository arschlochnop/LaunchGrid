import Foundation

/// Per-app launch frequency and recency record persisted in `usage-stats.json` (separate from `layout.json`).
public struct AppUsageRecord: Codable, Equatable, Sendable {
    public var launchCount: Int
    public var lastLaunchedAt: Date

    public init(launchCount: Int, lastLaunchedAt: Date) {
        self.launchCount = max(0, launchCount)
        self.lastLaunchedAt = lastLaunchedAt
    }
}

public struct AppUsageSnapshot: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var records: [String: AppUsageRecord]

    public static let empty = AppUsageSnapshot(schemaVersion: currentSchemaVersion, records: [:])

    public init(
        schemaVersion: Int = AppUsageSnapshot.currentSchemaVersion,
        records: [String: AppUsageRecord] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.records = records
    }
}

/// Pure frecency scoring ("launch count + exponential time decay") and top-frequent ranking.
public enum AppUsageScorer {
    public static let defaultHalfLifeDays: Double = 14.0
    public static let defaultFrequentLimit: Int = 28
    public static let defaultDedupInterval: TimeInterval = 2.0

    /// Pure score combining logarithmic launch count with exponential recency decay.
    /// - Strictly 0 when `launchCount == 0`.
    /// - Strictly increases with `launchCount` at equal timestamps.
    /// - Strictly decreases as `now - lastLaunchedAt` grows.
    public static func frecencyScore(
        for record: AppUsageRecord,
        now: Date = Date(),
        halfLifeDays: Double = defaultHalfLifeDays
    ) -> Double {
        guard record.launchCount > 0 else { return 0 }
        let ageSeconds = max(0, now.timeIntervalSince(record.lastLaunchedAt))
        let ageDays = ageSeconds / 86_400.0
        let countComponent = log2(Double(record.launchCount) + 1.0)
        let decay = pow(0.5, ageDays / max(1.0, halfLifeDays))
        return countComponent * (0.35 + 0.65 * decay)
    }

    /// Computes a lookup map of `appKey -> frecencyScore` for all positive-count records.
    public static func frecencyScores(
        from records: [String: AppUsageRecord],
        now: Date = Date(),
        halfLifeDays: Double = defaultHalfLifeDays
    ) -> [String: Double] {
        var scores: [String: Double] = [:]
        scores.reserveCapacity(records.count)
        for (key, record) in records {
            let value = frecencyScore(for: record, now: now, halfLifeDays: halfLifeDays)
            if value > 0 {
                scores[key] = value
            }
        }
        return scores
    }

    /// Pure update helper that records a launch while suppressing duplicate triggers within `dedupInterval`.
    public static func recordingLaunch(
        of appKey: String,
        in snapshot: AppUsageSnapshot,
        now: Date = Date(),
        dedupInterval: TimeInterval = defaultDedupInterval
    ) -> (snapshot: AppUsageSnapshot, didRecord: Bool) {
        var next = snapshot
        if let existing = next.records[appKey] {
            let elapsed = now.timeIntervalSince(existing.lastLaunchedAt)
            if elapsed >= 0 && elapsed < dedupInterval {
                return (snapshot, false)
            }
            next.records[appKey] = AppUsageRecord(
                launchCount: existing.launchCount + 1,
                lastLaunchedAt: max(existing.lastLaunchedAt, now)
            )
        } else {
            next.records[appKey] = AppUsageRecord(launchCount: 1, lastLaunchedAt: now)
        }
        return (next, true)
    }

    /// Returns the most frequently/recently used visible apps, ordered descending by frecency score.
    public static func topFrequentApps(
        from visibleApps: [AppItem],
        records: [String: AppUsageRecord],
        now: Date = Date(),
        limit: Int = defaultFrequentLimit
    ) -> [AppItem] {
        guard limit > 0, !records.isEmpty else { return [] }

        var scored: [(app: AppItem, score: Double, lastLaunched: Date)] = []
        scored.reserveCapacity(min(visibleApps.count, records.count))

        for app in visibleApps {
            guard let record = records[app.id], record.launchCount > 0 else { continue }
            let score = frecencyScore(for: record, now: now)
            if score > 0 {
                scored.append((app, score, record.lastLaunchedAt))
            }
        }

        scored.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-9 {
                return lhs.score > rhs.score
            }
            if lhs.lastLaunched != rhs.lastLaunched {
                return lhs.lastLaunched > rhs.lastLaunched
            }
            return lhs.app.displayName.localizedCaseInsensitiveCompare(rhs.app.displayName) == .orderedAscending
        }

        return Array(scored.prefix(limit).map(\.app))
    }
}

/// Atomic local persistence for `usage-stats.json`, completely separate from `layout.json`.
public struct UsageStore: Sendable {
    public let baseDirectory: URL

    public var usageFileURL: URL {
        baseDirectory.appendingPathComponent("usage-stats.json", isDirectory: false)
    }

    public init(baseDirectory: URL = LayoutStore.defaultDirectory) {
        self.baseDirectory = baseDirectory
    }

    public func load() -> AppUsageSnapshot {
        guard FileManager.default.fileExists(atPath: usageFileURL.path),
              let data = try? Data(contentsOf: usageFileURL),
              let decoded = try? JSONDecoder().decode(AppUsageSnapshot.self, from: data) else {
            return .empty
        }
        return decoded
    }

    public func save(_ snapshot: AppUsageSnapshot) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(snapshot)

        let tempURL = baseDirectory.appendingPathComponent(".usage-stats.json.tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        if fm.fileExists(atPath: usageFileURL.path) {
            _ = try fm.replaceItemAt(usageFileURL, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: usageFileURL)
        }
    }

    public func clear() throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: usageFileURL.path) {
            try fm.removeItem(at: usageFileURL)
        }
    }
}

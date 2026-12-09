import Foundation

/// Timestamped backup of `GridLayout` created automatically before Smart Organize executes.
public struct LayoutSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: UUID
    public let createdAt: Date
    public let reason: String
    public let layout: GridLayout

    public var folderCount: Int {
        layout.pages.flatMap(\.items).reduce(0) { count, item in
            if case .folder = item { return count + 1 }
            return count
        }
    }

    public var appCount: Int {
        LayoutEngine.allAppKeys(in: layout).count
    }

    public init(
        id: UUID = UUID(),
        createdAt: Date = Date(),
        reason: String = "智能整理前",
        layout: GridLayout
    ) {
        self.id = id
        self.createdAt = createdAt
        self.reason = reason
        self.layout = layout
    }
}

public struct LayoutStore: Sendable {
    public static let maxSnapshotsToKeep = 5

    public let baseDirectory: URL

    public var layoutFileURL: URL {
        baseDirectory.appendingPathComponent("layout.json", isDirectory: false)
    }

    public var settingsFileURL: URL {
        baseDirectory.appendingPathComponent("settings.json", isDirectory: false)
    }

    public var snapshotsDirectoryURL: URL {
        baseDirectory.appendingPathComponent("snapshots", isDirectory: true)
    }

    public static var defaultDirectory: URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return appSupport.appendingPathComponent("LaunchGrid", isDirectory: true)
    }

    public init(baseDirectory: URL = LayoutStore.defaultDirectory) {
        self.baseDirectory = baseDirectory
    }

    public func loadLayout() -> GridLayout? {
        guard FileManager.default.fileExists(atPath: layoutFileURL.path) else {
            return nil
        }
        guard let data = try? Data(contentsOf: layoutFileURL) else {
            return nil
        }
        return try? JSONDecoder().decode(GridLayout.self, from: data)
    }

    public func saveLayout(_ layout: GridLayout) throws {
        try saveJSON(layout, to: layoutFileURL)
    }

    public func loadSettings() -> AppSettings {
        guard FileManager.default.fileExists(atPath: settingsFileURL.path),
              let data = try? Data(contentsOf: settingsFileURL),
              let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) else {
            return .default
        }
        return decoded
    }

    public func saveSettings(_ settings: AppSettings) throws {
        try saveJSON(settings, to: settingsFileURL)
    }

    // MARK: - Layout Snapshots (keep newest N)

    @discardableResult
    public func saveSnapshot(
        _ layout: GridLayout,
        reason: String = "智能整理前",
        now: Date = Date(),
        maxCount: Int = LayoutStore.maxSnapshotsToKeep
    ) throws -> LayoutSnapshot {
        let fm = FileManager.default
        try fm.createDirectory(at: snapshotsDirectoryURL, withIntermediateDirectories: true)

        let snapshot = LayoutSnapshot(createdAt: now, reason: reason, layout: layout)
        let stamp = Int64(now.timeIntervalSince1970 * 1000)
        let fileURL = snapshotsDirectoryURL.appendingPathComponent("snapshot-\(stamp)-\(snapshot.id.uuidString).json")
        try saveJSON(snapshot, to: fileURL, directory: snapshotsDirectoryURL)

        pruneOldSnapshots(keeping: max(1, maxCount))
        return snapshot
    }

    public func listSnapshots() -> [LayoutSnapshot] {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: snapshotsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        let snapshots = files
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { url -> LayoutSnapshot? in
                guard let data = try? Data(contentsOf: url) else { return nil }
                return try? decoder.decode(LayoutSnapshot.self, from: data)
            }

        return snapshots.sorted { lhs, rhs in
            if lhs.createdAt != rhs.createdAt {
                return lhs.createdAt > rhs.createdAt
            }
            return lhs.id.uuidString > rhs.id.uuidString
        }
    }

    private func pruneOldSnapshots(keeping maxCount: Int) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(
            at: snapshotsDirectoryURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        let decoder = JSONDecoder()
        let decoded: [(url: URL, createdAt: Date, id: String)] = files
            .filter { $0.pathExtension.lowercased() == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url),
                      let snap = try? decoder.decode(LayoutSnapshot.self, from: data) else {
                    return nil
                }
                return (url, snap.createdAt, snap.id.uuidString)
            }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt > rhs.createdAt
                }
                return lhs.id > rhs.id
            }

        guard decoded.count > maxCount else { return }
        for stale in decoded.dropFirst(maxCount) {
            try? fm.removeItem(at: stale.url)
        }
    }

    private func saveJSON<T: Encodable>(_ value: T, to url: URL, directory: URL? = nil) throws {
        let fm = FileManager.default
        let targetDir = directory ?? baseDirectory
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)

        // Atomic write via temporary file to prevent corruption on crash
        let tempURL = targetDir.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
    }
}

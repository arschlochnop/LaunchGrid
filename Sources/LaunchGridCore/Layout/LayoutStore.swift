import Foundation

public struct LayoutStore: Sendable {
    public let baseDirectory: URL

    public var layoutFileURL: URL {
        baseDirectory.appendingPathComponent("layout.json", isDirectory: false)
    }

    public var settingsFileURL: URL {
        baseDirectory.appendingPathComponent("settings.json", isDirectory: false)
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

    private func saveJSON<T: Encodable>(_ value: T, to url: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: baseDirectory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(value)

        // Atomic write via temporary file to prevent corruption on crash
        let tempURL = baseDirectory.appendingPathComponent(".\(url.lastPathComponent).tmp-\(UUID().uuidString)")
        try data.write(to: tempURL, options: .atomic)
        if fm.fileExists(atPath: url.path) {
            _ = try fm.replaceItemAt(url, withItemAt: tempURL)
        } else {
            try fm.moveItem(at: tempURL, to: url)
        }
    }
}

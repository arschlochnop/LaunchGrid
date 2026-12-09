import Foundation

public struct HotKeyConfig: Codable, Equatable, Sendable {
    /// Virtual key code (Carbon kVK_* value). Default 49 = Space.
    public var keyCode: UInt32
    /// Carbon modifier flags (cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096).
    public var carbonModifiers: UInt32

    public static let defaultHotKey = HotKeyConfig(keyCode: 49, carbonModifiers: 2048)

    public init(keyCode: UInt32, carbonModifiers: UInt32) {
        self.keyCode = keyCode
        self.carbonModifiers = carbonModifiers
    }

    public var displayString: String {
        var parts: [String] = []
        if (carbonModifiers & 4096) != 0 { parts.append("⌃") }
        if (carbonModifiers & 2048) != 0 { parts.append("⌥") }
        if (carbonModifiers & 512) != 0 { parts.append("⇧") }
        if (carbonModifiers & 256) != 0 { parts.append("⌘") }
        parts.append(Self.keyName(for: keyCode))
        return parts.joined()
    }

    public static func keyName(for keyCode: UInt32) -> String {
        switch keyCode {
        case 49: return "Space"
        case 36: return "Return"
        case 48: return "Tab"
        case 51: return "Delete"
        case 53: return "Esc"
        case 122: return "F1"
        case 120: return "F2"
        case 99: return "F3"
        case 118: return "F4"
        case 96: return "F5"
        case 97: return "F6"
        case 98: return "F7"
        case 100: return "F8"
        case 101: return "F9"
        case 109: return "F10"
        case 103: return "F11"
        case 111: return "F12"
        case 0: return "A"
        case 11: return "B"
        case 8: return "C"
        case 2: return "D"
        case 14: return "E"
        case 3: return "F"
        case 5: return "G"
        case 4: return "H"
        case 34: return "I"
        case 38: return "J"
        case 40: return "K"
        case 37: return "L"
        case 46: return "M"
        case 45: return "N"
        case 31: return "O"
        case 35: return "P"
        case 12: return "Q"
        case 15: return "R"
        case 1: return "S"
        case 17: return "T"
        case 32: return "U"
        case 9: return "V"
        case 13: return "W"
        case 7: return "X"
        case 16: return "Y"
        case 6: return "Z"
        case 29: return "0"
        case 18: return "1"
        case 19: return "2"
        case 20: return "3"
        case 21: return "4"
        case 23: return "5"
        case 22: return "6"
        case 26: return "7"
        case 28: return "8"
        case 25: return "9"
        case 50: return "`"
        case 27: return "-"
        case 24: return "="
        case 33: return "["
        case 30: return "]"
        case 42: return "\\"
        case 41: return ";"
        case 39: return "'"
        case 43: return ","
        case 47: return "."
        case 44: return "/"
        default: return "Key(\(keyCode))"
        }
    }
}

public enum GridDimensionsMode: Codable, Equatable, Sendable {
    case auto
    case fixed(rows: Int, columns: Int)
}

public struct AppSettings: Codable, Equatable, Sendable {
    public var hotKey: HotKeyConfig
    public var iconSize: Double
    public var gridMode: GridDimensionsMode
    public var hiddenAppKeys: [String]
    /// Per-app user category overrides keyed by stable `AppItem.id`, storing `AppCategory.rawValue`.
    public var categoryOverrides: [String: String]
    /// When enabled, newly installed apps are placed into an existing unlocked auto-generated folder
    /// matching their category instead of the last page. Defaults to false.
    public var autoGroupNewApps: Bool
    /// Optional screen hot corner trigger (disabled by default; zero permissions, zero idle timers).
    public var hotCorner: HotCorner

    public static let `default` = AppSettings(
        hotKey: .defaultHotKey,
        iconSize: 84,
        gridMode: .auto,
        hiddenAppKeys: [],
        categoryOverrides: [:],
        autoGroupNewApps: false,
        hotCorner: .disabled
    )

    public init(
        hotKey: HotKeyConfig = .defaultHotKey,
        iconSize: Double = 84,
        gridMode: GridDimensionsMode = .auto,
        hiddenAppKeys: [String] = [],
        categoryOverrides: [String: String] = [:],
        autoGroupNewApps: Bool = false,
        hotCorner: HotCorner = .disabled
    ) {
        self.hotKey = hotKey
        self.iconSize = iconSize
        self.gridMode = gridMode
        self.hiddenAppKeys = hiddenAppKeys
        self.categoryOverrides = categoryOverrides
        self.autoGroupNewApps = autoGroupNewApps
        self.hotCorner = hotCorner
    }

    private enum CodingKeys: String, CodingKey {
        case hotKey
        case iconSize
        case gridMode
        case hiddenAppKeys
        case categoryOverrides
        case autoGroupNewApps
        case hotCorner
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.hotKey = try container.decodeIfPresent(HotKeyConfig.self, forKey: .hotKey) ?? .defaultHotKey
        self.iconSize = try container.decodeIfPresent(Double.self, forKey: .iconSize) ?? 84
        self.gridMode = try container.decodeIfPresent(GridDimensionsMode.self, forKey: .gridMode) ?? .auto
        self.hiddenAppKeys = try container.decodeIfPresent([String].self, forKey: .hiddenAppKeys) ?? []
        self.categoryOverrides = try container.decodeIfPresent([String: String].self, forKey: .categoryOverrides) ?? [:]
        self.autoGroupNewApps = try container.decodeIfPresent(Bool.self, forKey: .autoGroupNewApps) ?? false
        self.hotCorner = try container.decodeIfPresent(HotCorner.self, forKey: .hotCorner) ?? .disabled
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hotKey, forKey: .hotKey)
        try container.encode(iconSize, forKey: .iconSize)
        try container.encode(gridMode, forKey: .gridMode)
        try container.encode(hiddenAppKeys, forKey: .hiddenAppKeys)
        if !categoryOverrides.isEmpty {
            try container.encode(categoryOverrides, forKey: .categoryOverrides)
        }
        if autoGroupNewApps {
            try container.encode(autoGroupNewApps, forKey: .autoGroupNewApps)
        }
        if hotCorner != .disabled {
            try container.encode(hotCorner, forKey: .hotCorner)
        }
    }
}

public struct GridDimensions: Equatable, Sendable {
    public let rows: Int
    public let columns: Int
    public let iconSize: Double

    public var itemsPerPage: Int {
        max(1, rows * columns)
    }

    public init(rows: Int, columns: Int, iconSize: Double) {
        self.rows = max(1, rows)
        self.columns = max(1, columns)
        self.iconSize = iconSize
    }

    /// Computes grid rows/columns adaptively from the target screen point size.
    public static func calculate(
        screenWidth: Double,
        screenHeight: Double,
        settings: AppSettings
    ) -> GridDimensions {
        switch settings.gridMode {
        case .fixed(let rows, let columns):
            return GridDimensions(
                rows: min(max(rows, 2), 10),
                columns: min(max(columns, 3), 12),
                iconSize: settings.iconSize
            )
        case .auto:
            let columns: Int
            if screenWidth >= 2200 {
                columns = 8
            } else if screenWidth >= 1400 {
                columns = 7
            } else if screenWidth >= 1150 {
                columns = 6
            } else {
                columns = 5
            }

            let rows: Int
            if screenHeight >= 1300 {
                rows = 6
            } else if screenHeight >= 940 {
                rows = 5
            } else {
                rows = 4
            }

            let adaptiveIconSize: Double
            if screenWidth < 1280 || screenHeight < 820 {
                adaptiveIconSize = min(settings.iconSize, 72)
            } else {
                adaptiveIconSize = settings.iconSize
            }
            return GridDimensions(rows: rows, columns: columns, iconSize: adaptiveIconSize)
        }
    }

    /// Computes comfortable vertical spacing between grid rows while accounting for top search bar,
    /// category pill bar, and bottom page indicator chrome so icons never crowd the vertical edges.
    public static func recommendedRowSpacing(
        canvasHeight: Double,
        rows: Int,
        iconSize: Double,
        hasCategoryBar: Bool = true
    ) -> Double {
        let chromeHeight = hasCategoryBar ? 276.0 : 240.0
        let tileHeight = iconSize + 46.0
        let gapCount = Double(max(1, rows - 1))
        let raw = (canvasHeight - chromeHeight - Double(rows) * tileHeight) / gapCount
        return max(16.0, min(38.0, raw))
    }
}

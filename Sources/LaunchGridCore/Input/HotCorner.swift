import Foundation

/// Screen corner trigger option for opening LaunchGrid without global mouse monitoring or permissions.
public enum HotCorner: String, CaseIterable, Codable, Identifiable, Sendable {
    case disabled = "disabled"
    case topLeft = "top-left"
    case topRight = "top-right"
    case bottomLeft = "bottom-left"
    case bottomRight = "bottom-right"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .disabled: return "关闭"
        case .topLeft: return "左上角"
        case .topRight: return "右上角"
        case .bottomLeft: return "左下角"
        case .bottomRight: return "右下角"
        }
    }
}

/// Platform-independent rectangle in macOS AppKit global screen coordinates (origin at bottom-left, y upward).
public struct HotCornerRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum HotCornerGeometry {
    /// Default invisible corner sensor size in points (small enough to avoid obstructing any UI controls).
    public static let defaultSensorSize: Double = 4.0

    /// Computes the invisible sensor window frame in AppKit screen coordinates for the given screen and corner.
    /// Returns `nil` when `corner == .disabled` or screen dimensions are non-positive.
    public static func sensorRect(
        for corner: HotCorner,
        in screenFrame: HotCornerRect,
        sensorSize: Double = defaultSensorSize
    ) -> HotCornerRect? {
        guard corner != .disabled, screenFrame.width > 0, screenFrame.height > 0 else {
            return nil
        }
        let size = max(1.0, min(sensorSize, min(screenFrame.width, screenFrame.height)))
        switch corner {
        case .disabled:
            return nil
        case .topLeft:
            return HotCornerRect(
                x: screenFrame.x,
                y: screenFrame.y + screenFrame.height - size,
                width: size,
                height: size
            )
        case .topRight:
            return HotCornerRect(
                x: screenFrame.x + screenFrame.width - size,
                y: screenFrame.y + screenFrame.height - size,
                width: size,
                height: size
            )
        case .bottomLeft:
            return HotCornerRect(
                x: screenFrame.x,
                y: screenFrame.y,
                width: size,
                height: size
            )
        case .bottomRight:
            return HotCornerRect(
                x: screenFrame.x + screenFrame.width - size,
                y: screenFrame.y,
                width: size,
                height: size
            )
        }
    }
}

/// Pure dwell-and-cooldown state machine for hot-corner activation.
/// Requires zero polling timers: the host schedules a single one-shot delay only upon `handleMouseEntered`
/// returning a non-nil generation token, and cancels it immediately on `handleMouseExited`.
public struct HotCornerTriggerPolicy: Equatable, Sendable {
    public static let defaultDwellDuration: TimeInterval = 0.30
    public static let defaultCooldownDuration: TimeInterval = 0.60

    public let dwellDuration: TimeInterval
    public let cooldownDuration: TimeInterval

    public private(set) var isCursorInside: Bool = false
    public private(set) var hasTriggeredDuringCurrentEntry: Bool = false
    public private(set) var lastTriggeredAt: TimeInterval? = nil
    public private(set) var armedGeneration: UInt64 = 0

    public init(
        dwellDuration: TimeInterval = defaultDwellDuration,
        cooldownDuration: TimeInterval = defaultCooldownDuration
    ) {
        self.dwellDuration = max(0, dwellDuration)
        self.cooldownDuration = max(0, cooldownDuration)
    }

    /// Call when the cursor enters the corner sensor window.
    /// Returns a generation token if the host should schedule a one-shot `dwellDuration` wait, or `nil` if suppressed.
    public mutating func handleMouseEntered(
        now: TimeInterval,
        isLauncherVisible: Bool
    ) -> UInt64? {
        isCursorInside = true
        guard !isLauncherVisible, !hasTriggeredDuringCurrentEntry else {
            return nil
        }
        if let last = lastTriggeredAt, (now - last) < cooldownDuration {
            return nil
        }
        armedGeneration &+= 1
        return armedGeneration
    }

    /// Call when the cursor exits the corner sensor window. Invalidates any pending dwell generation.
    public mutating func handleMouseExited() {
        isCursorInside = false
        hasTriggeredDuringCurrentEntry = false
        armedGeneration &+= 1
    }

    /// Call when the one-shot `dwellDuration` wait finishes for `generation`.
    /// Returns `true` iff the launcher should open now.
    public mutating func handleDwellElapsed(
        generation: UInt64,
        now: TimeInterval,
        isLauncherVisible: Bool
    ) -> Bool {
        guard isCursorInside,
              !hasTriggeredDuringCurrentEntry,
              generation == armedGeneration,
              !isLauncherVisible else {
            return false
        }
        hasTriggeredDuringCurrentEntry = true
        lastTriggeredAt = now
        return true
    }

    public mutating func reset() {
        isCursorInside = false
        hasTriggeredDuringCurrentEntry = false
        lastTriggeredAt = nil
        armedGeneration &+= 1
    }
}

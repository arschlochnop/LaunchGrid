import CoreGraphics
import Foundation

/// Pure state machine normalizing trackpad gestures, smooth-scroll mice (e.g. Logitech MX Master 3, Mos),
/// and stepped mouse wheels into smooth page swipe offsets and discrete page-turn actions.
public struct ScrollPagingEngine: Sendable {
    public enum Phase: Equatable, Sendable {
        case none
        case began
        case changed
        case ended
        case cancelled
    }

    public struct Event: Equatable, Sendable {
        public let deltaX: CGFloat
        public let deltaY: CGFloat
        public let hasPreciseDeltas: Bool
        public let phase: Phase
        public let momentumPhase: Phase
        public let timestamp: TimeInterval

        public init(
            deltaX: CGFloat,
            deltaY: CGFloat,
            hasPreciseDeltas: Bool,
            phase: Phase,
            momentumPhase: Phase,
            timestamp: TimeInterval
        ) {
            self.deltaX = deltaX
            self.deltaY = deltaY
            self.hasPreciseDeltas = hasPreciseDeltas
            self.phase = phase
            self.momentumPhase = momentumPhase
            self.timestamp = timestamp
        }
    }

    public enum Action: Equatable, Sendable {
        case none
        case updateOffset(CGFloat)
        case nextPage
        case previousPage
        case cancelOffset
    }

    private var trackpadAccumulatedX: CGFloat = 0
    private var wheelAccumulated: CGFloat = 0
    private var lastWheelEventTime: TimeInterval = 0
    private var lastWheelPageTurnTime: TimeInterval = -10

    /// Threshold (in points) for unphased smooth-scroll mouse wheels (MX Master 3 / Mos / Logi Options+).
    public let smoothWheelThreshold: CGFloat
    /// Cooldown (in seconds) after a wheel-triggered page turn to swallow trailing smooth-scroll inertia.
    public let wheelCooldown: TimeInterval
    /// Idle gap (in seconds) after which an uncommitted wheel nudge resets.
    public let wheelIdleResetInterval: TimeInterval

    public init(
        smoothWheelThreshold: CGFloat = 44.0,
        wheelCooldown: TimeInterval = 0.32,
        wheelIdleResetInterval: TimeInterval = 0.16
    ) {
        self.smoothWheelThreshold = smoothWheelThreshold
        self.wheelCooldown = wheelCooldown
        self.wheelIdleResetInterval = wheelIdleResetInterval
    }

    public mutating func reset() {
        trackpadAccumulatedX = 0
        wheelAccumulated = 0
        lastWheelEventTime = 0
    }

    public mutating func handleIdleTimeout() -> Action {
        guard wheelAccumulated != 0 else { return .none }
        wheelAccumulated = 0
        return .cancelOffset
    }

    public mutating func process(
        _ event: Event,
        currentPage: Int,
        pageCount: Int,
        pageWidth: CGFloat
    ) -> Action {
        guard pageCount > 1 else { return .none }

        // 1. Phased gestures (Apple Trackpad / Magic Mouse): track finger live and snap on .ended/.cancelled.
        if event.hasPreciseDeltas && (event.phase != .none || event.momentumPhase != .none) {
            return handlePhasedTrackpad(
                event,
                currentPage: currentPage,
                pageCount: pageCount,
                pageWidth: pageWidth
            )
        }

        // 2. Unphased precise scroll (Logitech MX Master 3 thumb wheel, Logi Options+, Mos, etc.)
        if event.hasPreciseDeltas {
            return handleUnphasedSmoothWheel(
                event,
                currentPage: currentPage,
                pageCount: pageCount
            )
        }

        // 3. Stepped / discrete mouse wheel
        return handleSteppedWheel(
            event,
            currentPage: currentPage,
            pageCount: pageCount
        )
    }

    // MARK: - Private Handlers

    private mutating func handlePhasedTrackpad(
        _ event: Event,
        currentPage: Int,
        pageCount: Int,
        pageWidth: CGFloat
    ) -> Action {
        // Swallow momentum phase so a single flick never skips multiple pages
        if event.momentumPhase != .none {
            return .none
        }

        if event.phase == .began {
            trackpadAccumulatedX = 0
            wheelAccumulated = 0
        }

        if abs(event.deltaX) >= abs(event.deltaY) * 0.6 {
            trackpadAccumulatedX += event.deltaX
            let resistance = edgeResistance(
                delta: trackpadAccumulatedX,
                currentPage: currentPage,
                pageCount: pageCount
            )
            if event.phase != .ended && event.phase != .cancelled {
                return .updateOffset(trackpadAccumulatedX * resistance)
            }
        }

        if event.phase == .ended || event.phase == .cancelled {
            let threshold = max(80.0, pageWidth * 0.08)
            let finalX = trackpadAccumulatedX
            trackpadAccumulatedX = 0
            if finalX < -threshold && currentPage < pageCount - 1 {
                return .nextPage
            } else if finalX > threshold && currentPage > 0 {
                return .previousPage
            } else {
                return .cancelOffset
            }
        }

        return .none
    }

    private mutating func handleUnphasedSmoothWheel(
        _ event: Event,
        currentPage: Int,
        pageCount: Int
    ) -> Action {
        let primaryDelta = abs(event.deltaX) >= abs(event.deltaY) ? event.deltaX : event.deltaY
        guard abs(primaryDelta) > 0.05 else { return .none }

        // Swallow trailing smooth-scroll inertia right after a page turn
        if event.timestamp - lastWheelPageTurnTime < wheelCooldown {
            wheelAccumulated = 0
            return .none
        }

        // Reset stale accumulation after an idle gap or direction reversal
        if event.timestamp - lastWheelEventTime > wheelIdleResetInterval ||
            (wheelAccumulated > 0 && primaryDelta < 0) ||
            (wheelAccumulated < 0 && primaryDelta > 0) {
            wheelAccumulated = 0
        }
        lastWheelEventTime = event.timestamp
        wheelAccumulated += primaryDelta

        if wheelAccumulated <= -smoothWheelThreshold {
            wheelAccumulated = 0
            if currentPage < pageCount - 1 {
                lastWheelPageTurnTime = event.timestamp
                return .nextPage
            }
            return .cancelOffset
        }

        if wheelAccumulated >= smoothWheelThreshold {
            wheelAccumulated = 0
            if currentPage > 0 {
                lastWheelPageTurnTime = event.timestamp
                return .previousPage
            }
            return .cancelOffset
        }

        // Provide subtle live feedback as the thumb wheel begins turning
        let resistance = edgeResistance(
            delta: wheelAccumulated,
            currentPage: currentPage,
            pageCount: pageCount
        )
        return .updateOffset(wheelAccumulated * 1.4 * resistance)
    }

    private mutating func handleSteppedWheel(
        _ event: Event,
        currentPage: Int,
        pageCount: Int
    ) -> Action {
        guard event.timestamp - lastWheelPageTurnTime >= 0.24 else { return .none }

        let primaryDelta = abs(event.deltaX) >= abs(event.deltaY) ? event.deltaX : event.deltaY
        guard abs(primaryDelta) > 0.2 else { return .none }

        if primaryDelta < 0 {
            if currentPage < pageCount - 1 {
                lastWheelPageTurnTime = event.timestamp
                return .nextPage
            }
        } else {
            if currentPage > 0 {
                lastWheelPageTurnTime = event.timestamp
                return .previousPage
            }
        }
        return .none
    }

    private func edgeResistance(delta: CGFloat, currentPage: Int, pageCount: Int) -> CGFloat {
        if (delta > 0 && currentPage == 0) || (delta < 0 && currentPage >= pageCount - 1) {
            return 0.25
        }
        return 1.0
    }
}

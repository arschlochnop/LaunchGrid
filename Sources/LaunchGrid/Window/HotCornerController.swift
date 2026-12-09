import AppKit
import LaunchGridCore

/// Invisible 4x4pt screen-corner sensor window driven purely by AppKit NSTrackingArea.
/// Uses zero global mouse monitors, zero permissions, and zero idle timers.
@MainActor
final class HotCornerController {
    private let isLauncherVisible: () -> Bool
    private let onTrigger: () -> Void

    private var activeCorner: HotCorner = .disabled
    private var sensorPanels: [HotCornerSensorPanel] = []
    private var policy = HotCornerTriggerPolicy()
    private var dwellTask: Task<Void, Never>?
    private var screenObserver: NSObjectProtocol?

    init(
        isLauncherVisible: @escaping () -> Bool,
        onTrigger: @escaping () -> Void
    ) {
        self.isLauncherVisible = isLauncherVisible
        self.onTrigger = onTrigger
    }

    isolated deinit {
        teardown()
    }

    var activeSensorCount: Int {
        sensorPanels.count
    }

    func update(corner: HotCorner) {
        activeCorner = corner
        rebuildSensors()
    }

    private func rebuildSensors() {
        cancelPendingDwell()
        policy.reset()
        closeAllPanels()

        guard activeCorner != .disabled else {
            removeScreenObserver()
            return
        }

        installScreenObserverIfNeeded()

        for screen in NSScreen.screens {
            let screenRect = HotCornerRect(
                x: Double(screen.frame.origin.x),
                y: Double(screen.frame.origin.y),
                width: Double(screen.frame.size.width),
                height: Double(screen.frame.size.height)
            )
            guard let rect = HotCornerGeometry.sensorRect(for: activeCorner, in: screenRect) else {
                continue
            }
            let frame = NSRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            let panel = makeSensorPanel(frame: frame)
            panel.orderFrontRegardless()
            sensorPanels.append(panel)
        }
    }

    private func makeSensorPanel(frame: NSRect) -> HotCornerSensorPanel {
        let panel = HotCornerSensorPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        // Non-zero alpha (1/255) is invisible to the eye while keeping WindowServer hit-testing active for NSTrackingArea.
        panel.backgroundColor = NSColor.black.withAlphaComponent(0.005)
        panel.hasShadow = false
        panel.ignoresMouseEvents = false
        panel.isFloatingPanel = true
        panel.hidesOnDeactivate = false
        panel.isMovable = false
        panel.animationBehavior = .none
        // Sit above normal windows and Menu Bar, just below LauncherPanel (+2).
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]

        let sensorView = HotCornerSensorView(
            frame: NSRect(origin: .zero, size: frame.size),
            onMouseEntered: { [weak self] in
                self?.handleMouseEntered()
            },
            onMouseExited: { [weak self] in
                self?.handleMouseExited()
            }
        )
        panel.contentView = sensorView
        return panel
    }

    private func handleMouseEntered() {
        let now = CFAbsoluteTimeGetCurrent()
        guard let generation = policy.handleMouseEntered(
            now: now,
            isLauncherVisible: isLauncherVisible()
        ) else {
            return
        }

        cancelPendingDwell()
        let dwellNanos = UInt64(policy.dwellDuration * 1_000_000_000)
        dwellTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: dwellNanos)
            guard !Task.isCancelled, let self else { return }
            let elapsedNow = CFAbsoluteTimeGetCurrent()
            if self.policy.handleDwellElapsed(
                generation: generation,
                now: elapsedNow,
                isLauncherVisible: self.isLauncherVisible()
            ) {
                self.onTrigger()
            }
        }
    }

    private func handleMouseExited() {
        cancelPendingDwell()
        policy.handleMouseExited()
    }

    private func cancelPendingDwell() {
        dwellTask?.cancel()
        dwellTask = nil
    }

    private func closeAllPanels() {
        for panel in sensorPanels {
            panel.orderOut(nil)
            panel.close()
        }
        sensorPanels.removeAll()
    }

    private func installScreenObserverIfNeeded() {
        guard screenObserver == nil else { return }
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.rebuildSensors()
            }
        }
    }

    private func removeScreenObserver() {
        if let observer = screenObserver {
            NotificationCenter.default.removeObserver(observer)
            screenObserver = nil
        }
    }

    private func teardown() {
        cancelPendingDwell()
        removeScreenObserver()
        closeAllPanels()
    }
}

private final class HotCornerSensorPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

private final class HotCornerSensorView: NSView {
    private let onMouseEntered: () -> Void
    private let onMouseExited: () -> Void

    init(
        frame: NSRect,
        onMouseEntered: @escaping () -> Void,
        onMouseExited: @escaping () -> Void
    ) {
        self.onMouseEntered = onMouseEntered
        self.onMouseExited = onMouseExited
        super.init(frame: frame)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        for existing in trackingAreas {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) {
        onMouseEntered()
    }

    override func mouseExited(with event: NSEvent) {
        onMouseExited()
    }
}

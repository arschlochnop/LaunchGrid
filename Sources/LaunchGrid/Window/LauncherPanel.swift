import AppKit
import LaunchGridCore
import os
import QuartzCore
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private static let logger = Logger(subsystem: "com.launchgrid.app", category: "window")
    // Above Fullscreen apps, Dock, and Menu Bar, while staying below NSMenu (.popUpMenu = 101)
    private static let launcherWindowLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
    private static let launcherCollectionBehavior: NSWindow.CollectionBehavior = [
        .canJoinAllSpaces,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle
    ]
    private static let refreshCollectionBehavior: NSWindow.CollectionBehavior = [
        .moveToActiveSpace,
        .fullScreenAuxiliary,
        .stationary,
        .ignoresCycle
    ]

    private let viewModel: LauncherViewModel
    private var panel: LauncherPanel
    private let effectView: NSVisualEffectView
    private let hostingView: NSHostingView<LauncherRootView>

    private var previousApp: NSRunningApplication?
    private var launchedAppDuringSession = false
    private var isAnimatingOut = false
    private var isShowingPanel = false
    private var visibilityGeneration: UInt64 = 0
    private var lastShowTimestamp: CFAbsoluteTime = 0

    private var keyMonitor: Any?
    private var scrollMonitor: Any?
    private var swipeMonitor: Any?
    private var activeSpaceObserver: NSObjectProtocol?

    private var scrollPagingEngine = ScrollPagingEngine()
    private var scrollIdleResetTask: Task<Void, Never>?

    weak var searchTextField: NSTextField?

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel

        let initialFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
        let panel = Self.makePanel(frame: initialFrame)

        let effectView = NSVisualEffectView(frame: NSRect(origin: .zero, size: initialFrame.size))
        effectView.autoresizingMask = [.width, .height]
        effectView.material = .fullScreenUI
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        effectView.wantsLayer = true

        self.panel = panel
        self.effectView = effectView

        var registerSearchField: ((NSTextField) -> Void)?
        let rootView = LauncherRootView(
            viewModel: viewModel,
            onRegisterSearchField: { field in
                registerSearchField?(field)
            }
        )
        let hostingView = NSHostingView(rootView: rootView)
        hostingView.frame = effectView.bounds
        hostingView.autoresizingMask = [.width, .height]
        hostingView.wantsLayer = true
        hostingView.layer?.backgroundColor = NSColor.clear.cgColor
        self.hostingView = hostingView

        super.init()

        registerSearchField = { [weak self] field in
            self?.searchTextField = field
        }

        effectView.addSubview(hostingView)
        panel.contentView = effectView
        panel.delegate = self

        // Re-inject closure via updated rootView so searchTextField binds cleanly
        hostingView.rootView = LauncherRootView(
            viewModel: viewModel,
            onRegisterSearchField: { [weak self] field in
                self?.searchTextField = field
            }
        )

        activeSpaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                // If the user switches Spaces while the launcher is open (and not confirming Trash),
                // dismiss immediately so the panel never stays stranded on the previous Space.
                if self.isShowingPanel && self.viewModel.trashConfirmation == nil {
                    self.hideImmediately()
                }
            }
        }
    }

    isolated deinit {
        if let activeSpaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activeSpaceObserver)
        }
    }

    var isVisible: Bool {
        isShowingPanel && panel.isVisible && panel.isOnActiveSpace && !isAnimatingOut
    }

    private static func makePanel(frame: NSRect) -> LauncherPanel {
        let panel = LauncherPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isFloatingPanel = true
        panel.becomesKeyOnlyIfNeeded = false
        panel.worksWhenModal = true
        panel.level = launcherWindowLevel
        panel.collectionBehavior = launcherCollectionBehavior
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        return panel
    }

    private func recreatePanel(frame: NSRect) {
        let oldPanel = panel
        oldPanel.delegate = nil
        oldPanel.orderOut(nil)
        oldPanel.contentView = nil
        oldPanel.close()

        let freshPanel = Self.makePanel(frame: frame)
        effectView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.frame = effectView.bounds
        freshPanel.contentView = effectView
        freshPanel.delegate = self
        self.panel = freshPanel
    }

    private func hideImmediately() {
        visibilityGeneration &+= 1
        isAnimatingOut = false
        isShowingPanel = false
        removeEventMonitors()
        panel.orderOut(nil)
        panel.alphaValue = 0.0
        applyScaleTransform(1.0, animated: false)
    }

    func toggle() {
        if isVisible {
            hide(restorePreviousApp: true)
        } else {
            show()
        }
    }

    func show() {
        let startTime = CFAbsoluteTimeGetCurrent()
        visibilityGeneration &+= 1
        isAnimatingOut = false
        launchedAppDuringSession = false

        let frontApp = NSWorkspace.shared.frontmostApplication
        if frontApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontApp
        }

        let targetScreen = currentTargetScreen()
        let frame = targetScreen.frame

        // Ensure the panel is ordered out before refreshing Space membership so WindowServer
        // never keeps a stale Desktop-Space assignment when entering a newly created Fullscreen Space.
        if panel.isVisible && !panel.isOnActiveSpace {
            panel.orderOut(nil)
        }

        panel.level = Self.launcherWindowLevel
        // Toggle collectionBehavior so AppKit flushes fresh Space tags to WindowServer
        // (assigning the identical value is a no-op and can leave a reused panel stuck on a prior Space).
        panel.collectionBehavior = Self.refreshCollectionBehavior
        panel.collectionBehavior = Self.launcherCollectionBehavior
        panel.setFrame(frame, display: true)
        effectView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.frame = effectView.bounds

        viewModel.prepareForShow(screenSize: frame.size)

        installEventMonitors()

        panel.alphaValue = 0.0
        applyScaleTransform(1.055, animated: false)

        // Do NOT call NSApp.activate here: keeping the panel non-activating allows it to float
        // directly over native macOS Fullscreen Spaces without triggering a Space switch.
        lastShowTimestamp = CFAbsoluteTimeGetCurrent()
        panel.orderFrontRegardless()

        // Runtime self-healing: if SkyLight still placed the reused CGSWindowID on a previous Space
        // instead of the current Fullscreen Space, recreate a fresh panel (new CGSWindowID) while
        // keeping the warm SwiftUI hierarchy intact.
        var didRecreatePanel = false
        if !panel.isOnActiveSpace {
            Self.logger.notice("Launcher panel missed active space after orderFrontRegardless; recreating panel to join active space")
            recreatePanel(frame: frame)
            panel.alphaValue = 0.0
            applyScaleTransform(1.055, animated: false)
            panel.orderFrontRegardless()
            didRecreatePanel = true
        }

        panel.makeKey()
        isShowingPanel = true

        focusSearchField()

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        panel.animator().alphaValue = 1.0
        applyScaleTransform(1.0, animated: true, duration: 0.18, timing: .easeOut)
        CATransaction.commit()

        let syncMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        // Measure actual first-frame presentation after SwiftUI layout & CA transaction flush
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.hostingView.layoutSubtreeIfNeeded()
            CATransaction.flush()
            let firstFrameMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
            Self.logger.notice("Launcher show sync=\(syncMs, format: .fixed(precision: 1)) ms, firstFrame=\(firstFrameMs, format: .fixed(precision: 1)) ms (\(self.viewModel.allApps.count) apps, screen=\(Int(frame.width))x\(Int(frame.height)), onActiveSpace=\(self.panel.isOnActiveSpace), recreated=\(didRecreatePanel))")
        }
    }

    #if DEBUG
    /// Renders the live launcher SwiftUI view to a PNG image for debug verification only.
    func captureSnapshot(to url: URL) throws {
        hostingView.layoutSubtreeIfNeeded()
        let bounds = hostingView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        let originalMaterial = effectView.material
        let originalState = effectView.state
        effectView.isHidden = false
        effectView.material = .hudWindow
        effectView.state = .inactive

        let width = Int(bounds.width)
        let height = Int(bounds.height)
        guard let fgRep = hostingView.bitmapImageRepForCachingDisplay(in: bounds),
              let finalRep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: width,
                pixelsHigh: height,
                bitsPerSample: 8,
                samplesPerPixel: 4,
                hasAlpha: true,
                isPlanar: false,
                colorSpaceName: .deviceRGB,
                bytesPerRow: 0,
                bitsPerPixel: 0
              ) else {
            effectView.material = originalMaterial
            effectView.state = originalState
            return
        }
        hostingView.cacheDisplay(in: bounds, to: fgRep)
        effectView.material = originalMaterial
        effectView.state = originalState
        finalRep.size = bounds.size

        NSGraphicsContext.saveGraphicsState()
        if let nsCtx = NSGraphicsContext(bitmapImageRep: finalRep) {
            NSGraphicsContext.current = nsCtx
            let ctx = nsCtx.cgContext
            let colorSpace = CGColorSpaceCreateDeviceRGB()
            let colors = [
                CGColor(red: 0.14, green: 0.18, blue: 0.30, alpha: 1.0),
                CGColor(red: 0.10, green: 0.13, blue: 0.24, alpha: 1.0),
                CGColor(red: 0.18, green: 0.14, blue: 0.26, alpha: 1.0)
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 0.55, 1.0]) {
                ctx.drawLinearGradient(
                    gradient,
                    start: CGPoint(x: 0, y: bounds.height),
                    end: CGPoint(x: bounds.width, y: 0),
                    options: []
                )
            }
            fgRep.draw(in: bounds)
        }
        NSGraphicsContext.restoreGraphicsState()

        if let png = finalRep.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try png.write(to: url)
        }
    }
    #endif

    func hide(restorePreviousApp: Bool = true) {
        guard isShowingPanel, !isAnimatingOut else { return }
        visibilityGeneration &+= 1
        let hideGeneration = visibilityGeneration
        isAnimatingOut = true
        removeEventMonitors()

        let shouldRestore = restorePreviousApp && !launchedAppDuringSession
        let appToRestore = previousApp

        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            context.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0.0
            applyScaleTransform(1.045, animated: true, duration: 0.14, timing: .easeIn)
        } completionHandler: { [weak self] in
            Task { @MainActor in
                guard let self, self.visibilityGeneration == hideGeneration else { return }
                self.panel.orderOut(nil)
                self.isShowingPanel = false
                self.isAnimatingOut = false
                self.applyScaleTransform(1.0, animated: false)
                if shouldRestore && NSApp.isActive, let appToRestore, !appToRestore.isTerminated {
                    appToRestore.activate()
                }
            }
        }
    }

    func markAppLaunched() {
        launchedAppDuringSession = true
        hide(restorePreviousApp: false)
    }

    func focusSearchField() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isShowingPanel, let field = self.searchTextField else { return }
            self.panel.makeKey()
            self.panel.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let len = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: len, length: 0)
            }
        }
    }

    /// Reclaims key-window focus after an overlay or macOS Touch ID / admin prompt completes,
    /// so Esc / Return / typing immediately work again without clicking the panel.
    func restoreKeyFocusAfterOverlay() {
        guard isShowingPanel, !isAnimatingOut else { return }
        lastShowTimestamp = CFAbsoluteTimeGetCurrent()
        panel.orderFrontRegardless()
        panel.makeKey()
        if viewModel.trashConfirmation == nil && viewModel.openFolderID == nil {
            focusSearchField()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Stay on screen while the in-launcher Trash confirmation is waiting for an answer,
        // is deleting, or is showing an error.
        guard viewModel.trashConfirmation == nil else { return }
        guard CFAbsoluteTimeGetCurrent() - lastShowTimestamp > 0.15 else { return }
        if isVisible {
            hide(restorePreviousApp: false)
        }
    }

    // MARK: - Screen & Transform Helpers

    private func currentTargetScreen() -> NSScreen {
        let mouseLocation = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }) {
            return screen
        }
        return NSScreen.main ?? NSScreen.screens.first!
    }

    private func applyScaleTransform(
        _ scale: CGFloat,
        animated: Bool,
        duration: CFTimeInterval = 0.18,
        timing: CAMediaTimingFunctionName = .easeOut
    ) {
        guard let layer = hostingView.layer else { return }
        let bounds = hostingView.bounds
        let centerX = bounds.width * 0.5
        let centerY = bounds.height * 0.5

        var transform = CATransform3DIdentity
        transform = CATransform3DTranslate(transform, centerX, centerY, 0)
        transform = CATransform3DScale(transform, scale, scale, 1.0)
        transform = CATransform3DTranslate(transform, -centerX, -centerY, 0)

        if animated {
            let anim = CABasicAnimation(keyPath: "transform")
            anim.fromValue = layer.presentation()?.transform ?? layer.transform
            anim.toValue = transform
            anim.duration = duration
            anim.timingFunction = CAMediaTimingFunction(name: timing)
            layer.add(anim, forKey: "launchgrid.scale")
        } else {
            layer.removeAnimation(forKey: "launchgrid.scale")
        }
        layer.transform = transform
    }

    // MARK: - Event Monitors (Keyboard + Trackpad/Mouse Paging)

    private func installEventMonitors() {
        removeEventMonitors()

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, event.window === self.panel else {
                return event
            }
            return self.handleKeyDown(event)
        }

        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.isVisible, event.window === self.panel else {
                return event
            }
            // The Trash confirmation is modal: no paging or scrolling underneath it.
            if self.viewModel.trashConfirmation != nil {
                return nil
            }
            // Allow native scrolling inside open folder overlay or flat grid (search / category filter)
            if self.viewModel.openFolderID != nil || self.viewModel.isShowingFlatGrid {
                return event
            }
            self.handleScrollWheel(event)
            return nil
        }

        swipeMonitor = NSEvent.addLocalMonitorForEvents(matching: .swipe) { [weak self] event in
            guard let self, self.isVisible, event.window === self.panel else {
                return event
            }
            if self.viewModel.trashConfirmation != nil {
                return nil
            }
            guard self.viewModel.openFolderID == nil, !self.viewModel.isShowingFlatGrid else {
                return event
            }
            if event.deltaX < 0 {
                self.viewModel.nextPage()
            } else if event.deltaX > 0 {
                self.viewModel.previousPage()
            }
            return nil
        }
    }

    private func removeEventMonitors() {
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        if let scrollMonitor {
            NSEvent.removeMonitor(scrollMonitor)
            self.scrollMonitor = nil
        }
        if let swipeMonitor {
            NSEvent.removeMonitor(swipeMonitor)
            self.swipeMonitor = nil
        }
        scrollIdleResetTask?.cancel()
        scrollIdleResetTask = nil
        scrollPagingEngine.reset()
    }

    private func hasActiveIMEComposition() -> Bool {
        if let editor = panel.firstResponder as? NSTextView {
            return editor.hasMarkedText()
        }
        return false
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        // The Trash confirmation overlay is modal and takes every key first, so nothing reaches
        // search, selection, paging, launching or the settings shortcut while it is showing.
        if let confirmation = viewModel.trashConfirmation {
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let input = TrashConfirmationKeyInput(
                keyCode: event.keyCode,
                command: modifiers.contains(.command),
                option: modifiers.contains(.option),
                control: modifiers.contains(.control),
                shift: modifiers.contains(.shift)
            )
            switch TrashConfirmationKeyPolicy.action(for: input, phase: confirmation.phase) {
            case .cancel:
                viewModel.cancelTrashConfirmation()
            case .confirm:
                viewModel.confirmMoveToTrash()
            case .dismissError:
                viewModel.dismissTrashError()
            case .swallow:
                break
            }
            return nil
        }

        // Never intercept while Chinese/Japanese/Korean IME is composing text, or while renaming a folder!
        if hasActiveIMEComposition() || viewModel.isEditingFolderName {
            return event
        }

        // Extract only actual user modifiers (command/option/control/shift).
        // On macOS, arrow keys always include `.numericPad` and `.function` in `deviceIndependentFlagsMask`,
        // and Caps Lock adds `.capsLock`; ignoring those prevents arrow keys and shortcuts from breaking.
        let userModifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let keyInput = LauncherKeyInput(
            keyCode: event.keyCode,
            command: userModifiers.contains(.command),
            option: userModifiers.contains(.option),
            control: userModifiers.contains(.control),
            shift: userModifiers.contains(.shift)
        )

        switch LauncherKeyPolicy.action(
            for: keyInput,
            isFolderOpen: viewModel.openFolderID != nil,
            isSearching: viewModel.isSearching
        ) {
        case .openSettings:
            hide(restorePreviousApp: false)
            viewModel.onRequestOpenSettings?()
            return nil
        case .launchSearchResult(let index):
            _ = viewModel.launchSearchResult(at: index)
            return nil
        case .previousPage:
            viewModel.previousPage()
            return nil
        case .nextPage:
            viewModel.nextPage()
            return nil
        case .cycleCategory(let backwards):
            viewModel.cycleCategoryFilter(backwards: backwards)
            return nil
        case .escape:
            if viewModel.openFolderID != nil {
                viewModel.closeFolder()
                focusSearchField()
            } else if CategoryFilterEngine.escapeAction(for: viewModel.selectedCategoryFilter) == .resetCategoryFilterToAll {
                viewModel.selectCategoryFilter(.all)
                focusSearchField()
            } else {
                hide(restorePreviousApp: true)
            }
            return nil
        case .launchSelectedOrFirst:
            viewModel.launchSelectedOrFirst()
            return nil
        case .arrow(let direction):
            switch direction {
            case .left: viewModel.handleArrowKey(.left)
            case .right: viewModel.handleArrowKey(.right)
            case .up: viewModel.handleArrowKey(.up)
            case .down: viewModel.handleArrowKey(.down)
            }
            return nil
        case .passthrough:
            break
        }

        // Ensure typing automatically goes to the search field if focus drifted (and not editing folder name)
        if viewModel.openFolderID == nil,
           let field = searchTextField,
           panel.firstResponder !== field && panel.firstResponder !== field.currentEditor(),
           userModifiers.intersection([.command, .control, .option]).isEmpty,
           let chars = event.characters, !chars.isEmpty {
            panel.makeFirstResponder(field)
        }

        return event
    }

    private func handleScrollWheel(_ event: NSEvent) {
        guard !viewModel.isShowingFlatGrid, viewModel.pageCount > 1 else { return }

        // Fall back to legacy deltaX/deltaY if scrollingDeltaX/Y are both zero (some third-party mouse drivers)
        let dx = (event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0)
            ? event.deltaX * 10
            : event.scrollingDeltaX
        let dy = (event.scrollingDeltaX == 0 && event.scrollingDeltaY == 0)
            ? event.deltaY * 10
            : event.scrollingDeltaY

        let mapped = ScrollPagingEngine.Event(
            deltaX: dx,
            deltaY: dy,
            hasPreciseDeltas: event.hasPreciseScrollingDeltas,
            phase: mapScrollPhase(event.phase),
            momentumPhase: mapScrollPhase(event.momentumPhase),
            timestamp: CFAbsoluteTimeGetCurrent()
        )

        let action = scrollPagingEngine.process(
            mapped,
            currentPage: viewModel.currentPage,
            pageCount: viewModel.pageCount,
            pageWidth: panel.frame.width
        )

        switch action {
        case .none:
            break
        case .updateOffset(let offset):
            viewModel.pageSwipeOffset = offset
            if mapped.phase == .none {
                scheduleScrollIdleReset()
            }
        case .nextPage:
            scrollIdleResetTask?.cancel()
            viewModel.nextPage()
        case .previousPage:
            scrollIdleResetTask?.cancel()
            viewModel.previousPage()
        case .cancelOffset:
            scrollIdleResetTask?.cancel()
            viewModel.pageSwipeOffset = 0
        }
    }

    private func scheduleScrollIdleReset() {
        scrollIdleResetTask?.cancel()
        scrollIdleResetTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, let self else { return }
            if self.scrollPagingEngine.handleIdleTimeout() == .cancelOffset {
                self.viewModel.pageSwipeOffset = 0
            }
        }
    }

    private func mapScrollPhase(_ phase: NSEvent.Phase) -> ScrollPagingEngine.Phase {
        if phase.contains(.began) { return .began }
        if phase.contains(.changed) { return .changed }
        if phase.contains(.ended) { return .ended }
        if phase.contains(.cancelled) { return .cancelled }
        return .none
    }
}

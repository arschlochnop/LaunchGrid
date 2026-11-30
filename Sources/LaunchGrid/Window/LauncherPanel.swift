import AppKit
import LaunchGridCore
import QuartzCore
import SwiftUI

final class LauncherPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

@MainActor
final class LauncherWindowController: NSObject, NSWindowDelegate {
    private let viewModel: LauncherViewModel
    private let panel: LauncherPanel
    private let effectView: NSVisualEffectView
    private let hostingView: NSHostingView<LauncherRootView>

    private var previousApp: NSRunningApplication?
    private var launchedAppDuringSession = false
    private var isAnimatingOut = false
    private var isShowingPanel = false
    private var isPresentingModalAlert = false

    private var keyMonitor: Any?
    private var scrollMonitor: Any?

    // Trackpad swipe state
    private var accumulatedSwipeX: CGFloat = 0
    private var swipeLockedForGesture = false
    private var lastWheelPageTurnTime: CFAbsoluteTime = 0

    weak var searchTextField: NSTextField?

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel

        let initialFrame = NSScreen.main?.frame ?? NSRect(x: 0, y: 0, width: 1512, height: 982)
        let panel = LauncherPanel(
            contentRect: initialFrame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none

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
    }

    var isVisible: Bool {
        isShowingPanel && panel.isVisible && !isAnimatingOut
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
        isAnimatingOut = false
        launchedAppDuringSession = false

        let frontApp = NSWorkspace.shared.frontmostApplication
        if frontApp?.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp = frontApp
        }

        let targetScreen = currentTargetScreen()
        let frame = targetScreen.frame
        panel.setFrame(frame, display: true)
        effectView.frame = NSRect(origin: .zero, size: frame.size)
        hostingView.frame = effectView.bounds

        viewModel.prepareForShow(screenSize: frame.size)

        installEventMonitors()

        panel.alphaValue = 0.0
        applyScaleTransform(1.055, animated: false)

        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        isShowingPanel = true

        focusSearchField()

        CATransaction.begin()
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        panel.animator().alphaValue = 1.0
        applyScaleTransform(1.0, animated: true, duration: 0.18, timing: .easeOut)
        CATransaction.commit()

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        print(String(format: "[LaunchGrid] Launcher shown in %.1f ms (%d apps, screen=%.0fx%.0f)", elapsedMs, viewModel.allApps.count, frame.width, frame.height))
        fflush(stdout)
    }

    /// Renders the live launcher SwiftUI view to a PNG image for visual verification.
    func captureSnapshot(to url: URL) throws {
        hostingView.layoutSubtreeIfNeeded()
        let bounds = hostingView.bounds
        guard bounds.width > 0, bounds.height > 0 else { return }

        // Temporarily detach from NSVisualEffectView fallback fill so transparency composites cleanly over backdrop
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

    func hide(restorePreviousApp: Bool = true) {
        guard isShowingPanel, !isAnimatingOut else { return }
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
                guard let self else { return }
                self.panel.orderOut(nil)
                self.isShowingPanel = false
                self.isAnimatingOut = false
                self.applyScaleTransform(1.0, animated: false)
                if shouldRestore, let appToRestore, !appToRestore.isTerminated {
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
            self.panel.makeFirstResponder(field)
            if let editor = field.currentEditor() {
                let len = (field.stringValue as NSString).length
                editor.selectedRange = NSRange(location: len, length: 0)
            }
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        // Keep panel visible while a Trash confirmation alert or system auth prompt is active
        guard !isPresentingModalAlert else { return }
        if isVisible {
            hide(restorePreviousApp: false)
        }
    }

    func confirmAndMoveToTrash(_ app: AppItem) {
        guard AppActionPolicy.canMoveToTrash(url: app.url) else { return }

        isPresentingModalAlert = true
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "确定要将「\(app.displayName)」移到废纸篓吗？"
        alert.informativeText = "路径：\(app.url.path)\n\n移到废纸篓后，可随时在访达的废纸篓中放回原处。"
        let trashButton = alert.addButton(withTitle: "移到废纸篓")
        trashButton.hasDestructiveAction = true
        alert.addButton(withTitle: "取消")
        alert.window.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)

        let response = alert.runModal()
        guard response == .alertFirstButtonReturn else {
            isPresentingModalAlert = false
            panel.makeKeyAndOrderFront(nil)
            return
        }

        NSWorkspace.shared.recycle([app.url]) { [weak self] _, error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    let errAlert = NSAlert()
                    errAlert.alertStyle = .critical
                    errAlert.messageText = "无法将「\(app.displayName)」移到废纸篓"
                    errAlert.informativeText = error.localizedDescription
                    errAlert.addButton(withTitle: "好")
                    errAlert.window.level = NSWindow.Level(rawValue: self.panel.level.rawValue + 1)
                    errAlert.runModal()
                } else {
                    await self.viewModel.didTrashApp(app)
                }
                self.isPresentingModalAlert = false
                if self.isShowingPanel {
                    NSApp.activate(ignoringOtherApps: true)
                    self.panel.makeKeyAndOrderFront(nil)
                }
            }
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
            // Allow native scrolling inside open folder overlay or search results
            if self.viewModel.openFolderID != nil || self.viewModel.isSearching {
                return event
            }
            self.handleScrollWheel(event)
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
        accumulatedSwipeX = 0
        swipeLockedForGesture = false
    }

    private func hasActiveIMEComposition() -> Bool {
        if let editor = panel.firstResponder as? NSTextView {
            return editor.hasMarkedText()
        }
        return false
    }

    private func handleKeyDown(_ event: NSEvent) -> NSEvent? {
        // Never intercept while Chinese/Japanese/Korean IME is composing text, or while renaming a folder!
        if hasActiveIMEComposition() || viewModel.isEditingFolderName {
            return event
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        // ⌘, -> open Settings
        if flags == .command && event.keyCode == 43 {
            hide(restorePreviousApp: false)
            viewModel.onRequestOpenSettings?()
            return nil
        }

        // ⌘← / ⌘→ -> direct page flip
        if flags == .command && event.keyCode == 123 {
            viewModel.previousPage()
            return nil
        }
        if flags == .command && event.keyCode == 124 {
            viewModel.nextPage()
            return nil
        }

        switch event.keyCode {
        case 53: // Esc
            if viewModel.openFolderID != nil {
                viewModel.closeFolder()
                focusSearchField()
            } else {
                hide(restorePreviousApp: true)
            }
            return nil
        case 36, 76: // Return / Keypad Enter
            viewModel.launchSelectedOrFirst()
            return nil
        case 116: // Page Up
            viewModel.previousPage()
            return nil
        case 121: // Page Down
            viewModel.nextPage()
            return nil
        case 123: // Left Arrow
            if flags.isEmpty {
                viewModel.handleArrowKey(.left)
                return nil
            }
        case 124: // Right Arrow
            if flags.isEmpty {
                viewModel.handleArrowKey(.right)
                return nil
            }
        case 125: // Down Arrow
            if flags.isEmpty {
                viewModel.handleArrowKey(.down)
                return nil
            }
        case 126: // Up Arrow
            if flags.isEmpty {
                viewModel.handleArrowKey(.up)
                return nil
            }
        default:
            break
        }

        // Ensure typing automatically goes to the search field if focus drifted (and not editing folder name)
        if viewModel.openFolderID == nil,
           let field = searchTextField,
           panel.firstResponder !== field && panel.firstResponder !== field.currentEditor(),
           flags.intersection([.command, .control, .option]).isEmpty,
           let chars = event.characters, !chars.isEmpty {
            panel.makeFirstResponder(field)
        }

        return event
    }

    private func handleScrollWheel(_ event: NSEvent) {
        guard !viewModel.isSearching, viewModel.pageCount > 1 else { return }

        if event.hasPreciseScrollingDeltas {
            handleTrackpadScroll(event)
        } else {
            handleMouseWheelScroll(event)
        }
    }

    private func handleTrackpadScroll(_ event: NSEvent) {
        // Ignore momentum phase completely so a single flick never skips multiple pages
        if event.momentumPhase != [] {
            return
        }

        let phase = event.phase
        if phase == .began {
            accumulatedSwipeX = 0
            swipeLockedForGesture = false
        }

        guard !swipeLockedForGesture else {
            if phase == .ended || phase == .cancelled {
                swipeLockedForGesture = false
                accumulatedSwipeX = 0
                viewModel.pageSwipeOffset = 0
            }
            return
        }

        // Primarily horizontal swipe
        if abs(event.scrollingDeltaX) >= abs(event.scrollingDeltaY) * 0.6 {
            accumulatedSwipeX += event.scrollingDeltaX
            let resistance: CGFloat
            if (accumulatedSwipeX > 0 && viewModel.currentPage == 0) ||
                (accumulatedSwipeX < 0 && viewModel.currentPage >= viewModel.pageCount - 1) {
                resistance = 0.25
            } else {
                resistance = 1.0
            }
            viewModel.pageSwipeOffset = accumulatedSwipeX * resistance
        }

        if phase == .ended || phase == .cancelled {
            let threshold = max(80.0, panel.frame.width * 0.08)
            if accumulatedSwipeX < -threshold && viewModel.currentPage < viewModel.pageCount - 1 {
                viewModel.nextPage()
            } else if accumulatedSwipeX > threshold && viewModel.currentPage > 0 {
                viewModel.previousPage()
            } else {
                viewModel.pageSwipeOffset = 0
            }
            accumulatedSwipeX = 0
            swipeLockedForGesture = true
        }
    }

    private func handleMouseWheelScroll(_ event: NSEvent) {
        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastWheelPageTurnTime > 0.24 else { return }

        let primaryDelta = abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY)
            ? event.scrollingDeltaX
            : event.scrollingDeltaY

        guard abs(primaryDelta) > 0.5 else { return }

        if primaryDelta < 0 {
            if viewModel.currentPage < viewModel.pageCount - 1 {
                viewModel.nextPage()
                lastWheelPageTurnTime = now
            }
        } else {
            if viewModel.currentPage > 0 {
                viewModel.previousPage()
                lastWheelPageTurnTime = now
            }
        }
    }
}

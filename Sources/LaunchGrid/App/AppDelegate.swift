import AppKit
import Carbon
import LaunchGridCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "com.launchgrid.app", category: "lifecycle")

    private var viewModel: LauncherViewModel!
    private var launcherWindowController: LauncherWindowController!
    private var settingsWindowController: SettingsWindowController!
    private var hotKeyManager: GlobalHotKeyManager!
    private let launchAtLoginManager = LaunchAtLoginManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        setupMainMenu()

        let store: LayoutStore
        #if DEBUG
        let dataDir = extractArgumentValue("--data-dir").map { URL(fileURLWithPath: $0, isDirectory: true) }
        store = dataDir.map { LayoutStore(baseDirectory: $0) } ?? LayoutStore()
        #else
        store = LayoutStore()
        #endif

        let viewModel = LauncherViewModel(store: store)
        let launcherController = LauncherWindowController(viewModel: viewModel)
        let settingsController = SettingsWindowController(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager
        )

        self.viewModel = viewModel
        self.launcherWindowController = launcherController
        self.settingsWindowController = settingsController

        let hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.launcherWindowController.toggle()
        }
        self.hotKeyManager = hotKeyManager

        viewModel.onRequestClose = { [weak self] in
            self?.launcherWindowController.hide(restorePreviousApp: true)
        }
        viewModel.onAppLaunched = { [weak self] in
            self?.launcherWindowController.markAppLaunched()
        }
        viewModel.onRequestOpenSettings = { [weak self] in
            self?.launcherWindowController.hide(restorePreviousApp: false)
            self?.settingsWindowController.showWindow()
        }
        viewModel.onHotKeyConfigChanged = { [weak self] newConfig in
            self?.hotKeyManager.register(newConfig) ?? .unregistered
        }
        viewModel.onRequestMoveToTrash = { [weak self] app in
            self?.launcherWindowController.confirmAndMoveToTrash(app)
        }

        let initialStatus = hotKeyManager.register(viewModel.settings.hotKey)
        viewModel.updateHotKeyStatus(initialStatus)

        let launchedAsLoginItem = isLaunchedAsLoginItem()

        #if DEBUG
        let args = Set(CommandLine.arguments)
        let startHidden = launchedAsLoginItem || args.contains("--background")
        let initialQuery = extractArgumentValue("--search")
        let openSettingsOnLaunch = args.contains("--settings")
        let settingsTabArg = extractArgumentValue("--settings-tab")
        let snapshotPath = extractArgumentValue("--snapshot")
        let initialPage = extractArgumentValue("--page").flatMap(Int.init)
        let openFirstFolder = args.contains("--open-first-folder")
        #else
        let startHidden = launchedAsLoginItem
        #endif

        Task { @MainActor in
            let scanStart = CFAbsoluteTimeGetCurrent()
            await viewModel.initialLoadAndWarmup()
            let scanMs = (CFAbsoluteTimeGetCurrent() - scanStart) * 1000.0
            Self.logger.info("Initial scan & icon prewarm finished in \(scanMs, format: .fixed(precision: 1)) ms (\(viewModel.allApps.count) apps)")

            #if DEBUG
            if openSettingsOnLaunch {
                let tab: SettingsTab
                switch settingsTabArg {
                case "appearance": tab = .appearance
                case "hidden": tab = .hiddenApps
                default: tab = .general
                }
                settingsController.showWindow(initialTab: tab)
                if let snapshotPath {
                    try? await Task.sleep(for: .milliseconds(450))
                    try? settingsController.captureSnapshot(to: URL(fileURLWithPath: snapshotPath))
                    NSApp.terminate(nil)
                }
                return
            }
            #endif

            if !startHidden {
                launcherController.show()
                #if DEBUG
                if let initialPage {
                    viewModel.goToPage(initialPage)
                }
                if let initialQuery, !initialQuery.isEmpty {
                    viewModel.searchQuery = initialQuery
                }
                if openFirstFolder {
                    if let folderID = viewModel.layout.pages.flatMap(\.items).compactMap({ item -> UUID? in
                        if case .folder(let folder) = item { return folder.id }
                        return nil
                    }).first {
                        viewModel.openFolder(folderID, selectFirst: true)
                    }
                }
                if let snapshotPath {
                    try? await Task.sleep(for: .milliseconds(550))
                    try? launcherController.captureSnapshot(to: URL(fileURLWithPath: snapshotPath))
                    NSApp.terminate(nil)
                }
                #endif
            } else {
                Self.logger.info("Started silently in background (login item or background mode)")
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        launcherWindowController.toggle()
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationDockMenu(_ sender: NSApplication) -> NSMenu? {
        let menu = NSMenu()
        let openItem = NSMenuItem(title: "打开 LaunchGrid", action: #selector(toggleLauncherAction), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)
        return menu
    }

    @objc private func toggleLauncherAction() {
        launcherWindowController.toggle()
    }

    @objc private func openSettingsAction() {
        launcherWindowController.hide(restorePreviousApp: false)
        settingsWindowController.showWindow()
    }

    /// Detects whether macOS launched this app automatically as a Login Item via SMAppService.
    private func isLaunchedAsLoginItem() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              event.eventID == AEEventID(kAEOpenApplication),
              let propData = event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData)) else {
            return false
        }
        return propData.enumCodeValue == DescType(keyAELaunchedAsLogInItem)
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "退出 LaunchGrid", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // Edit menu (enables ⌘C / ⌘V / ⌘A / ⌘X in search & settings text fields)
        let editMenuItem = NSMenuItem()
        let editMenu = NSMenu(title: "编辑")
        editMenu.addItem(NSMenuItem(title: "剪切", action: #selector(NSText.cut(_:)), keyEquivalent: "x"))
        editMenu.addItem(NSMenuItem(title: "拷贝", action: #selector(NSText.copy(_:)), keyEquivalent: "c"))
        editMenu.addItem(NSMenuItem(title: "粘贴", action: #selector(NSText.paste(_:)), keyEquivalent: "v"))
        editMenu.addItem(NSMenuItem(title: "全选", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"))
        editMenuItem.submenu = editMenu
        mainMenu.addItem(editMenuItem)

        NSApp.mainMenu = mainMenu
    }

    #if DEBUG
    private func extractArgumentValue(_ flag: String) -> String? {
        let args = CommandLine.arguments
        guard let idx = args.firstIndex(of: flag), idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1]
    }
    #endif
}

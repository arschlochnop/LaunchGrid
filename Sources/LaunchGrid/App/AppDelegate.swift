import AppKit
import Carbon
import LaunchGridCore
import MacAppShell
import MacAppShellCore
import os

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private static let logger = Logger(subsystem: "com.launchgrid.app", category: "lifecycle")

    private let singleInstanceGuard = SingleInstanceGuard()
    private let launchAtLoginController = LaunchAtLoginController()
    private let updater = GitHubUpdateChecker(metadata: LaunchGridMetadata.metadata)

    private var viewModel: LauncherViewModel!
    private var launcherWindowController: LauncherWindowController!
    private var settingsWindowController: SettingsWindowController!
    private var smartOrganizeWindowController: SmartOrganizeWindowController!
    private var aboutWindowController: AboutWindowController!
    private var hotKeyManager: GlobalHotKeyManager!
    private var hotCornerController: HotCornerController!

    func applicationDidFinishLaunching(_ notification: Notification) {
        #if DEBUG
        let args = Set(CommandLine.arguments)
        let allowMultiple = args.contains("--data-dir") || args.contains("--allow-multiple")
        #else
        let allowMultiple = false
        #endif

        if !allowMultiple, singleInstanceGuard.terminateIfDuplicate() {
            return
        }

        NSApp.setActivationPolicy(.accessory)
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

        let extraDiagnosticsProvider: () -> [DiagnosticsField] = { [weak self] in
            self?.buildExtraDiagnostics() ?? []
        }

        let smartOrganizeController = SmartOrganizeWindowController(viewModel: viewModel)
        smartOrganizeController.onDidApplyAndRequestLauncher = { [weak self] in
            self?.launcherWindowController.show()
        }

        let settingsController = SettingsWindowController(
            viewModel: viewModel,
            launchAtLoginController: launchAtLoginController,
            updater: updater,
            extraDiagnostics: extraDiagnosticsProvider,
            onRequestSmartOrganize: { [weak smartOrganizeController] in
                smartOrganizeController?.showWindow(reopenLauncherOnApply: false)
            }
        )
        let aboutController = AboutWindowController(
            metadata: LaunchGridMetadata.metadata,
            extraDiagnostics: extraDiagnosticsProvider,
            onCheckForUpdates: { [weak self] in
                self?.checkForUpdatesAction()
            }
        )

        self.viewModel = viewModel
        self.launcherWindowController = launcherController
        self.settingsWindowController = settingsController
        self.smartOrganizeWindowController = smartOrganizeController
        self.aboutWindowController = aboutController

        if !allowMultiple {
            singleInstanceGuard.observeActivationRequests { [weak self] in
                self?.launcherWindowController?.show()
            }
        }

        updater.onBeforeTerminate = { [weak self] in
            self?.singleInstanceGuard.stopObserving()
        }

        let hotKeyManager = GlobalHotKeyManager { [weak self] in
            self?.launcherWindowController.toggle()
        }
        self.hotKeyManager = hotKeyManager

        let hotCornerController = HotCornerController(
            isLauncherVisible: { [weak self] in
                self?.launcherWindowController.isVisible ?? false
            },
            onTrigger: { [weak self] in
                self?.launcherWindowController.show()
            }
        )
        self.hotCornerController = hotCornerController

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
        viewModel.onRequestOpenSmartOrganize = { [weak self] in
            self?.launcherWindowController.hide(restorePreviousApp: false)
            self?.smartOrganizeWindowController.showWindow(reopenLauncherOnApply: true)
        }
        viewModel.onHotKeyConfigChanged = { [weak self] newConfig in
            self?.hotKeyManager.register(newConfig) ?? .unregistered
        }
        viewModel.onHotCornerChanged = { [weak self] newCorner in
            self?.hotCornerController.update(corner: newCorner)
        }
        viewModel.onRestorePanelFocus = { [weak self] in
            self?.launcherWindowController.restoreKeyFocusAfterOverlay()
        }

        let initialStatus = hotKeyManager.register(viewModel.settings.hotKey)
        viewModel.updateHotKeyStatus(initialStatus)
        hotCornerController.update(corner: viewModel.settings.hotCorner)

        let launchedAsLoginItem = LaunchAtLoginController.isLaunchedAsLoginItem()

        #if DEBUG
        let startHidden = launchedAsLoginItem || args.contains("--background")
        let initialQuery = extractArgumentValue("--search")
        let openSettingsOnLaunch = args.contains("--settings")
        let openSmartOrganizeOnLaunch = args.contains("--smart-organize")
        let applySmartOrganizeOnLaunch = args.contains("--apply-smart-organize")
        let openAboutOnLaunch = args.contains("--about")
        let checkUpdateOnLaunch = args.contains("--check-update")
        let settingsTabArg = extractArgumentValue("--settings-tab")
        let snapshotPath = extractArgumentValue("--snapshot")
        let initialPage = extractArgumentValue("--page").flatMap(Int.init)
        let openFirstFolder = args.contains("--open-first-folder")
        let initialCategoryArg = extractArgumentValue("--category")
        let demoHideAppKey = extractArgumentValue("--demo-hide-app")
        let shouldStartScheduledUpdates = snapshotPath == nil && !allowMultiple
        #else
        let startHidden = launchedAsLoginItem
        let shouldStartScheduledUpdates = true
        #endif

        if shouldStartScheduledUpdates {
            updater.startScheduledChecks()
        }

        Task { @MainActor in
            let scanStart = CFAbsoluteTimeGetCurrent()
            await viewModel.initialLoadAndWarmup()
            let scanMs = (CFAbsoluteTimeGetCurrent() - scanStart) * 1000.0
            let ruleCount = AppCategorizer.loadBuiltInRules().exactBundleIDs.count
            let categorizedOther = viewModel.allApps.filter { $0.category == .other }.count
            Self.logger.notice("Initial scan & icon prewarm finished in \(scanMs, format: .fixed(precision: 1)) ms (\(viewModel.allApps.count) apps, rules=\(ruleCount), other=\(categorizedOther))")

            #if DEBUG
            if openAboutOnLaunch {
                aboutController.showWindow()
                return
            }

            if openSmartOrganizeOnLaunch {
                smartOrganizeController.showWindow(reopenLauncherOnApply: false)
                return
            }

            if applySmartOrganizeOnLaunch {
                let plan = viewModel.makeSmartOrganizePlan(scope: .ungroupedOnly)
                viewModel.applySmartOrganize(plan: plan)
            }

            if openSettingsOnLaunch {
                let tab: SettingsTab
                switch settingsTabArg {
                case "appearance": tab = .appearance
                case "hidden": tab = .hiddenApps
                case "update": tab = .update
                case "about": tab = .about
                default: tab = .general
                }
                settingsController.showWindow(initialTab: tab)
                if checkUpdateOnLaunch {
                    await updater.check(userInitiated: true, presentAlert: false)
                }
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
                if let initialCategoryArg {
                    if initialCategoryArg == "frequent" {
                        viewModel.selectCategoryFilter(.frequent)
                    } else if let category = AppCategory(rawValue: initialCategoryArg) {
                        viewModel.selectCategoryFilter(.category(category))
                    }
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
                if let demoHideAppKey, let targetApp = viewModel.appsByKey[demoHideAppKey] {
                    viewModel.hideAppWithUndo(targetApp)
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

        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updateItem.target = self
        menu.addItem(updateItem)

        let settingsItem = NSMenuItem(title: "设置…", action: #selector(openSettingsAction), keyEquivalent: "")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let aboutItem = NSMenuItem(title: "关于 LaunchGrid", action: #selector(openAboutAction), keyEquivalent: "")
        aboutItem.target = self
        menu.addItem(aboutItem)

        return menu
    }

    @objc private func toggleLauncherAction() {
        launcherWindowController.toggle()
    }

    @objc private func openSettingsAction() {
        launcherWindowController.hide(restorePreviousApp: false)
        settingsWindowController.showWindow()
    }

    @objc private func openAboutAction() {
        launcherWindowController.hide(restorePreviousApp: false)
        aboutWindowController.showWindow()
    }

    @objc private func checkForUpdatesAction() {
        launcherWindowController.hide(restorePreviousApp: false)
        Task { @MainActor in
            await updater.check(userInitiated: true, presentAlert: true)
        }
    }

    @objc private func openGitHubHomepageAction() {
        if let url = LaunchGridMetadata.metadata.homepageURL {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func openGitHubIssueAction() {
        DiagnosticsReporter.openGitHubIssue(
            metadata: LaunchGridMetadata.metadata,
            extraFields: buildExtraDiagnostics()
        )
    }

    private func buildExtraDiagnostics() -> [DiagnosticsField] {
        guard let viewModel else { return [] }
        return [
            DiagnosticsField(
                label: "已发现应用",
                value: "\(viewModel.allApps.count) 个（\(viewModel.pageCount) 页，隐藏 \(viewModel.settings.hiddenAppKeys.count) 个）"
            ),
            DiagnosticsField(
                label: "当前网格",
                value: "\(viewModel.dimensions.rows) × \(viewModel.dimensions.columns)"
            ),
            DiagnosticsField(
                label: "全局快捷键",
                value: viewModel.settings.hotKey.displayString
            ),
            DiagnosticsField(
                label: "开机自启动",
                value: launchAtLoginController.isEnabled ? "已开启" : "未开启"
            )
        ]
    }

    private func setupMainMenu() {
        let mainMenu = NSMenu()

        // App menu
        let appMenuItem = NSMenuItem()
        let appMenu = NSMenu()

        let aboutItem = NSMenuItem(title: "关于 LaunchGrid", action: #selector(openAboutAction), keyEquivalent: "")
        aboutItem.target = self
        appMenu.addItem(aboutItem)

        let updateItem = NSMenuItem(title: "检查更新…", action: #selector(checkForUpdatesAction), keyEquivalent: "")
        updateItem.target = self
        appMenu.addItem(updateItem)

        appMenu.addItem(.separator())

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

        // Window menu (enables ⌘W / ⌘M on Settings and About windows)
        let windowMenuItem = NSMenuItem()
        let windowMenu = NSMenu(title: "窗口")
        windowMenu.addItem(NSMenuItem(title: "最小化", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "关闭窗口", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        windowMenuItem.submenu = windowMenu
        mainMenu.addItem(windowMenuItem)

        // Help menu
        let helpMenuItem = NSMenuItem()
        let helpMenu = NSMenu(title: "帮助")

        let homepageItem = NSMenuItem(title: "访问 GitHub 主页", action: #selector(openGitHubHomepageAction), keyEquivalent: "")
        homepageItem.target = self
        helpMenu.addItem(homepageItem)

        let issueItem = NSMenuItem(title: "在 GitHub 反馈问题…", action: #selector(openGitHubIssueAction), keyEquivalent: "")
        issueItem.target = self
        helpMenu.addItem(issueItem)

        helpMenuItem.submenu = helpMenu
        mainMenu.addItem(helpMenuItem)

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

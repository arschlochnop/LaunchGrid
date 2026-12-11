import AppKit
import Carbon
import LaunchGridCore
import MacAppShell
import MacAppShellCore
import Observation
import SwiftUI

@MainActor
@Observable
private final class SettingsNavigationState {
    var selectedTab: SettingsTab = .general
}

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let viewModel: LauncherViewModel
    private let launchAtLoginController: LaunchAtLoginController
    private let updater: GitHubUpdateChecker
    private let extraDiagnostics: () -> [DiagnosticsField]
    private let onRequestSmartOrganize: () -> Void
    private let navigation = SettingsNavigationState()
    private var window: NSWindow?

    init(
        viewModel: LauncherViewModel,
        launchAtLoginController: LaunchAtLoginController,
        updater: GitHubUpdateChecker,
        extraDiagnostics: @escaping () -> [DiagnosticsField],
        onRequestSmartOrganize: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.launchAtLoginController = launchAtLoginController
        self.updater = updater
        self.extraDiagnostics = extraDiagnostics
        self.onRequestSmartOrganize = onRequestSmartOrganize
        super.init()
    }

    func showWindow(initialTab: SettingsTab = .general) {
        navigation.selectedTab = initialTab
        launchAtLoginController.refresh()
        viewModel.refreshLayoutSnapshots()

        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let contentView = SettingsView(
            viewModel: viewModel,
            launchAtLoginController: launchAtLoginController,
            updater: updater,
            navigation: navigation,
            extraDiagnostics: extraDiagnostics,
            onRequestSmartOrganize: onRequestSmartOrganize
        )
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "LaunchGrid 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 600, height: 590))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self

        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // Release the closed Desktop-Space window so macOS never anchors the app's
        // Space affinity to Desktop 1 when the launcher is later invoked over a Fullscreen Space.
        if (notification.object as? NSWindow) === window {
            window?.delegate = nil
            window = nil
        }
    }

    #if DEBUG
    func captureSnapshot(to url: URL) throws {
        guard let contentView = window?.contentView else { return }
        contentView.layoutSubtreeIfNeeded()
        let bounds = contentView.bounds
        guard bounds.width > 0, bounds.height > 0,
              let rep = contentView.bitmapImageRepForCachingDisplay(in: bounds) else {
            return
        }
        contentView.cacheDisplay(in: bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try png.write(to: url)
        }
    }
    #endif
}

enum SettingsTab: String, CaseIterable, Identifiable {
    case general = "通用"
    case appearance = "外观与网格"
    case hiddenApps = "隐藏应用"
    case update = "更新"
    case about = "关于"

    var id: String { rawValue }
}

private struct SettingsView: View {
    @Bindable var viewModel: LauncherViewModel
    let launchAtLoginController: LaunchAtLoginController
    let updater: GitHubUpdateChecker
    @Bindable var navigation: SettingsNavigationState
    let extraDiagnostics: () -> [DiagnosticsField]
    let onRequestSmartOrganize: () -> Void

    @State private var isRecordingHotKey = false
    @State private var showResetConfirmation = false
    @State private var showClearUsageConfirmation = false
    @State private var pendingRestoreSnapshot: LayoutSnapshot?
    @State private var restoreFeedback: String?

    // Grid appearance state
    @State private var useCustomGrid = false
    @State private var customRows = 5
    @State private var customColumns = 7

    // Hidden apps filter
    @State private var hiddenSearch = ""

    var body: some View {
        VStack(spacing: 0) {
            Picker("", selection: $navigation.selectedTab) {
                ForEach(SettingsTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 20)
            .padding(.top, 14)
            .padding(.bottom, 10)

            Divider()

            Group {
                switch navigation.selectedTab {
                case .general:
                    generalTab
                case .appearance:
                    appearanceTab
                case .hiddenApps:
                    hiddenAppsTab
                case .update:
                    updateTab
                case .about:
                    aboutTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 600, height: 590)
        .onAppear {
            launchAtLoginController.refresh()
            syncGridStateFromSettings()
        }
        .alert("重置所有应用布局？", isPresented: $showResetConfirmation) {
            Button("取消", role: .cancel) {}
            Button("重置布局", role: .destructive) {
                viewModel.resetLayout()
            }
        } message: {
            Text("将恢复默认排序并解散所有已创建的文件夹（已隐藏应用列表保持不变）。")
        }
        .alert("清除所有使用记录？", isPresented: $showClearUsageConfirmation) {
            Button("取消", role: .cancel) {}
            Button("清除记录", role: .destructive) {
                viewModel.clearUsageHistory()
            }
        } message: {
            Text("将清空所有应用的启动次数与最近启动时间记录，不影响已排好的网格布局与文件夹。")
        }
        .alert(
            "还原到整理前布局？",
            isPresented: Binding(
                get: { pendingRestoreSnapshot != nil },
                set: { if !$0 { pendingRestoreSnapshot = nil } }
            ),
            presenting: pendingRestoreSnapshot
        ) { snapshot in
            Button("取消", role: .cancel) {}
            Button("确认还原") {
                viewModel.restoreLayoutSnapshot(snapshot)
                restoreFeedback = "已还原至 \(Self.snapshotDateFormatter.string(from: snapshot.createdAt)) 的布局快照"
            }
        } message: { snapshot in
            Text("将恢复 \(Self.snapshotDateFormatter.string(from: snapshot.createdAt))（\(snapshot.reason)）的布局，并自动与当前已安装应用核对：移除已卸载应用，追加新安装应用。")
        }
    }

    // MARK: - Tab 1: General

    private var generalTab: some View {
        Form {
            Section("唤起方式") {
                HStack {
                    Text("全局快捷键")
                    Spacer()
                    HotKeyRecorderControl(
                        config: viewModel.settings.hotKey,
                        isRecording: $isRecordingHotKey
                    ) { newConfig in
                        viewModel.updateHotKey(newConfig)
                    }
                    Button("恢复默认") {
                        isRecordingHotKey = false
                        viewModel.updateHotKey(.defaultHotKey)
                    }
                    .disabled(viewModel.settings.hotKey == .defaultHotKey)
                }

                hotKeyStatusRow

                Picker(
                    "屏幕触发角",
                    selection: Binding(
                        get: { viewModel.settings.hotCorner },
                        set: { viewModel.updateHotCorner($0) }
                    )
                ) {
                    ForEach(HotCorner.allCases) { corner in
                        Text(corner.displayName).tag(corner)
                    }
                }

                Text("鼠标移至所选屏幕角落并停留约 0.3 秒即可唤起，无需系统权限、空闲零唤醒。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("系统集成") {
                LaunchAtLoginToggle(controller: launchAtLoginController)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("后台常驻运行")
                        Text("隐藏程序坞（Dock）图标；可通过快捷键、触发角或再次打开应用唤起")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("退出 LaunchGrid", role: .destructive) {
                        NSApp.terminate(nil)
                    }
                }

                Text("多显示器环境下，唤起时将自动显示在鼠标光标所在的屏幕上。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("应用索引与布局") {
                HStack {
                    Text("已发现应用")
                    Spacer()
                    Text("\(viewModel.allApps.count) 个（共 \(viewModel.pageCount) 页，隐藏 \(viewModel.settings.hiddenAppKeys.count) 个）")
                        .foregroundStyle(.secondary)
                    Button("立即刷新") {
                        Task { await viewModel.refreshApps() }
                    }
                    .disabled(viewModel.isScanning)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("一键智能归组")
                        Text("按分类生成文件夹（预览确认后再执行，自动保留最近 5 份快照）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("智能整理…") {
                        onRequestSmartOrganize()
                    }
                    if viewModel.layoutSnapshots.isEmpty {
                        Button("还原到整理前") {}
                            .disabled(true)
                    } else {
                        Menu("还原到整理前") {
                            ForEach(viewModel.layoutSnapshots) { snapshot in
                                Button {
                                    pendingRestoreSnapshot = snapshot
                                } label: {
                                    Text("\(Self.snapshotDateFormatter.string(from: snapshot.createdAt)) · \(snapshot.folderCount) 个文件夹 / \(snapshot.appCount) 个应用")
                                }
                            }
                        }
                        .fixedSize()
                    }
                }

                if let restoreFeedback {
                    Label(restoreFeedback, systemImage: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.green)
                }

                Toggle(
                    "新安装的应用自动放入对应分类文件夹",
                    isOn: Binding(
                        get: { viewModel.settings.autoGroupNewApps },
                        set: { viewModel.updateAutoGroupNewApps($0) }
                    )
                )

                Text("仅放入未锁定的自动生成文件夹；手动建的文件夹，或重命名/增删成员后自动锁定的文件夹不受影响。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("使用频次记录")
                        Text("已记录 \(viewModel.usageRecordCount) 个应用的启动频次（用于搜索排序与「常用」标签）")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("清除使用记录", role: .destructive) {
                        showClearUsageConfirmation = true
                    }
                    .disabled(viewModel.usageRecordCount == 0)
                }

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("重置网格布局")
                        Text("清除自定义排序和文件夹，按应用名称重新分页")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("重置布局", role: .destructive) {
                        showResetConfirmation = true
                    }
                }
            }

            Section("配置备份与恢复") {
                ConfigBackupPanel(
                    configuration: ConfigBackupConfiguration(
                        appName: LaunchGridMetadata.metadata.appName,
                        dataDirectory: viewModel.dataDirectoryURL,
                        fileNames: ["layout.json", "settings.json"]
                    )
                ) { _ in
                    viewModel.reloadFromStore()
                    syncGridStateFromSettings()
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 2: Appearance & Grid

    private var appearanceTab: some View {
        Form {
            Section("图标外观") {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("图标大小")
                        Spacer()
                        Text("\(Int(viewModel.settings.iconSize)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: Binding(
                            get: { viewModel.settings.iconSize },
                            set: { viewModel.updateIconSize($0) }
                        ),
                        in: 56...120,
                        step: 4
                    )
                    .labelsHidden()
                    HStack {
                        Text("小 (56pt)").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("默认 (84pt)").font(.caption2).foregroundStyle(.secondary)
                        Spacer()
                        Text("大 (120pt)").font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }

            Section("分页网格行列数") {
                Picker("布局模式", selection: $useCustomGrid) {
                    Text("自动（按当前屏幕尺寸自适应）").tag(false)
                    Text("自定义固定行列").tag(true)
                }
                .onChange(of: useCustomGrid) { _, isCustom in
                    if isCustom {
                        viewModel.updateGridMode(.fixed(rows: customRows, columns: customColumns))
                    } else {
                        viewModel.updateGridMode(.auto)
                    }
                }

                if useCustomGrid {
                    Stepper("行数：\(customRows) 行", value: $customRows, in: 3...8)
                        .onChange(of: customRows) { _, newRows in
                            viewModel.updateGridMode(.fixed(rows: newRows, columns: customColumns))
                        }

                    Stepper("列数：\(customColumns) 列", value: $customColumns, in: 4...10)
                        .onChange(of: customColumns) { _, newCols in
                            viewModel.updateGridMode(.fixed(rows: customRows, columns: newCols))
                        }
                }

                HStack {
                    Text("当前生效网格")
                    Spacer()
                    Text("\(viewModel.dimensions.rows) 行 × \(viewModel.dimensions.columns) 列（每页 \(viewModel.dimensions.itemsPerPage) 个）")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    // MARK: - Tab 3: Hidden Apps

    private var hiddenAppsTab: some View {
        let filteredApps: [AppItem] = {
            let trimmed = hiddenSearch.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return viewModel.allApps }
            return AppSearchEngine.search(query: trimmed, in: viewModel.allApps)
        }()
        let hiddenSet = viewModel.hiddenAppKeysSet

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("筛选应用（支持中文与拼音）", text: $hiddenSearch)
                        .textFieldStyle(.plain)
                    if !hiddenSearch.isEmpty {
                        Button {
                            hiddenSearch = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                )

                Text("已隐藏 \(hiddenSet.count) 个")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if !hiddenSet.isEmpty {
                    Button("全部显示") {
                        viewModel.showAllHiddenApps()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)

            Divider()

            List(filteredApps) { app in
                let isHidden = hiddenSet.contains(app.id)
                HStack(spacing: 12) {
                    AsyncAppIconView(
                        app: app,
                        iconCache: viewModel.iconCache,
                        size: 28,
                        revision: viewModel.iconWarmupRevision
                    )

                    VStack(alignment: .leading, spacing: 1) {
                        Text(app.displayName)
                            .font(.system(size: 13, weight: .medium))
                        Text(app.bundleIdentifier ?? app.url.path)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Toggle(
                        "隐藏",
                        isOn: Binding(
                            get: { isHidden },
                            set: { viewModel.setAppHidden(app.id, hidden: $0) }
                        )
                    )
                    .toggleStyle(.switch)
                    .labelsHidden()
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset)
        }
    }

    // MARK: - Tab 4: Update

    private var updateTab: some View {
        UpdateSettingsView(updater: updater)
    }

    // MARK: - Tab 5: About

    private var aboutTab: some View {
        VStack(spacing: 0) {
            AboutView(
                metadata: LaunchGridMetadata.metadata,
                extraDiagnostics: extraDiagnostics
            ) {
                Task {
                    await updater.check(userInitiated: true, presentAlert: true)
                }
            }
            .frame(maxWidth: .infinity)

            Form {
                Section("支持与诊断") {
                    DiagnosticsButtonsView(
                        metadata: LaunchGridMetadata.metadata,
                        extraFields: extraDiagnostics
                    )
                }
            }
            .formStyle(.grouped)
            .scrollDisabled(true)
            .frame(height: 120)
        }
    }

    // MARK: - Helpers

    @ViewBuilder
    private var hotKeyStatusRow: some View {
        switch viewModel.hotKeyStatus {
        case .registered(let config):
            Label("已注册 \(config.displayString)（无需辅助功能权限）", systemImage: "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(.green)
        case .failed(let config, let status):
            Label("快捷键 \(config.displayString) 注册失败（可能与其他应用冲突，错误码 \(status)），请更换组合键", systemImage: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.orange)
        case .unregistered:
            Label("快捷键尚未注册", systemImage: "info.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func syncGridStateFromSettings() {
        switch viewModel.settings.gridMode {
        case .auto:
            useCustomGrid = false
            customRows = viewModel.dimensions.rows
            customColumns = viewModel.dimensions.columns
        case .fixed(let rows, let cols):
            useCustomGrid = true
            customRows = rows
            customColumns = cols
        }
    }

    private static let snapshotDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM-dd HH:mm:ss"
        return df
    }()
}

private struct HotKeyRecorderControl: View {
    let config: HotKeyConfig
    @Binding var isRecording: Bool
    let onRecorded: (HotKeyConfig) -> Void

    @State private var monitor: Any?

    var body: some View {
        Button {
            if isRecording {
                stopRecording()
            } else {
                startRecording()
            }
        } label: {
            Text(isRecording ? "请按下组合键（Esc 取消）" : config.displayString)
                .font(.system(size: 13, weight: .medium, design: .monospaced))
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isRecording ? Color.accentColor.opacity(0.18) : Color.primary.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(isRecording ? Color.accentColor : Color.primary.opacity(0.16), lineWidth: 1)
                        )
                )
        }
        .buttonStyle(.plain)
        .onDisappear {
            stopRecording()
        }
    }

    private func startRecording() {
        stopRecording()
        isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { // Esc cancels recording
                stopRecording()
                return nil
            }
            let modifiers = carbonModifiers(from: event.modifierFlags)
            let isFunctionKey = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111].contains(Int(event.keyCode))
            guard modifiers != 0 || isFunctionKey else {
                NSSound.beep()
                return nil
            }
            let newConfig = HotKeyConfig(keyCode: UInt32(event.keyCode), carbonModifiers: modifiers)
            stopRecording()
            onRecorded(newConfig)
            return nil
        }
    }

    private func stopRecording() {
        isRecording = false
        if let monitor {
            NSEvent.removeMonitor(monitor)
            self.monitor = nil
        }
    }

    private func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var result: UInt32 = 0
        if flags.contains(.command) { result |= UInt32(cmdKey) }
        if flags.contains(.option) { result |= UInt32(optionKey) }
        if flags.contains(.shift) { result |= UInt32(shiftKey) }
        if flags.contains(.control) { result |= UInt32(controlKey) }
        return result
    }
}

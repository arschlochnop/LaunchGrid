import AppKit
import Carbon
import LaunchGridCore
import SwiftUI

@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private let viewModel: LauncherViewModel
    private let launchAtLoginManager: LaunchAtLoginManager
    private var window: NSWindow?

    init(viewModel: LauncherViewModel, launchAtLoginManager: LaunchAtLoginManager) {
        self.viewModel = viewModel
        self.launchAtLoginManager = launchAtLoginManager
        super.init()
    }

    func showWindow() {
        if let existing = window {
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let contentView = SettingsView(
            viewModel: viewModel,
            launchAtLoginManager: launchAtLoginManager
        )
        let hostingController = NSHostingController(rootView: contentView)

        let window = NSWindow(contentViewController: hostingController)
        window.title = "LaunchGrid 设置"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.setContentSize(NSSize(width: 480, height: 320))
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self

        self.window = window
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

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
}

private struct SettingsView: View {
    @Bindable var viewModel: LauncherViewModel
    let launchAtLoginManager: LaunchAtLoginManager

    @State private var isRecordingHotKey = false
    @State private var launchAtLoginEnabled = false
    @State private var launchAtLoginHint: String?

    var body: some View {
        Form {
            Section("唤起快捷键") {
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
            }

            Section("系统集成") {
                Toggle("开机自动启动", isOn: $launchAtLoginEnabled)
                    .disabled(!launchAtLoginManager.isRunningFromAppBundle)
                    .onChange(of: launchAtLoginEnabled) { _, newValue in
                        let result = launchAtLoginManager.setEnabled(newValue)
                        switch result {
                        case .success(let state):
                            applyLoginState(state)
                        case .failure(let error):
                            launchAtLoginHint = "设置失败：\(error.localizedDescription)"
                            refreshLoginState()
                        }
                    }

                if let launchAtLoginHint {
                    Text(launchAtLoginHint)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Section("应用索引") {
                HStack {
                    Text("已发现应用")
                    Spacer()
                    Text("\(viewModel.allApps.count) 个（共 \(viewModel.pageCount) 页）")
                        .foregroundStyle(.secondary)
                    Button("立即刷新") {
                        Task { await viewModel.refreshApps() }
                    }
                    .disabled(viewModel.isScanning)
                }
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460, minHeight: 280)
        .onAppear {
            refreshLoginState()
        }
    }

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

    private func refreshLoginState() {
        applyLoginState(launchAtLoginManager.currentState())
    }

    private func applyLoginState(_ state: LaunchAtLoginManager.State) {
        switch state {
        case .enabled:
            launchAtLoginEnabled = true
            launchAtLoginHint = nil
        case .disabled:
            launchAtLoginEnabled = false
            launchAtLoginHint = nil
        case .requiresApproval:
            launchAtLoginEnabled = true
            launchAtLoginHint = "请在「系统设置 → 通用 → 登录项与扩展」中允许 LaunchGrid"
        case .unavailable(let reason):
            launchAtLoginEnabled = false
            launchAtLoginHint = reason
        }
    }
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
            // Require at least one modifier key (or F1-F12)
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

import AppKit
import LaunchGridCore
import SwiftUI

@MainActor
final class SmartOrganizeWindowController: NSObject, NSWindowDelegate {
    private let viewModel: LauncherViewModel
    private var window: NSWindow?
    private var shouldReopenLauncherAfterApply = false
    var onDidApplyAndRequestLauncher: (() -> Void)?

    init(viewModel: LauncherViewModel) {
        self.viewModel = viewModel
        super.init()
    }

    func showWindow(reopenLauncherOnApply: Bool = false) {
        self.shouldReopenLauncherAfterApply = reopenLauncherOnApply

        let contentView = SmartOrganizePreviewView(
            viewModel: viewModel,
            onCancel: { [weak self] in
                self?.window?.close()
            },
            onApply: { [weak self] plan, excludedGroups, excludedApps in
                guard let self else { return }
                self.viewModel.applySmartOrganize(
                    plan: plan,
                    excludedGroupIDs: excludedGroups,
                    excludedAppKeys: excludedApps
                )
                self.window?.close()
                if self.shouldReopenLauncherAfterApply {
                    self.onDidApplyAndRequestLauncher?()
                }
            }
        )

        if let existing = window {
            existing.contentViewController = NSHostingController(rootView: contentView)
            NSApp.activate(ignoringOtherApps: true)
            existing.makeKeyAndOrderFront(nil)
            return
        }

        let hosting = NSHostingController(rootView: contentView)
        let win = NSWindow(contentViewController: hosting)
        win.title = "智能整理预览"
        win.styleMask = [.titled, .closable, .miniaturizable]
        win.setContentSize(NSSize(width: 640, height: 560))
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self

        self.window = win
        NSApp.activate(ignoringOtherApps: true)
        win.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        if (notification.object as? NSWindow) === window {
            window?.delegate = nil
            window = nil
        }
    }
}

private struct SmartOrganizePreviewView: View {
    let viewModel: LauncherViewModel
    let onCancel: () -> Void
    let onApply: (SmartOrganizePlan, Set<UUID>, Set<String>) -> Void

    @State private var scope: SmartOrganizeScope = .ungroupedOnly
    @State private var plan: SmartOrganizePlan
    @State private var excludedGroupIDs: Set<UUID> = []
    @State private var excludedAppKeys: Set<String> = []

    init(
        viewModel: LauncherViewModel,
        onCancel: @escaping () -> Void,
        onApply: @escaping (SmartOrganizePlan, Set<UUID>, Set<String>) -> Void
    ) {
        self.viewModel = viewModel
        self.onCancel = onCancel
        self.onApply = onApply
        _plan = State(initialValue: viewModel.makeSmartOrganizePlan(scope: .ungroupedOnly))
    }

    private var effectiveGroupStats: (folderCount: Int, appCount: Int) {
        var folders = 0
        var apps = 0
        for group in plan.groups {
            guard !excludedGroupIDs.contains(group.id) else { continue }
            let chosen = group.appKeys.filter { !excludedAppKeys.contains($0) }
            let isValid = group.targetExistingFolderID != nil
                ? !chosen.isEmpty
                : chosen.count >= SmartOrganizeEngine.minimumGroupSize
            if isValid {
                folders += 1
                apps += chosen.count
            }
        }
        return (folders, apps)
    }

    var body: some View {
        let stats = effectiveGroupStats

        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Picker("整理范围", selection: $scope) {
                    ForEach(SmartOrganizeScope.allCases) { option in
                        Text(option.displayName).tag(option)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: scope) { _, nextScope in
                    excludedGroupIDs = []
                    excludedAppKeys = []
                    plan = viewModel.makeSmartOrganizePlan(scope: nextScope)
                }

                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(Color.accentColor)
                    if stats.folderCount > 0 {
                        Text("将归组 \(stats.folderCount) 个文件夹（共 \(stats.appCount) 个应用），其余保持平铺")
                            .font(.callout.weight(.medium))
                    } else {
                        Text("当前没有可生效的归组方案")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }

                Text(scopeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 12)

            Divider()

            if plan.groups.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 32, weight: .light))
                        .foregroundStyle(.secondary)
                    Text("无需进一步归组")
                        .font(.headline)
                    Text("同一分类下至少需要 \(SmartOrganizeEngine.minimumGroupSize) 个未归类应用才会自动建夹，手动文件夹与已锁定文件夹保持不变。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(spacing: 12) {
                        ForEach(plan.groups) { group in
                            groupCard(group)
                        }
                    }
                    .padding(16)
                }
            }

            Divider()

            HStack {
                Text("执行前会自动保存当前布局快照（最多保留 5 份），随时可在设置中还原。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") {
                    onCancel()
                }
                .keyboardShortcut(.cancelAction)

                Button("确认整理") {
                    onApply(plan, excludedGroupIDs, excludedAppKeys)
                }
                .keyboardShortcut(.defaultAction)
                .disabled(stats.folderCount == 0)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 640, height: 560)
    }

    private var scopeDescription: String {
        switch scope {
        case .ungroupedOnly:
            return "仅整理未归入任何文件夹的应用；所有已有文件夹（含手动与自动文件夹）均保留原状。"
        case .allUnlocked:
            return "展开未锁定的自动生成文件夹并全量重新按分类归组；手动建的文件夹和用户修改过的锁定文件夹绝不改动。"
        }
    }

    private func groupCard(_ group: PlannedFolderGroup) -> some View {
        let groupEnabled = !excludedGroupIDs.contains(group.id)
        let selectedKeys = group.appKeys.filter { !excludedAppKeys.contains($0) }
        let belowMinThreshold = group.targetExistingFolderID == nil
            && groupEnabled
            && selectedKeys.count < SmartOrganizeEngine.minimumGroupSize

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Toggle(
                    "",
                    isOn: Binding(
                        get: { groupEnabled },
                        set: { enabled in
                            if enabled {
                                excludedGroupIDs.remove(group.id)
                            } else {
                                excludedGroupIDs.insert(group.id)
                            }
                        }
                    )
                )
                .toggleStyle(.checkbox)
                .labelsHidden()

                Image(systemName: group.category.symbolName)
                    .foregroundStyle(Color.accentColor)

                Text(group.name)
                    .font(.system(size: 14, weight: .semibold))

                Text(group.targetExistingFolderID != nil ? "并入已有文件夹" : "新建文件夹")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))

                Spacer()

                if belowMinThreshold {
                    Text("不足 \(SmartOrganizeEngine.minimumGroupSize) 个，将保持平铺")
                        .font(.caption)
                        .foregroundStyle(.orange)
                } else {
                    Text("\(selectedKeys.count) / \(group.appKeys.count) 个应用")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            let columns = [GridItem(.adaptive(minimum: 170), spacing: 8)]
            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                ForEach(group.appKeys, id: \.self) { appKey in
                    if let app = viewModel.appsByKey[appKey] {
                        let isAppChecked = groupEnabled && !excludedAppKeys.contains(appKey)
                        HStack(spacing: 6) {
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { isAppChecked },
                                    set: { checked in
                                        if checked {
                                            excludedGroupIDs.remove(group.id)
                                            excludedAppKeys.remove(appKey)
                                        } else {
                                            excludedAppKeys.insert(appKey)
                                        }
                                    }
                                )
                            )
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            .disabled(!groupEnabled)

                            AsyncAppIconView(
                                app: app,
                                iconCache: viewModel.iconCache,
                                size: 20,
                                revision: viewModel.iconWarmupRevision
                            )

                            Text(app.displayName)
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .foregroundStyle(isAppChecked ? .primary : .secondary)
                        }
                    }
                }
            }
            .padding(.leading, 22)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(groupEnabled && !belowMinThreshold ? 0.045 : 0.02))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
                )
        )
        .opacity(groupEnabled ? 1.0 : 0.58)
    }
}

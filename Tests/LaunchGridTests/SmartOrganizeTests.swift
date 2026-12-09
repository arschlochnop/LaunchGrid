import Foundation
import Testing
@testable import LaunchGridCore

@Suite("一键智能归组、锁定与布局快照")
struct SmartOrganizeTests {
    private func makeApp(_ id: String, name: String? = nil, category: AppCategory) -> AppItem {
        let display = name ?? id
        let py = PinyinConverter.convert(display)
        return AppItem(
            id: id,
            bundleIdentifier: id,
            url: URL(fileURLWithPath: "/Applications/\(display).app"),
            displayName: display,
            englishName: display,
            fileName: display,
            pinyinFull: py.full,
            pinyinInitials: py.initials,
            pinyinSyllables: py.syllables,
            category: category
        )
    }

    @Test("阈值与位置规则：不足 3 个保持平铺，≥ 3 个在最靠前成员位置建夹，其余图标依次补位")
    func thresholdAndEarliestMemberPlacement() {
        let apps = [
            makeApp("a.office1", category: .office),
            makeApp("b.dev1", category: .development),
            makeApp("c.browser1", category: .browser),
            makeApp("d.dev2", category: .development),
            makeApp("e.browser2", category: .browser),
            makeApp("f.dev3", category: .development),
            makeApp("g.office2", category: .office)
        ]
        let appsByKey = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        let initial = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 10)

        let plan = SmartOrganizeEngine.makePlan(from: initial, appsByKey: appsByKey, scope: .ungroupedOnly)
        // 只有 dev 有 3 个；office(2) 和 browser(2) 均不足 3 个不建夹
        #expect(plan.groups.count == 1)
        #expect(plan.groups[0].category == .development)
        #expect(plan.groups[0].name == "开发")
        #expect(plan.groups[0].appKeys == ["b.dev1", "d.dev2", "f.dev3"])

        let organized = SmartOrganizeEngine.apply(plan: plan, to: initial, itemsPerPage: 10)
        #expect(organized.pages.count == 1)
        let items = organized.pages[0].items
        // b.dev1 原在 index 1，故「开发」文件夹落在 index 1；其余图标按原相对顺序依次补位
        #expect(items.count == 5)
        #expect(items[0] == .app(key: "a.office1"))
        if case .folder(let devFolder) = items[1] {
            #expect(devFolder.name == "开发")
            #expect(devFolder.sourceCategory == .development)
            #expect(devFolder.isLocked == false)
            #expect(devFolder.appKeys == ["b.dev1", "d.dev2", "f.dev3"])
        } else {
            Issue.record("预期 index 1 为自动生成的「开发」文件夹")
        }
        #expect(items[2] == .app(key: "c.browser1"))
        #expect(items[3] == .app(key: "e.browser2"))
        #expect(items[4] == .app(key: "g.office2"))
    }

    @Test("单夹超过 16 个自动均衡拆分，且系统工具与效率工具各自独立")
    func splitsFoldersOver16AndKeepsSystemAndProductivitySeparate() {
        let sysApps = (1...19).map { makeApp("sys.\($0)", category: .systemUtilities) }
        let prodApps = (1...4).map { makeApp("prod.\($0)", category: .productivity) }
        let allApps = sysApps + prodApps
        let appsByKey = Dictionary(uniqueKeysWithValues: allApps.map { ($0.id, $0) })
        let initial = LayoutEngine.buildDefaultLayout(apps: allApps, itemsPerPage: 35)

        let plan = SmartOrganizeEngine.makePlan(from: initial, appsByKey: appsByKey, scope: .ungroupedOnly)
        let sysGroups = plan.groups.filter { $0.category == .systemUtilities }
        let prodGroups = plan.groups.filter { $0.category == .productivity }

        #expect(sysGroups.count == 2)
        #expect(sysGroups[0].name == "系统工具")
        #expect(sysGroups[1].name == "系统工具 2")
        #expect(sysGroups[0].appKeys.count == 10)
        #expect(sysGroups[1].appKeys.count == 9)
        #expect(sysGroups.allSatisfy { $0.appKeys.count <= SmartOrganizeEngine.maxAppsPerFolder })

        #expect(prodGroups.count == 1)
        #expect(prodGroups[0].name == "效率工具")
        #expect(prodGroups[0].appKeys.count == 4)
    }

    @Test("手动文件夹与修改后自动锁定的文件夹不受全量重新归组影响")
    func manualAndLockedFoldersAreProtectedFromAutoOrganize() {
        let apps = [
            makeApp("m1", category: .development),
            makeApp("m2", category: .development),
            makeApp("a1", category: .aiTools),
            makeApp("a2", category: .aiTools),
            makeApp("a3", category: .aiTools),
            makeApp("d1", category: .development),
            makeApp("d2", category: .development),
            makeApp("d3", category: .development),
            makeApp("d4", category: .development)
        ]
        let appsByKey = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })

        let manualFolderID = UUID()
        let manualFolder = FolderItem(id: manualFolderID, name: "我的最爱", appKeys: ["m1", "m2"]) // sourceCategory == nil
        let autoAIFolderID = UUID()
        let autoAIFolder = FolderItem(
            id: autoAIFolderID,
            name: "AI 工具",
            appKeys: ["a1", "a2", "a3"],
            sourceCategory: .aiTools,
            isLocked: false
        )
        let autoDevFolderID = UUID()
        let autoDevFolder = FolderItem(
            id: autoDevFolderID,
            name: "开发",
            appKeys: ["d1", "d2", "d3"],
            sourceCategory: .development,
            isLocked: false
        )

        var layout = GridLayout(pages: [
            GridPage(items: [
                .folder(manualFolder),
                .folder(autoAIFolder),
                .folder(autoDevFolder),
                .app(key: "d4")
            ])
        ])

        // 1. 用户改名 autoAIFolder -> 自动锁定
        layout = LayoutEngine.renameFolder(in: layout, folderID: autoAIFolderID, newName: "常用 AI")
        #expect(LayoutEngine.folder(withID: autoAIFolderID, in: layout)?.isLocked == true)

        // 2. 验证增删成员也会自动锁定自动文件夹
        let added = LayoutEngine.addAppToFolder(in: layout, appKey: "d4", folderID: autoDevFolderID)
        #expect(LayoutEngine.folder(withID: autoDevFolderID, in: added)?.isLocked == true)
        let removed = LayoutEngine.removeAppFromFolder(in: layout, appKey: "d3", folderID: autoDevFolderID, itemsPerPage: 10)
        #expect(LayoutEngine.folder(withID: autoDevFolderID, in: removed)?.isLocked == true)

        // 3. 对未锁定的 autoDevFolder + 锁定的 autoAIFolder + 手动 manualFolder 执行全量重新归组
        let fullPlan = SmartOrganizeEngine.makePlan(from: layout, appsByKey: appsByKey, scope: .allUnlocked)
        let result = SmartOrganizeEngine.apply(plan: fullPlan, to: layout, itemsPerPage: 10)

        // manualFolder 和锁定的 "常用 AI" 原样保留
        let survivedManual = LayoutEngine.folder(withID: manualFolderID, in: result)
        #expect(survivedManual?.name == "我的最爱")
        #expect(survivedManual?.appKeys == ["m1", "m2"])

        let survivedLockedAI = LayoutEngine.folder(withID: autoAIFolderID, in: result)
        #expect(survivedLockedAI?.name == "常用 AI")
        #expect(survivedLockedAI?.isLocked == true)
        #expect(survivedLockedAI?.appKeys == ["a1", "a2", "a3"])

        // 未锁定的 autoDevFolder 被重新归组并吸收了 d4
        let devFolders = result.pages.flatMap(\.items).compactMap { item -> FolderItem? in
            if case .folder(let f) = item, f.sourceCategory == .development { return f }
            return nil
        }
        #expect(devFolders.count == 1)
        #expect(devFolders[0].appKeys == ["d1", "d2", "d3", "d4"])
    }

    @Test("预览中取消勾选文件夹或单个成员：被取消项保持平铺，跌破 3 个不建夹")
    func previewExclusionsKeepUncheckedItemsFlat() {
        let apps = [
            makeApp("d1", category: .development),
            makeApp("d2", category: .development),
            makeApp("d3", category: .development),
            makeApp("d4", category: .development),
            makeApp("m1", category: .media),
            makeApp("m2", category: .media),
            makeApp("m3", category: .media)
        ]
        let appsByKey = Dictionary(uniqueKeysWithValues: apps.map { ($0.id, $0) })
        let initial = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 10)
        let plan = SmartOrganizeEngine.makePlan(from: initial, appsByKey: appsByKey, scope: .ungroupedOnly)
        #expect(plan.groups.count == 2)

        let devGroup = plan.groups.first { $0.category == .development }!
        let mediaGroup = plan.groups.first { $0.category == .media }!

        // 取消勾选 media 整个文件夹，并取消勾选 dev 中的 d4（dev 剩 3 个仍建夹）
        let result1 = SmartOrganizeEngine.apply(
            plan: plan,
            to: initial,
            itemsPerPage: 10,
            excludedGroupIDs: [mediaGroup.id],
            excludedAppKeys: ["d4"]
        )
        let folders1 = result1.pages.flatMap(\.items).compactMap { item -> FolderItem? in
            if case .folder(let f) = item { return f }
            return nil
        }
        #expect(folders1.count == 1)
        #expect(folders1[0].id == devGroup.id)
        #expect(folders1[0].appKeys == ["d1", "d2", "d3"])
        #expect(result1.pages[0].items.contains(.app(key: "d4")))
        #expect(result1.pages[0].items.contains(.app(key: "m1")))

        // 若把 dev 再多取消 1 个（剩 2 个 < 3），则 dev 也不建夹，全部保持平铺
        let result2 = SmartOrganizeEngine.apply(
            plan: plan,
            to: initial,
            itemsPerPage: 10,
            excludedGroupIDs: [mediaGroup.id],
            excludedAppKeys: ["d3", "d4"]
        )
        let hasAnyFolder = result2.pages.flatMap(\.items).contains {
            if case .folder = $0 { return true }
            return false
        }
        #expect(!hasAnyFolder)
        #expect(LayoutEngine.allAppKeys(in: result2) == apps.map(\.id))
    }

    @Test("布局快照：最多保留最新 5 份、往返完全一致，还原时自动核对已卸载与新装应用")
    func snapshotRetentionRoundtripAndReconciledRestore() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("LaunchGridSnapshotTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tmpDir) }
        let store = LayoutStore(baseDirectory: tmpDir)

        let folder = FolderItem(
            name: "开发",
            appKeys: ["dev1", "dev2", "dev3"],
            sourceCategory: .development,
            isLocked: true
        )
        let original = GridLayout(pages: [
            GridPage(items: [.app(key: "top1"), .folder(folder), .app(key: "removedLater")])
        ])

        let baseDate = Date(timeIntervalSince1970: 1_750_000_000)
        // 连续保存 7 份快照，应只保留最新 5 份
        for i in 0..<7 {
            try store.saveSnapshot(
                original,
                reason: "快照 \(i + 1)",
                now: baseDate.addingTimeInterval(Double(i * 10)),
                maxCount: 5
            )
        }
        let snapshots = store.listSnapshots()
        #expect(snapshots.count == 5)
        #expect(snapshots.first?.reason == "快照 7")
        #expect(snapshots.last?.reason == "快照 3")
        #expect(snapshots.first?.layout == original)

        // 还原快照时核对当前已安装应用：removedLater 和 dev2 已卸载，newApp 为新装
        let currentInstalled = [
            makeApp("top1", category: .office),
            makeApp("dev1", category: .development),
            makeApp("dev3", category: .development),
            makeApp("newApp", category: .browser)
        ]
        let restored = LayoutEngine.reconcile(
            layout: snapshots[0].layout,
            installedApps: currentInstalled,
            hiddenKeys: [],
            itemsPerPage: 10,
            autoGroupNewApps: false
        )
        #expect(restored.pages[0].items.count == 3)
        #expect(restored.pages[0].items[0] == .app(key: "top1"))
        if case .folder(let f) = restored.pages[0].items[1] {
            #expect(f.appKeys == ["dev1", "dev3"])
            #expect(f.sourceCategory == .development)
            #expect(f.isLocked == true)
        } else {
            Issue.record("预期还原后保留文件夹并移除已卸载成员")
        }
        #expect(restored.pages[0].items[2] == .app(key: "newApp"))
    }

    @Test("持续自动化：开启开关后新装应用仅进入未锁定自动文件夹，锁定/关闭开关/无匹配夹时追加到末页")
    func autoGroupNewAppsIntoUnlockedAutoFolderOnly() {
        let devFolderID = UUID()
        let lockedAIFolderID = UUID()
        let manualBrowserFolderID = UUID()

        let layout = GridLayout(pages: [
            GridPage(items: [
                .folder(FolderItem(id: devFolderID, name: "开发", appKeys: ["d1", "d2", "d3"], sourceCategory: .development, isLocked: false)),
                .folder(FolderItem(id: lockedAIFolderID, name: "我的 AI", appKeys: ["a1", "a2", "a3"], sourceCategory: .aiTools, isLocked: true)),
                .folder(FolderItem(id: manualBrowserFolderID, name: "浏览器", appKeys: ["b1", "b2"], sourceCategory: nil, isLocked: false))
            ])
        ])

        let installedWithNew = [
            makeApp("d1", category: .development),
            makeApp("d2", category: .development),
            makeApp("d3", category: .development),
            makeApp("a1", category: .aiTools),
            makeApp("a2", category: .aiTools),
            makeApp("a3", category: .aiTools),
            makeApp("b1", category: .browser),
            makeApp("b2", category: .browser),
            makeApp("d4_new", category: .development),
            makeApp("a4_new", category: .aiTools),
            makeApp("b3_new", category: .browser),
            makeApp("m1_new", category: .media)
        ]

        // 开关关闭（默认）：全部新应用追加到末页
        let whenDisabled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: installedWithNew,
            itemsPerPage: 10,
            autoGroupNewApps: false
        )
        #expect(LayoutEngine.folder(withID: devFolderID, in: whenDisabled)?.appKeys == ["d1", "d2", "d3"])
        #expect(whenDisabled.pages[0].items.contains(.app(key: "d4_new")))

        // 开关开启：d4_new 自动进入未锁定的「开发」文件夹；a4_new（夹已锁）、b3_new（手动夹）、m1_new（无对应夹）仍追加到末页
        let whenEnabled = LayoutEngine.reconcile(
            layout: layout,
            installedApps: installedWithNew,
            itemsPerPage: 10,
            autoGroupNewApps: true
        )
        #expect(LayoutEngine.folder(withID: devFolderID, in: whenEnabled)?.appKeys == ["d1", "d2", "d3", "d4_new"])
        #expect(LayoutEngine.folder(withID: lockedAIFolderID, in: whenEnabled)?.appKeys == ["a1", "a2", "a3"])
        #expect(LayoutEngine.folder(withID: manualBrowserFolderID, in: whenEnabled)?.appKeys == ["b1", "b2"])
        #expect(whenEnabled.pages[0].items.contains(.app(key: "a4_new")))
        #expect(whenEnabled.pages[0].items.contains(.app(key: "b3_new")))
        #expect(whenEnabled.pages[0].items.contains(.app(key: "m1_new")))
    }
}

import Foundation
import Testing
@testable import LaunchGridCore

@Suite("布局引擎与持久化")
struct LayoutEngineTests {
    private func makeApps(_ count: Int, prefix: String = "App") -> [AppItem] {
        (1...count).map { i in
            let name = "\(prefix)\(i)"
            let key = "com.test.\(prefix.lowercased())\(i)"
            let py = PinyinConverter.convert(name)
            return AppItem(
                id: key,
                bundleIdentifier: key,
                url: URL(fileURLWithPath: "/Applications/\(name).app"),
                displayName: name,
                englishName: name,
                fileName: name,
                pinyinFull: py.full,
                pinyinInitials: py.initials,
                pinyinSyllables: py.syllables
            )
        }
    }

    @Test("默认布局分页切分正确")
    func defaultLayoutPagination() {
        let apps = makeApps(10)
        let layout = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 4)

        #expect(layout.pages.count == 3)
        #expect(layout.pages[0].items.count == 4)
        #expect(layout.pages[1].items.count == 4)
        #expect(layout.pages[2].items.count == 2)
    }

    @Test("增量同步：保留顺序与文件夹、移除已卸载、追加新应用、解散空文件夹")
    func reconcileAddDeleteAndDissolveEmptyFolder() {
        let initialApps = makeApps(5)
        let folderA = FolderItem(name: "工具", appKeys: ["com.test.app2", "com.test.app3"])
        let folderB = FolderItem(name: "将变空", appKeys: ["com.test.app5"])

        let saved = GridLayout(pages: [
            GridPage(items: [
                .app(key: "com.test.app4"),
                .folder(folderA),
                .folder(folderB)
            ]),
            GridPage(items: [
                .app(key: "com.test.app1")
            ])
        ])

        // 卸载 app3 和 app5，新安装 app6 和 app7，隐藏 app1
        var updatedApps = initialApps.filter { $0.id != "com.test.app3" && $0.id != "com.test.app5" }
        updatedApps.append(contentsOf: makeApps(2, prefix: "New"))

        let reconciled = LayoutEngine.reconcile(
            layout: saved,
            installedApps: updatedApps,
            hiddenKeys: ["com.test.app1"],
            itemsPerPage: 3
        )

        // 第一页原本 3 项：app4 保留，folderA 剩 app2，folderB 变空被解散；
        // 第二页 app1 被隐藏所以整页移除；
        // 新增的 new1、new2 追加到最后一页（容量 3，先填满第一页的 1 个空位，再新开一页放 new2）
        #expect(reconciled.pages.count == 2)
        #expect(reconciled.pages[0].items.count == 3)
        #expect(reconciled.pages[0].items[0] == .app(key: "com.test.app4"))
        if case .folder(let surviving) = reconciled.pages[0].items[1] {
            #expect(surviving.name == "工具")
            #expect(surviving.appKeys == ["com.test.app2"])
        } else {
            Issue.record("预期保留文件夹 工具")
        }
        #expect(reconciled.pages[0].items[2] == .app(key: "com.test.new1"))
        #expect(reconciled.pages[1].items == [.app(key: "com.test.new2")])
    }

    @Test("拖拽同页重排与跨页移动")
    func moveItemWithinAndAcrossPages() {
        let apps = makeApps(6)
        let layout = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 3)

        // 同页重排：把第 0 页第 2 个移到第 0 位
        let reordered = LayoutEngine.moveItem(
            in: layout,
            fromPage: 0,
            fromIndex: 2,
            toPage: 0,
            toIndex: 0,
            itemsPerPage: 3
        )
        #expect(reordered.pages[0].items == [
            .app(key: "com.test.app3"),
            .app(key: "com.test.app1"),
            .app(key: "com.test.app2")
        ])

        // 跨页移动：把第 1 页第 0 个移到第 0 页第 0 位，溢出项应顺延到第 1 页开头
        let crossMoved = LayoutEngine.moveItem(
            in: reordered,
            fromPage: 1,
            fromIndex: 0,
            toPage: 0,
            toIndex: 0,
            itemsPerPage: 3
        )
        #expect(crossMoved.pages.count == 2)
        #expect(crossMoved.pages[0].items == [
            .app(key: "com.test.app4"),
            .app(key: "com.test.app3"),
            .app(key: "com.test.app1")
        ])
        #expect(crossMoved.pages[1].items == [
            .app(key: "com.test.app2"),
            .app(key: "com.test.app5"),
            .app(key: "com.test.app6")
        ])
    }

    @Test("文件夹合并、改名、加入、移出与自动解散")
    func folderLifecycle() {
        let apps = makeApps(4)
        let initial = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 4)

        let (created, folderID) = LayoutEngine.createFolder(
            in: initial,
            draggedAppKey: "com.test.app2",
            ontoAppKey: "com.test.app1",
            defaultName: "开发"
        )
        guard let folderID else {
            Issue.record("创建文件夹失败")
            return
        }

        let renamed = LayoutEngine.renameFolder(in: created, folderID: folderID, newName: "效率")
        let added = LayoutEngine.addAppToFolder(in: renamed, appKey: "com.test.app3", folderID: folderID)

        if case .folder(let folder) = added.pages[0].items[0] {
            #expect(folder.name == "效率")
            #expect(folder.appKeys == ["com.test.app1", "com.test.app2", "com.test.app3"])
        } else {
            Issue.record("预期首位为文件夹")
        }

        let reorderedFolder = LayoutEngine.reorderAppInFolder(
            in: added,
            folderID: folderID,
            fromIndex: 2,
            toIndex: 0
        )
        #expect(LayoutEngine.folder(withID: folderID, in: reorderedFolder)?.appKeys == [
            "com.test.app3", "com.test.app1", "com.test.app2"
        ])

        // 依次全部移出，最后一个移出后文件夹自动解散
        var current = reorderedFolder
        for key in ["com.test.app1", "com.test.app2", "com.test.app3"] {
            current = LayoutEngine.removeAppFromFolder(
                in: current,
                appKey: key,
                folderID: folderID,
                itemsPerPage: 4
            )
        }
        let hasAnyFolder = current.pages.flatMap(\.items).contains {
            if case .folder = $0 { return true }
            return false
        }
        #expect(!hasAnyFolder)
        #expect(Set(LayoutEngine.allAppKeys(in: current)) == Set(apps.map(\.id)))
    }

    @Test("跨页拖到新页面创建新页，原页清空后自动移除")
    func moveItemToNewPageAndPruneEmpty() {
        let apps = makeApps(2)
        let layout = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 4)

        // 把第 0 页第 1 项拖到新开的第 1 页
        let split = LayoutEngine.moveItem(
            in: layout,
            fromPage: 0,
            fromIndex: 1,
            toPage: 1,
            toIndex: 0,
            itemsPerPage: 4
        )
        #expect(split.pages.count == 2)
        #expect(split.pages[0].items == [.app(key: "com.test.app1")])
        #expect(split.pages[1].items == [.app(key: "com.test.app2")])

        // 把第 1 页唯一一项拖回第 0 页，第 1 页应自动清除
        let mergedBack = LayoutEngine.moveItem(
            in: split,
            fromPage: 1,
            fromIndex: 0,
            toPage: 0,
            toIndex: 1,
            itemsPerPage: 4
        )
        #expect(mergedBack.pages.count == 1)
        #expect(mergedBack.pages[0].items == [.app(key: "com.test.app1"), .app(key: "com.test.app2")])
    }

    @Test("JSON 存储格式与读写往返")
    func layoutStorePersistenceRoundtrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("LaunchGridStoreTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let store = LayoutStore(baseDirectory: tempDir)
        let folder = FolderItem(name: "工具", appKeys: ["com.apple.Terminal", "com.apple.ActivityMonitor"])
        let layout = GridLayout(pages: [
            GridPage(items: [
                .app(key: "com.apple.Safari"),
                .folder(folder)
            ])
        ])

        try store.saveLayout(layout)
        let rawJSON = try String(contentsOf: store.layoutFileURL, encoding: .utf8)
        #expect(rawJSON.contains("\"schemaVersion\" : 1"))
        #expect(rawJSON.contains("\"type\" : \"app\""))
        #expect(rawJSON.contains("\"type\" : \"folder\""))

        let loaded = store.loadLayout()
        #expect(loaded == layout)

        var settings = AppSettings.default
        settings.iconSize = 96
        settings.gridMode = .fixed(rows: 5, columns: 8)
        try store.saveSettings(settings)
        #expect(store.loadSettings() == settings)
    }

    @Test("屏幕尺寸自适应行列计算")
    func adaptiveGridDimensions() {
        let autoSettings = AppSettings.default
        let laptop14 = GridDimensions.calculate(screenWidth: 1512, screenHeight: 982, settings: autoSettings)
        #expect(laptop14.rows == 5 && laptop14.columns == 7)

        let ultrawide = GridDimensions.calculate(screenWidth: 2560, screenHeight: 1440, settings: autoSettings)
        #expect(ultrawide.rows == 6 && ultrawide.columns == 8)

        let small = GridDimensions.calculate(screenWidth: 1100, screenHeight: 720, settings: autoSettings)
        #expect(small.rows == 4 && small.columns == 5)
    }

    @Test("多显示器切小屏投影不污染规范布局，且隐藏后再恢复保留原位置")
    func displayProjectionPreservesCanonicalLayoutAndHiddenPositions() {
        let apps = makeApps(6)
        // 大屏规范布局：每页 4 个（第 0 页 4 个，第 1 页 2 个）
        let canonical = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 4)

        // 1. 切到小屏（每页 2 个）：展示投影重排为 3 页，但不改变 canonical
        let smallScreenView = LayoutEngine.visibleLayout(
            from: canonical,
            hiddenKeys: [],
            itemsPerPage: 2
        )
        #expect(smallScreenView.pages.count == 3)
        #expect(canonical.pages.count == 2)
        #expect(canonical.pages[0].items.count == 4)

        // 2. 隐藏 app2 后展示层跳过 app2，取消隐藏后回到大屏仍位于原第 2 格
        let hiddenView = LayoutEngine.visibleLayout(
            from: canonical,
            hiddenKeys: ["com.test.app2"],
            itemsPerPage: 4
        )
        #expect(hiddenView.pages[0].items == [
            .app(key: "com.test.app1"),
            .app(key: "com.test.app3"),
            .app(key: "com.test.app4")
        ])

        let restoredView = LayoutEngine.visibleLayout(
            from: canonical,
            hiddenKeys: [],
            itemsPerPage: 4
        )
        #expect(restoredView.pages[0].items == [
            .app(key: "com.test.app1"),
            .app(key: "com.test.app2"),
            .app(key: "com.test.app3"),
            .app(key: "com.test.app4")
        ])
    }

    @Test("按锚点相对重排支持跨隐藏项精确定位")
    func moveItemRelativeToAnchor() {
        let apps = makeApps(4)
        let layout = LayoutEngine.buildDefaultLayout(apps: apps, itemsPerPage: 4)

        let movedBefore = LayoutEngine.moveItemRelativeToAnchor(
            in: layout,
            itemID: "app:com.test.app4",
            anchorID: "app:com.test.app2",
            placeAfter: false,
            itemsPerPage: 4
        )
        #expect(movedBefore.pages[0].items == [
            .app(key: "com.test.app1"),
            .app(key: "com.test.app4"),
            .app(key: "com.test.app2"),
            .app(key: "com.test.app3")
        ])
    }
}

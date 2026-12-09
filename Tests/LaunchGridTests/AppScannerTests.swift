import Foundation
import Testing
@testable import LaunchGridCore

@Suite("应用扫描器")
struct AppScannerTests {
    private func createMockApp(
        at url: URL,
        bundleID: String,
        displayName: String
    ) throws {
        let fm = FileManager.default
        let contentsDir = url.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contentsDir, withIntermediateDirectories: true)

        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundleDisplayName": displayName,
            "CFBundleName": displayName,
            "CFBundlePackageType": "APPL"
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try data.write(to: contentsDir.appendingPathComponent("Info.plist"))
    }

    @Test("扫描根目录与一层子目录，忽略深层目录、包内嵌套与损坏文件")
    func scansExpectedDepthAndSkipsInvalidEntries() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LaunchGridScannerTest-\(UUID().uuidString)", isDirectory: true)
        let dirA = root.appendingPathComponent("AppsA", isDirectory: true)
        let dirB = root.appendingPathComponent("AppsB", isDirectory: true)
        let external = root.appendingPathComponent("External", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        try fm.createDirectory(at: dirA, withIntermediateDirectories: true)
        try fm.createDirectory(at: dirB, withIntermediateDirectories: true)
        try fm.createDirectory(at: external, withIntermediateDirectories: true)

        // 1. 顶层正常应用
        let topApp = dirA.appendingPathComponent("Alpha.app", isDirectory: true)
        try createMockApp(at: topApp, bundleID: "com.test.alpha", displayName: "Alpha")

        // 2. .app 内部嵌套的 helper .app（应被忽略）
        let nestedHelper = topApp.appendingPathComponent("Contents/Helpers/Inner.app", isDirectory: true)
        try createMockApp(at: nestedHelper, bundleID: "com.test.inner", displayName: "Inner")

        // 3. 一层子目录 Utilities 下的应用（应被包含）
        let utilApp = dirA.appendingPathComponent("Utilities/Console.app", isDirectory: true)
        try createMockApp(at: utilApp, bundleID: "com.test.console", displayName: "Console")

        // 4. 二层子目录下的应用（应被忽略）
        let deepApp = dirA.appendingPathComponent("Utilities/Sub/Deep.app", isDirectory: true)
        try createMockApp(at: deepApp, bundleID: "com.test.deep", displayName: "Deep")

        // 5. 指向外部真实 .app 的符号链接（应解析并包含）
        let realSymlinkTarget = external.appendingPathComponent("Linked.app", isDirectory: true)
        try createMockApp(at: realSymlinkTarget, bundleID: "com.test.linked", displayName: "Linked")
        try fm.createSymbolicLink(
            at: dirA.appendingPathComponent("Linked.app"),
            withDestinationURL: realSymlinkTarget
        )

        // 6. 非目录的假 .app 文件（应安全跳过）
        try Data("not a bundle".utf8).write(to: dirA.appendingPathComponent("Broken.app"))

        // 7. 跨目录同 bundleID 但不同路径（双版本共存：两个都应保留，并通过后缀区分 key）
        let dupApp = dirB.appendingPathComponent("AlphaDuplicate.app", isDirectory: true)
        try createMockApp(at: dupApp, bundleID: "com.test.alpha", displayName: "Alpha Beta")

        // 8. 指向 topApp 的重复符号链接（同一路径应去重）
        try fm.createSymbolicLink(
            at: dirB.appendingPathComponent("AlphaSymlink.app"),
            withDestinationURL: topApp
        )

        // 9. 排除列表中的应用
        let selfApp = dirB.appendingPathComponent("LaunchGrid.app", isDirectory: true)
        try createMockApp(at: selfApp, bundleID: "com.launchgrid.app", displayName: "LaunchGrid")

        let scanner = AppScanner(
            searchDirectories: [dirA, dirB],
            maxSubdirectoryDepth: 1,
            excludedBundleIdentifiers: ["com.launchgrid.app"]
        )

        let scanned = scanner.scan()
        let ids = Set(scanned.map(\.id))

        #expect(ids == ["com.test.alpha", "com.test.alpha#AlphaDuplicate", "com.test.console", "com.test.linked"])
        #expect(scanned.first(where: { $0.id == "com.test.alpha" })?.displayName == "Alpha")
        #expect(scanned.first(where: { $0.id == "com.test.alpha#AlphaDuplicate" })?.englishName == "Alpha Beta")
    }

    @Test("应用版本更新后图标缓存键自动变化以刷新图标")
    func iconCacheTokenChangesOnAppUpdate() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LaunchGridIconTokenTest-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        let appURL = root.appendingPathComponent("Updater.app", isDirectory: true)
        let contentsDir = appURL.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: contentsDir, withIntermediateDirectories: true)

        func writeVersion(_ ver: String) throws {
            let plist: [String: Any] = [
                "CFBundleIdentifier": "com.test.updater",
                "CFBundleDisplayName": "Updater",
                "CFBundleVersion": ver,
                "CFBundlePackageType": "APPL"
            ]
            let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            try data.write(to: contentsDir.appendingPathComponent("Info.plist"))
        }

        let scanner = AppScanner(searchDirectories: [root], maxSubdirectoryDepth: 0)
        try writeVersion("100")
        let first = try #require(scanner.scan().first)

        try writeVersion("101")
        let second = try #require(scanner.scan().first)

        #expect(first.id == second.id)
        #expect(first.iconCacheKey != second.iconCacheKey)
    }

    @Test("目录监听器在新增或删除应用后触发回调")
    func directoryWatcherFiresOnAppChange() async throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("LaunchGridWatchTest-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }

        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value = 0
            func increment() {
                lock.lock()
                value += 1
                lock.unlock()
            }
            var count: Int {
                lock.lock()
                defer { lock.unlock() }
                return value
            }
        }

        let counter = Counter()
        let watcher = DirectoryWatcher(directories: [dir], debounceInterval: 0.15) {
            counter.increment()
        }
        watcher.start()
        defer { watcher.stop() }

        try await Task.sleep(for: .milliseconds(120))
        let newApp = dir.appendingPathComponent("Added.app", isDirectory: true)
        try createMockApp(at: newApp, bundleID: "com.test.added", displayName: "Added")

        // Poll up to 2 seconds for FSEvents + debounce
        for _ in 0..<20 {
            if counter.count > 0 { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(counter.count >= 1)
    }

    @Test("右键移到废纸篓策略：保护系统卷应用，允许用户与标准应用目录")
    func trashEligibilityPolicy() {
        #expect(!AppActionPolicy.canMoveToTrash(url: URL(fileURLWithPath: "/System/Applications/Calculator.app")))
        #expect(!AppActionPolicy.canMoveToTrash(url: URL(fileURLWithPath: "/System/Cryptexes/App/System/Applications/Safari.app")))
        #expect(AppActionPolicy.canMoveToTrash(url: URL(fileURLWithPath: "/Applications/WeChat.app")))
        let homeApp = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/Custom.app")
        #expect(AppActionPolicy.canMoveToTrash(url: homeApp))
    }

    @Test("扫描隐藏标记符号链接指向的非隐藏应用（如 macOS 26 Safari），同时继续忽略真正的隐藏应用与隐藏目录")
    func scansHiddenSymlinkToVisibleAppButSkipsHiddenBundles() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("LaunchGridHiddenSymlinkTest-\(UUID().uuidString)", isDirectory: true)
        let appsDir = root.appendingPathComponent("Applications", isDirectory: true)
        let cryptexDir = root.appendingPathComponent("Cryptexes", isDirectory: true)
        defer { try? fm.removeItem(at: root) }

        try fm.createDirectory(at: appsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: cryptexDir, withIntermediateDirectories: true)

        // 1. 模拟 macOS 26 /Applications/Safari.app（带 UF_HIDDEN 标记的符号链接 -> 非隐藏真实 .app）
        let realSafari = cryptexDir.appendingPathComponent("Safari.app", isDirectory: true)
        try createMockApp(at: realSafari, bundleID: "com.apple.Safari", displayName: "Safari")
        let safariLink = appsDir.appendingPathComponent("Safari.app")
        try fm.createSymbolicLink(at: safariLink, withDestinationURL: realSafari)
        let chflags = Process()
        chflags.executableURL = URL(fileURLWithPath: "/usr/bin/chflags")
        chflags.arguments = ["-h", "hidden", safariLink.path]
        try chflags.run()
        chflags.waitUntilExit()
        #expect(chflags.terminationStatus == 0)
        #expect((try? safariLink.resourceValues(forKeys: [.isHiddenKey]).isHidden) == true)
        #expect((try? realSafari.resourceValues(forKeys: [.isHiddenKey]).isHidden) != true)

        // 2. 真正的隐藏 .app（非符号链接）应被忽略
        let hiddenApp = appsDir.appendingPathComponent("SecretHelper.app", isDirectory: true)
        try createMockApp(at: hiddenApp, bundleID: "com.test.secret", displayName: "SecretHelper")
        var hiddenAppValues = URLResourceValues()
        hiddenAppValues.isHidden = true
        var mutableHiddenApp = hiddenApp
        try mutableHiddenApp.setResourceValues(hiddenAppValues)

        // 3. 隐藏子目录下的应用应被忽略
        let hiddenSubdir = appsDir.appendingPathComponent("HiddenFolder", isDirectory: true)
        try fm.createDirectory(at: hiddenSubdir, withIntermediateDirectories: true)
        try createMockApp(
            at: hiddenSubdir.appendingPathComponent("InsideHidden.app", isDirectory: true),
            bundleID: "com.test.insidehidden",
            displayName: "InsideHidden"
        )
        var hiddenDirValues = URLResourceValues()
        hiddenDirValues.isHidden = true
        var mutableHiddenDir = hiddenSubdir
        try mutableHiddenDir.setResourceValues(hiddenDirValues)

        let scanner = AppScanner(searchDirectories: [appsDir], maxSubdirectoryDepth: 1)
        let scannedIDs = Set(scanner.scan().map(\.id))
        #expect(scannedIDs == ["com.apple.Safari"])
    }
}

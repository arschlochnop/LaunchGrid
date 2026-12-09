import Foundation
import Testing
@testable import LaunchGridCore

@Suite("应用分类引擎与回归测试")
struct AppCategorizerTests {
    private struct RegressionFixtureApp: Decodable {
        let displayName: String
        let fileName: String
        let bundleID: String
        let path: String
        let systemCategory: String?
        let urlSchemes: [String]
        let documentExtensions: [String]
        let documentUTIs: [String]
    }

    @Test("内置 category-rules.json 资源可正常加载")
    func loadsBuiltInRulesFromResourceBundle() {
        let rules = AppCategorizer.loadBuiltInRules()
        #expect(rules.version == 1)
        #expect(!rules.exactBundleIDs.isEmpty)
        #expect(!rules.bundleIDPrefixes.isEmpty)
        #expect(!rules.keywords.isEmpty)
    }

    @Test("优先级：用户手动覆盖 > 用户规则文件 > 内置精确字典 > 特征规则 > 系统分类 > 其他")
    func priorityOrderingAndDirtyUTIHandling() throws {
        let fm = FileManager.default
        let tmpDir = fm.temporaryDirectory.appendingPathComponent("LaunchGridCatOverride-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tmpDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: tmpDir) }

        // 用户目录覆盖文件把 Chrome 改分到「开发」，新增前缀 com.custom.ai. -> AI 工具
        let userRulesJSON = """
        {
          "version": 1,
          "exactBundleIDs": {
            "com.google.Chrome": "development"
          },
          "bundleIDPrefixes": [
            { "prefix": "com.custom.ai.", "category": "ai-tools" }
          ],
          "keywords": []
        }
        """
        try Data(userRulesJSON.utf8).write(to: tmpDir.appendingPathComponent("category-rules.json"))

        let categorizer = AppCategorizer(
            dataDirectory: tmpDir,
            rawUserOverrides: ["com.google.Chrome": "office"]
        )

        // 1. 用户单应用手动指定覆盖一切（覆盖用户规则文件与浏览器特征）
        let chromeInput = AppClassificationInput(
            appKey: "com.google.Chrome",
            bundleIdentifier: "com.google.Chrome",
            path: "/Applications/Google Chrome.app",
            displayName: "Google Chrome",
            fileName: "Google Chrome",
            urlSchemes: ["http", "https"],
            documentExtensions: ["html"],
            documentUTIs: ["public.html"]
        )
        #expect(categorizer.categorize(chromeInput) == .office)

        // 2. 用户规则文件覆盖内置字典（无单应用 override 时）
        let fileOnlyCategorizer = AppCategorizer(dataDirectory: tmpDir)
        #expect(fileOnlyCategorizer.categorize(chromeInput) == .development)

        // 3. 精确字典优先于浏览器特征规则：iTerm2 声明了 http/https+html 仍归入「开发」
        let itermInput = AppClassificationInput(
            appKey: "com.googlecode.iterm2",
            bundleIdentifier: "com.googlecode.iterm2",
            path: "/Applications/iTerm.app",
            displayName: "iTerm",
            fileName: "iTerm",
            systemCategoryUTI: "public.app-category.productivity",
            urlSchemes: ["http", "https"],
            documentExtensions: ["html"],
            documentUTIs: ["public.html"]
        )
        #expect(fileOnlyCategorizer.categorize(itermInput) == .development)

        // 4. 特征规则：未知应用同时处理 http/https + html -> 浏览器；位于 Utilities -> 系统工具
        let unknownBrowser = AppClassificationInput(
            appKey: "com.example.myweb",
            bundleIdentifier: "com.example.myweb",
            path: "/Applications/MyWeb.app",
            urlSchemes: ["http", "https"],
            documentUTIs: ["public.html"]
        )
        #expect(fileOnlyCategorizer.categorize(unknownBrowser) == .browser)

        let systemUtil = AppClassificationInput(
            appKey: "com.example.sysutil",
            bundleIdentifier: "com.example.sysutil",
            path: "/System/Applications/Utilities/SomeUtil.app"
        )
        #expect(fileOnlyCategorizer.categorize(systemUtil) == .systemUtilities)

        // 5. 用户覆盖文件前缀生效
        let customAI = AppClassificationInput(
            appKey: "com.custom.ai.helper",
            bundleIdentifier: "com.custom.ai.helper",
            path: "/Applications/CustomAI.app"
        )
        #expect(fileOnlyCategorizer.categorize(customAI) == .aiTools)

        // 6. 非标准脏系统分类 UTI（如 public.app-category.MiniLPA）按缺失处理 -> 其他
        let dirtyUTI = AppClassificationInput(
            appKey: "moe.sekiu.MiniLPA",
            bundleIdentifier: "moe.sekiu.MiniLPA",
            path: "/Applications/MiniLPA.app",
            displayName: "MiniLPA",
            fileName: "MiniLPA",
            systemCategoryUTI: "public.app-category.MiniLPA"
        )
        #expect(fileOnlyCategorizer.categorize(dirtyUTI) == .other)

        // 7. 标准系统 UTI 区分来源：/System/ utilities -> 系统工具，第三方 utilities -> 效率工具
        let sysUtilUTI = AppClassificationInput(
            appKey: "com.apple.UnknownSysUtil",
            bundleIdentifier: "com.apple.UnknownSysUtil",
            path: "/System/Applications/UnknownSysUtil.app",
            systemCategoryUTI: "public.app-category.utilities"
        )
        #expect(fileOnlyCategorizer.categorize(sysUtilUTI) == .systemUtilities)

        let thirdPartyUtilUTI = AppClassificationInput(
            appKey: "com.example.ThirdPartyUtil",
            bundleIdentifier: "com.example.ThirdPartyUtil",
            path: "/Applications/ThirdPartyUtil.app",
            systemCategoryUTI: "public.app-category.utilities"
        )
        #expect(fileOnlyCategorizer.categorize(thirdPartyUtilUTI) == .productivity)
    }

    @Test("本机全量 128 个应用回归测试：落入「其他」比例不超过 5% 且关键应用分类准确")
    func localMachine128AppsRegression() throws {
        let fixtureURL = try #require(
            Bundle.module.url(forResource: "local_apps_regression", withExtension: "json")
        )
        let data = try Data(contentsOf: fixtureURL)
        let apps = try JSONDecoder().decode([RegressionFixtureApp].self, from: data)
        #expect(apps.count == 128)

        let categorizer = AppCategorizer()
        var byCategory: [AppCategory: [String]] = [:]
        var categoryOfBundle: [String: AppCategory] = [:]

        for app in apps {
            let input = AppClassificationInput(
                appKey: app.bundleID,
                bundleIdentifier: app.bundleID,
                path: app.path,
                displayName: app.displayName,
                fileName: app.fileName,
                systemCategoryUTI: app.systemCategory,
                urlSchemes: app.urlSchemes,
                documentExtensions: app.documentExtensions,
                documentUTIs: app.documentUTIs
            )
            let cat = categorizer.categorize(input)
            byCategory[cat, default: []].append("\(app.fileName) (\(app.bundleID))")
            categoryOfBundle[app.bundleID] = cat
        }

        // 关键代表性应用校验
        #expect(categoryOfBundle["com.apple.Safari"] == .browser)
        #expect(categoryOfBundle["com.google.Chrome"] == .browser)
        #expect(categoryOfBundle["com.microsoft.edgemac"] == .browser)
        #expect(categoryOfBundle["com.googlecode.iterm2"] == .development)
        #expect(categoryOfBundle["com.microsoft.VSCode"] == .development)
        #expect(categoryOfBundle["com.apple.dt.Xcode"] == .development)
        #expect(categoryOfBundle["com.anthropic.claudefordesktop"] == .aiTools)
        #expect(categoryOfBundle["com.electron.ollama"] == .aiTools)
        #expect(categoryOfBundle["com.tencent.xinWeChat"] == .communication)
        #expect(categoryOfBundle["com.alibaba.DingTalkMac"] == .communication)
        #expect(categoryOfBundle["io.github.clash-verge-rev.clash-verge-rev"] == .network)
        #expect(categoryOfBundle["io.tailscale.ipn.macsys"] == .network)
        #expect(categoryOfBundle["com.apple.ActivityMonitor"] == .systemUtilities)
        #expect(categoryOfBundle["com.runningwithcrayons.Alfred"] == .productivity)
        #expect(categoryOfBundle["com.netease.163music"] == .media)
        #expect(categoryOfBundle["com.now.gg.BlueStacks"] == .games)
        #expect(categoryOfBundle["moe.sekiu.MiniLPA"] == .other)

        let otherApps = byCategory[.other] ?? []
        let otherRatio = Double(otherApps.count) / Double(apps.count)
        print("Regression summary (\(apps.count) apps): other=\(otherApps.count) (\(String(format: "%.2f", otherRatio * 100))%) -> \(otherApps)")
        #expect(otherRatio <= 0.05)
    }

    @Test("合并建文件夹自动命名：同类用分类名，不同类保持新建文件夹")
    func suggestedFolderNameForManualMerge() {
        #expect(LayoutEngine.suggestedFolderName(for: .development, and: .development) == "开发")
        #expect(LayoutEngine.suggestedFolderName(for: .aiTools, and: .aiTools) == "AI 工具")
        #expect(LayoutEngine.suggestedFolderName(for: .browser, and: .development) == "新建文件夹")
    }

    @Test("旧版 settings.json 无 categoryOverrides 字段时正常解码，新增覆盖字段往返一致")
    func settingsCategoryOverridesBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "gridMode" : { "auto" : {} },
          "hiddenAppKeys" : ["com.test.hidden"],
          "hotKey" : { "carbonModifiers" : 2048, "keyCode" : 49 },
          "iconSize" : 84
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.categoryOverrides.isEmpty)
        #expect(decoded.hiddenAppKeys == ["com.test.hidden"])

        var updated = decoded
        updated.categoryOverrides["com.test.app"] = AppCategory.aiTools.rawValue
        let encoded = try JSONEncoder().encode(updated)
        let roundtripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundtripped == updated)
    }

    @Test("AppScanner 在扫描阶段自动完成分类预计算")
    func scannerPrecomputesCategoryDuringScan() throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("LaunchGridScanCat-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: dir) }

        let browserApp = dir.appendingPathComponent("NovaWeb.app/Contents", isDirectory: true)
        try fm.createDirectory(at: browserApp, withIntermediateDirectories: true)
        let browserPlist: [String: Any] = [
            "CFBundleIdentifier": "com.example.novaweb",
            "CFBundleDisplayName": "NovaWeb",
            "CFBundlePackageType": "APPL",
            "CFBundleURLTypes": [["CFBundleURLSchemes": ["http", "https"]]],
            "CFBundleDocumentTypes": [["LSItemContentTypes": ["public.html"]]]
        ]
        try PropertyListSerialization.data(fromPropertyList: browserPlist, format: .xml, options: 0)
            .write(to: browserApp.appendingPathComponent("Info.plist"))

        let devApp = dir.appendingPathComponent("CodeBox.app/Contents", isDirectory: true)
        try fm.createDirectory(at: devApp, withIntermediateDirectories: true)
        let devPlist: [String: Any] = [
            "CFBundleIdentifier": "com.example.codebox",
            "CFBundleDisplayName": "CodeBox",
            "CFBundlePackageType": "APPL",
            "LSApplicationCategoryType": "public.app-category.developer-tools"
        ]
        try PropertyListSerialization.data(fromPropertyList: devPlist, format: .xml, options: 0)
            .write(to: devApp.appendingPathComponent("Info.plist"))

        let scanner = AppScanner(searchDirectories: [dir], maxSubdirectoryDepth: 0)
        let scanned = scanner.scan()
        let byID = Dictionary(uniqueKeysWithValues: scanned.map { ($0.id, $0) })

        #expect(byID["com.example.novaweb"]?.category == .browser)
        #expect(byID["com.example.codebox"]?.category == .development)
    }
}

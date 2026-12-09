import Foundation
import Testing
@testable import LaunchGridCore

@Suite("拼音转换与搜索匹配")
struct PinyinAndSearchTests {
    private func makeApp(
        id: String,
        displayName: String,
        englishName: String? = nil,
        fileName: String? = nil,
        category: AppCategory = .other
    ) -> AppItem {
        let pinyin = PinyinConverter.convert(displayName)
        return AppItem(
            id: id,
            bundleIdentifier: id,
            url: URL(fileURLWithPath: "/Applications/\(fileName ?? displayName).app"),
            displayName: displayName,
            englishName: englishName ?? displayName,
            fileName: fileName ?? displayName,
            pinyinFull: pinyin.full,
            pinyinInitials: pinyin.initials,
            pinyinSyllables: pinyin.syllables,
            category: category
        )
    }

    @Test("纯中文全拼与首字母提取")
    func chinesePinyinConversion() {
        let wechat = PinyinConverter.convert("微信")
        #expect(wechat.full == "weixin")
        #expect(wechat.initials == "wx")
        #expect(wechat.syllables == ["wei", "xin"])

        let settings = PinyinConverter.convert("系统设置")
        #expect(settings.full == "xitongshezhi")
        #expect(settings.initials == "xtsz")
        #expect(settings.syllables == ["xi", "tong", "she", "zhi"])
    }

    @Test("中英混合与驼峰切分")
    func mixedAndCamelCaseConversion() {
        let qqMusic = PinyinConverter.convert("QQ音乐")
        #expect(qqMusic.syllables == ["qq", "yin", "yue"])
        #expect(qqMusic.full == "qqyinyue")
        #expect(qqMusic.initials == "qyy")

        let lg = PinyinConverter.convert("LaunchGrid")
        #expect(lg.syllables == ["launch", "grid"])
        #expect(lg.initials == "lg")

        let vsc = PinyinConverter.convert("Visual Studio Code")
        #expect(vsc.syllables == ["visual", "studio", "code"])
        #expect(vsc.initials == "vsc")
    }

    @Test("支持中文名、全拼、首字母与英文名检索")
    func multiModeSearch() {
        let apps = [
            makeApp(id: "com.tencent.xinWeChat", displayName: "微信", englishName: "WeChat", fileName: "WeChat"),
            makeApp(id: "com.apple.Terminal", displayName: "终端", englishName: "Terminal", fileName: "Terminal"),
            makeApp(id: "com.apple.systempreferences", displayName: "系统设置", englishName: "System Settings", fileName: "System Settings"),
            makeApp(id: "com.netease.163music", displayName: "网易云音乐", englishName: "NeteaseMusic", fileName: "NeteaseMusic"),
            makeApp(id: "com.tencent.QQMusicMac", displayName: "QQ音乐", englishName: "QQMusic", fileName: "QQMusic"),
            makeApp(id: "com.microsoft.VSCode", displayName: "Visual Studio Code", englishName: "Visual Studio Code", fileName: "Visual Studio Code")
        ]

        // 中文直搜
        #expect(AppSearchEngine.search(query: "微信", in: apps).first?.id == "com.tencent.xinWeChat")
        // 拼音首字母
        #expect(AppSearchEngine.search(query: "wx", in: apps).first?.id == "com.tencent.xinWeChat")
        #expect(AppSearchEngine.search(query: "xtsz", in: apps).first?.id == "com.apple.systempreferences")
        #expect(AppSearchEngine.search(query: "zd", in: apps).first?.id == "com.apple.Terminal")
        // 拼音全拼与音节前缀
        #expect(AppSearchEngine.search(query: "weixin", in: apps).first?.id == "com.tencent.xinWeChat")
        #expect(AppSearchEngine.search(query: "weix", in: apps).first?.id == "com.tencent.xinWeChat")
        #expect(AppSearchEngine.search(query: "zhongduan", in: apps).first?.id == "com.apple.Terminal")
        // 混合首字母 + 英文
        #expect(AppSearchEngine.search(query: "qqyy", in: apps).first?.id == "com.tencent.QQMusicMac")
        #expect(AppSearchEngine.search(query: "wechat", in: apps).first?.id == "com.tencent.xinWeChat")
        #expect(AppSearchEngine.search(query: "terminal", in: apps).first?.id == "com.apple.Terminal")
        #expect(AppSearchEngine.search(query: "vsc", in: apps).first?.id == "com.microsoft.VSCode")
        // 后半词音节匹配
        #expect(AppSearchEngine.search(query: "shezhi", in: apps).first?.id == "com.apple.systempreferences")
        // 空查询返回原顺序
        #expect(AppSearchEngine.search(query: "   ", in: apps).count == apps.count)
    }

    @Test("匹配优先级：精确匹配 > 前缀 > 首字母 > 子串")
    func searchRankingOrder() {
        let apps = [
            makeApp(id: "sub", displayName: "超级终端助手", englishName: "SuperTerm"),
            makeApp(id: "prefix", displayName: "终端管理", englishName: "TermManager"),
            makeApp(id: "exact", displayName: "终端", englishName: "Terminal")
        ]

        let results = AppSearchEngine.search(query: "终端", in: apps)
        #expect(results.map(\.id) == ["exact", "prefix", "sub"])
    }

    @Test("250 个应用的搜索响应速度")
    func searchPerformanceFor250Apps() {
        let apps = (0..<250).map { idx in
            makeApp(
                id: "com.example.app\(idx)",
                displayName: idx == 188 ? "测试应用工具" : "应用示例\(idx)",
                englishName: "SampleApp\(idx)"
            )
        }

        let start = CFAbsoluteTimeGetCurrent()
        let results = AppSearchEngine.search(query: "csyygj", in: apps)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        #expect(results.first?.id == "com.example.app188")
        #expect(elapsedMs < 50.0)
    }

    @Test("频次加权：同档内按频次排序，最多越过相邻一档，低质量匹配绝不压过高质量匹配")
    func frecencyRankingWithinTierAndAtMostOneAdjacentTier() {
        // 1. 同档内（均为前缀匹配 "终端"）：高频应用排在前面
        let prefixA = makeApp(id: "prefixA", displayName: "终端A", englishName: "TermA")
        let prefixB = makeApp(id: "prefixB", displayName: "终端B", englishName: "TermB")
        let sameTier = AppSearchEngine.search(
            query: "终端",
            in: [prefixA, prefixB],
            usageScores: ["prefixB": 3.5]
        )
        #expect(sameTier.map(\.id) == ["prefixB", "prefixA"])

        // 2. 最多越过相邻一档：极高频首字母匹配（Tier 5: 510 + 125 = 635）可越过零使用的前缀匹配（Tier 6: 610），
        //    但绝不能越过两档压过精确匹配（Tier 7: 700）
        let exact = makeApp(id: "exact", displayName: "wx", englishName: "wx")             // Tier 7 (700)
        let prefix = makeApp(id: "prefix", displayName: "wxTool", englishName: "wxTool")   // Tier 6 (610)
        let initials = makeApp(id: "initials", displayName: "微信", englishName: "WeChat")  // Tier 5 (510)
        let sub = makeApp(id: "sub", displayName: "超级wx工具", englishName: "SuperWX")      // Tier 3 (310)

        let extremeScores: [String: Double] = [
            "initials": 50.0, // 触顶 +125 -> 635（可越过 prefix 610，但 < exact 700）
            "sub": 999.0      // 触顶 +125 -> 435（绝不能越过 initials 510 / prefix 610 / exact 700）
        ]
        let ranked = AppSearchEngine.search(
            query: "wx",
            in: [sub, initials, prefix, exact],
            usageScores: extremeScores
        )
        #expect(ranked.map(\.id) == ["exact", "initials", "prefix", "sub"])
    }

    @Test("支持按分类显示名与分类拼音搜索，且分类匹配排在正常匹配之后")
    func categoryNameAndPinyinSearchRankedAfterNormalMatches() {
        let chrome = makeApp(id: "chrome", displayName: "Google Chrome", category: .browser)
        let safari = makeApp(id: "safari", displayName: "Safari", category: .browser)
        let devTool = makeApp(id: "devtool", displayName: "开发者文档", category: .office)
        let xcode = makeApp(id: "xcode", displayName: "Xcode", category: .development)
        let claude = makeApp(id: "claude", displayName: "Claude", category: .aiTools)

        let apps = [chrome, safari, devTool, xcode, claude]

        // 按中文分类名搜「浏览器」
        let byChinese = AppSearchEngine.search(query: "浏览器", in: apps)
        #expect(Set(byChinese.map(\.id)) == ["chrome", "safari"])

        // 按分类全拼 / 首字母搜
        let byFullPinyin = AppSearchEngine.search(query: "liulanqi", in: apps)
        #expect(Set(byFullPinyin.map(\.id)) == ["chrome", "safari"])

        let byInitials = AppSearchEngine.search(query: "llq", in: apps)
        #expect(Set(byInitials.map(\.id)) == ["chrome", "safari"])

        // 搜「开发」或 "kaifa" / "kf"：名称正常命中的「开发者文档」必须排在仅靠分类命中的 Xcode 之前，
        // 即使 Xcode 拥有极高使用频次也不得压过正常名称匹配！
        let devResults = AppSearchEngine.search(
            query: "开发",
            in: apps,
            usageScores: ["xcode": 999.0]
        )
        #expect(devResults.map(\.id) == ["devtool", "xcode"])

        let devByPinyin = AppSearchEngine.search(
            query: "kaifa",
            in: apps,
            usageScores: ["xcode": 999.0]
        )
        #expect(devByPinyin.map(\.id) == ["devtool", "xcode"])

        let aiResults = AppSearchEngine.search(query: "ai", in: apps)
        #expect(aiResults.contains { $0.id == "claude" })
    }
}

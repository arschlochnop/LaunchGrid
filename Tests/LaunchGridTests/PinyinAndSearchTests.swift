import Foundation
import Testing
@testable import LaunchGridCore

@Suite("拼音转换与搜索匹配")
struct PinyinAndSearchTests {
    private func makeApp(
        id: String,
        displayName: String,
        englishName: String? = nil,
        fileName: String? = nil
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
            pinyinSyllables: pinyin.syllables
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
}

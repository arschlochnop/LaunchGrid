import Foundation
import Testing
@testable import LaunchGridCore

@Suite("屏幕触发角几何与停留状态机")
struct HotCornerTests {
    @Test("四角落坐标计算（含副屏偏移坐标），关闭态返回 nil")
    func sensorRectGeometryForPrimaryAndOffsetDisplays() {
        let primary = HotCornerRect(x: 0, y: 0, width: 1728, height: 1117)
        #expect(HotCornerGeometry.sensorRect(for: .disabled, in: primary) == nil)
        #expect(HotCornerGeometry.sensorRect(for: .topLeft, in: primary, sensorSize: 4) == HotCornerRect(x: 0, y: 1113, width: 4, height: 4))
        #expect(HotCornerGeometry.sensorRect(for: .topRight, in: primary, sensorSize: 4) == HotCornerRect(x: 1724, y: 1113, width: 4, height: 4))
        #expect(HotCornerGeometry.sensorRect(for: .bottomLeft, in: primary, sensorSize: 4) == HotCornerRect(x: 0, y: 0, width: 4, height: 4))
        #expect(HotCornerGeometry.sensorRect(for: .bottomRight, in: primary, sensorSize: 4) == HotCornerRect(x: 1724, y: 0, width: 4, height: 4))

        let secondary = HotCornerRect(x: 1728, y: -120, width: 1920, height: 1080)
        #expect(HotCornerGeometry.sensorRect(for: .topRight, in: secondary, sensorSize: 4) == HotCornerRect(x: 3644, y: 956, width: 4, height: 4))
        #expect(HotCornerGeometry.sensorRect(for: .bottomLeft, in: secondary, sensorSize: 4) == HotCornerRect(x: 1728, y: -120, width: 4, height: 4))
    }

    @Test("停留延迟防误触：划过退出取消触发，停留满 0.3s 仅触发一次，冷却期内不重复触发")
    func dwellDelayCancellationAndCooldown() throws {
        var policy = HotCornerTriggerPolicy(dwellDuration: 0.30, cooldownDuration: 0.60)

        // 1. 划过角落不到 0.3s 即移出：旧 generation 失效，不触发
        let rawGen1 = policy.handleMouseEntered(now: 10.0, isLauncherVisible: false)
        let gen1 = try #require(rawGen1)
        policy.handleMouseExited()
        #expect(policy.handleDwellElapsed(generation: gen1, now: 10.30, isLauncherVisible: false) == false)

        // 2. 停留满 0.3s：触发一次；继续停在角落里不重复触发
        let rawGen2 = policy.handleMouseEntered(now: 11.0, isLauncherVisible: false)
        let gen2 = try #require(rawGen2)
        #expect(policy.handleDwellElapsed(generation: gen2, now: 11.30, isLauncherVisible: false) == true)
        #expect(policy.handleDwellElapsed(generation: gen2, now: 11.60, isLauncherVisible: false) == false)

        // 3. 移出后在 0.6s 冷却期内再次进入：被抑制
        policy.handleMouseExited()
        #expect(policy.handleMouseEntered(now: 11.50, isLauncherVisible: false) == nil)
        policy.handleMouseExited()

        // 4. 冷却期过后再次进入：正常装弹并触发
        let rawGen3 = policy.handleMouseEntered(now: 12.10, isLauncherVisible: false)
        let gen3 = try #require(rawGen3)
        #expect(policy.handleDwellElapsed(generation: gen3, now: 12.40, isLauncherVisible: false) == true)

        // 5. 启动器已显示时进入角落：不触发
        policy.handleMouseExited()
        #expect(policy.handleMouseEntered(now: 20.0, isLauncherVisible: true) == nil)
    }

    @Test("旧版 settings.json 无 hotCorner 字段时默认关闭，配置触发角后往返一致")
    func settingsHotCornerBackwardCompatibility() throws {
        let legacyJSON = """
        {
          "gridMode" : { "auto" : {} },
          "hiddenAppKeys" : [],
          "hotKey" : { "carbonModifiers" : 2048, "keyCode" : 49 },
          "iconSize" : 84
        }
        """
        let decoded = try JSONDecoder().decode(AppSettings.self, from: Data(legacyJSON.utf8))
        #expect(decoded.hotCorner == .disabled)

        var updated = decoded
        updated.hotCorner = .bottomRight
        let data = try JSONEncoder().encode(updated)
        let roundtripped = try JSONDecoder().decode(AppSettings.self, from: data)
        #expect(roundtripped.hotCorner == .bottomRight)
    }
}

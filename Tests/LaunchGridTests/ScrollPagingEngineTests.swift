import CoreGraphics
import Testing
@testable import LaunchGridCore

@Suite("滚轮与触控板翻页引擎")
struct ScrollPagingEngineTests {
    @Test("触控板带相位横滑翻页并忽略后续惯性")
    func trackpadPhasedSwipeAndMomentumSuppression() {
        var engine = ScrollPagingEngine()
        let width: CGFloat = 1500

        let a1 = engine.process(
            .init(deltaX: -40, deltaY: 0, hasPreciseDeltas: true, phase: .began, momentumPhase: .none, timestamp: 1.0),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        #expect(a1 == .updateOffset(-40))

        let a2 = engine.process(
            .init(deltaX: -120, deltaY: 0, hasPreciseDeltas: true, phase: .changed, momentumPhase: .none, timestamp: 1.02),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        #expect(a2 == .updateOffset(-160))

        let a3 = engine.process(
            .init(deltaX: 0, deltaY: 0, hasPreciseDeltas: true, phase: .ended, momentumPhase: .none, timestamp: 1.05),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        #expect(a3 == .nextPage)

        // 惯性阶段不应再次翻页
        let momentum = engine.process(
            .init(deltaX: -200, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .changed, timestamp: 1.08),
            currentPage: 1, pageCount: 3, pageWidth: width
        )
        #expect(momentum == .none)
    }

    @Test("罗技 MX Master 3 侧滚轮（无相位平滑滚轮）正常翻页且吞掉尾随惯性")
    func unphasedSmoothHorizontalWheelTurnsPage() {
        var engine = ScrollPagingEngine(smoothWheelThreshold: 44, wheelCooldown: 0.32)
        let width: CGFloat = 1728

        // 模拟 Master 3 拇指滚轮连续发送 hasPreciseDeltas=true 且 phase=none 的像素增量
        let e1 = engine.process(
            .init(deltaX: -20, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 10.0),
            currentPage: 0, pageCount: 4, pageWidth: width
        )
        #expect(e1 == .updateOffset(-28))

        let e2 = engine.process(
            .init(deltaX: -28, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 10.02),
            currentPage: 0, pageCount: 4, pageWidth: width
        )
        #expect(e2 == .nextPage)

        // 冷却期内的余波不会连翻两页
        let tail = engine.process(
            .init(deltaX: -60, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 10.12),
            currentPage: 1, pageCount: 4, pageWidth: width
        )
        #expect(tail == .none)

        // 冷却期后反向滚回上一页
        let back = engine.process(
            .init(deltaX: 50, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 10.50),
            currentPage: 1, pageCount: 4, pageWidth: width
        )
        #expect(back == .previousPage)
    }

    @Test("触控板翻页后立刻切用鼠标侧滚轮不卡死")
    func trackpadFollowedBySmoothMouseWheel() {
        var engine = ScrollPagingEngine()
        let width: CGFloat = 1440

        _ = engine.process(
            .init(deltaX: -150, deltaY: 0, hasPreciseDeltas: true, phase: .began, momentumPhase: .none, timestamp: 1.0),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        let end = engine.process(
            .init(deltaX: 0, deltaY: 0, hasPreciseDeltas: true, phase: .ended, momentumPhase: .none, timestamp: 1.05),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        #expect(end == .nextPage)

        // 立刻使用无相位鼠标横向滚轮
        let mouseTurn = engine.process(
            .init(deltaX: -50, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 2.0),
            currentPage: 1, pageCount: 3, pageWidth: width
        )
        #expect(mouseTurn == .nextPage)
    }

    @Test("轻微碰触鼠标滚轮未达阈值时超时回弹")
    func partialWheelNudgeCancelsOnIdleTimeout() {
        var engine = ScrollPagingEngine(smoothWheelThreshold: 44)
        let width: CGFloat = 1440

        let nudge = engine.process(
            .init(deltaX: -12, deltaY: 0, hasPreciseDeltas: true, phase: .none, momentumPhase: .none, timestamp: 5.0),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        if case .updateOffset(let offset) = nudge {
            #expect(offset < 0)
        } else {
            Issue.record("预期返回位移预览")
        }

        #expect(engine.handleIdleTimeout() == .cancelOffset)
        #expect(engine.handleIdleTimeout() == .none)
    }

    @Test("传统步进鼠标滚轮按冷却节流翻页")
    func steppedDiscreteMouseWheel() {
        var engine = ScrollPagingEngine()
        let width: CGFloat = 1440

        let step1 = engine.process(
            .init(deltaX: -1, deltaY: 0, hasPreciseDeltas: false, phase: .none, momentumPhase: .none, timestamp: 1.0),
            currentPage: 0, pageCount: 3, pageWidth: width
        )
        #expect(step1 == .nextPage)

        let tooFast = engine.process(
            .init(deltaX: -1, deltaY: 0, hasPreciseDeltas: false, phase: .none, momentumPhase: .none, timestamp: 1.05),
            currentPage: 1, pageCount: 3, pageWidth: width
        )
        #expect(tooFast == .none)

        let step2 = engine.process(
            .init(deltaX: 1, deltaY: 0, hasPreciseDeltas: false, phase: .none, momentumPhase: .none, timestamp: 1.35),
            currentPage: 1, pageCount: 3, pageWidth: width
        )
        #expect(step2 == .previousPage)
    }
}

import Foundation
import Testing
@testable import LaunchGridCore

@Suite("移到废纸篓确认浮层的按键处理")
struct TrashConfirmationKeyPolicyTests {
    private typealias Policy = TrashConfirmationKeyPolicy
    private typealias Input = TrashConfirmationKeyInput

    // Virtual key codes used by the launcher's own key handling.
    private let leftArrow: UInt16 = 123
    private let rightArrow: UInt16 = 124
    private let downArrow: UInt16 = 125
    private let upArrow: UInt16 = 126
    private let pageUp: UInt16 = 116
    private let pageDown: UInt16 = 121
    private let comma: UInt16 = 43
    private let letterA: UInt16 = 0
    private let space: UInt16 = 49

    @Test("确认阶段：Esc 取消")
    func escapeCancelsWhileConfirming() {
        #expect(Policy.action(for: Input(keyCode: Policy.escapeKeyCode), phase: .confirming) == .cancel)
        // Shift 不影响取消
        #expect(Policy.action(for: Input(keyCode: Policy.escapeKeyCode, shift: true), phase: .confirming) == .cancel)
    }

    @Test("确认阶段：回车与小键盘回车都不会删除")
    func returnNeverConfirms() {
        #expect(Policy.action(for: Input(keyCode: Policy.returnKeyCode), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.keypadEnterKeyCode), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.returnKeyCode, command: true), phase: .confirming) == .swallow)
    }

    @Test("确认阶段：只有 ⌘Delete 能确认")
    func onlyCommandDeleteConfirms() {
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, command: true), phase: .confirming) == .confirm)

        // 单独的 Delete、带其他修饰键的组合都不确认
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, command: true, shift: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, command: true, option: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, command: true, control: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, option: true), phase: .confirming) == .swallow)
    }

    @Test("确认阶段：方向键、翻页、打字和快捷键全部被吞掉")
    func launcherKeysAreSwallowedWhileConfirming() {
        let plainKeys = [leftArrow, rightArrow, downArrow, upArrow, pageUp, pageDown, letterA, space]
        for key in plainKeys {
            #expect(Policy.action(for: Input(keyCode: key), phase: .confirming) == .swallow)
        }
        // ⌘, 打开设置、⌘←/⌘→ 翻页、⌘A 全选
        #expect(Policy.action(for: Input(keyCode: comma, command: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: leftArrow, command: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: rightArrow, command: true), phase: .confirming) == .swallow)
        #expect(Policy.action(for: Input(keyCode: letterA, command: true), phase: .confirming) == .swallow)
        // 带 ⌘ 的 Esc 不算取消
        #expect(Policy.action(for: Input(keyCode: Policy.escapeKeyCode, command: true), phase: .confirming) == .swallow)
    }

    @Test("删除进行中：任何按键都不能取消或再次确认")
    func nothingWorksWhileTrashing() {
        let inputs = [
            Input(keyCode: Policy.escapeKeyCode),
            Input(keyCode: Policy.returnKeyCode),
            Input(keyCode: Policy.deleteKeyCode, command: true),
            Input(keyCode: letterA),
            Input(keyCode: rightArrow)
        ]
        for input in inputs {
            #expect(Policy.action(for: input, phase: .trashing) == .swallow)
        }
    }

    @Test("失败提示：Esc 或回车关闭提示，其余按键被吞掉")
    func failedPhaseDismissal() {
        #expect(Policy.action(for: Input(keyCode: Policy.escapeKeyCode), phase: .failed) == .dismissError)
        #expect(Policy.action(for: Input(keyCode: Policy.returnKeyCode), phase: .failed) == .dismissError)
        #expect(Policy.action(for: Input(keyCode: Policy.keypadEnterKeyCode), phase: .failed) == .dismissError)

        // 失败后 ⌘Delete 不会重试删除
        #expect(Policy.action(for: Input(keyCode: Policy.deleteKeyCode, command: true), phase: .failed) == .swallow)
        #expect(Policy.action(for: Input(keyCode: letterA), phase: .failed) == .swallow)
        #expect(Policy.action(for: Input(keyCode: downArrow), phase: .failed) == .swallow)
        #expect(Policy.action(for: Input(keyCode: Policy.returnKeyCode, command: true), phase: .failed) == .swallow)
    }

    @Test("移到废纸篓结果分类：区分成功、用户取消认证与真实失败")
    func trashErrorClassification() {
        #expect(AppActionPolicy.classifyTrashError(nil) == .succeeded)

        let cocoaCancel = NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)
        #expect(AppActionPolicy.classifyTrashError(cocoaCancel) == .userCancelled)

        let osCancel = NSError(domain: NSOSStatusErrorDomain, code: -128)
        #expect(AppActionPolicy.classifyTrashError(osCancel) == .userCancelled)

        let wrappedCancel = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteNoPermissionError,
            userInfo: [NSUnderlyingErrorKey: osCancel]
        )
        #expect(AppActionPolicy.classifyTrashError(wrappedCancel) == .userCancelled)

        let permError = NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteNoPermissionError,
            userInfo: [NSLocalizedDescriptionKey: "没有权限"]
        )
        #expect(AppActionPolicy.classifyTrashError(permError) == .failed("没有权限"))
    }
}

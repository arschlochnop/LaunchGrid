import AppKit
import Foundation
import Testing
@testable import LaunchGridCore

@Suite("启动器按键路由与方向键修饰键过滤")
struct LauncherKeyPolicyTests {
    private func makeInput(keyCode: UInt16, flags: NSEvent.ModifierFlags) -> LauncherKeyInput {
        let userModifiers = flags.intersection([.command, .option, .control, .shift])
        return LauncherKeyInput(
            keyCode: keyCode,
            command: userModifiers.contains(.command),
            option: userModifiers.contains(.option),
            control: userModifiers.contains(.control),
            shift: userModifiers.contains(.shift)
        )
    }

    @Test("方向键携带 macOS 默认 .numericPad/.function 与 .capsLock 时仍正常触发四方向移动")
    func arrowKeysWorkWithMacOSNumericPadAndFunctionFlags() {
        let macOSArrowFlags: NSEvent.ModifierFlags = [.numericPad, .function, .capsLock]

        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.leftArrowKeyCode, flags: macOSArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .arrow(.left)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.rightArrowKeyCode, flags: macOSArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .arrow(.right)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.downArrowKeyCode, flags: macOSArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .arrow(.down)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.upArrowKeyCode, flags: macOSArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .arrow(.up)
        )
    }

    @Test("⌘← / ⌘→ 携带 .numericPad/.function 时触发直接翻页，组合其他修饰键透传")
    func commandArrowsFlipPagesAndOtherModifiedArrowsPassthrough() {
        let cmdArrowFlags: NSEvent.ModifierFlags = [.command, .numericPad, .function]
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.leftArrowKeyCode, flags: cmdArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .previousPage
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.rightArrowKeyCode, flags: cmdArrowFlags),
                isFolderOpen: false,
                isSearching: false
            ) == .nextPage
        )

        // Option+Arrow / Shift+Arrow (e.g. text cursor editing in search bar) should pass through
        let optArrowFlags: NSEvent.ModifierFlags = [.option, .numericPad, .function]
        let shiftArrowFlags: NSEvent.ModifierFlags = [.shift, .numericPad, .function]
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.leftArrowKeyCode, flags: optArrowFlags),
                isFolderOpen: false,
                isSearching: true
            ) == .passthrough
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.rightArrowKeyCode, flags: shiftArrowFlags),
                isFolderOpen: false,
                isSearching: true
            ) == .passthrough
        )
    }

    @Test("开启 Caps Lock 时 Tab、⌘,、⌘1~⌘9 快捷键与文件夹/搜索条件门控均正常")
    func shortcutsWorkWithCapsLockAndRespectContext() {
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.tabKeyCode, flags: [.capsLock]),
                isFolderOpen: false,
                isSearching: false
            ) == .cycleCategory(backwards: false)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.tabKeyCode, flags: [.shift, .capsLock]),
                isFolderOpen: false,
                isSearching: false
            ) == .cycleCategory(backwards: true)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.tabKeyCode, flags: []),
                isFolderOpen: true,
                isSearching: false
            ) == .passthrough
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: LauncherKeyPolicy.commaKeyCode, flags: [.command, .capsLock]),
                isFolderOpen: false,
                isSearching: false
            ) == .openSettings
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: 18, flags: [.command, .capsLock]),
                isFolderOpen: false,
                isSearching: true
            ) == .launchSearchResult(0)
        )
        #expect(
            LauncherKeyPolicy.action(
                for: makeInput(keyCode: 18, flags: [.command]),
                isFolderOpen: false,
                isSearching: false
            ) == .passthrough
        )
    }
}

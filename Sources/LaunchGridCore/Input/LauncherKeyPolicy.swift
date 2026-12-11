import Foundation

/// Four-way directional movement inside the launcher grid, search/category flat grid, or open folder.
public enum LauncherArrowDirection: Equatable, Sendable {
    case left
    case right
    case up
    case down
}

/// User-level key input for launcher keyboard routing.
///
/// Deliberately tracks only the four user modifier keys (`command`, `option`, `control`, `shift`)
/// so system-injected flags like macOS `.numericPad`, `.function` (always present on arrow keys),
/// or `.capsLock` never break arrow navigation or shortcuts.
public struct LauncherKeyInput: Equatable, Sendable {
    public let keyCode: UInt16
    public let command: Bool
    public let option: Bool
    public let control: Bool
    public let shift: Bool

    public init(
        keyCode: UInt16,
        command: Bool = false,
        option: Bool = false,
        control: Bool = false,
        shift: Bool = false
    ) {
        self.keyCode = keyCode
        self.command = command
        self.option = option
        self.control = control
        self.shift = shift
    }

    public var hasNoUserModifiers: Bool {
        !command && !option && !control && !shift
    }

    public var isCommandOnly: Bool {
        command && !option && !control && !shift
    }

    public var isShiftOnly: Bool {
        shift && !command && !option && !control
    }
}

/// Action to execute for a key press inside the launcher window.
public enum LauncherKeyAction: Equatable, Sendable {
    case openSettings
    case launchSearchResult(Int)
    case previousPage
    case nextPage
    case cycleCategory(backwards: Bool)
    case escape
    case launchSelectedOrFirst
    case arrow(LauncherArrowDirection)
    case passthrough
}

/// Pure keyboard routing policy for the fullscreen launcher panel.
public enum LauncherKeyPolicy {
    public static let commaKeyCode: UInt16 = 43
    public static let tabKeyCode: UInt16 = 48
    public static let escapeKeyCode: UInt16 = 53
    public static let returnKeyCode: UInt16 = 36
    public static let keypadEnterKeyCode: UInt16 = 76
    public static let pageUpKeyCode: UInt16 = 116
    public static let pageDownKeyCode: UInt16 = 121
    public static let leftArrowKeyCode: UInt16 = 123
    public static let rightArrowKeyCode: UInt16 = 124
    public static let downArrowKeyCode: UInt16 = 125
    public static let upArrowKeyCode: UInt16 = 126

    public static func action(
        for input: LauncherKeyInput,
        isFolderOpen: Bool,
        isSearching: Bool
    ) -> LauncherKeyAction {
        // ⌘, -> open Settings
        if input.isCommandOnly && input.keyCode == commaKeyCode {
            return .openSettings
        }

        // ⌘1 .. ⌘9 -> directly launch the 1st..9th search result while searching
        if input.isCommandOnly && !isFolderOpen && isSearching,
           let index = commandNumberIndex(for: input.keyCode) {
            return .launchSearchResult(index)
        }

        // ⌘← / ⌘→ -> direct page flip
        if input.isCommandOnly && input.keyCode == leftArrowKeyCode {
            return .previousPage
        }
        if input.isCommandOnly && input.keyCode == rightArrowKeyCode {
            return .nextPage
        }

        switch input.keyCode {
        case tabKeyCode:
            if !isFolderOpen && (input.hasNoUserModifiers || input.isShiftOnly) {
                return .cycleCategory(backwards: input.isShiftOnly)
            }
            return .passthrough
        case escapeKeyCode:
            return .escape
        case returnKeyCode, keypadEnterKeyCode:
            return .launchSelectedOrFirst
        case pageUpKeyCode:
            return .previousPage
        case pageDownKeyCode:
            return .nextPage
        case leftArrowKeyCode:
            return input.hasNoUserModifiers ? .arrow(.left) : .passthrough
        case rightArrowKeyCode:
            return input.hasNoUserModifiers ? .arrow(.right) : .passthrough
        case downArrowKeyCode:
            return input.hasNoUserModifiers ? .arrow(.down) : .passthrough
        case upArrowKeyCode:
            return input.hasNoUserModifiers ? .arrow(.up) : .passthrough
        default:
            return .passthrough
        }
    }

    public static func commandNumberIndex(for keyCode: UInt16) -> Int? {
        switch keyCode {
        case 18: return 0 // 1
        case 19: return 1 // 2
        case 20: return 2 // 3
        case 21: return 3 // 4
        case 23: return 4 // 5
        case 22: return 5 // 6
        case 26: return 6 // 7
        case 28: return 7 // 8
        case 25: return 8 // 9
        default: return nil
        }
    }
}

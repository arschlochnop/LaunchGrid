import Foundation

/// Lifecycle of the in-launcher "move to Trash" confirmation overlay.
public enum TrashConfirmationPhase: Equatable, Sendable {
    /// Waiting for the user to confirm or cancel.
    case confirming
    /// The move to Trash is in flight; nothing can be cancelled any more.
    case trashing
    /// The move failed; the overlay shows the error until it is dismissed.
    case failed
}

/// What a key press should do while the confirmation overlay is on screen.
public enum TrashConfirmationKeyAction: Equatable, Sendable {
    /// Close the overlay without deleting anything.
    case cancel
    /// Move the app to the Trash.
    case confirm
    /// Close the error message.
    case dismissError
    /// Consume the key so it never reaches search, paging, selection or launching.
    case swallow
}

/// Device-independent description of a key press.
public struct TrashConfirmationKeyInput: Equatable, Sendable {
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
}

/// Decides how every key is handled while the confirmation overlay is visible.
///
/// The overlay is modal: no key may fall through to the launcher underneath. Return is
/// deliberately NOT a confirm key, because in the launcher Return means "launch" and a
/// habitual press must never delete an app. Deleting takes a click or ⌘Delete.
public enum TrashConfirmationKeyPolicy {
    public static let escapeKeyCode: UInt16 = 53
    public static let deleteKeyCode: UInt16 = 51
    public static let returnKeyCode: UInt16 = 36
    public static let keypadEnterKeyCode: UInt16 = 76

    public static func action(
        for input: TrashConfirmationKeyInput,
        phase: TrashConfirmationPhase
    ) -> TrashConfirmationKeyAction {
        let hasCommandLikeModifier = input.command || input.option || input.control

        switch phase {
        case .confirming:
            if input.keyCode == escapeKeyCode && !hasCommandLikeModifier {
                return .cancel
            }
            if input.keyCode == deleteKeyCode
                && input.command && !input.option && !input.control && !input.shift {
                return .confirm
            }
            return .swallow

        case .trashing:
            return .swallow

        case .failed:
            let isDismissKey = input.keyCode == escapeKeyCode
                || input.keyCode == returnKeyCode
                || input.keyCode == keypadEnterKeyCode
            if isDismissKey && !hasCommandLikeModifier {
                return .dismissError
            }
            return .swallow
        }
    }
}

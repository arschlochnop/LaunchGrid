import Foundation

public enum TrashOperationOutcome: Equatable, Sendable {
    case succeeded
    case userCancelled
    case failed(String)
}

public enum AppActionPolicy {
    /// Returns whether an application bundle is eligible to be moved to Trash.
    /// Applications residing on macOS's read-only Sealed System Volume (`/System/...`) are protected.
    public static func canMoveToTrash(url: URL) -> Bool {
        let resolvedPath = url.resolvingSymlinksInPath().standardizedFileURL.path
        if resolvedPath.hasPrefix("/System/") {
            return false
        }
        return true
    }

    /// Classifies an error returned by `NSWorkspace.recycle`, distinguishing explicit user cancellation
    /// (e.g. cancelling Touch ID / admin authentication) from real failures.
    public static func classifyTrashError(_ error: Error?) -> TrashOperationOutcome {
        guard let error else { return .succeeded }
        let nsError = error as NSError
        if isUserCancelled(nsError) {
            return .userCancelled
        }
        return .failed(nsError.localizedDescription)
    }

    public static func isUserCancelled(domain: String, code: Int) -> Bool {
        if domain == NSCocoaErrorDomain && code == NSUserCancelledError {
            return true
        }
        // Carbon/SecurityAgent `userCanceledErr` (-128)
        if domain == NSOSStatusErrorDomain && code == -128 {
            return true
        }
        return false
    }

    private static func isUserCancelled(_ error: NSError) -> Bool {
        if isUserCancelled(domain: error.domain, code: error.code) {
            return true
        }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isUserCancelled(underlying)
        }
        return false
    }
}

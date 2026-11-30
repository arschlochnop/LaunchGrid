import Foundation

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
}

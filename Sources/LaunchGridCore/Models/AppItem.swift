import Foundation

public struct AppItem: Identifiable, Hashable, Sendable {
    public let id: String
    public let bundleIdentifier: String?
    public let url: URL
    public let displayName: String
    public let englishName: String
    public let fileName: String
    public let pinyinFull: String
    public let pinyinInitials: String
    public let pinyinSyllables: [String]
    /// Changes when an app bundle is updated in-place (CFBundleVersion + modification timestamp).
    public let iconCacheToken: String
    /// Precomputed application category resolved at scan time (never computed on launcher show).
    public let category: AppCategory

    public var iconCacheKey: String {
        "\(id)@\(iconCacheToken)"
    }

    public init(
        id: String,
        bundleIdentifier: String?,
        url: URL,
        displayName: String,
        englishName: String,
        fileName: String,
        pinyinFull: String,
        pinyinInitials: String,
        pinyinSyllables: [String],
        iconCacheToken: String = "0",
        category: AppCategory = .other
    ) {
        self.id = id
        self.bundleIdentifier = bundleIdentifier
        self.url = url
        self.displayName = displayName
        self.englishName = englishName
        self.fileName = fileName
        self.pinyinFull = pinyinFull
        self.pinyinInitials = pinyinInitials
        self.pinyinSyllables = pinyinSyllables
        self.iconCacheToken = iconCacheToken
        self.category = category
    }

    public static func makeKey(
        bundleIdentifier: String?,
        url: URL,
        existingKeys: Set<String> = []
    ) -> String {
        let canonicalPath = url.standardizedFileURL.path
        if let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleID.isEmpty {
            if !existingKeys.contains(bundleID) {
                return bundleID
            }
            let fileName = url.deletingPathExtension().lastPathComponent
            let disambiguatedByName = "\(bundleID)#\(fileName)"
            if !existingKeys.contains(disambiguatedByName) {
                return disambiguatedByName
            }
            return "\(bundleID)#\(canonicalPath)"
        }
        return "path:\(canonicalPath)"
    }
}

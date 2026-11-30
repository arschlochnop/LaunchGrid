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

    public init(
        id: String,
        bundleIdentifier: String?,
        url: URL,
        displayName: String,
        englishName: String,
        fileName: String,
        pinyinFull: String,
        pinyinInitials: String,
        pinyinSyllables: [String]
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
    }

    public static func makeKey(bundleIdentifier: String?, url: URL) -> String {
        if let bundleID = bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
           !bundleID.isEmpty {
            return bundleID
        }
        return "path:\(url.standardizedFileURL.path)"
    }
}

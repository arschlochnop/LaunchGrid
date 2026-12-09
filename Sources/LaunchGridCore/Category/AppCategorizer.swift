import Foundation

public struct CategoryPrefixRule: Codable, Equatable, Sendable {
    public var prefix: String
    public var category: AppCategory

    public init(prefix: String, category: AppCategory) {
        self.prefix = prefix
        self.category = category
    }
}

public struct CategoryKeywordRule: Codable, Equatable, Sendable {
    public var keyword: String
    public var category: AppCategory

    public init(keyword: String, category: AppCategory) {
        self.keyword = keyword
        self.category = category
    }
}

/// JSON-backed rule dictionary loaded from the bundled `category-rules.json` and optional user override file.
public struct CategoryRuleSet: Codable, Equatable, Sendable {
    public static let fileName = "category-rules.json"

    public var version: Int
    public var exactBundleIDs: [String: AppCategory]
    public var bundleIDPrefixes: [CategoryPrefixRule]
    public var keywords: [CategoryKeywordRule]

    public static let empty = CategoryRuleSet(
        version: 1,
        exactBundleIDs: [:],
        bundleIDPrefixes: [],
        keywords: []
    )

    public init(
        version: Int = 1,
        exactBundleIDs: [String: AppCategory] = [:],
        bundleIDPrefixes: [CategoryPrefixRule] = [],
        keywords: [CategoryKeywordRule] = []
    ) {
        self.version = version
        self.exactBundleIDs = exactBundleIDs
        self.bundleIDPrefixes = bundleIDPrefixes
        self.keywords = keywords
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case exactBundleIDs
        case bundleIDPrefixes
        case keywords
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1

        let rawExact = try container.decodeIfPresent([String: String].self, forKey: .exactBundleIDs) ?? [:]
        var normalizedExact: [String: AppCategory] = [:]
        for (bundleID, rawCat) in rawExact {
            if let category = AppCategory(rawValue: rawCat) {
                normalizedExact[bundleID.lowercased()] = category
            }
        }
        self.exactBundleIDs = normalizedExact
        self.bundleIDPrefixes = try container.decodeIfPresent([CategoryPrefixRule].self, forKey: .bundleIDPrefixes) ?? []
        self.keywords = try container.decodeIfPresent([CategoryKeywordRule].self, forKey: .keywords) ?? []
    }
}

public struct AppClassificationInput: Equatable, Sendable {
    public var appKey: String
    public var bundleIdentifier: String?
    public var path: String
    public var displayName: String
    public var fileName: String
    public var systemCategoryUTI: String?
    public var urlSchemes: [String]
    public var documentExtensions: [String]
    public var documentUTIs: [String]

    public init(
        appKey: String,
        bundleIdentifier: String?,
        path: String,
        displayName: String = "",
        fileName: String = "",
        systemCategoryUTI: String? = nil,
        urlSchemes: [String] = [],
        documentExtensions: [String] = [],
        documentUTIs: [String] = []
    ) {
        self.appKey = appKey
        self.bundleIdentifier = bundleIdentifier
        self.path = path
        self.displayName = displayName
        self.fileName = fileName
        self.systemCategoryUTI = systemCategoryUTI
        self.urlSchemes = urlSchemes
        self.documentExtensions = documentExtensions
        self.documentUTIs = documentUTIs
    }
}

/// Pure, offline, deterministic application categorizer.
/// Priority order (first hit wins):
/// 1. User manual per-app override (`userOverrides[appKey]`).
/// 2. Exact bundle ID match (user override rule file first, then built-in `category-rules.json`).
/// 3. Feature rules:
///    - Handles both `http` & `https` AND web document types (`html`/`htm`/`public.html`/`public.xhtml`) -> `.browser`
///    - Located in `/System/Applications/Utilities/` or `/Applications/Utilities/` -> `.systemUtilities`
/// 4. Prefix & keyword rules (user override rule file first, then built-in `category-rules.json`).
/// 5. Official Apple `LSApplicationCategoryType` mapping (non-standard UTIs ignored).
/// 6. Fallback -> `.other`.
public struct AppCategorizer: Sendable {
    public let builtInRules: CategoryRuleSet
    public let userRules: CategoryRuleSet?
    public let userOverrides: [String: AppCategory]

    private let builtInExactLowercased: [String: AppCategory]
    private let userExactLowercased: [String: AppCategory]

    public init(
        builtInRules: CategoryRuleSet = AppCategorizer.loadBuiltInRules(),
        userRules: CategoryRuleSet? = nil,
        userOverrides: [String: AppCategory] = [:]
    ) {
        self.builtInRules = builtInRules
        self.userRules = userRules
        self.userOverrides = userOverrides
        self.builtInExactLowercased = Dictionary(
            uniqueKeysWithValues: builtInRules.exactBundleIDs.map { ($0.key.lowercased(), $0.value) }
        )
        self.userExactLowercased = Dictionary(
            uniqueKeysWithValues: (userRules?.exactBundleIDs ?? [:]).map { ($0.key.lowercased(), $0.value) }
        )
    }

    public init(
        dataDirectory: URL,
        rawUserOverrides: [String: String] = [:],
        builtInRules: CategoryRuleSet = AppCategorizer.loadBuiltInRules()
    ) {
        let parsedOverrides = rawUserOverrides.reduce(into: [String: AppCategory]()) { acc, pair in
            if let cat = AppCategory(rawValue: pair.value) {
                acc[pair.key] = cat
            }
        }
        let overrideFile = Self.loadUserRules(in: dataDirectory)
        self.init(builtInRules: builtInRules, userRules: overrideFile, userOverrides: parsedOverrides)
    }

    public func categorize(_ input: AppClassificationInput) -> AppCategory {
        // 1. Per-app user manual override (highest priority)
        if let manual = userOverrides[input.appKey] {
            return manual
        }

        let lowerBundleID = input.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 2. Exact bundle ID match (user rules override built-in rules; checked before heuristic feature rules
        //    so developer apps like iTerm2 that declare http/https+html are not misclassified as browsers).
        if let lowerBundleID, !lowerBundleID.isEmpty {
            if let cat = userExactLowercased[lowerBundleID] {
                return cat
            }
            if let cat = builtInExactLowercased[lowerBundleID] {
                return cat
            }
        }

        // 3. Feature rules
        if isBrowserByCapabilities(input) {
            return .browser
        }
        if isInSystemUtilitiesDirectory(path: input.path) {
            return .systemUtilities
        }

        // 4. Dictionary prefix & keyword rules (user override file first, then built-in)
        if let userRules, let matched = matchPrefixOrKeyword(in: userRules, input: input, lowerBundleID: lowerBundleID) {
            return matched
        }
        if let matched = matchPrefixOrKeyword(in: builtInRules, input: input, lowerBundleID: lowerBundleID) {
            return matched
        }

        // 5. Official Apple LSApplicationCategoryType mapping (non-standard UTIs treated as missing)
        if let rawUTI = input.systemCategoryUTI?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawUTI.isEmpty,
           let mapped = Self.mapSystemCategoryUTI(rawUTI, path: input.path) {
            return mapped
        }

        // 6. Fallback
        return .other
    }

    // MARK: - Feature Rules

    private func isBrowserByCapabilities(_ input: AppClassificationInput) -> Bool {
        let schemes = Set(input.urlSchemes.map { $0.lowercased() })
        guard schemes.contains("http") && schemes.contains("https") else {
            return false
        }
        let exts = Set(input.documentExtensions.map { $0.lowercased() })
        let utis = Set(input.documentUTIs.map { $0.lowercased() })
        return exts.contains("html")
            || exts.contains("htm")
            || utis.contains("public.html")
            || utis.contains("public.xhtml")
    }

    private func isInSystemUtilitiesDirectory(path: String) -> Bool {
        let normalized = path.lowercased()
        return normalized.contains("/system/applications/utilities/")
            || normalized.hasPrefix("/applications/utilities/")
    }

    private func matchPrefixOrKeyword(
        in rules: CategoryRuleSet,
        input: AppClassificationInput,
        lowerBundleID: String?
    ) -> AppCategory? {
        if let lowerBundleID, !lowerBundleID.isEmpty {
            for rule in rules.bundleIDPrefixes {
                let prefix = rule.prefix.lowercased()
                if !prefix.isEmpty && lowerBundleID.hasPrefix(prefix) {
                    return rule.category
                }
            }
        }

        let haystacks = [
            lowerBundleID ?? "",
            input.fileName.lowercased(),
            input.displayName.lowercased()
        ]
        for rule in rules.keywords {
            let kw = rule.keyword.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !kw.isEmpty else { continue }
            if haystacks.contains(where: { $0.contains(kw) }) {
                return rule.category
            }
        }
        return nil
    }

    // MARK: - Apple System Category UTI Mapping

    public static func mapSystemCategoryUTI(_ uti: String, path: String) -> AppCategory? {
        let lower = uti.lowercased()
        switch lower {
        case "public.app-category.developer-tools":
            return .development
        case "public.app-category.productivity":
            return .productivity
        case "public.app-category.business",
             "public.app-category.finance",
             "public.app-category.books",
             "public.app-category.reference",
             "public.app-category.education",
             "public.app-category.news":
            return .office
        case "public.app-category.social-networking":
            return .communication
        case "public.app-category.music",
             "public.app-category.video",
             "public.app-category.photography",
             "public.app-category.graphics-design":
            return .media
        case "public.app-category.utilities":
            return path.hasPrefix("/System/") ? .systemUtilities : .productivity
        case "public.app-category.games",
             "public.app-category.entertainment",
             "public.app-category.action-games",
             "public.app-category.adventure-games",
             "public.app-category.arcade-games",
             "public.app-category.board-games",
             "public.app-category.card-games",
             "public.app-category.casino-games",
             "public.app-category.dice-games",
             "public.app-category.educational-games",
             "public.app-category.family-games",
             "public.app-category.kids-games",
             "public.app-category.music-games",
             "public.app-category.puzzle-games",
             "public.app-category.racing-games",
             "public.app-category.role-playing-games",
             "public.app-category.simulation-games",
             "public.app-category.sports-games",
             "public.app-category.strategy-games",
             "public.app-category.trivia-games",
             "public.app-category.word-games":
            return .games
        case "public.app-category.healthcare-fitness",
             "public.app-category.lifestyle",
             "public.app-category.medical",
             "public.app-category.sports",
             "public.app-category.travel",
             "public.app-category.weather":
            return .productivity
        default:
            // Non-standard / malformed UTI (e.g. "public.app-category.MiniLPA") is treated as missing.
            return nil
        }
    }

    // MARK: - Safe Resource Loading (works in both `swift test` and manually bundled `.app`)

    public static func builtInRulesURL() -> URL? {
        let fm = FileManager.default
        if let mainResources = Bundle.main.resourceURL {
            let candidates = [
                mainResources
                    .appendingPathComponent("LaunchGrid_LaunchGridCore.bundle", isDirectory: true)
                    .appendingPathComponent(CategoryRuleSet.fileName, isDirectory: false),
                mainResources
                    .appendingPathComponent(CategoryRuleSet.fileName, isDirectory: false)
            ]
            for url in candidates where fm.fileExists(atPath: url.path) {
                return url
            }
        }
        return safeModuleResourceURL()
    }

    public static func loadBuiltInRules() -> CategoryRuleSet {
        guard let url = builtInRulesURL(),
              let data = try? Data(contentsOf: url),
              let rules = try? JSONDecoder().decode(CategoryRuleSet.self, from: data) else {
            return .empty
        }
        return rules
    }

    public static func loadUserRules(in dataDirectory: URL) -> CategoryRuleSet? {
        let url = dataDirectory.appendingPathComponent(CategoryRuleSet.fileName, isDirectory: false)
        guard FileManager.default.fileExists(atPath: url.path),
              let data = try? Data(contentsOf: url),
              let rules = try? JSONDecoder().decode(CategoryRuleSet.self, from: data) else {
            return nil
        }
        return rules
    }

    /// Looks up the SwiftPM resource bundle next to the running binary or test bundle without invoking
    /// `Bundle.module`'s fatalError if packaged differently.
    private static func safeModuleResourceURL() -> URL? {
        let bundleName = "LaunchGrid_LaunchGridCore.bundle"
        let fm = FileManager.default
        let searchRoots: [URL] = [
            Bundle.main.bundleURL,
            Bundle.main.executableURL?.deletingLastPathComponent(),
            Bundle(for: BundleAnchor.self).bundleURL,
            Bundle(for: BundleAnchor.self).bundleURL.deletingLastPathComponent()
        ].compactMap { $0 }

        for root in searchRoots {
            let direct = root.appendingPathComponent(bundleName, isDirectory: true)
                .appendingPathComponent(CategoryRuleSet.fileName, isDirectory: false)
            if fm.fileExists(atPath: direct.path) {
                return direct
            }
        }
        #if SWIFT_PACKAGE
        return Bundle.module.url(forResource: "category-rules", withExtension: "json")
        #else
        return nil
        #endif
    }
}

private final class BundleAnchor {}

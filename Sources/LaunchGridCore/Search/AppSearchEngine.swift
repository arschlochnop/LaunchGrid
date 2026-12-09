import Foundation

public enum AppSearchEngine {
    /// Maximum bonus added by usage frecency.
    /// Adjacent normal match tiers are spaced by 100 points (with at most +10 intra-tier tie-break),
    /// so a capped boost of 125 lets a frequently-used app rank higher within its tier and overtake
    /// at most one adjacent tier, while making it mathematically impossible to jump 2+ tiers or push
    /// a category-only match (-100) above any normal name/pinyin match (>= 100).
    public static let maxFrecencyBoost: Double = 125.0
    public static let frecencyBoostMultiplier: Double = 22.0

    public struct MatchResult: Equatable, Sendable {
        public let app: AppItem
        public let score: Double
        public let baseScore: Int

        public init(app: AppItem, score: Double, baseScore: Int? = nil) {
            self.app = app
            self.score = score
            self.baseScore = baseScore ?? Int(score)
        }
    }

    /// Filters and ranks apps for a user query. Empty query returns apps in original order.
    /// When `usageScores` is provided, frecency orders apps within the same match tier and can
    /// promote a match across at most one adjacent tier, never letting low-quality matches beat
    /// high-quality matches and never letting category-only matches outrank normal matches.
    public static func search(
        query: String,
        in apps: [AppItem],
        usageScores: [String: Double] = [:]
    ) -> [AppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return apps }

        let normalizedQuery = trimmed.lowercased()
        let compactQuery = normalizedQuery.filter { !$0.isWhitespace }
        guard !compactQuery.isEmpty else { return apps }

        var matches: [MatchResult] = []
        matches.reserveCapacity(min(apps.count, 32))

        for app in apps {
            if let base = score(app: app, query: normalizedQuery, compactQuery: compactQuery) {
                let rawUsage = usageScores[app.id] ?? 0
                let boost = rawUsage > 0 ? min(maxFrecencyBoost, rawUsage * frecencyBoostMultiplier) : 0
                matches.append(MatchResult(app: app, score: Double(base) + boost, baseScore: base))
            }
        }

        matches.sort { lhs, rhs in
            if abs(lhs.score - rhs.score) > 1e-9 {
                return lhs.score > rhs.score
            }
            if lhs.baseScore != rhs.baseScore {
                return lhs.baseScore > rhs.baseScore
            }
            if lhs.app.displayName.count != rhs.app.displayName.count {
                return lhs.app.displayName.count < rhs.app.displayName.count
            }
            return lhs.app.displayName.localizedCaseInsensitiveCompare(rhs.app.displayName) == .orderedAscending
        }

        return matches.map(\.app)
    }

    /// Returns a higher base score for stronger match tiers, or nil if there is no match.
    /// Normal match tiers are separated by 100 points:
    /// - 700: Exact match
    /// - 600..610: Prefix match
    /// - 500..510: Pinyin initials match
    /// - 400: Syllable-aligned prefix match
    /// - 300..310: Substring match
    /// - 200: Later-syllable aligned match
    /// - 100..110: Contiguous substring in initials or full pinyin
    /// - -100: Category display name / category pinyin match (strictly after all normal matches)
    public static func score(app: AppItem, query: String, compactQuery: String) -> Int? {
        let displayLower = app.displayName.lowercased()
        let englishLower = app.englishName.lowercased()
        let fileLower = app.fileName.lowercased()

        // Tier 7 (700): Exact match on display / english / filename
        if displayLower == query || englishLower == query || fileLower == query {
            return 700
        }

        // Tier 6 (600..610): Prefix match on display / english / filename
        if displayLower.hasPrefix(query) {
            return 610
        }
        if englishLower.hasPrefix(query) || fileLower.hasPrefix(query) {
            return 600
        }

        // Tier 5 (500..510): Pinyin initials exact or prefix match (e.g. "wx" -> 微信, "xtsz" -> 系统设置)
        if !app.pinyinInitials.isEmpty {
            if app.pinyinInitials == compactQuery {
                return 510
            }
            if app.pinyinInitials.hasPrefix(compactQuery) {
                return 500
            }
        }

        // Tier 4 (400): Syllable-aligned prefix match (e.g. "weix" -> ["wei", "xin"], "qqyy" -> ["qq", "yin", "yue"])
        if matchesSyllablePrefix(query: compactQuery, syllables: app.pinyinSyllables, startIndex: 0) {
            return 400
        }

        // Tier 3 (300..310): Substring match on display / english / filename
        if displayLower.contains(query) {
            return 310
        }
        if englishLower.contains(query) || fileLower.contains(query) {
            return 300
        }

        // Tier 2 (200): Syllable-aligned match starting at any later syllable (e.g. "shezhi" in "系统设置")
        if app.pinyinSyllables.count > 1 {
            for start in 1..<app.pinyinSyllables.count {
                if matchesSyllablePrefix(query: compactQuery, syllables: app.pinyinSyllables, startIndex: start) {
                    return 200
                }
            }
        }

        // Tier 1 (100..110): Contiguous substring match in initials or full pinyin
        if !app.pinyinInitials.isEmpty && app.pinyinInitials.contains(compactQuery) {
            return 110
        }
        if !app.pinyinFull.isEmpty && app.pinyinFull.contains(compactQuery) {
            return 100
        }

        // Tier -1 (-100): Category display name or category pinyin match (always ranked after normal matches)
        if matchesCategory(app.category, query: query, compactQuery: compactQuery) {
            return -100
        }

        return nil
    }

    private static func matchesCategory(
        _ category: AppCategory,
        query: String,
        compactQuery: String
    ) -> Bool {
        // Avoid noisy single-ASCII-letter category matches while allowing any single CJK character (e.g. "网", "游")
        // or 2+ character ASCII/pinyin queries (e.g. "ai", "kf", "llq", "kaifa").
        let isSingleASCII = compactQuery.count == 1 && compactQuery.allSatisfy(\.isASCII)
        guard !isSingleASCII else { return false }

        let meta = category.searchMetadata
        if meta.displayLower.contains(query) || meta.compactDisplayLower.contains(compactQuery) {
            return true
        }
        if !meta.pinyinInitials.isEmpty && meta.pinyinInitials.hasPrefix(compactQuery) {
            return true
        }
        if matchesSyllablePrefix(query: compactQuery, syllables: meta.pinyinSyllables, startIndex: 0) {
            return true
        }
        if meta.pinyinSyllables.count > 1 {
            for start in 1..<meta.pinyinSyllables.count {
                if matchesSyllablePrefix(query: compactQuery, syllables: meta.pinyinSyllables, startIndex: start) {
                    return true
                }
            }
        }
        if !meta.pinyinFull.isEmpty && meta.pinyinFull.contains(compactQuery) {
            return true
        }
        return false
    }

    /// Checks whether `query` can be matched sequentially across syllables starting at `startIndex`,
    /// where each consumed syllable contributes a non-empty prefix (either just its initial or more characters),
    /// and if a syllable is partially matched (other than being the final part of query), we move to the next syllable
    /// only when either the full syllable matched OR only its first character matched (standard Chinese pinyin input).
    private static func matchesSyllablePrefix(
        query: String,
        syllables: [String],
        startIndex: Int
    ) -> Bool {
        guard startIndex < syllables.count, !query.isEmpty else { return false }
        let queryChars = Array(query)
        let sylChars = syllables[startIndex...].map { Array($0) }

        var memo: [Int: Bool] = [:]

        func dfs(qIdx: Int, sIdx: Int) -> Bool {
            if qIdx == queryChars.count {
                return true
            }
            if sIdx == sylChars.count {
                return false
            }

            let stateKey = (qIdx << 12) | sIdx
            if let cached = memo[stateKey] {
                return cached
            }

            let syllable = sylChars[sIdx]
            let remaining = queryChars.count - qIdx
            let maxMatch = min(remaining, syllable.count)

            var matchedLen = 0
            while matchedLen < maxMatch && queryChars[qIdx + matchedLen] == syllable[matchedLen] {
                matchedLen += 1
            }

            guard matchedLen > 0 else {
                memo[stateKey] = false
                return false
            }

            if matchedLen == remaining {
                memo[stateKey] = true
                return true
            }

            if matchedLen == syllable.count && dfs(qIdx: qIdx + syllable.count, sIdx: sIdx + 1) {
                memo[stateKey] = true
                return true
            }

            if dfs(qIdx: qIdx + 1, sIdx: sIdx + 1) {
                memo[stateKey] = true
                return true
            }

            memo[stateKey] = false
            return false
        }

        return dfs(qIdx: 0, sIdx: 0)
    }
}

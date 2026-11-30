import Foundation

public enum AppSearchEngine {
    public struct MatchResult: Equatable, Sendable {
        public let app: AppItem
        public let score: Int

        public init(app: AppItem, score: Int) {
            self.app = app
            self.score = score
        }
    }

    /// Filters and ranks apps for a user query. Empty query returns apps in original order.
    public static func search(query: String, in apps: [AppItem]) -> [AppItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return apps }

        let normalizedQuery = trimmed.lowercased()
        let compactQuery = normalizedQuery.filter { !$0.isWhitespace }
        guard !compactQuery.isEmpty else { return apps }

        var matches: [MatchResult] = []
        matches.reserveCapacity(min(apps.count, 32))

        for app in apps {
            if let score = score(app: app, query: normalizedQuery, compactQuery: compactQuery) {
                matches.append(MatchResult(app: app, score: score))
            }
        }

        matches.sort { lhs, rhs in
            if lhs.score != rhs.score {
                return lhs.score > rhs.score
            }
            if lhs.app.displayName.count != rhs.app.displayName.count {
                return lhs.app.displayName.count < rhs.app.displayName.count
            }
            return lhs.app.displayName.localizedCaseInsensitiveCompare(rhs.app.displayName) == .orderedAscending
        }

        return matches.map(\.app)
    }

    /// Returns a higher score for stronger matches, or nil if there is no match.
    public static func score(app: AppItem, query: String, compactQuery: String) -> Int? {
        let displayLower = app.displayName.lowercased()
        let englishLower = app.englishName.lowercased()
        let fileLower = app.fileName.lowercased()

        // 1. Exact match on display / english / filename
        if displayLower == query || englishLower == query || fileLower == query {
            return 1000
        }

        // 2. Prefix match on display / english / filename
        if displayLower.hasPrefix(query) {
            return 900
        }
        if englishLower.hasPrefix(query) || fileLower.hasPrefix(query) {
            return 860
        }

        // 3. Pinyin initials exact or prefix match (e.g. "wx" -> 微信, "xtsz" -> 系统设置)
        if !app.pinyinInitials.isEmpty {
            if app.pinyinInitials == compactQuery {
                return 840
            }
            if app.pinyinInitials.hasPrefix(compactQuery) {
                return 800
            }
        }

        // 4. Syllable-aligned prefix match (e.g. "weix" -> ["wei", "xin"], "qqyy" -> ["qq", "yin", "yue"])
        if matchesSyllablePrefix(query: compactQuery, syllables: app.pinyinSyllables, startIndex: 0) {
            return 760
        }

        // 5. Substring match on display / english / filename
        if displayLower.contains(query) {
            return 700
        }
        if englishLower.contains(query) || fileLower.contains(query) {
            return 660
        }

        // 6. Syllable-aligned match starting at any later syllable (e.g. "shezhi" in "系统设置")
        if app.pinyinSyllables.count > 1 {
            for start in 1..<app.pinyinSyllables.count {
                if matchesSyllablePrefix(query: compactQuery, syllables: app.pinyinSyllables, startIndex: start) {
                    return 620
                }
            }
        }

        // 7. Contiguous substring match in initials or full pinyin
        if !app.pinyinInitials.isEmpty && app.pinyinInitials.contains(compactQuery) {
            return 560
        }
        if !app.pinyinFull.isEmpty && app.pinyinFull.contains(compactQuery) {
            return 520
        }

        return nil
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

            // If we matched all remaining query characters inside this syllable, success!
            if matchedLen == remaining {
                memo[stateKey] = true
                return true
            }

            // Try matching the full syllable then moving on
            if matchedLen == syllable.count && dfs(qIdx: qIdx + syllable.count, sIdx: sIdx + 1) {
                memo[stateKey] = true
                return true
            }

            // Try matching just the initial (1st char) of this syllable then moving on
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

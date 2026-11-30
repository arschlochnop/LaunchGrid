import CoreFoundation
import Foundation

public struct PinyinResult: Equatable, Sendable {
    public let full: String
    public let initials: String
    public let syllables: [String]

    public init(full: String, initials: String, syllables: [String]) {
        self.full = full
        self.initials = initials
        self.syllables = syllables
    }
}

public enum PinyinConverter {
    /// Converts a string (Chinese, English, or mixed) into normalized syllables, full pinyin, and initials.
    public static func convert(_ text: String) -> PinyinResult {
        guard !text.isEmpty else {
            return PinyinResult(full: "", initials: "", syllables: [])
        }

        var syllables: [String] = []
        var buffer = ""
        var bufferIsHan = false

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            if bufferIsHan {
                syllables.append(contentsOf: convertHanRun(buffer))
            } else {
                syllables.append(contentsOf: splitNonHanRun(buffer))
            }
            buffer.removeAll(keepingCapacity: true)
        }

        for scalar in text.unicodeScalars {
            let han = isHanScalar(scalar)
            if buffer.isEmpty {
                bufferIsHan = han
                buffer.unicodeScalars.append(scalar)
            } else if han == bufferIsHan {
                buffer.unicodeScalars.append(scalar)
            } else {
                flushBuffer()
                bufferIsHan = han
                buffer.unicodeScalars.append(scalar)
            }
        }
        flushBuffer()

        let normalized = syllables.filter { !$0.isEmpty }
        let full = normalized.joined()
        let initials = String(normalized.compactMap { $0.first })
        return PinyinResult(full: full, initials: initials, syllables: normalized)
    }

    private static func isHanScalar(_ scalar: UnicodeScalar) -> Bool {
        switch scalar.value {
        case 0x3400...0x4DBF, // CJK Extension A
             0x4E00...0x9FFF, // CJK Unified Ideographs
             0xF900...0xFAFF, // CJK Compatibility Ideographs
             0x20000...0x2A6DF,
             0x2A700...0x2B73F,
             0x2B740...0x2B81F,
             0x2B820...0x2CEAF:
            return true
        default:
            return false
        }
    }

    /// Common macOS / Chinese app polyphone phrases where ICU Mandarin-Latin may pick the non-app reading.
    private static let polyphoneOverrides: [(phrase: String, syllables: [String])] = [
        ("音乐", ["yin", "yue"]),
        ("乐库", ["yue", "ku"]),
        ("乐谱", ["yue", "pu"]),
        ("乐器", ["yue", "qi"]),
        ("银行", ["yin", "hang"]),
        ("行情", ["hang", "qing"]),
        ("重启", ["chong", "qi"]),
        ("重命名", ["chong", "ming", "ming"]),
        ("下载", ["xia", "zai"]),
        ("加载", ["jia", "zai"]),
        ("调度", ["diao", "du"]),
        ("调试", ["tiao", "shi"])
    ]

    private static func convertHanRun(_ text: String) -> [String] {
        var syllables: [String] = []
        var idx = text.startIndex
        var pending = ""

        func flushPending() {
            guard !pending.isEmpty else { return }
            let mutable = NSMutableString(string: pending) as CFMutableString
            CFStringTransform(mutable, nil, kCFStringTransformMandarinLatin, false)
            CFStringTransform(mutable, nil, kCFStringTransformStripDiacritics, false)
            let latin = (mutable as String).lowercased()
            syllables.append(
                contentsOf: latin
                    .components(separatedBy: CharacterSet.alphanumerics.inverted)
                    .filter { !$0.isEmpty }
            )
            pending.removeAll(keepingCapacity: true)
        }

        while idx < text.endIndex {
            let remaining = text[idx...]
            if let match = polyphoneOverrides.first(where: { remaining.hasPrefix($0.phrase) }) {
                flushPending()
                syllables.append(contentsOf: match.syllables)
                idx = text.index(idx, offsetBy: match.phrase.count)
            } else {
                pending.append(text[idx])
                idx = text.index(after: idx)
            }
        }
        flushPending()
        return syllables
    }

    /// Splits ASCII/Latin runs on whitespace, punctuation, and camelCase transitions.
    /// Example: "LaunchGrid" -> ["launch", "grid"], "VSCode" -> ["vs", "code"], "iTerm2" -> ["i", "term2"]
    private static func splitNonHanRun(_ text: String) -> [String] {
        let rawWords = text
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }

        var tokens: [String] = []
        for word in rawWords {
            let chars = Array(word)
            guard !chars.isEmpty else { continue }
            var current = ""
            for i in chars.indices {
                let ch = chars[i]
                if i > 0 {
                    let prev = chars[i - 1]
                    let nextIsLower = (i + 1 < chars.count) ? chars[i + 1].isLowercase : false
                    let isCamelSplit =
                        (prev.isLowercase && ch.isUppercase) ||
                        (prev.isUppercase && ch.isUppercase && nextIsLower)
                    if isCamelSplit && !current.isEmpty {
                        tokens.append(current.lowercased())
                        current.removeAll(keepingCapacity: true)
                    }
                }
                current.append(ch)
            }
            if !current.isEmpty {
                tokens.append(current.lowercased())
            }
        }
        return tokens
    }
}

import Foundation

/// How the words of a dictated text relate to those of the text it replaces, so that a revision changes only the
/// words it changed (`ChatInputDictationTextEffect.setText`). A recognizer's update mostly grows the text, revises its
/// last word ("ring." → "rainy", "every" → "everything") or its marks ("Hello!" → "Hello,"), and now and then a word
/// further back (a comma added four words back, an "и" dropped and put back).
public struct DictationWordAlignment: Equatable {
    public enum Change: Equatable {
        /// The same word.
        case kept
        /// The same word with other marks or capitals ("Hello!" → "Hello,", "is." → "is").
        case restyled
        /// Another word in the old one's place (grown, or heard anew).
        case replaced
        /// A word with none in its place before.
        case inserted
    }

    public struct Word: Equatable {
        /// In the new text (UTF-16).
        public var range: NSRange
        public var change: Change
        /// The old word it takes the place of; nil for an inserted one.
        public var old: Int?

        public init(range: NSRange, change: Change, old: Int?) {
            self.range = range
            self.change = change
            self.old = old
        }
    }

    /// The old text's words (UTF-16 ranges in it).
    public var oldWords: [NSRange]
    /// The new text's words, in order.
    public var words: [Word]
    /// The old words nothing takes the place of, in order.
    public var removed: [Int]

    public init(oldWords: [NSRange], words: [Word], removed: [Int]) {
        self.oldWords = oldWords
        self.words = words
        self.removed = removed
    }

    /// Lines the old and new words up. Equal words are matched first (the longest common run of them, in order); in
    /// the gaps between them, words that differ only in marks or capitals; what is left in a gap pairs up in order as
    /// replacements, the rest inserted or removed.
    public init(old: NSString, new: NSString) {
        let oldWords = DictationWordAlignment.words(in: old)
        let newWords = DictationWordAlignment.words(in: new)
        let oldTexts = oldWords.map { old.substring(with: $0) }
        let newTexts = newWords.map { new.substring(with: $0) }

        var changes: [(change: Change, old: Int?)] = Array(repeating: (.inserted, nil), count: newWords.count)
        var oldTaken = Array(repeating: false, count: oldWords.count)

        let exact = DictationWordAlignment.commonSubsequence(oldTexts, newTexts)
        for (i, j) in exact {
            changes[j] = (.kept, i)
            oldTaken[i] = true
        }
        var anchors: [(Int, Int)] = [(-1, -1)]
        anchors.append(contentsOf: exact)
        anchors.append((oldWords.count, newWords.count))
        for k in 0 ..< anchors.count - 1 {
            let oldGap = Array(anchors[k].0 + 1 ..< anchors[k + 1].0)
            let newGap = Array(anchors[k].1 + 1 ..< anchors[k + 1].1)
            if oldGap.isEmpty || newGap.isEmpty {
                continue
            }
            // Never equal for a word of marks alone: those pair up in order.
            let oldKeys = oldGap.map { index -> String in
                let key = DictationWordAlignment.normalized(oldTexts[index])
                return key.isEmpty ? "\u{0}o\(index)" : key
            }
            let newKeys = newGap.map { index -> String in
                let key = DictationWordAlignment.normalized(newTexts[index])
                return key.isEmpty ? "\u{0}n\(index)" : key
            }
            let restyled = DictationWordAlignment.commonSubsequence(oldKeys, newKeys).map { (oldGap[$0.0], newGap[$0.1]) }
            var subAnchors: [(Int, Int)] = [(anchors[k].0, anchors[k].1)]
            for (i, j) in restyled {
                changes[j] = (oldTexts[i] == newTexts[j] ? .kept : .restyled, i)
                oldTaken[i] = true
                subAnchors.append((i, j))
            }
            subAnchors.append((anchors[k + 1].0, anchors[k + 1].1))
            for s in 0 ..< subAnchors.count - 1 {
                let oldRest = Array(subAnchors[s].0 + 1 ..< subAnchors[s + 1].0)
                let newRest = Array(subAnchors[s].1 + 1 ..< subAnchors[s + 1].1)
                for p in 0 ..< min(oldRest.count, newRest.count) {
                    changes[newRest[p]] = (.replaced, oldRest[p])
                    oldTaken[oldRest[p]] = true
                }
            }
        }

        self.oldWords = oldWords
        self.words = zip(newWords, changes).map { Word(range: $0.0, change: $0.1.change, old: $0.1.old) }
        self.removed = oldTaken.enumerated().compactMap { $0.element ? nil : $0.offset }
    }

    /// The runs between whitespace, in order: a word with its marks.
    public static func words(in text: NSString, from start: Int = 0) -> [NSRange] {
        var result: [NSRange] = []
        var wordStart: Int?
        var i = start
        while i < text.length {
            if DictationWordAlignment.isSeparator(text.character(at: i)) {
                if let current = wordStart {
                    result.append(NSRange(location: current, length: i - current))
                    wordStart = nil
                }
            } else if wordStart == nil {
                wordStart = i
            }
            i += 1
        }
        if let current = wordStart {
            result.append(NSRange(location: current, length: text.length - current))
        }
        return result
    }

    public static func isSeparator(_ character: unichar) -> Bool {
        guard let scalar = UnicodeScalar(character) else {
            return false
        }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }

    /// The word without its marks, in lower case.
    static func normalized(_ word: String) -> String {
        return String(String.UnicodeScalarView(word.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }))
    }

    /// The longest common subsequence of `a` and `b` as pairs of indices, in order; past a few hundred words on both
    /// sides of the common start and end, those alone (a dictation's update changes a few words).
    static func commonSubsequence(_ a: [String], _ b: [String]) -> [(Int, Int)] {
        var prefix = 0
        while prefix < a.count && prefix < b.count && a[prefix] == b[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < a.count - prefix && suffix < b.count - prefix && a[a.count - 1 - suffix] == b[b.count - 1 - suffix] {
            suffix += 1
        }
        var pairs: [(Int, Int)] = (0 ..< prefix).map { ($0, $0) }
        let n = a.count - prefix - suffix
        let m = b.count - prefix - suffix
        if n > 0 && m > 0 && n * m <= 40_000 {
            // lengths[i][j]: the longest common subsequence of a's middle from i and b's from j.
            let width = m + 1
            var lengths = Array(repeating: 0, count: (n + 1) * width)
            for i in stride(from: n - 1, through: 0, by: -1) {
                for j in stride(from: m - 1, through: 0, by: -1) {
                    if a[prefix + i] == b[prefix + j] {
                        lengths[i * width + j] = lengths[(i + 1) * width + j + 1] + 1
                    } else {
                        lengths[i * width + j] = max(lengths[(i + 1) * width + j], lengths[i * width + j + 1])
                    }
                }
            }
            var i = 0
            var j = 0
            while i < n && j < m {
                if a[prefix + i] == b[prefix + j] {
                    pairs.append((prefix + i, prefix + j))
                    i += 1
                    j += 1
                } else if lengths[(i + 1) * width + j] >= lengths[i * width + j + 1] {
                    i += 1
                } else {
                    j += 1
                }
            }
        }
        for k in 0 ..< suffix {
            pairs.append((a.count - suffix + k, b.count - suffix + k))
        }
        return pairs
    }
}

import Foundation

/// `texts` spread over `start ... end` contiguously, each a share proportional to its grapheme count (at least 1).
private func captionsDividing(_ texts: [String], start: Double, end: Double) -> [CaptionWord] {
    let weights = texts.map { Double(max(1, $0.count)) }
    let total = weights.reduce(0.0, +)
    let span = max(0.0, end - start)
    var result: [CaptionWord] = []
    var cumulative = 0.0
    var wordStart = start
    for (index, text) in texts.enumerated() {
        cumulative += weights[index]
        let wordEnd = index == texts.count - 1 ? max(start, end) : start + span * cumulative / total
        result.append(CaptionWord(text: text, start: wordStart, end: wordEnd))
        wordStart = wordEnd
    }
    return result
}

/// Replaces the words in `range` by the whitespace-separated words of `text`, re-timing them (the design's addendum
/// of 2026-11-24, "Re-timing after a free-text edit"):
/// - old words and new tokens are aligned by the longest common subsequence of exact texts; a matched word keeps its
///   times;
/// - each maximal run of unmatched tokens between two matches takes the span (first start ... last end) of the old
///   words it replaces and divides it contiguously in proportion to the tokens' grapheme counts;
/// - a run that replaces no old word (an insertion) shares the span of the matched word before it inside `range`, or,
///   at the start, of the one after it, divided the same way among that word and the inserted tokens;
/// - old words matched by nothing and replaced by nothing are removed (empty `text` removes the range).
/// The result stays sorted by start, every `end >= start`, inside the range's original time span.
public func captionsReplacingWords(_ words: [CaptionWord], in range: Range<Int>, with text: String) -> [CaptionWord] {
    let range = range.clamped(to: 0 ..< words.count)
    let old = Array(words[range])
    if old.isEmpty {
        return words
    }
    let tokens = text.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).map(String.init)

    // Longest common subsequence, suffix table: table[i][j] = LCS of old[i...] and tokens[j...].
    let n = old.count, m = tokens.count
    var table = Array(repeating: Array(repeating: 0, count: m + 1), count: n + 1)
    if m > 0 {
        for i in stride(from: n - 1, through: 0, by: -1) {
            for j in stride(from: m - 1, through: 0, by: -1) {
                if old[i].text == tokens[j] {
                    table[i][j] = table[i + 1][j + 1] + 1
                } else {
                    table[i][j] = max(table[i + 1][j], table[i][j + 1])
                }
            }
        }
    }
    var matches: [(old: Int, token: Int)] = []
    var i = 0, j = 0
    while i < n && j < m {
        if old[i].text == tokens[j] {
            matches.append((i, j))
            i += 1
            j += 1
        } else if table[i + 1][j] >= table[i][j + 1] {
            i += 1
        } else {
            j += 1
        }
    }

    // Segment k lies between match k - 1 and match k (sentinels at both ends).
    struct Segment {
        let old: Range<Int>
        let tokens: Range<Int>
        var isInsertion: Bool {
            return self.old.isEmpty && !self.tokens.isEmpty
        }
    }
    var segments: [Segment] = []
    for k in 0 ... matches.count {
        let previous = k == 0 ? (old: -1, token: -1) : matches[k - 1]
        let next = k == matches.count ? (old: n, token: m) : matches[k]
        segments.append(Segment(old: (previous.old + 1) ..< next.old, tokens: (previous.token + 1) ..< next.token))
    }

    var replaced: [CaptionWord] = []
    func emitReplacement(_ segment: Segment) {
        if segment.old.isEmpty || segment.tokens.isEmpty {
            // An insertion is emitted with its matched word; a deletion emits nothing.
            return
        }
        replaced.append(contentsOf: captionsDividing(Array(tokens[segment.tokens]), start: old[segment.old.lowerBound].start, end: old[segment.old.upperBound - 1].end))
    }

    emitReplacement(segments[0])
    for (k, match) in matches.enumerated() {
        let word = old[match.old]
        var texts: [String] = []
        if k == 0 && segments[0].isInsertion {
            texts.append(contentsOf: tokens[segments[0].tokens])
        }
        texts.append(word.text)
        if segments[k + 1].isInsertion {
            texts.append(contentsOf: tokens[segments[k + 1].tokens])
        }
        if texts.count == 1 {
            replaced.append(word)
        } else {
            replaced.append(contentsOf: captionsDividing(texts, start: word.start, end: word.end))
        }
        emitReplacement(segments[k + 1])
    }

    return Array(words[..<range.lowerBound]) + replaced + Array(words[range.upperBound...])
}

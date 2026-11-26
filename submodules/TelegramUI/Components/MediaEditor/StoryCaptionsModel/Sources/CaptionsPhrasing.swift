import Foundation
import CoreGraphics

private let phrasePauseThreshold: Double = 0.7
private let phraseLinger: Double = 1.5

/// Drops empty and whitespace-only words, clamps `end >= start` and sorts by start (stable).
public func captionsSanitizedWords(_ words: [CaptionWord]) -> [CaptionWord] {
    var result: [CaptionWord] = []
    for word in words {
        if word.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            continue
        }
        var word = word
        if word.end < word.start {
            word.end = word.start
        }
        result.append(word)
    }
    return result.enumerated().sorted { lhs, rhs in
        if lhs.element.start != rhs.element.start {
            return lhs.element.start < rhs.element.start
        }
        return lhs.offset < rhs.offset
    }.map { $0.element }
}

private func captionsWordEndsSentence(_ text: String) -> Bool {
    guard let last = text.last else {
        return false
    }
    return last == "." || last == "?" || last == "!" || last == "\u{2026}"
}

/// Splits words (already sanitized) into phrases. `fits(range)` answers whether those words wrap into at most 3 lines.
public func captionsPhrases(words: [CaptionWord], fits: (Range<Int>) -> Bool) -> [CaptionsPhrase] {
    var ranges: [Range<Int>] = []
    var first = 0
    for index in 0 ..< words.count {
        let isLast = index == words.count - 1
        var ends = isLast
        if !isLast {
            let next = words[index + 1]
            if captionsWordEndsSentence(words[index].text) {
                ends = true
            } else if next.start - words[index].end >= phrasePauseThreshold - 1e-9 {
                ends = true
            } else if !fits(first ..< (index + 2)) {
                ends = true
            }
        }
        if ends {
            ranges.append(first ..< (index + 1))
            first = index + 1
        }
    }

    var phrases: [CaptionsPhrase] = []
    for (i, range) in ranges.enumerated() {
        let start = words[range.lowerBound].start
        var end = words[range.upperBound - 1].end + phraseLinger
        if i + 1 < ranges.count {
            end = min(end, words[ranges[i + 1].lowerBound].start)
        }
        phrases.append(CaptionsPhrase(words: range, start: start, end: end))
    }
    return phrases
}

/// Greedy line breaking. Returns word indices per line; a word wider than `width` gets its own line.
public func captionsWrap(words: [String], face: CaptionsFace, fontSize: CGFloat, width: CGFloat, measurer: CaptionsTextMeasurer) -> [[Int]] {
    var lines: [[Int]] = []
    var current: [Int] = []
    var currentText = ""
    for (index, word) in words.enumerated() {
        if current.isEmpty {
            current = [index]
            currentText = word
            continue
        }
        let candidate = currentText + " " + word
        if measurer.width(of: candidate, face: face, fontSize: fontSize) <= width {
            current.append(index)
            currentText = candidate
        } else {
            lines.append(current)
            current = [index]
            currentText = word
        }
    }
    if !current.isEmpty {
        lines.append(current)
    }
    return lines
}

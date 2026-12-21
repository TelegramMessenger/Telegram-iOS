import Foundation
import CoreGraphics

/// How `CaptionsLayout` splits words into phrases.
public enum CaptionsPhrasing: Equatable {
    /// A captions object's (stories, the media editors): filled up to the animation's line cap, kept 1.5 s.
    case object
    /// The video player's: one line per phrase, of about equal widths (`captionsLinePhrases`), kept 0.3 s.
    case line
}

private let linePauseThreshold: Double = 0.7
private let lineSmallPauseThreshold: Double = 0.2
private let lineLinger: Double = 0.3

private func captionsLastMark(_ text: String) -> Character? {
    // Closing quotes and brackets after the mark don't hide it.
    return text.last(where: { !"\"'”’»)]}".contains($0) })
}

private func captionsLineEndsSentence(_ text: String) -> Bool {
    return captionsLastMark(text).flatMap { ".?!…。！？؟۔។".contains($0) } ?? false
}

private func captionsLineEndsClause(_ text: String) -> Bool {
    return captionsLastMark(text).flatMap { ",;:—–،、؛".contains($0) } ?? false
}

/// The player's phrases (the speech guide of 2026-11-24, §8.5): split at pauses longer than 0.7 s and after sentences;
/// a phrase of one or two words joins a neighbour when the two fit in `maxWidth` with no pause between; a phrase wider
/// than `maxWidth` is cut into the fewest lines of about equal width, preferably after a clause or at a small pause and
/// not into single words. `widths`: each word's width, in order.
public func captionsLinePhrases(words: [CaptionWord], widths: [CGFloat], spaceWidth: CGFloat, maxWidth: CGFloat) -> [CaptionsPhrase] {
    if words.isEmpty {
        return []
    }
    var offsets: [CGFloat] = [0.0]
    for width in widths {
        offsets.append(offsets[offsets.count - 1] + width + spaceWidth)
    }
    func width(_ range: Range<Int>) -> CGFloat {
        return offsets[range.upperBound] - offsets[range.lowerBound] - spaceWidth
    }
    func gap(before index: Int) -> Double {
        return words[index].start - words[index - 1].end
    }

    var ranges: [Range<Int>] = []
    var first = 0
    for index in 0 ..< words.count {
        if index == words.count - 1 || captionsLineEndsSentence(words[index].text) || gap(before: index + 1) > linePauseThreshold {
            ranges.append(first ..< (index + 1))
            first = index + 1
        }
    }

    var index = 0
    while index < ranges.count {
        let range = ranges[index]
        if range.count <= 2 {
            var candidates: [(at: Int, gap: Double)] = []
            if index > 0 {
                candidates.append((index - 1, gap(before: range.lowerBound)))
            }
            if index + 1 < ranges.count {
                candidates.append((index, gap(before: range.upperBound)))
            }
            let fitting = candidates.filter { candidate in
                return candidate.gap <= linePauseThreshold && width(ranges[candidate.at].lowerBound ..< ranges[candidate.at + 1].upperBound) <= maxWidth
            }
            if let best = fitting.min(by: { $0.gap < $1.gap }) {
                ranges[best.at] = ranges[best.at].lowerBound ..< ranges[best.at + 1].upperBound
                ranges.remove(at: best.at + 1)
                index = best.at
                continue
            }
        }
        index += 1
    }

    var lines: [Range<Int>] = []
    for range in ranges {
        lines.append(contentsOf: captionsBalancedLines(range: range, maxWidth: maxWidth, width: width, endsClause: { captionsLineEndsClause(words[$0].text) }, gapBefore: gap(before:)))
    }

    var phrases: [CaptionsPhrase] = []
    for (i, range) in lines.enumerated() {
        let start = words[range.lowerBound].start
        var end = max(start, words[range.upperBound - 1].end) + lineLinger
        if i + 1 < lines.count {
            end = min(end, max(start, words[lines[i + 1].lowerBound].start))
        }
        phrases.append(CaptionsPhrase(words: range, start: start, end: end))
    }
    return phrases
}

/// `range` cut into the fewest lines that fit (a word wider than `maxWidth` is a line of its own), at the least cost.
private func captionsBalancedLines(range: Range<Int>, maxWidth: CGFloat, width: (Range<Int>) -> CGFloat, endsClause: (Int) -> Bool, gapBefore: (Int) -> Double) -> [Range<Int>] {
    let total = width(range)
    if total <= maxWidth || range.count == 1 {
        return [range]
    }
    let count = range.count

    // The fewest lines: greedy filling.
    var lineCount = 1
    var lineStart = range.lowerBound
    for index in range where index > lineStart && width(lineStart ..< (index + 1)) > maxWidth {
        lineCount += 1
        lineStart = index
    }
    if lineCount == 1 {
        return [range]
    }
    let target = total / CGFloat(lineCount)

    // best[k][i]: the first i words in k lines.
    var best = [[(cost: Double, from: Int)?]](repeating: [(cost: Double, from: Int)?](repeating: nil, count: count + 1), count: lineCount + 1)
    best[0][0] = (0.0, 0)
    for line in 1 ... lineCount {
        for end in line ... count {
            var start = end - 1
            while start >= line - 1 {
                let lineRange = (range.lowerBound + start) ..< (range.lowerBound + end)
                let lineWidth = width(lineRange)
                if lineWidth > maxWidth && lineRange.count > 1 {
                    break
                }
                if let previous = best[line - 1][start] {
                    let deviation = Double((lineWidth - target) / target)
                    var cost = previous.cost + deviation * deviation
                    if lineRange.count == 1 {
                        cost += 0.5
                    }
                    if end < count {
                        if endsClause(lineRange.upperBound - 1) {
                            cost -= 0.3
                        }
                        if gapBefore(lineRange.upperBound) > lineSmallPauseThreshold {
                            cost -= 0.15
                        }
                    }
                    if best[line][end] == nil || cost < best[line][end]!.cost {
                        best[line][end] = (cost, start)
                    }
                }
                start -= 1
            }
        }
    }

    var result: [Range<Int>] = []
    var end = count
    var line = lineCount
    while line > 0, let entry = best[line][end] {
        result.append((range.lowerBound + entry.from) ..< (range.lowerBound + end))
        end = entry.from
        line -= 1
    }
    return result.reversed()
}

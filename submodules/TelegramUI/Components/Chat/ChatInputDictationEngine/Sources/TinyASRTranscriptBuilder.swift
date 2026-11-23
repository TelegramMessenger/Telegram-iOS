import Foundation

/// A tinyasr stream's events as a running transcript: commits are appended to the final text, each partial replaces
/// the unsure tail. Words are separated by spaces, except a word tinyasr marks as joining the previous one (Khmer's
/// syllables), also across a commit and between the final text and the tail. Each word keeps its times
/// (`DictationTranscript.segments`).
public struct TinyASRTranscriptBuilder {
    private var finalized: String = ""
    private var finalizedSegments: [DictationTranscript.Segment] = []
    private var volatile: [TinyASRWord] = []

    public init() {
    }

    public mutating func apply(_ events: [TinyASREvent]) -> DictationTranscript {
        for event in events {
            switch event {
            case let .commit(words):
                (self.finalized, self.finalizedSegments) = TinyASRWord.append(words, to: self.finalized, segments: self.finalizedSegments)
                self.volatile = []
            case let .partial(open, tail):
                self.volatile = open + tail
            case .language, .endOfTurn:
                break
            }
        }
        // The tail as it reads after the final text: the same spacing, then cut off where the final text ends (by
        // scalars: a joined syllable could merge into the final text's last character).
        let (whole, segments) = TinyASRWord.append(self.volatile, to: self.finalized, segments: self.finalizedSegments)
        let volatile = String(String.UnicodeScalarView(whole.unicodeScalars.dropFirst(self.finalized.unicodeScalars.count)))
        return DictationTranscript(finalized: self.finalized, volatile: volatile, segments: segments)
    }
}

extension TinyASRWord {
    /// `words` after `text` (whose words are `segments`), spaced as `append(_:to:)` writes them, with each word's
    /// segment: where it is in the result (UTF-16) and its times. A word joined to the previous one (a Khmer syllable)
    /// extends that word's segment.
    static func append(_ words: [TinyASRWord], to text: String, segments: [DictationTranscript.Segment]) -> (String, [DictationTranscript.Segment]) {
        var result = text
        var resultLength = text.utf16.count
        var resultSegments = segments
        for word in words where !word.text.isEmpty {
            if !result.isEmpty && !word.joinsPrevious {
                result += " "
                resultLength += 1
            }
            let length = word.text.utf16.count
            if word.joinsPrevious, let last = resultSegments.last, NSMaxRange(last.range) == resultLength {
                resultSegments[resultSegments.count - 1] = DictationTranscript.Segment(range: NSRange(location: last.range.location, length: last.range.length + length), start: last.start, end: max(last.end, word.end))
            } else {
                resultSegments.append(DictationTranscript.Segment(range: NSRange(location: resultLength, length: length), start: word.start, end: word.end))
            }
            // Concatenation keeps every UTF-16 unit of both, so the lengths add up.
            result += word.text
            resultLength += length
        }
        return (result, resultSegments)
    }
}

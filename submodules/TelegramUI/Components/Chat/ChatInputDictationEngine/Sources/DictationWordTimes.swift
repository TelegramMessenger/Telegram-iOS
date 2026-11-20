import Foundation

/// Word times from a recognizer that times pieces of its text rather than words: Apple's stand-in
/// (`SFTranscriptionSegment`, a SpeechAnalyzer run's `audioTimeRange`). Values only.
public enum DictationWordTimes {
    /// A piece of the text (UTF-16) and when it was said, in seconds from the first sample the recognizer got.
    public struct Piece: Equatable {
        public var range: NSRange
        public var start: Double
        public var end: Double

        public init(range: NSRange, start: Double, end: Double) {
            self.range = range
            self.start = start
            self.end = end
        }
    }

    /// Each word of `text` (a run without whitespace, UTF-16) from the first start to the last end of the timed pieces
    /// it overlaps. A piece is timed when it lasts (`end > start`): `SFSpeechRecognizer`'s partial results may give all
    /// zeros. A word no timed piece overlaps (punctuation alone, say) has no segment and goes with its neighbours. No
    /// segments at all when no word is timed or the words' starts go back along the text: then the card cuts nothing
    /// rather than the wrong words.
    public static func segments(text: String, pieces: [Piece]) -> [DictationTranscript.Segment] {
        let string = text as NSString
        let timed = pieces.filter { $0.end > $0.start && $0.start >= 0.0 && $0.range.location != NSNotFound && $0.range.length > 0 }
        guard !timed.isEmpty else {
            return []
        }
        var segments: [DictationTranscript.Segment] = []
        var location = 0
        while location < string.length {
            while location < string.length, DictationWordTimes.isSpace(string.character(at: location)) {
                location += 1
            }
            let start = location
            while location < string.length, !DictationWordTimes.isSpace(string.character(at: location)) {
                location += 1
            }
            guard location > start else {
                break
            }
            let word = NSRange(location: start, length: location - start)
            var wordStart: Double?
            var wordEnd: Double?
            for piece in timed where NSIntersectionRange(piece.range, word).length > 0 {
                wordStart = min(wordStart ?? piece.start, piece.start)
                wordEnd = max(wordEnd ?? piece.end, piece.end)
            }
            if let wordStart, let wordEnd {
                if let last = segments.last, wordStart < last.start {
                    return []
                }
                segments.append(DictationTranscript.Segment(range: word, start: wordStart, end: wordEnd))
            }
        }
        return segments
    }

    private static func isSpace(_ unit: unichar) -> Bool {
        // Whitespace is all in the BMP: a surrogate half is never one.
        guard let scalar = UnicodeScalar(unit) else {
            return false
        }
        return CharacterSet.whitespacesAndNewlines.contains(scalar)
    }
}

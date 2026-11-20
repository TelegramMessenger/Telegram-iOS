import Foundation

/// When each word of an on-device transcription is said, from tinyasr's whole-file mode: what playback highlights
/// (`ChatMessageInteractiveFileNode`). Stored with the message as local derived data; server transcriptions have none.
/// Values only.
public struct TranscriptionWordTimings: Codable, Equatable {
    public var words: [String]
    public var startMilliseconds: [Int32]
    public var endMilliseconds: [Int32]

    /// After the last word's end the highlight lingers this long, then everything counts as spoken.
    private static let tail: Double = 0.3

    public init(words: [TinyASRWord]) {
        self.words = words.map(\.text)
        self.startMilliseconds = words.map { Int32(($0.start * 1000.0).rounded()) }
        self.endMilliseconds = words.map { Int32(($0.end * 1000.0).rounded()) }
    }

    /// Words `0 ..< spoken` have been said; `current` is the one being said. Before the first word: (nil, 0). Between
    /// two words the earlier one stays current. Past the last word's end (and a short tail): (nil, count).
    public func position(at seconds: Double) -> (current: Int?, spoken: Int) {
        let count = min(self.words.count, self.startMilliseconds.count, self.endMilliseconds.count)
        guard count > 0 else {
            return (nil, 0)
        }
        let milliseconds = seconds * 1000.0
        if milliseconds < Double(self.startMilliseconds[0]) {
            return (nil, 0)
        }
        if milliseconds > Double(self.endMilliseconds[count - 1]) + TranscriptionWordTimings.tail * 1000.0 {
            return (nil, count)
        }
        // The last word starting at or before the time.
        var lower = 0
        var upper = count - 1
        while lower < upper {
            let middle = (lower + upper + 1) / 2
            if Double(self.startMilliseconds[middle]) <= milliseconds {
                lower = middle
            } else {
                upper = middle - 1
            }
        }
        return (lower, lower)
    }

    /// Each word's UTF-16 range in `text`, found in order from where the previous one ended; nil when a word isn't
    /// there (the shown text isn't the transcription, e.g. a translation).
    public func ranges(in text: String) -> [NSRange]? {
        let string = text as NSString
        var ranges: [NSRange] = []
        var location = 0
        for word in self.words {
            let range = string.range(of: word, options: [.literal], range: NSRange(location: location, length: string.length - location))
            if range.location == NSNotFound {
                return nil
            }
            ranges.append(range)
            location = range.location + range.length
        }
        return ranges
    }
}

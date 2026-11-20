import Foundation

/// What a dictation has written so far.
public struct DictationTranscript: Equatable, Sendable {
    /// Where a word of `text` was said.
    public struct Segment: Equatable, Sendable {
        /// In `text`, UTF-16.
        public var range: NSRange
        /// Seconds from the first sample the recognizer was given; the session moves them to the recording's start
        /// (`offsetting(by:)`).
        public var start: Double
        public var end: Double

        public init(range: NSRange, start: Double, end: Double) {
            self.range = range
            self.start = start
            self.end = end
        }
    }

    /// Text the recognizer will not revise any more.
    public var finalized: String
    /// The tail it is still unsure about; replaced by the next update.
    public var volatile: String
    /// Each word of `text` with its times, in order and not overlapping (the volatile tail's words too). Apple's
    /// stand-in gives them only when its times are usable (`DictationWordTimes`), else none.
    public var segments: [Segment]

    public init(finalized: String, volatile: String, segments: [Segment] = []) {
        self.finalized = finalized
        self.volatile = volatile
        self.segments = segments
    }

    public var text: String {
        return self.finalized + self.volatile
    }

    /// Each timed word (`segments`) as its text with its times: a message transcribed by SpeechAnalyzer, for the
    /// playback highlight (`TranscriptionWordTimings`, which finds each word in the text in order).
    public var timedWords: [TinyASRWord] {
        let string = self.text as NSString
        return self.segments.compactMap { segment in
            guard segment.range.location != NSNotFound, segment.range.length > 0, NSMaxRange(segment.range) <= string.length else {
                return nil
            }
            return TinyASRWord(text: string.substring(with: segment.range), start: segment.start, end: segment.end)
        }
    }

    /// The same, with every word's times `seconds` later.
    public func offsetting(by seconds: Double) -> DictationTranscript {
        guard seconds != 0.0 else {
            return self
        }
        var result = self
        result.segments = self.segments.map { segment in
            Segment(range: segment.range, start: segment.start + seconds, end: segment.end + seconds)
        }
        return result
    }
}

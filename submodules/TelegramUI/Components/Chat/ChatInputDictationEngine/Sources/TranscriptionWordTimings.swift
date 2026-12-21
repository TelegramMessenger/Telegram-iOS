import Foundation

/// When each word of a voice message's transcription is said: what playback highlights
/// (`ChatMessageInteractiveFileNode`). An on-device one's come from tinyasr's whole-file mode and are stored with the
/// message as local derived data; a server one's are made from the positions it sent with its text (layer 239), each
/// time they are read. Values only.
public struct TranscriptionWordTimings: Codable, Equatable {
    public var words: [String]
    public var startMilliseconds: [Int32]
    public var endMilliseconds: [Int32]
    /// Where each word starts in its text (UTF-16), for a server transcription; nil for an on-device one, whose words
    /// are found in order.
    private var locations: [Int]?

    /// After the last word's end the highlight lingers this long, then everything counts as spoken.
    private static let tail: Double = 0.3

    public init(words: [TinyASRWord]) {
        self.words = words.map(\.text)
        self.startMilliseconds = words.map { Int32(($0.start * 1000.0).rounded()) }
        self.endMilliseconds = words.map { Int32(($0.end * 1000.0).rounded()) }
    }

    /// A server transcription's words. A stretch of the text is sent as two positions, its start and its end: the offset
    /// (UTF-16) in `text` and the time there. The next one starts at the same offset, its space included, at a later time
    /// after a pause. So the text between two positions was said between their times, and two positions at one offset are a pause.
    /// The server cuts short messages into words and longer ones into phrases; a phrase's words share its time by their
    /// lengths (`weights(of:)`), so every entry here is a word. Nil with no entry, or with positions that aren't in order
    /// inside `text`.
    public init?(text: String, positions: [(offset: Int, milliseconds: Int32)]) {
        let string = text as NSString
        let wordCharacters = CharacterSet.whitespacesAndNewlines.inverted
        var words: [String] = []
        var starts: [Int32] = []
        var ends: [Int32] = []
        var locations: [Int] = []
        var previous: (offset: Int, milliseconds: Int32)?
        for position in positions {
            guard position.offset >= previous?.offset ?? 0, position.offset <= string.length else {
                return nil
            }
            // Times never go back: `position(at:)` looks words up by their start.
            let milliseconds = max(position.milliseconds, previous?.milliseconds ?? position.milliseconds)
            if let previous {
                let span = NSRange(location: previous.offset, length: position.offset - previous.offset)
                let first = string.rangeOfCharacter(from: wordCharacters, options: [], range: span)
                let last = string.rangeOfCharacter(from: wordCharacters, options: .backwards, range: span)
                if first.location != NSNotFound, last.location != NSNotFound {
                    let ranges = TranscriptionWordTimings.words(in: string, range: NSRange(location: first.location, length: last.location + last.length - first.location))
                    let spanWords = ranges.map { string.substring(with: $0) }
                    let weights = TranscriptionWordTimings.weights(of: spanWords)
                    let duration = Int(milliseconds) - Int(previous.milliseconds)
                    var passed = 0
                    for i in 0 ..< ranges.count {
                        words.append(spanWords[i])
                        locations.append(ranges[i].location)
                        starts.append(previous.milliseconds + Int32(duration * passed / weights.total))
                        passed += weights.words[i]
                        ends.append(previous.milliseconds + Int32(duration * passed / weights.total))
                    }
                }
            }
            previous = (position.offset, milliseconds)
        }
        guard !words.isEmpty else {
            return nil
        }
        self.words = words
        self.startMilliseconds = starts
        self.endMilliseconds = ends
        self.locations = locations
    }

    /// The words of `range` (which starts and ends with no space), each with the punctuation written with it, the spaces
    /// between them left out: split at spaces, and between words in languages written without them (Chinese, Japanese,
    /// Thai, Lao, Khmer, Burmese). "Well-known" and "km/h" are one word each. `range` itself with nothing in it that reads
    /// as a word.
    private static func words(in string: NSString, range: NSRange) -> [NSRange] {
        var found: [NSRange] = []
        string.enumerateSubstrings(in: range, options: [.byWords, .substringNotRequired]) { _, wordRange, _, _ in
            found.append(wordRange)
        }
        var result: [NSRange] = []
        var start = range.location
        for i in 0 ..< max(0, found.count - 1) {
            let gapStart = found[i].upperBound
            let gapEnd = found[i + 1].location
            let gap = NSRange(location: gapStart, length: gapEnd - gapStart)
            let space = string.rangeOfCharacter(from: .whitespacesAndNewlines, options: .backwards, range: gap)
            let end: Int
            let next: Int
            if space.location != NSNotFound {
                // The words' own edges: "said: “yes”" is cut at the space, not at the quote.
                let kept = string.rangeOfCharacter(from: CharacterSet.whitespacesAndNewlines.inverted, options: .backwards, range: NSRange(location: start, length: space.location - start))
                end = kept.upperBound
                next = space.upperBound
            } else if TranscriptionWordTimings.isWrittenWithoutSpaces(string.character(at: gapStart - 1)) || TranscriptionWordTimings.isWrittenWithoutSpaces(string.character(at: gapEnd)) {
                // An opening quote or bracket before the next word goes with it.
                var cut = gapEnd
                while cut > gapStart, let scalar = Unicode.Scalar(string.character(at: cut - 1)), [.openPunctuation, .initialPunctuation].contains(scalar.properties.generalCategory) {
                    cut -= 1
                }
                end = cut
                next = cut
            } else {
                continue
            }
            result.append(NSRange(location: start, length: end - start))
            start = next
        }
        result.append(NSRange(location: start, length: range.upperBound - start))
        return result
    }

    private static func isWrittenWithoutSpaces(_ character: unichar) -> Bool {
        switch character {
        case 0x0E00 ... 0x0EFF, 0x1000 ... 0x109F, 0x1780 ... 0x17FF, 0x3040 ... 0x30FF, 0x3400 ... 0x4DBF, 0x4E00 ... 0x9FFF:
            return true
        default:
            return false
        }
    }

    /// How a phrase's time is shared by its words: a letter counts one, each word one more, a comma after it four and a
    /// full stop eight (the pause there), but for the last word's, after which the phrase ends. Measured against tinyasr's
    /// word times on a 76 s message cut into phrases of about the server's size (2026-12-15): a word starts 0.23 s off on
    /// average in phrases of up to 8 s (median 0.13 s) and 0.46 s in longer ones; up to 3 s off after a long pause inside
    /// one. Placing the words in the audio's loud parts only wasn't better enough to need the audio here.
    private static func weights(of words: [String]) -> (words: [Int], total: Int) {
        var result: [Int] = []
        for (i, word) in words.enumerated() {
            var weight = word.reduce(1) { $0 + ($1.isLetter || $1.isNumber ? 1 : 0) }
            if i != words.count - 1, let last = word.last(where: { !"\"'\u{201D}\u{2019}\u{00BB})]".contains($0) }) {
                if ",;:\u{3001}\u{FF0C}".contains(last) {
                    weight += 4
                } else if ".?!\u{2026}\u{3002}\u{FF1F}\u{FF01}".contains(last) {
                    weight += 8
                }
            }
            result.append(weight)
        }
        return (result, result.reduce(0, +))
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

    /// Each word's UTF-16 range in `text`: at its own place for a server transcription, else found in order from where
    /// the previous one ended; nil when a word isn't there (the shown text isn't the transcription, e.g. a translation).
    public func ranges(in text: String) -> [NSRange]? {
        let string = text as NSString
        var ranges: [NSRange] = []
        if let locations = self.locations {
            for (word, location) in zip(self.words, locations) {
                let range = NSRange(location: location, length: (word as NSString).length)
                guard range.location + range.length <= string.length, string.compare(word, options: [.literal], range: range) == .orderedSame else {
                    return nil
                }
                ranges.append(range)
            }
            return ranges
        }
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

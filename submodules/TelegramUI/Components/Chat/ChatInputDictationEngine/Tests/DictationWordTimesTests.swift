import Foundation
import XCTest
import ChatInputDictationEngine

/// Apple's stand-in reports times per piece of its text (`SFTranscriptionSegment`, a SpeechAnalyzer run's audio time
/// range); the live card's trim handles need them per word, counted from the first sample the recognizer got.
final class DictationWordTimesTests: XCTestCase {
    private func piece(_ text: String, _ substring: String, from location: Int = 0, _ start: Double, _ end: Double) -> DictationWordTimes.Piece {
        let range = (text as NSString).range(of: substring, options: [.literal], range: NSRange(location: location, length: (text as NSString).length - location))
        return DictationWordTimes.Piece(range: range, start: start, end: end)
    }

    /// SpeechAnalyzer's runs carry the space before a word: the segment is the word alone.
    func testRunsWithLeadingSpacesBecomeWords() {
        let text = "Hello world"
        let segments = DictationWordTimes.segments(text: text, pieces: [
            self.piece(text, "Hello", 0.5, 0.9),
            self.piece(text, " world", 1.0, 1.4)
        ])
        XCTAssertEqual(segments, [
            DictationTranscript.Segment(range: NSRange(location: 0, length: 5), start: 0.5, end: 0.9),
            DictationTranscript.Segment(range: NSRange(location: 6, length: 5), start: 1.0, end: 1.4)
        ])
    }

    /// Pieces inside one word join; punctuation without times rides with its word.
    func testPiecesOfOneWordJoinAndPunctuationRidesAlong() {
        let text = "Привет, мир."
        let segments = DictationWordTimes.segments(text: text, pieces: [
            self.piece(text, "При", 0.2, 0.4),
            self.piece(text, "вет", 0.4, 0.7),
            self.piece(text, ",", 0.7, 0.7),
            self.piece(text, "мир", 0.9, 1.2),
            self.piece(text, ".", 1.2, 1.2)
        ])
        XCTAssertEqual(segments, [
            DictationTranscript.Segment(range: NSRange(location: 0, length: 7), start: 0.2, end: 0.7),
            DictationTranscript.Segment(range: NSRange(location: 8, length: 4), start: 0.9, end: 1.2)
        ])
    }

    /// A word no timed piece covers has no segment (it goes with its neighbours); the others keep theirs.
    func testAnUntimedWordIsLeftOut() {
        let text = "one two three"
        let segments = DictationWordTimes.segments(text: text, pieces: [
            self.piece(text, "one", 0.1, 0.3),
            self.piece(text, "two", 0.0, 0.0),
            self.piece(text, "three", 0.8, 1.1)
        ])
        XCTAssertEqual(segments.map(\.range), [NSRange(location: 0, length: 3), NSRange(location: 8, length: 5)])
    }

    /// `SFSpeechRecognizer`'s partial results may carry no times (all zero): none rather than every word at 0, which a
    /// trim would cut whole.
    func testAllZeroTimesGiveNone() {
        let text = "one two"
        XCTAssertEqual(DictationWordTimes.segments(text: text, pieces: [
            self.piece(text, "one", 0.0, 0.0),
            self.piece(text, "two", 0.0, 0.0)
        ]), [])
        XCTAssertEqual(DictationWordTimes.segments(text: text, pieces: []), [])
    }

    /// Times that go back along the text are no times.
    func testTimesGoingBackGiveNone() {
        let text = "one two"
        XCTAssertEqual(DictationWordTimes.segments(text: text, pieces: [
            self.piece(text, "one", 1.0, 1.2),
            self.piece(text, "two", 0.2, 0.4)
        ]), [])
    }

    /// A piece outside the text (a stale range) is ignored; ranges count UTF-16.
    func testRangesAreUTF16AndStalePiecesAreIgnored() {
        let text = "👋 hi"
        let segments = DictationWordTimes.segments(text: text, pieces: [
            DictationWordTimes.Piece(range: NSRange(location: 0, length: 2), start: 0.1, end: 0.2),
            DictationWordTimes.Piece(range: NSRange(location: 3, length: 2), start: 0.3, end: 0.5),
            DictationWordTimes.Piece(range: NSRange(location: 40, length: 2), start: 2.0, end: 2.5)
        ])
        XCTAssertEqual(segments, [
            DictationTranscript.Segment(range: NSRange(location: 0, length: 2), start: 0.1, end: 0.2),
            DictationTranscript.Segment(range: NSRange(location: 3, length: 2), start: 0.3, end: 0.5)
        ])
    }
}

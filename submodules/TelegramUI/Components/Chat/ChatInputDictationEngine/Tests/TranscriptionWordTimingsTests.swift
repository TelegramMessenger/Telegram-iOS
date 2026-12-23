import Foundation
import XCTest
import ChatInputDictationEngine

/// Which word is being said at a playback time, and where each word is in the shown text.
final class TranscriptionWordTimingsTests: XCTestCase {
    private let timings = TranscriptionWordTimings(words: [
        TinyASRWord(text: "a,", start: 0.0, end: 0.4),
        TinyASRWord(text: "b", start: 0.5, end: 0.9),
        TinyASRWord(text: "c", start: 1.0, end: 1.3)
    ])

    func testPositionFollowsTheWords() {
        XCTAssertTrue(self.timings.position(at: -0.1) == (nil, 0))
        XCTAssertTrue(self.timings.position(at: 0.2) == (0, 0))
        // Between words the last one stays.
        XCTAssertTrue(self.timings.position(at: 0.45) == (0, 0))
        XCTAssertTrue(self.timings.position(at: 0.6) == (1, 1))
        XCTAssertTrue(self.timings.position(at: 1.25) == (2, 2))
        // Past the last word's end (+ 0.3 s): everything spoken, nothing current.
        XCTAssertTrue(self.timings.position(at: 1.7) == (nil, 3))
    }

    func testRangesInTheShownText() {
        XCTAssertEqual(self.timings.ranges(in: "a, b c"), [NSRange(location: 0, length: 2), NSRange(location: 3, length: 1), NSRange(location: 5, length: 1)])
        // Not this text (a translation, say): no highlighting.
        XCTAssertNil(self.timings.ranges(in: "x y z"))
    }

    func testRangesCountUTF16() {
        let timings = TranscriptionWordTimings(words: [TinyASRWord(text: "Привет,", start: 0.0, end: 0.4), TinyASRWord(text: "😀мир", start: 0.5, end: 0.9)])
        XCTAssertEqual(timings.ranges(in: "Привет, 😀мир"), [NSRange(location: 0, length: 7), NSRange(location: 8, length: 5)])
    }

    /// Khmer: each syllable is a word of its own, written without a space; the highlight follows the syllables.
    func testJoinedSyllablesGetTheirOwnRanges() {
        let timings = TranscriptionWordTimings(words: [TinyASRWord(text: "ក", start: 0.0, end: 0.1), TinyASRWord(text: "ខ", start: 0.1, end: 0.2, joinsPrevious: true)])
        XCTAssertEqual(timings.ranges(in: "កខ"), [NSRange(location: 0, length: 1), NSRange(location: 1, length: 1)])
    }

    func testCodableRoundTrip() throws {
        let data = try JSONEncoder().encode(self.timings)
        XCTAssertEqual(try JSONDecoder().decode(TranscriptionWordTimings.self, from: data), self.timings)
        XCTAssertEqual(self.timings.startMilliseconds, [0, 500, 1000])
        XCTAssertEqual(self.timings.endMilliseconds, [400, 900, 1300])
    }
}

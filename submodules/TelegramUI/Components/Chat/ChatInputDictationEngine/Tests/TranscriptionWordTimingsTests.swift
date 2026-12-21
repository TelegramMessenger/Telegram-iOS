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

    // MARK: A server transcription's positions

    private func server(_ text: String, _ positions: [(Int, Int32)]) -> TranscriptionWordTimings? {
        return TranscriptionWordTimings(text: text, positions: positions.map { (offset: $0.0, milliseconds: $0.1) })
    }

    /// The server's reply to a 2 s message (2026-12-15, layer 239), its test line included: each word's start and end as
    /// two positions, the space before a word inside its span, no word over the pause between two spans.
    func testAServersReply() {
        let text = "[en-US => ru-RU+sgl:whisper]\nРаз, два, три."
        let timings = self.server(text, [(29, 880), (33, 920), (33, 1240), (38, 1320), (38, 1600), (43, 1720)])
        XCTAssertEqual(timings?.words, ["Раз,", "два,", "три."])
        XCTAssertEqual(timings?.startMilliseconds, [880, 1240, 1600])
        XCTAssertEqual(timings?.endMilliseconds, [920, 1320, 1720])
        XCTAssertEqual(timings?.ranges(in: text), [NSRange(location: 29, length: 4), NSRange(location: 34, length: 4), NSRange(location: 39, length: 4)])
    }

    func testAServersReplyOfTwoWords() {
        let text = "[en-US => ru-RU+sgl:whisper]\nРаз, два."
        let timings = self.server(text, [(29, 960), (33, 1000), (33, 1280), (38, 1360)])
        XCTAssertEqual(timings?.startMilliseconds, [960, 1280])
        XCTAssertEqual(timings?.endMilliseconds, [1000, 1360])
        XCTAssertEqual(timings?.ranges(in: text), [NSRange(location: 29, length: 4), NSRange(location: 34, length: 4)])
    }

    /// Two words with no pause between them may share one position: one's end and the other's start.
    func testWordsSharingAPosition() {
        let timings = self.server("Hello there", [(0, 100), (5, 400), (11, 900)])
        XCTAssertEqual(timings?.words, ["Hello", "there"])
        XCTAssertEqual(timings?.startMilliseconds, [100, 400])
        XCTAssertEqual(timings?.endMilliseconds, [400, 900])
        XCTAssertEqual(timings?.ranges(in: "Hello there"), [NSRange(location: 0, length: 5), NSRange(location: 6, length: 5)])
    }

    /// A word is where its position says, not at its first occurrence: "en" is also in the line before it.
    func testARepeatedWordIsFoundAtItsPosition() {
        let timings = self.server("[en]\nen en", [(5, 0), (7, 100), (7, 200), (10, 300)])
        XCTAssertEqual(timings?.ranges(in: "[en]\nen en"), [NSRange(location: 5, length: 2), NSRange(location: 8, length: 2)])
    }

    func testAServersPositionsAreOfItsTextOnly() {
        let timings = self.server("Hello there", [(0, 100), (5, 400), (5, 500), (11, 900)])
        XCTAssertNotNil(timings)
        XCTAssertNil(timings?.ranges(in: "Hi"))
        XCTAssertNil(timings?.ranges(in: "Yellow hair"))
    }

    /// Positions that don't fit the text mean nothing about it: no highlighting.
    func testPositionsOutsideTheTextGiveNothing() {
        XCTAssertNil(self.server("Hello", [(0, 100), (6, 400)]))
        XCTAssertNil(self.server("Hello", [(-1, 100), (5, 400)]))
        XCTAssertNil(self.server("Hello there", [(5, 100), (11, 400), (0, 500), (5, 600)]))
        XCTAssertNil(self.server("Hello", []))
        XCTAssertNil(self.server("Hello", [(0, 100)]))
        XCTAssertNil(self.server("Hello   ", [(5, 100), (8, 400)]))
    }

    /// The highlight looks words up by their start, so starts never go back (a word recognized over the last one's end).
    func testOverlappingWordsKeepTheirOrder() {
        let timings = self.server("a b c", [(0, 100), (1, 500), (1, 400), (3, 450), (3, 600), (5, 700)])
        XCTAssertEqual(timings?.startMilliseconds, [100, 500, 600])
        XCTAssertEqual(timings?.endMilliseconds, [500, 500, 700])
    }

    // MARK: Words inside a phrase

    /// A longer message's stretches are phrases: each word gets an entry of its own, its share of the phrase's time by
    /// its length (its letters and one more; a comma counts four, a full stop eight).
    func testAPhraseIsSplitIntoItsWords() {
        // 3 + 4 + 2 + 4 letters, one more each; "two," +4: weights 4, 9, 3, 5 of 21 over 2100 ms.
        let timings = self.server("One twos, me dies.", [(0, 1000), (18, 3100)])
        XCTAssertEqual(timings?.words, ["One", "twos,", "me", "dies."])
        XCTAssertEqual(timings?.startMilliseconds, [1000, 1400, 2300, 2600])
        XCTAssertEqual(timings?.endMilliseconds, [1400, 2300, 2600, 3100])
        XCTAssertEqual(timings?.ranges(in: "One twos, me dies."), [NSRange(location: 0, length: 3), NSRange(location: 4, length: 5), NSRange(location: 10, length: 2), NSRange(location: 13, length: 5)])
    }

    /// A phrase keeps its own start and end, and the next one's words start at its own.
    func testPhrasesKeepTheirTimes() {
        let timings = self.server("ab cd. ef gh.", [(0, 100), (6, 700), (6, 2000), (13, 2600)])
        XCTAssertEqual(timings?.words, ["ab", "cd.", "ef", "gh."])
        XCTAssertEqual(timings?.startMilliseconds, [100, 400, 2000, 2300])
        XCTAssertEqual(timings?.endMilliseconds, [400, 700, 2300, 2600])
    }

    /// A word keeps what is written with it: its apostrophe, its hyphen, quotes and a question mark around it. A dash
    /// between two words goes with the first.
    func testPunctuationStaysWithItsWord() {
        XCTAssertEqual(self.server("It's a well-known \"fact\" — \u{00BF}no?", [(0, 0), (31, 1000)])?.words, ["It's", "a", "well-known", "\"fact\" \u{2014}", "\u{00BF}no?"])
        XCTAssertEqual(self.server("(Hi) \u{1F600} you", [(0, 0), (11, 1000)])?.words, ["(Hi) \u{1F600}", "you"])
    }

    /// Languages written without spaces split into words too, at their punctuation and between words.
    func testLanguagesWithoutSpacesAreSplit() {
        let chinese = "\u{4ECA}\u{5929}\u{5929}\u{6C14}\u{5F88}\u{597D}\u{FF0C}\u{6211}\u{4EEC}\u{51FA}\u{53BB}\u{3002}"
        let timings = self.server(chinese, [(0, 0), (12, 3000)])
        let words = timings?.words ?? []
        XCTAssertGreaterThan(words.count, 3)
        XCTAssertEqual(words.joined(), chinese)
        XCTAssertTrue(words.contains(where: { $0.hasSuffix("\u{FF0C}") }))
        XCTAssertFalse(words.contains(where: { $0.hasPrefix("\u{FF0C}") || $0.hasPrefix("\u{3002}") }))
        XCTAssertEqual(timings?.ranges(in: chinese)?.count, words.count)
    }

    /// Nothing that reads as a word: one entry, as it is.
    func testAStretchWithoutLettersIsOneEntry() {
        XCTAssertEqual(self.server("\u{1F600} ...", [(0, 0), (6, 1000)])?.words, ["\u{1F600} ..."])
    }

    /// What an earlier build stored for an on-device transcription still reads, and is still found by its words.
    func testTimingsStoredBeforePositionsStillRead() throws {
        let stored = Data("{\"words\":[\"a,\",\"b\",\"c\"],\"startMilliseconds\":[0,500,1000],\"endMilliseconds\":[400,900,1300]}".utf8)
        let timings = try JSONDecoder().decode(TranscriptionWordTimings.self, from: stored)
        XCTAssertEqual(timings, self.timings)
        XCTAssertEqual(timings.ranges(in: "a, b c"), self.timings.ranges(in: "a, b c"))
    }
}

import XCTest
@testable import StoryCaptionsModel

private func assertMonotonic(_ result: [CaptionWord], file: StaticString = #filePath, line: UInt = #line) {
    for (index, word) in result.enumerated() {
        XCTAssertGreaterThanOrEqual(word.end, word.start, "\(word)", file: file, line: line)
        if index > 0 {
            XCTAssertGreaterThanOrEqual(word.start, result[index - 1].start, "\(word)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(word.start, result[index - 1].end - 1e-9, "\(word)", file: file, line: line)
        }
    }
}

final class CaptionsRetimingTests: XCTestCase {
    private let source = words([("zero", 0.0, 0.4), ("one", 0.5, 0.9), ("two", 1.0, 1.4), ("three", 1.5, 2.0), ("four", 2.2, 2.6)])

    func testUnchangedTextIsIdentical() {
        XCTAssertEqual(captionsReplacingWords(self.source, in: 1 ..< 4, with: "one two three"), self.source)
        XCTAssertEqual(captionsReplacingWords(self.source, in: 1 ..< 4, with: "  one\ntwo   three \n"), self.source)
    }

    func testOneWordReplacedKeepsTimes() {
        let result = captionsReplacingWords(self.source, in: 1 ..< 4, with: "one too three")
        XCTAssertEqual(result, words([("zero", 0.0, 0.4), ("one", 0.5, 0.9), ("too", 1.0, 1.4), ("three", 1.5, 2.0), ("four", 2.2, 2.6)]))
    }

    func testTwoWordsBecomeThreeProportionally() {
        // "two three" (1.0 ... 2.0) becomes "ab abc abcde": 2 + 3 + 5 = 10 characters over 1 s.
        let result = captionsReplacingWords(self.source, in: 1 ..< 4, with: "one ab abc abcde")
        XCTAssertEqual(result.map { $0.text }, ["zero", "one", "ab", "abc", "abcde", "four"])
        XCTAssertEqual(result[1], self.source[1])
        XCTAssertEqual(result[2].start, 1.0, accuracy: 1e-9)
        XCTAssertEqual(result[2].end, 1.2, accuracy: 1e-9)
        XCTAssertEqual(result[3].start, 1.2, accuracy: 1e-9)
        XCTAssertEqual(result[3].end, 1.5, accuracy: 1e-9)
        XCTAssertEqual(result[4].start, 1.5, accuracy: 1e-9)
        XCTAssertEqual(result[4].end, 2.0, accuracy: 1e-9)
        XCTAssertEqual(result[5], self.source[4])
        assertMonotonic(result)
    }

    func testInsertionAtEndBorrowsFromPreviousWord() {
        // "three" (1.5 ... 2.0, 5 characters) shares its span with the inserted "fiver" (5 characters).
        let result = captionsReplacingWords(self.source, in: 1 ..< 4, with: "one two three fiver")
        XCTAssertEqual(result.map { $0.text }, ["zero", "one", "two", "three", "fiver", "four"])
        XCTAssertEqual(Array(result[0 ..< 3]), Array(self.source[0 ..< 3]))
        XCTAssertEqual(result[3].start, 1.5, accuracy: 1e-9)
        XCTAssertEqual(result[3].end, 1.75, accuracy: 1e-9)
        XCTAssertEqual(result[4].start, 1.75, accuracy: 1e-9)
        XCTAssertEqual(result[4].end, 2.0, accuracy: 1e-9)
        XCTAssertEqual(result[5], self.source[4])
        assertMonotonic(result)
    }

    func testInsertionAtStartBorrowsFromNextWord() {
        let result = captionsReplacingWords(self.source, in: 1 ..< 3, with: "uno one two")
        XCTAssertEqual(result.map { $0.text }, ["zero", "uno", "one", "two", "three", "four"])
        XCTAssertEqual(result[1].start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(result[1].end, 0.7, accuracy: 1e-9)
        XCTAssertEqual(result[2].start, 0.7, accuracy: 1e-9)
        XCTAssertEqual(result[2].end, 0.9, accuracy: 1e-9)
        XCTAssertEqual(result[3], self.source[2])
        assertMonotonic(result)
    }

    func testDeletingMiddleWordLeavesNeighboursUntouched() {
        let result = captionsReplacingWords(self.source, in: 1 ..< 4, with: "one three")
        XCTAssertEqual(result, [self.source[0], self.source[1], self.source[3], self.source[4]])
    }

    func testEmptyTextRemovesRange() {
        XCTAssertEqual(captionsReplacingWords(self.source, in: 1 ..< 4, with: ""), [self.source[0], self.source[4]])
        XCTAssertEqual(captionsReplacingWords(self.source, in: 0 ..< 5, with: " \n\t "), [])
    }

    func testPunctuationOnlyChangeKeepsTimes() {
        let result = captionsReplacingWords(self.source, in: 3 ..< 5, with: "three. four")
        XCTAssertEqual(result[3], CaptionWord(text: "three.", start: 1.5, end: 2.0))
        XCTAssertEqual(result[4], self.source[4])
    }

    func testRightToLeftAndEmojiTokens() {
        // Grapheme counts: "سلام" 4, "👨‍👩‍👧" 1, "دنیا" 4 — replacing "two three" (1.0 ... 2.0).
        let result = captionsReplacingWords(self.source, in: 2 ..< 4, with: "سلام 👨‍👩‍👧 دنیا")
        XCTAssertEqual(result.map { $0.text }, ["zero", "one", "سلام", "👨‍👩‍👧", "دنیا", "four"])
        XCTAssertEqual(result[2].end, 1.0 + 4.0 / 9.0, accuracy: 1e-9)
        XCTAssertEqual(result[3].end, 1.0 + 5.0 / 9.0, accuracy: 1e-9)
        XCTAssertEqual(result[4].end, 2.0, accuracy: 1e-9)
        assertMonotonic(result)
    }

    func testEverythingReplacedStaysInsideOriginalSpan() {
        let result = captionsReplacingWords(self.source, in: 1 ..< 4, with: "a completely different sentence here now")
        XCTAssertEqual(result.count, 8)
        XCTAssertEqual(result[1].start, 0.5, accuracy: 1e-9)
        XCTAssertEqual(result[6].end, 2.0, accuracy: 1e-9)
        for word in result[1 ... 6] {
            XCTAssertGreaterThanOrEqual(word.start, 0.5)
            XCTAssertLessThanOrEqual(word.end, 2.0 + 1e-9)
        }
        assertMonotonic(result)
    }

    func testMixedEditsAreMonotonic() {
        let result = captionsReplacingWords(self.source, in: 0 ..< 5, with: "new zero x one three y z four w")
        XCTAssertEqual(result.map { $0.text }, ["new", "zero", "x", "one", "three", "y", "z", "four", "w"])
        XCTAssertEqual(result[3], self.source[1])
        XCTAssertGreaterThanOrEqual(result.first!.start, 0.0)
        XCTAssertLessThanOrEqual(result.last!.end, 2.6 + 1e-9)
        assertMonotonic(result)
    }

    func testZeroLengthSpan() {
        let source = words([("a", 1.0, 1.0), ("b", 1.0, 1.0), ("c", 2.0, 2.5)])
        let result = captionsReplacingWords(source, in: 0 ..< 2, with: "x yy zzz")
        XCTAssertEqual(result, words([("x", 1.0, 1.0), ("yy", 1.0, 1.0), ("zzz", 1.0, 1.0), ("c", 2.0, 2.5)]))
    }

    func testEmptyAndOutOfRangeRanges() {
        XCTAssertEqual(captionsReplacingWords(self.source, in: 2 ..< 2, with: "new words"), self.source)
        XCTAssertEqual(captionsReplacingWords(self.source, in: 7 ..< 9, with: "new"), self.source)
        XCTAssertEqual(captionsReplacingWords([], in: 0 ..< 1, with: "new"), [])
        // A range past the end is clamped to the words that exist.
        let clamped = captionsReplacingWords(self.source, in: 3 ..< 10, with: "three")
        XCTAssertEqual(clamped, Array(self.source[0 ..< 4]))
    }

    func testSingleWordPhrase() {
        let source = words([("hello", 0.0, 1.0)])
        XCTAssertEqual(captionsReplacingWords(source, in: 0 ..< 1, with: "hello"), source)
        XCTAssertEqual(captionsReplacingWords(source, in: 0 ..< 1, with: "hi"), words([("hi", 0.0, 1.0)]))
        let split = captionsReplacingWords(source, in: 0 ..< 1, with: "abc d")
        XCTAssertEqual(split, words([("abc", 0.0, 0.75), ("d", 0.75, 1.0)]))
        XCTAssertEqual(captionsReplacingWords(source, in: 0 ..< 1, with: ""), [])
    }

    func testRepeatedWordsAlignInOrder() {
        let source = words([("la", 0.0, 0.5), ("la", 0.5, 1.0), ("land", 1.0, 1.5)])
        let result = captionsReplacingWords(source, in: 0 ..< 3, with: "la la la land")
        XCTAssertEqual(result.map { $0.text }, ["la", "la", "la", "land"])
        XCTAssertEqual(result.last, source.last)
        assertMonotonic(result)
    }
}

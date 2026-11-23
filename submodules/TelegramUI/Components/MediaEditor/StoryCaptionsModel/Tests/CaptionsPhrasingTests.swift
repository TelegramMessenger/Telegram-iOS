import XCTest
@testable import StoryCaptionsModel

private struct FakeMeasurer: CaptionsTextMeasurer {
    func width(of text: String, face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        return CGFloat(text.count) * fontSize * 0.5
    }

    func lineHeight(face: CaptionsFace, fontSize: CGFloat) -> CGFloat {
        return fontSize * 1.2
    }
}

private func words(_ items: [(String, Double, Double)]) -> [CaptionWord] {
    return items.map { CaptionWord(text: $0.0, start: $0.1, end: $0.2) }
}

final class CaptionsPhrasingTests: XCTestCase {
    func testPunctuationEndsPhrase() {
        let w = words([("Раз,", 0, 0.4), ("два.", 0.5, 0.9), ("Три", 1.0, 1.3)])
        let phrases = captionsPhrases(words: w, fits: { _ in true })
        XCTAssertEqual(phrases.map { $0.words }, [0..<2, 2..<3])
    }

    func testPauseEndsPhrase() {
        let short = words([("a", 0, 1), ("b", 1.6875, 2)])
        XCTAssertEqual(captionsPhrases(words: short, fits: { _ in true }).map { $0.words }, [0..<2])
        let long = words([("a", 0, 1), ("b", 1.7, 2)])
        XCTAssertEqual(captionsPhrases(words: long, fits: { _ in true }).map { $0.words }, [0..<1, 1..<2])
    }

    func testLineCapEndsPhrase() {
        let w = words((0 ..< 8).map { ("w\($0)", Double($0) * 0.5, Double($0) * 0.5 + 0.4) })
        let phrases = captionsPhrases(words: w, fits: { $0.count < 5 })
        XCTAssertEqual(phrases.map { $0.words }, [0..<4, 4..<8])
    }

    func testPhraseEndLinger() {
        let far = words([("a.", 1.0, 2.0), ("b", 9.0, 9.5)])
        let p1 = captionsPhrases(words: far, fits: { _ in true })
        XCTAssertEqual(p1[0].start, 1.0)
        XCTAssertEqual(p1[0].end, 3.5, accuracy: 1e-9)
        XCTAssertEqual(p1[1].end, 11.0, accuracy: 1e-9)

        let near = words([("a.", 1.0, 2.0), ("b", 2.4, 2.8)])
        let p2 = captionsPhrases(words: near, fits: { _ in true })
        XCTAssertEqual(p2[0].end, 2.4, accuracy: 1e-9)
    }

    func testEllipsisAndQuestionEnd() {
        let w = words([("что…", 0, 0.3), ("да?", 0.4, 0.7), ("нет!", 0.8, 1.1), ("ок", 1.2, 1.4)])
        let phrases = captionsPhrases(words: w, fits: { _ in true })
        XCTAssertEqual(phrases.map { $0.words }, [0..<1, 1..<2, 2..<3, 3..<4])
    }

    func testEmptyInput() {
        XCTAssertEqual(captionsPhrases(words: [], fits: { _ in true }), [])
    }

    func testSanitizeDropsEmptyAndClamps() {
        let w = words([(" ", 0, 0.2), ("a", 1, 0.5)])
        let result = captionsSanitizedWords(w)
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].text, "a")
        XCTAssertEqual(result[0].end, 1)
    }

    func testSanitizeSortsByStart() {
        let w = words([("b", 2, 3), ("a", 1, 1.5)])
        XCTAssertEqual(captionsSanitizedWords(w).map { $0.text }, ["a", "b"])
    }

    func testWrapGreedy() {
        let lines = captionsWrap(words: ["aaaa", "bbbb", "cc"], face: .system(bold: false), fontSize: 20, width: 100, measurer: FakeMeasurer())
        XCTAssertEqual(lines, [[0, 1], [2]])
    }

    func testWrapOversizedWordOwnLine() {
        let big = String(repeating: "x", count: 30)
        let lines = captionsWrap(words: ["a", big, "b"], face: .system(bold: false), fontSize: 20, width: 100, measurer: FakeMeasurer())
        XCTAssertEqual(lines, [[0], [1], [2]])
    }
}

import XCTest
import StoryCaptionsModel

final class CaptionsLinePhrasingTests: XCTestCase {
    /// Words 0.3 s long with no gap, each as wide as its letters times 10; a space is 10.
    private func phrases(_ text: String, maxWidth: CGFloat, gaps: [Int: Double] = [:]) -> [String] {
        let (words, widths) = self.words(text, gaps: gaps)
        return captionsLinePhrases(words: words, widths: widths, spaceWidth: 10.0, maxWidth: maxWidth).map { phrase in
            return words[phrase.words].map(\.text).joined(separator: " ")
        }
    }

    private func words(_ text: String, gaps: [Int: Double] = [:]) -> ([CaptionWord], [CGFloat]) {
        var time = 0.0
        var words: [CaptionWord] = []
        for (index, word) in text.split(separator: " ").enumerated() {
            time += gaps[index] ?? 0.0
            words.append(CaptionWord(text: String(word), start: time, end: time + 0.3))
            time += 0.3
        }
        return (words, words.map { CGFloat($0.text.count) * 10.0 })
    }

    func testSentencesAndPausesSplit() {
        XCTAssertEqual(self.phrases("one two three. four five six", maxWidth: 1000.0), ["one two three.", "four five six"])
        XCTAssertEqual(self.phrases("one two three four five six", maxWidth: 1000.0, gaps: [3: 0.8]), ["one two three", "four five six"])
        XCTAssertEqual(self.phrases("one two three four five six", maxWidth: 1000.0, gaps: [3: 0.6]), ["one two three four five six"])
        XCTAssertEqual(self.phrases("say \"one two three.\" four five six", maxWidth: 1000.0), ["say \"one two three.\"", "four five six"])
    }

    func testAShortPhraseJoinsItsNeighbour() {
        XCTAssertEqual(self.phrases("Yes. I think so too.", maxWidth: 1000.0), ["Yes. I think so too."])
        // Not across a pause, and not when it doesn't fit.
        XCTAssertEqual(self.phrases("Yes. I think so too.", maxWidth: 1000.0, gaps: [1: 1.0]), ["Yes.", "I think so too."])
        XCTAssertEqual(self.phrases("Yes. I think so too.", maxWidth: 170.0), ["Yes.", "I think so too."])
    }

    func testAWideSentenceIsCutIntoBalancedLines() {
        // 21 words of 3 letters: 830 wide; three lines of 7, not two full ones and a rest.
        let text = Array(repeating: "abc", count: 21).joined(separator: " ")
        let lines = self.phrases(text, maxWidth: 300.0)
        XCTAssertEqual(lines.map { $0.split(separator: " ").count }, [7, 7, 7])
    }

    func testAClauseIsPreferred() {
        XCTAssertEqual(
            self.phrases("You just drag and drop your image to upload, and boom, remote code execution,", maxWidth: 480.0),
            ["You just drag and drop your image to upload,", "and boom, remote code execution,"]
        )
    }

    func testEveryLineFitsAndNoWordIsLost() {
        let text = (0 ..< 200).map { String(repeating: "w", count: 1 + ($0 * 7) % 11) }.joined(separator: " ")
        let (words, widths) = self.words(text)
        let phrases = captionsLinePhrases(words: words, widths: widths, spaceWidth: 10.0, maxWidth: 260.0)
        XCTAssertEqual(phrases.flatMap { Array($0.words) }, Array(0 ..< words.count))
        for phrase in phrases {
            let width = widths[phrase.words].reduce(0.0, +) + 10.0 * CGFloat(phrase.words.count - 1)
            XCTAssertLessThanOrEqual(width, 260.0)
        }
    }

    func testAWordWiderThanTheLineIsALineOfItsOwn() {
        XCTAssertEqual(self.phrases("a " + String(repeating: "w", count: 40) + " b", maxWidth: 200.0), ["a", String(repeating: "w", count: 40), "b"])
    }

    func testAPhraseStaysALittleAndNeverOverlapsTheNext() {
        let (words, widths) = self.words("one two three. four five six", gaps: [3: 0.1])
        let phrases = captionsLinePhrases(words: words, widths: widths, spaceWidth: 10.0, maxWidth: 1000.0)
        XCTAssertEqual(phrases[0].end, phrases[1].start, accuracy: 1e-9)
        XCTAssertEqual(phrases[1].end, words[5].end + 0.3, accuracy: 1e-9)
    }

    func testLayoutKeepsOneLine() {
        let (words, _) = self.words("You just drag and drop your image to upload, and boom, remote code execution, you hack the target.")
        let style = CaptionsStyle(animation: .wordHighlight, alignment: .center, background: .regular, fontName: nil, fontSize: 17.0, color: CaptionsColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0))
        let layout = CaptionsLayout(words: words, style: style, width: 340.0, measurer: CoreTextCaptionsMeasurer(), phrasing: .line)
        XCTAssertGreaterThan(layout.phrases.count, 1)
        for phrase in layout.phrases {
            let state = layout.state(at: phrase.start + 0.2, trimRange: nil)
            XCTAssertEqual(Set(state.runs.map { $0.frame.minY }).count, 1)
            XCTAssertLessThanOrEqual(state.runs.map { $0.frame.maxX }.max() ?? 0.0, 340.5)
        }
    }
}

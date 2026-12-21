import Foundation
import XCTest
import ChatInputDictationEngine

/// The live text's revisions change only the words they change: the cases are tinyasr's own updates on the test
/// clips (2026-12-03, `docs/superpowers/specs/2026-12-03-dictation-live-revision-animation-research.md`).
final class DictationWordAlignmentTests: XCTestCase {
    /// Each new word as "text:change[:old index]", and the removed old words.
    private func describe(_ old: String, _ new: String) -> (words: [String], removed: [Int]) {
        let alignment = DictationWordAlignment(old: old as NSString, new: new as NSString)
        let words = alignment.words.map { word -> String in
            let text = (new as NSString).substring(with: word.range)
            switch word.change {
            case .kept:
                return "\(text):kept:\(word.old!)"
            case .restyled:
                return "\(text):restyled:\(word.old!)"
            case .replaced:
                return "\(text):replaced:\(word.old!)"
            case .inserted:
                return "\(text):inserted"
            }
        }
        return (words, alignment.removed)
    }

    func testGrowingTextKeepsEveryWord() {
        let result = self.describe("The weather in", "The weather in London")
        XCTAssertEqual(result.words, ["The:kept:0", "weather:kept:1", "in:kept:2", "London:inserted"])
        XCTAssertEqual(result.removed, [])
        XCTAssertEqual(self.describe("", "Hello there").words, ["Hello:inserted", "there:inserted"])
    }

    func testADroppedPeriodBeforeANewWordIsARestyle() {
        let result = self.describe("in London is.", "in London is cold.")
        XCTAssertEqual(result.words, ["in:kept:0", "London:kept:1", "is:restyled:2", "cold.:inserted"])
    }

    func testChangedMarksAreARestyle() {
        XCTAssertEqual(self.describe("Hello!", "Hello, how are you?").words, ["Hello,:restyled:0", "how:inserted", "are:inserted", "you?:inserted"])
        XCTAssertEqual(self.describe("on my way.", "on my way...").words, ["on:kept:0", "my:kept:1", "way...:restyled:2"])
    }

    func testALastWordReplacedOrGrown() {
        XCTAssertEqual(self.describe("cold and ring.", "cold and rainy to").words, ["cold:kept:0", "and:kept:1", "rainy:replaced:2", "to:inserted"])
        XCTAssertEqual(self.describe("hope that every", "hope that everything").words, ["hope:kept:0", "that:kept:1", "everything:replaced:2"])
        XCTAssertEqual(self.describe("поэтому я остаюсь.", "поэтому я останусь.").words, ["поэтому:kept:0", "я:kept:1", "останусь.:replaced:2"])
    }

    /// A comma four words back: that word alone changes; the words after it stay (uk.wav).
    func testACommaFurtherBackChangesThatWordAlone() {
        let added = self.describe("Сьогодні в Києві холодно і йде дощ.", "Сьогодні в Києві холодно, і йде дощ.")
        XCTAssertEqual(added.words, ["Сьогодні:kept:0", "в:kept:1", "Києві:kept:2", "холодно,:restyled:3", "і:kept:4", "йде:kept:5", "дощ.:kept:6"])
        XCTAssertEqual(added.removed, [])
        let removed = self.describe("Сьогодні в Києві холодно, і йде дощ.", "Сьогодні в Києві холодно і йде дощ, тому я")
        XCTAssertEqual(removed.words, ["Сьогодні:kept:0", "в:kept:1", "Києві:kept:2", "холодно:restyled:3", "і:kept:4", "йде:kept:5", "дощ,:restyled:6", "тому:inserted", "я:inserted"])
    }

    /// A word dropped and put back mid-text: it alone goes and comes (ru-long.wav).
    func testAWordDroppedAndPutBack() {
        let dropped = self.describe("к бабушке и будем стоять.", "к бабушке будем собирать.")
        XCTAssertEqual(dropped.words, ["к:kept:0", "бабушке:kept:1", "будем:kept:3", "собирать.:replaced:4"])
        XCTAssertEqual(dropped.removed, [2])
        let putBack = self.describe("к бабушке будем собирать.", "к бабушке и будем собирать ябло.")
        XCTAssertEqual(putBack.words, ["к:kept:0", "бабушке:kept:1", "и:inserted", "будем:kept:2", "собирать:restyled:3", "ябло.:inserted"])
        XCTAssertEqual(putBack.removed, [])
    }

    func testAnUnevenReplacementPairsInOrder() {
        let result = self.describe("vou ficar aí caro.", "vou ficar em casa e")
        XCTAssertEqual(result.words, ["vou:kept:0", "ficar:kept:1", "em:replaced:2", "casa:replaced:3", "e:inserted"])
        let shorter = self.describe("e está frio e ele", "e está frio em Lisboa.")
        XCTAssertEqual(shorter.words, ["e:kept:0", "está:kept:1", "frio:kept:2", "em:replaced:3", "Lisboa.:replaced:4"])
    }

    func testRemovedWordsAtTheEnd() {
        let result = self.describe("one two three", "one")
        XCTAssertEqual(result.words, ["one:kept:0"])
        XCTAssertEqual(result.removed, [1, 2])
    }

    func testRangesAreUTF16AndSkipWhitespace() {
        let alignment = DictationWordAlignment(old: "a b" as NSString, new: "  😀 a\nb " as NSString)
        XCTAssertEqual(alignment.words.map { $0.range }, [NSRange(location: 2, length: 2), NSRange(location: 5, length: 1), NSRange(location: 7, length: 1)])
        XCTAssertEqual(alignment.words.map { $0.change }, [.inserted, .kept, .kept])
    }
}

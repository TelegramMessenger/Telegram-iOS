import XCTest
import ContactsPeerItem

/// The forward picker's search highlights the part of a result's title that the query matched. The local peer search
/// matches each query word against the start of a name's words (`matchStringIndexTokens`), so the highlight is each
/// title word's matched prefix.
final class ContactsPeerItemTitleHighlightTests: XCTestCase {
    private func highlighted(_ title: String, _ query: String) -> [String] {
        let nsTitle = title as NSString
        return contactsPeerItemTitleHighlightRanges(title: title, query: query).map { nsTitle.substring(with: $0) }
    }

    func test_aQueryHighlightsTheMatchedPrefixOfAWord() {
        XCTAssertEqual(highlighted("Pavel Durov", "pav"), ["Pav"])
    }

    func test_aQueryMatchesAnyWordOfTheTitle() {
        XCTAssertEqual(highlighted("Telegram iOS Talk", "ios"), ["iOS"])
    }

    func test_everyQueryWordHighlightsItsOwnMatch() {
        XCTAssertEqual(highlighted("Pavel Durov", "dur pa"), ["Pa", "Dur"])
    }

    func test_theLongestMatchingQueryWordWins() {
        XCTAssertEqual(highlighted("Telegram", "tel telegr"), ["Telegr"])
    }

    func test_aQueryInsideAWordIsNotAMatch() {
        XCTAssertEqual(highlighted("Telegram", "gram"), [])
    }

    func test_caseAndDiacriticsAreIgnored() {
        XCTAssertEqual(highlighted("Éclair Café", "ECL cafe"), ["Écl", "Café"])
    }

    func test_cyrillicTitlesHighlight() {
        XCTAssertEqual(highlighted("РБК Крипто. Форум", "крип"), ["Крип"])
    }

    func test_anEmptyQueryHighlightsNothing() {
        XCTAssertEqual(highlighted("Telegram", ""), [])
        XCTAssertEqual(highlighted("Telegram", "  "), [])
    }

    func test_rangesAreInUTF16UnitsAfterEmoji() {
        XCTAssertEqual(highlighted("Peter😊 Isaac", "isa"), ["Isa"])
    }
}

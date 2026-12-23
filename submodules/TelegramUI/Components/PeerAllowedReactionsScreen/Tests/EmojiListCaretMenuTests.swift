import XCTest
@testable import PeerAllowedReactionsScreen

final class EmojiListCaretMenuTests: XCTestCase {
    // The first tap in the field, with no caret yet, places one where it lands.
    func testTapWithoutCaretPlacesCaret() {
        XCTAssertEqual(emojiListFieldTapAction(tappedCaretPosition: 3, shownCaretPosition: nil, closedCaretMenu: false), .placeCaret(3))
    }

    // A second tap at the caret opens the edit menu.
    func testTapAtCaretShowsMenu() {
        XCTAssertEqual(emojiListFieldTapAction(tappedCaretPosition: 3, shownCaretPosition: 3, closedCaretMenu: false), .showCaretMenu)
        XCTAssertEqual(emojiListFieldTapAction(tappedCaretPosition: 0, shownCaretPosition: 0, closedCaretMenu: false), .showCaretMenu)
    }

    // A tap elsewhere moves the caret.
    func testTapElsewhereMovesCaret() {
        XCTAssertEqual(emojiListFieldTapAction(tappedCaretPosition: 5, shownCaretPosition: 3, closedCaretMenu: false), .placeCaret(5))
    }

    // A tap at the caret that closed the open menu does not reopen it.
    func testTapClosingMenuDoesNotReopenIt() {
        XCTAssertEqual(emojiListFieldTapAction(tappedCaretPosition: 3, shownCaretPosition: 3, closedCaretMenu: true), .placeCaret(3))
    }

    // "Select" takes the reaction to the right of the caret.
    func testSelectTakesReactionRightOfCaret() {
        XCTAssertEqual(emojiListCaretMenuSelectRange(caretPosition: 0, itemCount: 4), NSRange(location: 0, length: 1))
        XCTAssertEqual(emojiListCaretMenuSelectRange(caretPosition: 2, itemCount: 4), NSRange(location: 2, length: 1))
    }

    // At the end of the field there is none to the right: "Select" takes the last one.
    func testSelectAtEndTakesLastReaction() {
        XCTAssertEqual(emojiListCaretMenuSelectRange(caretPosition: 4, itemCount: 4), NSRange(location: 3, length: 1))
    }

    func testSelectInEmptyFieldSelectsNothing() {
        XCTAssertNil(emojiListCaretMenuSelectRange(caretPosition: 0, itemCount: 0))
    }
}

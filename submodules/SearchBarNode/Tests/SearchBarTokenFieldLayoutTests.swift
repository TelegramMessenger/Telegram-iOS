import XCTest
import CoreGraphics
@testable import SearchBarNode

final class SearchBarTokenFieldLayoutTests: XCTestCase {
    // The field editor's left content inset is the tokens' width as `layoutTokens` measures it: 26 for one 24 pt avatar
    // token, as in a forum's search.
    private let insets: [CGFloat] = [26.0, 56.0, 130.0]

    private func firstTokenMinX(contentOffsetX: CGFloat, contentInsetLeft: CGFloat) -> CGFloat {
        return SearchBarTokenFieldLayout.tokenContainerX(contentOffsetX: contentOffsetX, contentInsetLeft: contentInsetLeft) + SearchBarTokenFieldLayout.firstTokenX
    }

    // Measured on the iOS 27 simulator: with one avatar token (inset 26) and an empty field, the field editor's
    // `scrollSelectionToVisible` leaves its content offset at -34, keeping the caret 8 pt clear of the inset.
    func testRestingOffsetIsTheFieldEditorsOwn() {
        XCTAssertEqual(SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: 26.0), -34.0)
    }

    func testFirstTokenStartsAtTheClippingEdgeAtRest() {
        for inset in self.insets {
            let offset = SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: inset)
            XCTAssertEqual(self.firstTokenMinX(contentOffsetX: offset, contentInsetLeft: inset), 0.0, "inset \(inset)")
        }
    }

    func testTokensDoNotMoveWhenEditingBegins() {
        for inset in self.insets {
            let offset = SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: inset)
            XCTAssertEqual(SearchBarTokenFieldLayout.notEditingTokenContainerX, SearchBarTokenFieldLayout.tokenContainerX(contentOffsetX: offset, contentInsetLeft: inset), "inset \(inset)")
        }
    }

    func testTextStartsAtTheSamePlaceWithoutAFieldEditor() {
        for inset in self.insets {
            let offset = SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: inset)
            XCTAssertEqual(SearchBarTokenFieldLayout.notEditingTextOffset(tokensWidth: inset), -offset, "inset \(inset)")
        }
    }

    // A long query scrolls the field (and its tokens) left; deleting it back to a few characters, which UIKit leaves
    // where it is since the caret is visible, must bring the field back to its rest with the first token whole.
    func testDeletingBackToShortTextRestoresTheFirstToken() {
        for inset in self.insets {
            let resting = SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: inset)
            var offset: CGFloat = 40.0
            var steps = 0
            while let next = SearchBarTokenFieldLayout.contentOffsetXAfterDeletion(contentOffsetX: offset, contentInsetLeft: inset), steps < 100 {
                XCTAssertLessThan(next, offset)
                offset = next
                steps += 1
            }
            XCTAssertEqual(offset, resting, "inset \(inset)")
            XCTAssertEqual(self.firstTokenMinX(contentOffsetX: offset, contentInsetLeft: inset), 0.0, "inset \(inset)")
        }
    }

    // A field without tokens keeps the zero offset it always had: deleting moves its text no further right.
    func testDeletingWithoutTokensReturnsToZero() {
        XCTAssertEqual(SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: 0.0), 0.0)
        XCTAssertNil(SearchBarTokenFieldLayout.contentOffsetXAfterDeletion(contentOffsetX: 0.0, contentInsetLeft: 0.0))
        var offset: CGFloat = 12.0
        while let next = SearchBarTokenFieldLayout.contentOffsetXAfterDeletion(contentOffsetX: offset, contentInsetLeft: 0.0) {
            offset = next
        }
        XCTAssertEqual(offset, 0.0)
    }

    func testDeletingAtRestLeavesTheOffset() {
        for inset in self.insets {
            let resting = SearchBarTokenFieldLayout.restingContentOffsetX(contentInsetLeft: inset)
            XCTAssertNil(SearchBarTokenFieldLayout.contentOffsetXAfterDeletion(contentOffsetX: resting, contentInsetLeft: inset), "inset \(inset)")
        }
    }
}

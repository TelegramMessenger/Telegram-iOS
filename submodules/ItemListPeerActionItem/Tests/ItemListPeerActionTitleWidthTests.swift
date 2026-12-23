import XCTest
import UIKit
import Display
@testable import ItemListPeerActionItem

final class ItemListPeerActionTitleWidthTests: XCTestCase {
    private let iconColumn: CGFloat = 65.0
    private let trailingPadding: CGFloat = 12.0

    private func titleWidth(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, editingOffset: CGFloat = 0.0) -> CGFloat {
        let params = ListViewItemLayoutParams(width: width, leftInset: leftInset, rightInset: rightInset, availableHeight: 1000.0)
        return itemListPeerActionTitleConstrainedWidth(params: params, leftInset: self.iconColumn + leftInset, editingOffset: editingOffset)
    }

    // #279: the profile's Groups tab lays its rows on a card inset 16pt on both sides (402pt iPhone 18 Pro). The title
    // ends 12pt before the card's right edge, as the group rows' titles below it do (`ItemListPeerItem`).
    func testTitleEndsBeforeTheCardsRightEdge() {
        XCTAssertEqual(self.titleWidth(width: 402.0, leftInset: 16.0, rightInset: 16.0), 402.0 - 16.0 - 65.0 - 16.0 - 12.0)
    }

    // Landscape: the safe areas widen both insets equally.
    func testSymmetricSafeAreaInsets() {
        XCTAssertEqual(self.titleWidth(width: 874.0, leftInset: 78.0, rightInset: 78.0), 874.0 - 78.0 - 65.0 - 78.0 - 12.0)
    }

    // iPhone Duo folded portrait: a plain list with the right strip (84pt) and no left inset.
    func testAsymmetricRightStrip() {
        XCTAssertEqual(self.titleWidth(width: 400.0, leftInset: 0.0, rightInset: 84.0), 400.0 - 65.0 - 84.0 - 12.0)
    }

    // A full-width plain list.
    func testNoInsets() {
        XCTAssertEqual(self.titleWidth(width: 390.0, leftInset: 0.0, rightInset: 0.0), 390.0 - 65.0 - 12.0)
    }

    func testEditingOffset() {
        XCTAssertEqual(self.titleWidth(width: 402.0, leftInset: 16.0, rightInset: 16.0, editingOffset: 38.0), 402.0 - 16.0 - 65.0 - 38.0 - 16.0 - 12.0)
    }
}

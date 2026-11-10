import XCTest
import UIKit
@testable import ItemListUI

// A row the list removes while its options are open (a full swipe on Read in a folder of unread chats, #221). ListView
// takes a removed row out of the hierarchy and puts it back at once to animate its removal (`.Remove`, then
// `InsertDisappearingPlaceholder`); the row used to close at once on leaving, so it snapped shut before collapsing.
// `revealHierarchyExited`/`revealHierarchyEntered` are what `didExitHierarchy`/`didEnterHierarchy` call (ASDisplayNode
// asserts on calling those directly, and a hostless test process has no window to put a node in).
final class ItemListRevealRemovalTests: XCTestCase {
    private final class RowNode: ItemListRevealOptionsItemNode {
        var closedCount = 0

        override func revealOptionsInteractivelyClosed() {
            self.closedCount += 1
        }
    }

    private let size = CGSize(width: 390.0, height: 76.0)

    private func openRow() -> RowNode {
        let node = RowNode(layerBacked: false, rotated: false, seeThrough: false)
        let _ = node.view
        node.revealHierarchyEntered()
        let read = ItemListRevealOption(key: 0, title: "Read", icon: .none, color: .gray, iconColor: .white, textColor: .white)
        let pin = ItemListRevealOption(key: 1, title: "Pin", icon: .none, color: .green, iconColor: .white, textColor: .white)
        node.setRevealOptions((left: [read, pin], right: []), enableAnimations: false)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        node.updateRevealOffsetInternal(offset: 120.0, transition: .immediate)
        node.advanceRevealAnimations(by: 0.0)
        XCTAssertTrue(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 120.0, accuracy: 0.5)
        return node
    }

    private func turnMainQueue() {
        let turned = self.expectation(description: "main queue turned")
        DispatchQueue.main.async {
            turned.fulfill()
        }
        self.wait(for: [turned], timeout: 1.0)
    }

    func testRowRemovedWhileOpenStaysOpenAndLeavesSideways() {
        let node = self.openRow()

        node.revealHierarchyExited()
        node.revealHierarchyEntered()
        self.turnMainQueue()

        XCTAssertTrue(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 120.0, accuracy: 0.5)
        // The host hears of the close as the row leaves: undoing the removal must not bring it back open.
        XCTAssertEqual(node.closedCount, 1)

        XCTAssertTrue(node.animateRevealOptionsOutForRemoval())
        for _ in 0 ..< 120 {
            node.advanceRevealAnimations(by: 1.0 / 60.0)
        }
        // It continues the swipe's direction until it is past the row's width.
        XCTAssertGreaterThan(node.revealOffset, self.size.width)
        XCTAssertEqual(node.closedCount, 1)
    }

    // ListView's own order: `insertNodeAtIndex` calls `animateRemoved` before it adds the node back.
    func testFillStartedWhileOutOfTheHierarchyIsNotCutShort() {
        let node = self.openRow()

        node.revealHierarchyExited()
        XCTAssertTrue(node.animateRevealOptionsOutForRemoval())
        node.revealHierarchyEntered()
        self.turnMainQueue()
        for _ in 0 ..< 120 {
            node.advanceRevealAnimations(by: 1.0 / 60.0)
        }
        XCTAssertGreaterThan(node.revealOffset, self.size.width)

        // A fill the deferred close finds still out of the hierarchy goes on too.
        let other = self.openRow()
        other.revealHierarchyExited()
        XCTAssertTrue(other.animateRevealOptionsOutForRemoval())
        self.turnMainQueue()
        for _ in 0 ..< 120 {
            other.advanceRevealAnimations(by: 1.0 / 60.0)
        }
        XCTAssertGreaterThan(other.revealOffset, self.size.width)
    }

    func testRowThatLeavesTheHierarchyForGoodCloses() {
        let node = self.openRow()

        node.revealHierarchyExited()
        self.turnMainQueue()

        XCTAssertFalse(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 0.0)
        XCTAssertEqual(node.closedCount, 1)
    }

    func testClosedRowIsRemovedAsBefore() {
        let node = RowNode(layerBacked: false, rotated: false, seeThrough: false)
        let _ = node.view
        let read = ItemListRevealOption(key: 0, title: "Read", icon: .none, color: .gray, iconColor: .white, textColor: .white)
        node.setRevealOptions((left: [read], right: []), enableAnimations: false)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)

        XCTAssertFalse(node.animateRevealOptionsOutForRemoval())
        XCTAssertEqual(node.revealOffset, 0.0)
    }
}

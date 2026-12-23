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
        var selectedKeys: [Int32] = []

        override func revealOptionsInteractivelyClosed() {
            self.closedCount += 1
        }

        override func revealOptionSelected(_ option: ItemListRevealOption, animated: Bool) {
            self.selectedKeys.append(option.key)
        }
    }

    private let size = CGSize(width: 390.0, height: 76.0)
    private let read = ItemListRevealOption(key: 0, title: "Read", icon: .none, color: .gray, iconColor: .white, textColor: .white)
    private let pin = ItemListRevealOption(key: 1, title: "Pin", icon: .none, color: .green, iconColor: .white, textColor: .white)

    // An open row whose left options are Read (the primary, the one a fill expands) and Pin, after `delivered` was
    // chosen; the row stays open after it, as Read's does in a chat list.
    private func openRow(delivered: ItemListRevealOption? = nil) -> RowNode {
        let node = RowNode(layerBacked: false, rotated: false, seeThrough: false)
        let _ = node.view
        node.revealHierarchyEntered()
        node.setRevealOptions((left: [self.read, self.pin], right: []), enableAnimations: false)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        node.updateRevealOffsetInternal(offset: 120.0, transition: .immediate)
        node.advanceRevealAnimations(by: 0.0)
        node.deliverRevealOption(delivered ?? self.read, animated: true)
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

    // Only the option the fill shows may sweep the row out: another one (Mute, with Archive or Delete as the primary)
    // would read as that action. Such a row stays open while the host fades it.
    func testRowRemovedAfterAnotherOptionDoesNotFill() {
        let node = self.openRow(delivered: self.pin)

        node.revealHierarchyExited()
        XCTAssertFalse(node.animateRevealOptionsOutForRemoval())
        node.revealHierarchyEntered()
        self.turnMainQueue()

        XCTAssertTrue(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 120.0, accuracy: 0.5)
    }

    // The read's completion can close the row before the list's removal arrives (the two come in either order): a row
    // closing after the option the fill shows still leaves sideways.
    func testRowClosingAfterItsFillOptionStillLeavesSideways() {
        let node = self.openRow()
        node.setRevealOptionsOpened(false, animated: true)
        node.advanceRevealAnimations(by: 1.0 / 60.0)
        XCTAssertGreaterThan(node.revealOffset, 1.0)

        node.revealHierarchyExited()
        XCTAssertTrue(node.animateRevealOptionsOutForRemoval())
        node.revealHierarchyEntered()
        self.turnMainQueue()
        for _ in 0 ..< 120 {
            node.advanceRevealAnimations(by: 1.0 / 60.0)
        }
        XCTAssertGreaterThan(node.revealOffset, self.size.width)
    }

    // A row being dragged when the list removes or moves it loses its gesture at once, as before: a release that would
    // commit an option does nothing.
    func testRowDraggedWhenRemovedLosesItsGesture() {
        let node = RowNode(layerBacked: false, rotated: false, seeThrough: false)
        let _ = node.view
        node.revealHierarchyEntered()
        node.setRevealOptions((left: [self.read, self.pin], right: []), enableAnimations: false)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        let location = CGPoint(x: 20.0, y: self.size.height / 2.0)
        node.handleRevealGesture(state: .began, direction: 1.0, translation: 0.0, velocity: 100.0, location: location)
        node.handleRevealGesture(state: .changed, direction: 1.0, translation: 80.0, velocity: 100.0, location: location)
        // Armed: a release now would deliver Read.
        node.handleRevealGesture(state: .changed, direction: 1.0, translation: 360.0, velocity: 3000.0, location: location)
        XCTAssertTrue(node.isRevealOptionsActive)

        node.revealHierarchyExited()
        XCTAssertFalse(node.isRevealOptionsActive)
        node.handleRevealGesture(state: .ended, direction: 1.0, translation: 360.0, velocity: 3000.0, location: location)
        node.revealHierarchyEntered()
        self.turnMainQueue()

        XCTAssertEqual(node.selectedKeys, [])
        XCTAssertFalse(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 0.0)
    }

    // A destructive option's handler closes its row itself (Delete, Ungroup): a row closing after one is not swept out in
    // its colour when the list removes it; it keeps closing while the host fades it.
    func testRowClosingAfterADestructiveOptionDoesNotFill() {
        let delete = ItemListRevealOption(key: 2, title: "Delete", icon: .none, color: .red, iconColor: .white, textColor: .white, isDestructive: true)
        let node = RowNode(layerBacked: false, rotated: false, seeThrough: false)
        let _ = node.view
        node.revealHierarchyEntered()
        node.setRevealOptions((left: [delete, self.pin], right: []), enableAnimations: false)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        node.updateRevealOffsetInternal(offset: 120.0, transition: .immediate)
        node.advanceRevealAnimations(by: 0.0)
        node.deliverRevealOption(delete, animated: true)
        node.setRevealOptionsOpened(false, animated: true)
        node.advanceRevealAnimations(by: 1.0 / 60.0)
        XCTAssertTrue(node.isRevealOptionsActive)
        XCTAssertGreaterThan(node.revealOffset, 1.0)

        node.revealHierarchyExited()
        XCTAssertFalse(node.animateRevealOptionsOutForRemoval())
    }

    // A row closing when the list removes it, after an option the fill does not show, keeps closing instead of snapping
    // shut.
    func testRowClosingWhenRemovedKeepsClosing() {
        let node = self.openRow(delivered: self.pin)
        node.setRevealOptionsOpened(false, animated: true)
        node.advanceRevealAnimations(by: 1.0 / 60.0)
        let closingOffset = node.revealOffset
        XCTAssertGreaterThan(closingOffset, 1.0)

        node.revealHierarchyExited()
        XCTAssertFalse(node.animateRevealOptionsOutForRemoval())
        node.revealHierarchyEntered()
        self.turnMainQueue()

        XCTAssertEqual(node.revealOffset, closingOffset, accuracy: 0.5)
        XCTAssertEqual(node.closedCount, 1)
        for _ in 0 ..< 120 {
            node.advanceRevealAnimations(by: 1.0 / 60.0)
        }
        XCTAssertEqual(node.revealOffset, 0.0, accuracy: 0.5)
    }

    func testClosingRowThatLeavesTheHierarchyForGoodClosesAndTellsTheHost() {
        let node = self.openRow()
        node.setRevealOptionsOpened(false, animated: true)
        node.advanceRevealAnimations(by: 1.0 / 60.0)

        node.revealHierarchyExited()
        self.turnMainQueue()

        XCTAssertFalse(node.isRevealOptionsActive)
        XCTAssertEqual(node.revealOffset, 0.0)
        XCTAssertEqual(node.closedCount, 1)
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

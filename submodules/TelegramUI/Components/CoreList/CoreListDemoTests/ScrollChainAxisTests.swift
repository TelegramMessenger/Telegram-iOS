import XCTest
import UIKit
@testable import CoreListDemo

/// The axis under a scroll chain (plan 4): a drag ceiling (the leader holds at the boundary while the proposal runs on
/// into the trailer), a drag that starts from a given proposal (the chain's combined offset when the trailer is
/// scrolled), and a re-anchor that keeps a held excess.
final class ScrollChainAxisTests: XCTestCase {
    private func axis(offset: CGFloat) -> ScrollAxis {
        ScrollAxis(offset: offset, min: 0, max: 551, range: 844, rate: 0.998, scale: 3)
    }

    func testACeilingHoldsAndTheProposalRunsOn() {
        var axis = self.axis(offset: 100)
        axis.dragCeiling = 300
        axis.beginDrag()
        axis.drag(translation: -250)
        XCTAssertEqual(axis.offset, 300)
        XCTAssertEqual(axis.proposedDragOffset ?? .nan, 350)
        axis.drag(translation: -100)
        XCTAssertEqual(axis.offset, 200, "below the ceiling the drag shows again")
    }

    func testADragFromAGivenStartBeyondTheCeiling() {
        var axis = self.axis(offset: 300)
        axis.dragCeiling = 300
        axis.beginDrag(from: 420)
        axis.drag(translation: 0)
        XCTAssertEqual(axis.offset, 300, "the content stays where it is")
        XCTAssertEqual(axis.proposedDragOffset ?? .nan, 420)
        axis.drag(translation: 200)
        XCTAssertEqual(axis.offset, 220)
        XCTAssertEqual(axis.proposedDragOffset ?? .nan, 220)
    }

    func testAReanchorWhileHeldAtTheCeilingKeepsTheProposal() {
        var axis = self.axis(offset: 100)
        axis.dragCeiling = 300
        axis.beginDrag()
        axis.drag(translation: -250)
        axis.reanchorDragToCurrentOffset()
        XCTAssertEqual(axis.proposedDragOffset ?? .nan, 350, "the excess beyond the ceiling is kept")
        axis.drag(translation: -260)
        XCTAssertEqual(axis.proposedDragOffset ?? .nan, 360)
    }

    func testTheCeilingComesBeforeTheMapping() {
        var axis = self.axis(offset: 100)
        axis.dragCeiling = 300
        axis.dragMapping = ScrollDragMapping(map: { $0 * 0.5 }, inverse: { $0 * 2.0 })
        axis.beginDrag()
        axis.drag(translation: -200)
        XCTAssertEqual(axis.offset, 300, "proposed 400: held at the ceiling, not mapped")
        axis.drag(translation: 100)
        XCTAssertEqual(axis.offset, 50, "proposed 100: mapped")
    }

    func testTheCoreKeepsTheCeilingAcrossADragAndStartsFromAGivenProposal() {
        let host = UIView(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
        let core = PhysicsScrollCore(contentHost: host)
        core.setEdges(min: 0, max: 551)
        core.setOffset(551)
        core.dragCeiling = 551
        core.beginDrag(from: 700)
        core.drag(translation: 50, velocity: 0)
        XCTAssertEqual(core.offset, 551)
        XCTAssertEqual(core.proposedDragOffset ?? .nan, 650)
        core.drag(translation: 200, velocity: 0)
        XCTAssertEqual(core.offset, 500)
    }
}

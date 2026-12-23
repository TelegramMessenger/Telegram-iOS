import XCTest
import UIKit
@testable import CoreList
@testable import SparseItemGrid

/// The fast scroller (`SparseItemGridScrollingArea`) drives the grid's engine through its target path, as MediaGrid's
/// hosts do: the grid is the target, a scrub writes the engine's offset, and a flight reads as a deceleration.
final class SparseItemGridFastScrollTests: XCTestCase {
    private func fling(_ grid: SparseItemGrid, velocity: CGFloat) {
        let step: CGFloat = velocity < 0.0 ? -40.0 : 40.0
        for (state, translation) in [(UIGestureRecognizer.State.began, 0.0), (.changed, step), (.ended, step)] {
            grid.scrollEngine.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
        }
    }

    func testTheScrollerDrivesTheEngine() {
        let (grid, binding, _) = makeGrid(count: 3000, testCase: self)
        guard let target = grid.scrollingArea.beginScrollingTarget?() else {
            return XCTFail("the scroller has a target")
        }
        XCTAssertTrue(target === grid)
        XCTAssertNil(grid.scrollingArea.beginScrolling?(), "no scroll view")
        XCTAssertEqual(target.scrollingTargetContentOffset, 0.0)
        XCTAssertGreaterThan(target.scrollingTargetMaxContentOffset, 5000.0)
        grid.scrollingArea.setContentOffset?(CGPoint(x: 0.0, y: 5000.0))
        XCTAssertEqual(grid.scrollEngine.offset, 5000.0)
        XCTAssertEqual(target.scrollingTargetContentOffset, 5000.0)
        guard let frame = grid.frameForItem(at: 0) else {
            return XCTFail("a layout")
        }
        // Item 0's frame in the viewport is minus the offset: the rows at 5000 are the ones at -frame.minY + 5000 ...
        XCTAssertEqual(frame.minY, -5000.0, accuracy: 0.5)
        guard let shown = grid.item(at: CGPoint(x: 10.0, y: 10.0)) else {
            return XCTFail("the rows there are laid out")
        }
        XCTAssertNotNil(shown.layer)
        let rowsThere = (0 ..< 3000).filter { index in
            guard let frame = grid.frameForItem(at: index) else {
                return false
            }
            return frame.maxY > 0.0 && frame.minY < 844.0
        }
        XCTAssertFalse(rowsThere.isEmpty)
        XCTAssertTrue(Set(rowsThere).isSubset(of: binding.boundIndices), "the rows there are bound")
        grid.scrollingArea.finishedScrolling?()
    }

    func testTheScrollerSeesAFlightAsDeceleration() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        XCTAssertEqual(grid.scrollingArea.isDecelerating?(), false)
        self.fling(grid, velocity: -3000.0)
        XCTAssertEqual(grid.scrollingArea.isDecelerating?(), true)
        grid.scrollEngine.haltMotionInPlace()
        XCTAssertEqual(grid.scrollingArea.isDecelerating?(), false)
    }

    /// A scrub's first write halts a flight, and halting it starts nothing: in a grid that snaps its top inset, the
    /// halt inside the inset must not play the snap's scroll under the scrubbing finger (the scrub's end snaps).
    func testBeginningToScrubStopsAFlight() {
        let (grid, _, _) = makeGrid(count: 3000, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0), snapTopInset: true, testCase: self)
        grid.scrollWithDelta(40.0)
        grid.scrollEngine.play(.scroll(target: 600.0))
        guard let begin = grid.flightBeginTime else {
            return XCTFail("a flight")
        }
        grid.scrollEngine.sampleTick(now: begin + 0.02)
        XCTAssertLessThan(grid.scrollEngine.offset, 100.0, "non-vacuity: inside the top inset")
        _ = grid.scrollingArea.beginScrollingTarget?()
        grid.scrollingArea.setContentOffset?(CGPoint(x: 0.0, y: grid.scrollEngine.offset))
        XCTAssertFalse(grid.scrollEngine.isMoving, "the scrub holds the content")
        grid.scrollingArea.finishedScrolling?()
        XCTAssertTrue(grid.scrollEngine.isMoving, "the scrub's end snaps the top inset")
        grid.scrollEngine.haltMotionInPlace()
    }

    /// A touch catching a flight inside a snapping top inset holds the content: no snap scroll under the finger.
    func testATouchCatchingAFlightStartsNoSnap() {
        let (grid, _, _) = makeGrid(count: 3000, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0), snapTopInset: true, testCase: self)
        grid.scrollWithDelta(40.0)
        grid.scrollEngine.play(.scroll(target: 600.0))
        guard let begin = grid.flightBeginTime else {
            return XCTFail("a flight")
        }
        grid.scrollEngine.sampleTick(now: begin + 0.02)
        XCTAssertLessThan(grid.scrollEngine.offset, 100.0, "non-vacuity: inside the top inset")
        grid.scrollEngine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(grid.scrollEngine.isMoving, "the finger holds the content")
    }
}

import XCTest
import UIKit
@testable import CoreList
@testable import SparseItemGrid

/// Scroll-to-top as the Media tab's (`MediaGridView.scrollToTop(animated:)`, the user's decision): a jump to at most two
/// screens from the top, then a 0.3 s cubic ease-out on the main thread, so every frame shows laid-out rows.
final class SparseItemGridScrollToTopTests: XCTestCase {
    private var now: CFTimeInterval = 1000.0

    private func makeTimedGrid(count: Int, insets: UIEdgeInsets = .zero, snapTopInset: Bool = false) -> (SparseItemGrid, TestBinding) {
        let (grid, binding, _) = makeGrid(count: count, insets: insets, snapTopInset: snapTopInset, testCase: self)
        grid.motionClock = { [unowned self] in
            return self.now
        }
        return (grid, binding)
    }

    func testScrollToTopFromDeepJumpsToTwoScreensThenEases() {
        let (grid, _) = self.makeTimedGrid(count: 3000)
        grid.scrollWithDelta(20000.0)
        XCTAssertTrue(grid.scrollToTop())
        XCTAssertEqual(grid.scrollingOffset, 2.0 * 844.0, accuracy: 0.5, "the jump")
        self.now += 0.15
        grid._testStepScrollToTop()
        XCTAssertEqual(grid.scrollingOffset, 2.0 * 844.0 * pow(1.0 - 0.5, 3.0), accuracy: 0.5, "the cubic ease-out halfway")
        self.now += 0.2
        grid._testStepScrollToTop()
        XCTAssertEqual(grid.scrollingOffset, 0.0)
        XCTAssertFalse(grid.isScrollingToTop)
    }

    func testScrollToTopNearTheTopEasesFromWhereItIs() {
        let (grid, _) = self.makeTimedGrid(count: 3000)
        grid.scrollWithDelta(300.0)
        XCTAssertTrue(grid.scrollToTop())
        XCTAssertEqual(grid.scrollingOffset, 300.0, accuracy: 0.5, "no jump")
        self.now += 0.15
        grid._testStepScrollToTop()
        XCTAssertEqual(grid.scrollingOffset, 300.0 * 0.125, accuracy: 0.5)
    }

    func testScrollToTopAtTheTopDoesNothing() {
        let (grid, _) = self.makeTimedGrid(count: 3000)
        XCTAssertFalse(grid.scrollToTop())
        XCTAssertFalse(grid.isScrollingToTop)
    }

    func testADragStopsScrollToTop() {
        let (grid, _) = self.makeTimedGrid(count: 3000)
        grid.scrollWithDelta(300.0)
        _ = grid.scrollToTop()
        self.now += 0.1
        grid._testStepScrollToTop()
        let offset = grid.scrollingOffset
        grid.scrollEngine.applyPanUpdate(state: .began, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        XCTAssertFalse(grid.isScrollingToTop)
        self.now += 0.1
        grid._testStepScrollToTop()
        XCTAssertEqual(grid.scrollingOffset, offset, accuracy: 0.5, "it stays where the finger caught it")
        grid.scrollEngine.applyPanUpdate(state: .cancelled, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
    }

    /// The covering inset's top snap (a release resting inside a snapping grid's top inset) is UIKit's 0.3 s animated
    /// scroll, played as a programmatic motion on the engine.
    func testTheCoveringSnapToTheTopIsAnEngineScroll() {
        let (grid, _) = self.makeTimedGrid(count: 3000, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0), snapTopInset: true)
        grid.scrollWithDelta(70.0)
        grid.scrollEngine.applyPanUpdate(state: .began, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        grid.scrollEngine.applyPanUpdate(state: .ended, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        XCTAssertTrue(grid.scrollEngine.isMoving)
        XCTAssertEqual(grid.flightTargetOffset ?? .nan, 100.0, accuracy: 0.5)
        grid.scrollEngine.haltMotionInPlace()
    }
}

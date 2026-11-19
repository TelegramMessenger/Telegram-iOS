import XCTest
import UIKit
import TelegramPresentationData
@testable import CoreList
@testable import SparseItemGrid

/// SparseItemGrid on CoreList's scroll engine (project 2 of Profile v2): the engine's content host carries the grid's
/// layers, the engine's callbacks drive the grid's passes, a release plays as a render-server flight, and the grid binds
/// ahead of it.
final class SparseItemGridEngineTests: XCTestCase {
    private func drag(_ grid: SparseItemGrid, _ state: UIGestureRecognizer.State, _ translation: CGFloat, velocity: CGFloat = 0.0) {
        grid.scrollEngine.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
    }

    private func fling(_ grid: SparseItemGrid, velocity: CGFloat) {
        let step: CGFloat = velocity < 0.0 ? -40.0 : 40.0
        self.drag(grid, .began, 0.0, velocity: velocity)
        self.drag(grid, .changed, step, velocity: velocity)
        self.drag(grid, .ended, step, velocity: velocity)
    }

    /// The indices whose frames intersect the content rect `minY ..< maxY`.
    private func indices(_ grid: SparseItemGrid, count: Int, minY: CGFloat, maxY: CGFloat) -> Set<Int> {
        var result = Set<Int>()
        let offset = grid.scrollingOffset
        for index in 0 ..< count {
            guard let frame = grid.frameForItem(at: index) else {
                continue
            }
            let contentFrame = frame.offsetBy(dx: 0.0, dy: offset)
            if contentFrame.maxY > minY && contentFrame.minY < maxY {
                result.insert(index)
            }
        }
        return result
    }

    func testATapAtRestTapsTheItem() {
        let (grid, binding, _) = makeGrid(count: 300, testCase: self)
        grid._testTap(at: CGPoint(x: 60.0, y: 300.0))
        XCTAssertEqual(binding.taps.count, 1)
    }

    /// A tap that lands on a fling stops it and taps nothing (`PhysicsScrollEngine.lastTouchCaughtMovingContent`): the
    /// grid's tap recognizer sits on the grid's view, above the engine's content host, so the host's hit test cannot keep
    /// the touch from it.
    func testATapThatCaughtAFlingTapsNothing() {
        let (grid, binding, _) = makeGrid(count: 3000, testCase: self)
        self.fling(grid, velocity: -3000.0)
        XCTAssertTrue(grid.scrollEngine.isDecelerating, "precondition: the grid flies")
        grid.scrollEngine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(grid.scrollEngine.lastTouchCaughtMovingContent, "precondition: the touch caught the flight")
        grid._testTap(at: CGPoint(x: 60.0, y: 300.0))
        XCTAssertEqual(binding.taps, [])
    }

    /// The lock (the profile's page below the pin) turns the grid's pan off, so no later touch is a catch: a tap then taps
    /// the item. The catch before the lock used to answer for every tap until the grid's pan saw a new touch.
    func testATapAfterTheLockTapsTheItem() {
        let (grid, binding, items) = makeGrid(count: 3000, testCase: self)
        self.fling(grid, velocity: -3000.0)
        grid.scrollEngine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(grid.scrollEngine.lastTouchCaughtMovingContent, "precondition: the touch caught the flight")
        grid.update(size: CGSize(width: 390.0, height: 844.0), insets: .zero, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: true, fixedItemHeight: nil, fixedItemAspect: nil, items: items, theme: defaultPresentationTheme, synchronous: .full)
        XCTAssertFalse(grid.scrollEngine.isScrollEnabled, "precondition: the lock turned the grid's scrolling off")
        grid._testTap(at: CGPoint(x: 60.0, y: 300.0))
        XCTAssertEqual(binding.taps.count, 1)
    }

    func testItemsLiveInTheEnginesContentHost() {
        let (grid, _, _) = makeGrid(count: 300, testCase: self)
        guard let layer = grid.item(at: 0)?.layer else {
            return XCTFail("item 0 bound")
        }
        XCTAssertTrue(layer.superlayer === grid.scrollEngine.contentHost.layer)
    }

    func testADragScrollsAndBindsFromTheEngineOffset() {
        let (grid, binding, _) = makeGrid(count: 300, testCase: self)
        self.drag(grid, .began, 0.0)
        self.drag(grid, .changed, -400.0)
        XCTAssertEqual(grid.scrollingOffset, 400.0, accuracy: 0.5)
        XCTAssertTrue(self.indices(grid, count: 300, minY: 400.0, maxY: 400.0 + 844.0).isSubset(of: binding.boundIndices))
        XCTAssertGreaterThan(binding.didScrollCount, 0)
        self.drag(grid, .ended, -400.0)
    }

    func testAFlingPlaysAsAFlight() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        self.fling(grid, velocity: -3000.0)
        XCTAssertTrue(grid.scrollEngine.isMoving)
        XCTAssertNotNil(grid.flightTargetOffset)
        grid.scrollEngine.haltMotionInPlace()
    }

    func testAFlightBindsAScreenAheadAndItsDestination() {
        let (grid, binding, _) = makeGrid(count: 3000, testCase: self)
        self.fling(grid, velocity: -3000.0)
        guard let target = grid.flightTargetOffset else {
            return XCTFail("a flight")
        }
        let offset = grid.scrollingOffset
        XCTAssertTrue(self.indices(grid, count: 3000, minY: offset - 844.0, maxY: offset + 2.0 * 844.0).isSubset(of: binding.boundIndices), "a screen above and below")
        XCTAssertTrue(self.indices(grid, count: 3000, minY: target, maxY: target + 844.0).isSubset(of: binding.boundIndices), "the destination")
        grid.scrollEngine.haltMotionInPlace()
    }

    func testAHoleEnteringTheViewportDuringAFlightLoads() {
        let (grid, binding, _) = makeGrid(count: 3000, holes: Set(30 ..< 300), testCase: self)
        XCTAssertTrue(binding.loadedHoles.isEmpty, "non-vacuity: no hole in view at rest")
        self.fling(grid, velocity: -3000.0)
        XCTAssertTrue(binding.loadedHoles.isEmpty, "the binding window ahead of a flight loads no hole")
        guard let begin = grid.flightBeginTime else {
            return XCTFail("a flight")
        }
        grid.scrollEngine.sampleTick(now: begin + 0.4)
        XCTAssertTrue(grid.scrollEngine.isMoving, "still flying")
        XCTAssertFalse(binding.loadedHoles.isEmpty, "the hole in view loads mid-flight")
        grid.scrollEngine.haltMotionInPlace()
    }

    /// A flight that ends with the covering inset (the host's tab bar offset) partway snaps it, as
    /// `scrollViewDidEndDecelerating` did. A release fast enough to fly travels farther than the inset, so the flight here
    /// is a programmatic scroll, sampled mid-way.
    func testTheCoveringInsetSnapsWhenAFlightEnds() {
        let (grid, binding, _) = makeGrid(count: 3000, insets: UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0), snapTopInset: true, testCase: self)
        grid.scrollWithDelta(400.0)
        grid.scrollWithDelta(-100.0)
        XCTAssertEqual(grid.coveringInsetOffset, 0.0, accuracy: 0.5, "set up: at 300 with the covering inset at 0")
        binding.coveringUpdates.removeAll()
        grid.scrollEngine.play(.scroll(target: 360.0))
        guard let begin = grid.flightBeginTime else {
            return XCTFail("a flight")
        }
        grid.scrollEngine.sampleTick(now: begin + 0.12)
        XCTAssertGreaterThan(grid.coveringInsetOffset, 0.5, "non-vacuity: the covering inset partway")
        XCTAssertFalse(binding.coveringUpdates.contains { $0.isAnimated }, "no snap while it flies")
        grid.scrollEngine.sampleTick(now: begin + 10.0)
        XCTAssertFalse(grid.scrollEngine.isMoving)
        XCTAssertTrue(binding.coveringUpdates.contains { $0.isAnimated }, "the covering inset snaps at the flight's end")
    }

    func testTheLockKeepsAnUnchainedGridAtItsTop() {
        let (grid, binding, items) = makeGrid(count: 300, testCase: self)
        grid.scrollWithDelta(300.0)
        grid.update(size: CGSize(width: 390.0, height: 844.0), insets: .zero, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: true, fixedItemHeight: nil, fixedItemAspect: nil, items: items, theme: defaultTestTheme, synchronous: .full)
        XCTAssertEqual(grid.scrollingOffset, 0.0)
        XCTAssertFalse(grid.scrollEngine.panGestureRecognizer.isEnabled)
        grid.update(size: CGSize(width: 390.0, height: 844.0), insets: .zero, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: false, fixedItemHeight: nil, fixedItemAspect: nil, items: makeItems(count: 300, binding: binding), theme: defaultTestTheme, synchronous: .full)
        XCTAssertTrue(grid.scrollEngine.panGestureRecognizer.isEnabled)
    }

    func testAHostsScrollDisableSurvivesALayoutPass() {
        let (grid, binding, _) = makeGrid(count: 300, testCase: self)
        grid.isScrollEnabled = false
        grid.update(size: CGSize(width: 390.0, height: 844.0), insets: .zero, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: false, fixedItemHeight: nil, fixedItemAspect: nil, items: makeItems(count: 300, binding: binding), theme: defaultTestTheme, synchronous: .full)
        XCTAssertFalse(grid.scrollEngine.isScrollEnabled)
        grid.isScrollEnabled = true
        XCTAssertTrue(grid.scrollEngine.isScrollEnabled)
    }

    /// The engine halts on every write of `isScrollEnabled = false`: a layout pass re-applying an unchanged wish must not
    /// write it, or it halts whatever moves (and a halted flight's snap, played and halted by the next pass, recursed).
    /// A flight that ends inside the snapping top inset while the grid cannot scroll snaps nothing.
    func testALayoutPassWithScrollingOffLeavesAMotionAlone() {
        let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0)
        let (grid, binding, _) = makeGrid(count: 3000, insets: insets, snapTopInset: true, testCase: self)
        grid.isScrollEnabled = false
        grid.scrollEngine.play(.scroll(target: 60.0))
        XCTAssertTrue(grid.scrollEngine.isMoving, "non-vacuity: a motion")
        grid.update(size: CGSize(width: 390.0, height: 844.0), insets: insets, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: false, fixedItemHeight: nil, fixedItemAspect: nil, items: makeItems(count: 3000, binding: binding, snapTopInset: true), theme: defaultTestTheme, synchronous: .full)
        XCTAssertTrue(grid.scrollEngine.isMoving, "the pass leaves it")
        guard let begin = grid.flightBeginTime else {
            return XCTFail("a flight")
        }
        grid.scrollEngine.sampleTick(now: begin + 10.0)
        XCTAssertEqual(grid.scrollingOffset, 60.0, accuracy: 0.5, "non-vacuity: it ended inside the top inset")
        XCTAssertFalse(grid.scrollEngine.isMoving, "the snap starts nothing while the grid cannot scroll")
    }

    /// A halt from outside the grid (the chain's, a host's) is no motion's end: the snap does not play from inside the
    /// engine's halt, whose teardown would leave it half made. (The halt reads the live offset from the real clock, so
    /// the flight starts where the halt should find it: inside the snapping top inset.)
    func testAHaltFromOutsideIsNoMotionsEnd() {
        let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0)
        let (grid, _, _) = makeGrid(count: 3000, insets: insets, snapTopInset: true, testCase: self)
        grid.scrollWithDelta(40.0)
        grid.scrollEngine.play(.scroll(target: 300.0))
        XCTAssertNotNil(grid.flightBeginTime, "non-vacuity: a flight")
        grid.scrollEngine.haltMotionInPlace()
        XCTAssertEqual(grid.scrollingOffset, 40.0, accuracy: 2.0, "non-vacuity: halted inside the top inset")
        XCTAssertFalse(grid.scrollEngine.isMoving, "no snap")
        XCTAssertNil(grid.scrollEngine.contentHost.layer.animation(forKey: PhysicsScrollEngine.flightKey), "no motion left half made")
    }

    func testContentThatFitsDoesNotDrag() {
        let (short, _, _) = makeGrid(count: 6, testCase: self)
        XCTAssertEqual(short.scrollEngine.panShouldBegin?(short.scrollEngine.panGestureRecognizer), false)
        let (long, _, _) = makeGrid(count: 300, testCase: self)
        XCTAssertEqual(long.scrollEngine.panShouldBegin?(long.scrollEngine.panGestureRecognizer) ?? true, true)
    }

    /// A viewport wholly past the items: a short list (the Voice tab, three rows) dragged past its end, as the page's
    /// scroll chain drives a trailer whose content fits (2026-11-16, flicking the tab). The visible range is empty, and the
    /// scroller's date and the hole check pass over it; it trapped (`minIndex ... maxIndex`, lower above upper).
    func testAViewportPastTheItemsDoesNotTrap() {
        let (grid, _, _) = makeGrid(count: 3, fixedItemHeight: 60.0, testCase: self)
        let engine = grid.scrollEngine
        engine.applyPanUpdate(state: .began, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        engine.applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: -2000.0), velocity: .zero, forced: false, isIndirect: false)
        XCTAssertGreaterThan(engine.offset, 250.0, "non-vacuity: the viewport is below the last row")
        engine.applyPanUpdate(state: .cancelled, translation: CGPoint(x: 0.0, y: -2000.0), velocity: .zero, forced: false, isIndirect: false)
    }

    func testScrollToItemSetsTheOffsetWithoutMotion() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        guard let frame = grid.frameForItem(at: 600) else {
            return XCTFail("item 600 has a frame")
        }
        grid.scrollToItem(at: 600)
        XCTAssertEqual(grid.scrollingOffset, floor(frame.midY - 844.0 / 2.0), accuracy: 0.5)
        XCTAssertFalse(grid.scrollEngine.isMoving)
    }
}

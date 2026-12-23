import XCTest
import UIKit
@testable import CoreList
@testable import SparseItemGrid

/// The profile's Stories and list tabs under the scroll chain, as the Media tab (`MediaGridChainTests`): the page's pan
/// drives the grid; the pane container's lock (the page below the pin) is the chain's to keep; the grid's own gestures
/// turn its wish off and so end the page's drag.
final class SparseItemGridChainTests: XCTestCase {
    private let size = CGSize(width: 390.0, height: 844.0)

    private func makeChain(_ grid: SparseItemGrid) -> (leader: PhysicsScrollEngine, link: ScrollFlightLink) {
        let leader = PhysicsScrollEngine()
        leader.contentHost.bounds.size = self.size
        leader.setEdges(min: 0.0, max: 551.0)
        leader.setEdgeBehavior(min: .stop, max: .stop)
        let link = ScrollFlightLink(leader: leader, trailer: grid.scrollEngine)
        link.boundary = 551.0
        return (leader, link)
    }

    private func drag(_ leader: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, _ translation: CGFloat, velocity: CGFloat = 0.0) {
        leader.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
    }

    private func lock(_ grid: SparseItemGrid, _ items: SparseItemGrid.Items, _ locked: Bool) {
        grid.update(size: self.size, insets: .zero, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: locked, fixedItemHeight: nil, fixedItemAspect: nil, items: items, theme: defaultTestTheme, synchronous: .full)
    }

    /// A fling down from the grid's content: one chained flight that carries on into the page.
    private func flingDownIntoThePage(_ grid: SparseItemGrid, _ leader: PhysicsScrollEngine) {
        leader.decelerationMode = .keyframe
        leader.releaseDecision = { _ in .automatic }
        leader.setOffset(551.0)
        grid.scrollWithDelta(300.0)
        let down = CGPoint(x: 0.0, y: 3000.0)
        leader.applyPanUpdate(state: .began, translation: .zero, velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: 40.0), velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .ended, translation: CGPoint(x: 0.0, y: 40.0), velocity: down, forced: false, isIndirect: false)
    }

    func testAChainedGridScrollsUnderThePagesDrag() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -200.0)
        XCTAssertEqual(grid.scrollingOffset, 200.0, accuracy: 1.0)
        XCTAssertEqual(leader.offset, 551.0, accuracy: 1e-9)
        self.drag(leader, .ended, -200.0)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The pane container locks the grid whenever the page is below the pin, from the page's scroll callback, in the
    /// middle of the chained drag: one drag from the grid's content down past the pin, back into the grid and down again
    /// lives through every lock change, and each part goes to its engine.
    func testAChainedDragThroughThePinWhileThePageLocksTheGrid() {
        let (grid, _, items) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        leader.setOffset(551.0)
        grid.scrollWithDelta(40.0)
        var locked = false
        leader.onScroll = { [unowned self] offset in
            let isLocked = offset < 551.0 - CGFloat.ulpOfOne
            if isLocked != locked {
                locked = isLocked
                self.lock(grid, items, isLocked)
            }
        }
        self.drag(leader, .began, 0.0)
        var offsets: [CGFloat] = []
        for step in 1 ... 5 {
            self.drag(leader, .changed, CGFloat(step) * 20.0)
            offsets.append(leader.offset)
        }
        XCTAssertEqual(offsets, [551.0, 551.0, 531.0, 511.0, 491.0])
        XCTAssertEqual(grid.scrollingOffset, 0.0, accuracy: 1e-9)
        XCTAssertTrue(locked)
        self.drag(leader, .changed, -40.0)
        XCTAssertEqual(leader.offset, 551.0, accuracy: 1e-9, "back at the pin")
        XCTAssertFalse(locked)
        XCTAssertEqual(grid.scrollingOffset, 80.0, accuracy: 1.0, "the grid scrolls again")
        self.drag(leader, .changed, 70.0)
        XCTAssertEqual(leader.offset, 521.0, accuracy: 1e-9, "and the page once more")
        XCTAssertEqual(grid.scrollingOffset, 0.0, accuracy: 1e-9)
        XCTAssertNotNil(leader.proposedDragOffset, "one drag throughout")
        self.drag(leader, .cancelled, 70.0)
        XCTAssertTrue(grid.scrollEngine.isChainedTrailer)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The pane container locks the grid before the page links it: unchained the lock turns the grid's scrolling off,
    /// chained the lock is the chain's to keep, and unlinked it applies again.
    func testAGridLockedBeforeItsChainScrollsUnderThePagesDrag() {
        let (grid, _, items) = makeGrid(count: 3000, testCase: self)
        self.lock(grid, items, true)
        XCTAssertFalse(grid.scrollEngine.isScrollEnabled, "unchained, the lock turns the grid's scrolling off")
        let (leader, link) = self.makeChain(grid)
        XCTAssertTrue(grid.scrollEngine.isScrollEnabled, "chained, the lock is the chain's to keep")
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -200.0)
        XCTAssertEqual(grid.scrollingOffset, 200.0, accuracy: 1.0)
        self.drag(leader, .cancelled, -200.0)
        link.invalidate()
        XCTAssertFalse(grid.scrollEngine.isScrollEnabled, "unlinked, the lock applies again")
        leader.tearDown()
    }

    /// The lock lands while the chain's flight goes from the grid back into the page and the grid's offset still reads its
    /// last frame: it must leave the flight alone (zeroing the grid halted the pair, and the page stopped under the pin).
    func testTheLockLeavesTheChainsFlightBackIntoThePage() {
        let (grid, _, items) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        self.flingDownIntoThePage(grid, leader)
        XCTAssertTrue(leader.isMoving, "the fling carries on into the page")
        XCTAssertGreaterThan(grid.scrollEngine.offset, 1.0, "the grid's offset still reads its last frame")
        self.lock(grid, items, true)
        XCTAssertTrue(leader.isMoving, "the page's flight goes on")
        XCTAssertTrue(grid.scrollEngine.isMoving, "and the grid's part of it")
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The list tabs snap their top inset (`snapTopInset`): the lock's layout pass lands while the chain's flight brings
    /// the grid back through that inset, and must not start the snap's scroll, which would halt the pair.
    func testTheLockLeavesTheChainsFlightInsideASnappingTopInset() {
        let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0)
        let (grid, binding, _) = makeGrid(count: 3000, insets: insets, snapTopInset: true, testCase: self)
        let items = makeItems(count: 3000, binding: binding, snapTopInset: true)
        let (leader, link) = self.makeChain(grid)
        leader.decelerationMode = .keyframe
        leader.releaseDecision = { _ in .automatic }
        leader.setOffset(551.0)
        grid.scrollWithDelta(60.0)
        let down = CGPoint(x: 0.0, y: 3000.0)
        leader.applyPanUpdate(state: .began, translation: .zero, velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: 10.0), velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .ended, translation: CGPoint(x: 0.0, y: 10.0), velocity: down, forced: false, isIndirect: false)
        XCTAssertTrue(leader.isMoving, "the fling carries on into the page")
        XCTAssertTrue(grid.scrollEngine.offset > 1.0 && grid.scrollEngine.offset < 100.0, "non-vacuity: the grid reads inside its top inset")
        grid.update(size: self.size, insets: insets, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: true, fixedItemHeight: nil, fixedItemAspect: nil, items: items, theme: defaultTestTheme, synchronous: .full)
        XCTAssertTrue(leader.isMoving, "the page's flight goes on")
        XCTAssertTrue(grid.scrollEngine.isMoving, "and the grid's part of it")
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// A layout pass in the middle of the chain's drag, with the grid inside its snapping top inset, starts no motion: the
    /// drag goes on driving the grid.
    func testALayoutPassMidChainDragStartsNoSnap() {
        let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0)
        let (grid, binding, _) = makeGrid(count: 3000, insets: insets, snapTopInset: true, testCase: self)
        let items = makeItems(count: 3000, binding: binding, snapTopInset: true)
        let (leader, link) = self.makeChain(grid)
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -60.0)
        XCTAssertEqual(grid.scrollingOffset, 60.0, accuracy: 1.0, "non-vacuity: inside the top inset")
        grid.update(size: self.size, insets: insets, useSideInsets: true, scrollIndicatorInsets: .zero, lockScrollingAtTop: false, fixedItemHeight: nil, fixedItemAspect: nil, items: items, theme: defaultTestTheme, synchronous: .full)
        XCTAssertFalse(grid.scrollEngine.isMoving, "no snap under the finger")
        self.drag(leader, .changed, -80.0)
        XCTAssertEqual(grid.scrollingOffset, 80.0, accuracy: 1.0, "the drag goes on")
        XCTAssertNotNil(leader.proposedDragOffset)
        self.drag(leader, .cancelled, -80.0)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// A chained release inside a snapping top inset is the chain's: the grid plays no snap of its own (the chain ends
    /// the grid's drag before it installs its flight, so a snap would be halted by that flight and, at its end, play
    /// again), at rest or flung.
    func testAChainedReleaseInsideASnappingTopInsetIsTheChains() {
        let insets = UIEdgeInsets(top: 100.0, left: 0.0, bottom: 0.0, right: 0.0)
        let (grid, _, _) = makeGrid(count: 3000, insets: insets, snapTopInset: true, testCase: self)
        let (leader, link) = self.makeChain(grid)
        leader.decelerationMode = .keyframe
        leader.releaseDecision = { _ in .automatic }
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -60.0)
        self.drag(leader, .ended, -60.0)
        XCTAssertFalse(grid.scrollEngine.isMoving, "at rest, no snap")
        XCTAssertEqual(grid.scrollingOffset, 60.0, accuracy: 1.0)

        let up = CGPoint(x: 0.0, y: -3000.0)
        leader.applyPanUpdate(state: .began, translation: .zero, velocity: up, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: -10.0), velocity: up, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .ended, translation: CGPoint(x: 0.0, y: -10.0), velocity: up, forced: false, isIndirect: false)
        guard let target = grid.flightTargetOffset, let begin = grid.flightBeginTime else {
            return XCTFail("the chain's flight")
        }
        XCTAssertGreaterThan(target, 300.0, "the chain's fling, not a snap")
        grid.scrollEngine.sampleTick(now: begin + 20.0)
        XCTAssertFalse(grid.scrollEngine.isMoving, "it comes to rest")
        XCTAssertEqual(grid.scrollingOffset, target, accuracy: 1.0, "where the chain's flight ends")
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// A grid left scrolled while the page went below the pin by itself is still returned to its top by the lock.
    func testTheLockZeroesAChainedGridAtRest() {
        let (grid, _, items) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        grid.scrollWithDelta(300.0)
        self.lock(grid, items, true)
        XCTAssertEqual(grid.scrollingOffset, 0.0, accuracy: 1e-9)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// Reordering is the grid's own gesture: lifting an item turns the grid's wish off, which ends the page's drag; the
    /// lifted item stays above the others.
    func testReorderingAChainedGridEndsThePagesDrag() {
        let (grid, _, items) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -100.0)
        XCTAssertEqual(grid.scrollingOffset, 100.0, accuracy: 1.0)
        grid.setReordering(isReordering: true)
        XCTAssertNotNil(leader.proposedDragOffset, "non-vacuity: reorder mode alone keeps the drag")
        guard let lifted = grid._testBeginReordering(index: 12) else {
            return XCTFail("an item to lift")
        }
        XCTAssertNil(leader.proposedDragOffset, "the page's drag ended")
        self.drag(leader, .changed, -300.0)
        XCTAssertEqual(grid.scrollingOffset, 100.0, accuracy: 1.0, "the rest of that gesture is the reorder's")
        self.lock(grid, items, false)
        XCTAssertTrue(grid.scrollEngine.contentHost.layer.sublayers?.last === lifted, "the lifted item stays on top")
        grid._testEndReordering()
        XCTAssertTrue(grid.scrollEngine.isScrollEnabled, "the wish comes back")
        self.drag(leader, .cancelled, -300.0)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The selection pan turns the grid's wish off (`updateIsScrollEnabled(false)`): the page's drag ends at rest, not
    /// with the release velocity a cancel of the page's pan would give it.
    func testASelectionPanOnAChainedGridEndsThePagesDragAtRest() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        leader.decelerationMode = .keyframe
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0, velocity: -2000.0)
        self.drag(leader, .changed, -100.0, velocity: -2000.0)
        grid.isScrollEnabled = false
        XCTAssertNil(leader.proposedDragOffset, "the page's drag ended")
        self.drag(leader, .ended, -140.0, velocity: -3000.0)
        XCTAssertFalse(leader.isMoving, "at rest")
        XCTAssertFalse(grid.scrollEngine.isMoving, "at rest")
        XCTAssertEqual(grid.scrollingOffset, 100.0, accuracy: 1.0)
        grid.isScrollEnabled = true
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The grid leaves its window in the middle of the chain's flight (a pushed screen, a removed pane): the flight stops
    /// on both engines, and the link can still be invalidated.
    func testAGridLeavingItsWindowMidFlightStops() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        let (leader, link) = self.makeChain(grid)
        self.flingDownIntoThePage(grid, leader)
        XCTAssertTrue(leader.isMoving && grid.scrollEngine.isMoving, "non-vacuity: the chain's flight")
        grid.view.removeFromSuperview()
        XCTAssertFalse(grid.scrollEngine.isMoving, "the grid stops")
        XCTAssertFalse(leader.isMoving, "and the page's part of the flight with it")
        link.invalidate()
        XCTAssertTrue(grid.scrollEngine.panGestureRecognizer.isEnabled, "unlinked, the grid's pan is its wish again")
        leader.tearDown()
    }
}

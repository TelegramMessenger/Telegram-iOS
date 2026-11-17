import XCTest
import UIKit.UIGestureRecognizerSubclass
@testable import CoreList
@testable import MediaGrid

/// The profile's Media tab under the scroll chain (plan 4): the page's pan drives the grid; the pane container's lock
/// (`isScrollingLockedAtTop`, the page below the pin) is the chain's to keep, not a turn of the grid's scrolling; the
/// grid's own pinch recognizes alongside the chain's pan and ends its drag.
final class MediaGridChainTests: XCTestCase {
    private func makeView() -> MediaGridView {
        let view = MediaGridView(dataSource: TestDataSource(count: 1000), cellFactory: {
            return MediaGridCellLayer()
        })
        view.motionClock = { 0.0 }
        view.scaleOverride = 3.0
        view._testAllowsWindowlessScrollAnimation = true
        view.frame = CGRect(x: 0.0, y: 0.0, width: 393.0, height: 852.0)
        view.layoutIfNeeded()
        return view
    }

    private func makeChain(_ view: MediaGridView) -> (leader: PhysicsScrollEngine, link: ScrollFlightLink) {
        let leader = PhysicsScrollEngine()
        leader.contentHost.bounds.size = CGSize(width: 393.0, height: 852.0)
        leader.setEdges(min: 0.0, max: 551.0)
        leader.setEdgeBehavior(min: .stop, max: .stop)
        let link = ScrollFlightLink(leader: leader, trailer: view.scrollEngine)
        link.boundary = 551.0
        return (leader, link)
    }

    private func drag(_ leader: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, _ translation: CGFloat) {
        leader.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: .zero, forced: false, isIndirect: false)
    }

    func testAChainedGridScrollsUnderThePagesDrag() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -200.0)
        XCTAssertEqual(view.contentOffset, 200.0, accuracy: 1.0)
        XCTAssertEqual(leader.offset, 551.0, accuracy: 1e-9)
        self.drag(leader, .ended, -200.0)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    func testTheLockLeavesAChainedGridsScrolling() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        view.isScrollingLockedAtTop = true
        XCTAssertTrue(view.scrollEngine.isScrollEnabled, "the chain keeps the grid at its top below the pin")
        view.isScrollingLockedAtTop = false
        XCTAssertTrue(view.scrollEngine.isScrollEnabled)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The pane container locks the grid (the page below the pin) before the page links it: the lock turned the grid's
    /// scrolling off then, and the chain, once made, must still move it (on a device the page stopped dead at the pin).
    func testAGridLockedBeforeItsChainScrollsUnderThePagesDrag() {
        let view = self.makeView()
        view.isScrollingLockedAtTop = true
        XCTAssertFalse(view.scrollEngine.isScrollEnabled, "unchained, the lock turns the grid's scrolling off")
        let (leader, link) = self.makeChain(view)
        XCTAssertTrue(view.scrollEngine.isScrollEnabled, "chained, the lock is the chain's to keep")
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -200.0)
        XCTAssertEqual(view.contentOffset, 200.0, accuracy: 1.0)
        self.drag(leader, .cancelled, -200.0)
        link.invalidate()
        XCTAssertFalse(view.scrollEngine.isScrollEnabled, "unlinked, the lock applies again")
        leader.tearDown()
    }

    /// A fling down from the grid's content carries on into the page as one chained flight. The pane container locks the
    /// grid as the page goes below the pin, while the grid's offset still reads its last frame (its own tick lags the
    /// page's): the lock must leave the chain's flight alone. Zeroing the offset halted the pair, and on a device the page
    /// stopped dead 12 pt under the pin instead of settling on the hidden stop.
    func testTheLockLeavesTheChainsFlightBackIntoThePage() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        leader.decelerationMode = .keyframe
        leader.releaseDecision = { _ in .automatic }
        leader.setOffset(551.0)
        view.setContentOffset(300.0)
        let down = CGPoint(x: 0.0, y: 3000.0)
        leader.applyPanUpdate(state: .began, translation: .zero, velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .changed, translation: CGPoint(x: 0.0, y: 40.0), velocity: down, forced: false, isIndirect: false)
        leader.applyPanUpdate(state: .ended, translation: CGPoint(x: 0.0, y: 40.0), velocity: down, forced: false, isIndirect: false)
        XCTAssertTrue(leader.isMoving, "the fling carries on into the page")
        XCTAssertGreaterThan(view.scrollEngine.offset, 1.0, "the grid's offset still reads its last frame")
        view.isScrollingLockedAtTop = true
        XCTAssertTrue(leader.isMoving, "the page's flight goes on")
        XCTAssertTrue(view.scrollEngine.isMoving, "and the grid's part of it")
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// A grid left scrolled while the page went below the pin by itself (a programmatic scroll, not the chain's motion)
    /// is still returned to its top by the lock.
    func testTheLockZeroesAChainedGridAtRest() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        view.setContentOffset(300.0)
        view.isScrollingLockedAtTop = true
        XCTAssertEqual(view.contentOffset, 0.0, accuracy: 1e-9)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The profile's Media tab with the real lock: the pane container locks the grid whenever the page is below the pin,
    /// from the page's scroll callback, in the middle of the chained drag. One drag from the grid's content down past the
    /// pin, back into the grid and down again: the drag lives through every lock change, and each part goes to its
    /// engine. (Plan 2's hand-over died at its first move on a device from this lock.)
    func testAChainedDragThroughThePinWhileThePageLocksTheGrid() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        leader.setOffset(551.0)
        view.setContentOffset(40.0)
        leader.onScroll = { offset in
            view.isScrollingLockedAtTop = offset < 551.0 - CGFloat.ulpOfOne
        }
        self.drag(leader, .began, 0.0)
        var offsets: [CGFloat] = []
        for step in 1 ... 5 {
            self.drag(leader, .changed, CGFloat(step) * 20.0)
            offsets.append(leader.offset)
        }
        XCTAssertEqual(offsets, [551.0, 551.0, 531.0, 511.0, 491.0])
        XCTAssertEqual(view.contentOffset, 0.0, accuracy: 1e-9)
        XCTAssertTrue(view.isScrollingLockedAtTop)
        self.drag(leader, .changed, -40.0)
        XCTAssertEqual(leader.offset, 551.0, accuracy: 1e-9, "back at the pin")
        XCTAssertFalse(view.isScrollingLockedAtTop)
        XCTAssertEqual(view.contentOffset, 80.0, accuracy: 1.0, "the grid scrolls again")
        self.drag(leader, .changed, 70.0)
        XCTAssertEqual(leader.offset, 521.0, accuracy: 1e-9, "and the page once more")
        XCTAssertEqual(view.contentOffset, 0.0, accuracy: 1e-9)
        XCTAssertNotNil(leader.proposedDragOffset, "one drag throughout")
        self.drag(leader, .cancelled, 70.0)
        XCTAssertTrue(view.scrollEngine.isChainedTrailer)
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    func testAPinchOnAChainedGridEndsThePagesDrag() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        leader.setOffset(551.0)
        self.drag(leader, .began, 0.0)
        self.drag(leader, .changed, -100.0)
        XCTAssertEqual(view.contentOffset, 100.0, accuracy: 1.0)
        view._testPinch(.began, center: CGPoint(x: 200.0, y: 300.0))
        XCTAssertNil(leader.proposedDragOffset, "the page's drag ended")
        self.drag(leader, .changed, -300.0)
        XCTAssertEqual(view.contentOffset, 100.0, accuracy: 1.0, "the rest of that gesture is the pinch's")
        view._testPinch(.cancelled, center: CGPoint(x: 200.0, y: 300.0))
        withExtendedLifetime(link) {}
        leader.tearDown()
    }

    /// The user's call (2026-11-16): no pinch while the page drags the grid. The pinch never recognizes alongside the
    /// chain's pan: a pinch that begins first keeps the page still, and one cannot join a drag in progress.
    func testThePinchNeverRecognizesAlongsideTheChainsPan() {
        let view = self.makeView()
        let (leader, link) = self.makeChain(view)
        guard let pinch = view.gestureRecognizers?.first(where: { $0 is UIPinchGestureRecognizer }) else {
            return XCTFail("the grid's pinch")
        }
        let pan = leader.panGestureRecognizer
        XCTAssertEqual(pinch.delegate?.gestureRecognizer?(pinch, shouldRecognizeSimultaneouslyWith: pan), false)
        pan.state = .began
        XCTAssertEqual(pinch.delegate?.gestureRecognizer?(pinch, shouldRecognizeSimultaneouslyWith: pan), false, "a drag in progress keeps the pinch out")
        pan.state = .cancelled
        withExtendedLifetime(link) {}
        leader.tearDown()
    }
}

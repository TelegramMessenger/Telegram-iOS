import XCTest
import UIKit
@testable import CoreListDemo

/// The scroll chain (plan 4): one gesture over a leader (the profile page) and a trailer (a pinned grid tab). The
/// leader's pan drives one combined offset `X = leader + (trailer − trailerMin)`: the leader shows `min(X, boundary)`
/// (through its drag mapping), the trailer `trailerMin + max(0, X − boundary)`; the trailer's pan is the link's (off).
final class ScrollChainTests: XCTestCase {
    private func makeEngine(min: CGFloat, max: CGFloat, maxBehavior: ScrollEdgeBehavior = .bounce) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: min, max: max)
        engine.setEdgeBehavior(min: .bounce, max: maxBehavior)
        return engine
    }

    private func makeChain(trailerMax: CGFloat = 2000) -> (leader: PhysicsScrollEngine, trailer: PhysicsScrollEngine, link: ScrollFlightLink) {
        let leader = makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let trailer = makeEngine(min: 0, max: trailerMax)
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        return (leader, trailer, link)
    }

    private func drag(_ engine: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat = 0) {
        engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity),
                              forced: false, isIndirect: false)
    }

    func testOneDragCollapsesTheLeaderThenScrollsTheTrailer() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(400)
        var trailerDrags = 0
        var trailerScrolls: [CGFloat] = []
        trailer.onWillBeginDragging = { trailerDrags += 1 }
        trailer.onScroll = { trailerScrolls.append($0) }
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -100)
        XCTAssertEqual(leader.offset, 500, accuracy: 1e-9)
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        XCTAssertEqual(trailerDrags, 0, "the trailer has not moved yet")
        drag(leader, .changed, translation: -300)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9, "the leader holds at the boundary")
        XCTAssertEqual(trailer.offset, 149, accuracy: 1e-9, "and the same drag scrolls the trailer")
        XCTAssertEqual(trailerDrags, 1)
        XCTAssertEqual(trailerScrolls.last ?? .nan, 149, accuracy: 1e-9)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testOneDragReturnsTheTrailerToItsTopThenMovesTheLeader() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(100)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 60)
        XCTAssertEqual(trailer.offset, 40, accuracy: 1e-9)
        XCTAssertEqual(leader.offset, 551, accuracy: 1e-9)
        drag(leader, .changed, translation: 160)
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        XCTAssertEqual(leader.offset, 491, accuracy: 1e-9)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testTheLeadersMappingAppliesInsideAChainedDrag() {
        let (leader, trailer, link) = makeChain()
        leader.dragMapping = ScrollDragMapping(map: { $0 < 0 ? $0 * 0.5 : $0 }, inverse: { $0 < 0 ? $0 * 2.0 : $0 })
        leader.setOffset(0)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 100)
        XCTAssertEqual(leader.offset, -50, accuracy: 1e-9, "the pull")
        XCTAssertEqual(trailer.offset, 0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testTheTrailerRubberBandsPastItsEnd() {
        let (leader, trailer, link) = makeChain(trailerMax: 100)
        leader.setOffset(551)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -300)
        XCTAssertGreaterThan(trailer.offset, 100)
        XCTAssertLessThan(trailer.offset, 300)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testATrailerHostTurningScrollingOffEndsTheDragAtRest() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(400)
        var states: [ScrollReleaseState] = []
        leader.releaseDecision = { states.append($0); return .automatic }
        var leaderEnds = 0
        var trailerEnds = 0
        leader.onDidEndDragging = { leaderEnds += 1 }
        trailer.onDidEndDragging = { trailerEnds += 1 }
        drag(leader, .began, translation: 0, velocity: -2000)
        drag(leader, .changed, translation: -300, velocity: -2000)
        XCTAssertEqual(trailer.offset, 149, accuracy: 1e-9)
        trailer.isScrollEnabled = false
        XCTAssertNil(leader.proposedDragOffset, "the drag ended")
        XCTAssertEqual(leaderEnds, 1)
        XCTAssertEqual(trailerEnds, 1)
        XCTAssertEqual(states.count, 1)
        XCTAssertEqual(states.first?.velocity ?? .nan, 0, "at rest")
        XCTAssertFalse(trailer.isMoving)
        drag(leader, .changed, translation: -400, velocity: -2000)
        XCTAssertEqual(trailer.offset, 149, accuracy: 1e-9, "the rest of that gesture is ignored")
        drag(leader, .ended, translation: -400, velocity: -2000)
        XCTAssertEqual(states.count, 1)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testUnlinkingMidDragEndsBothDrags() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        var trailerEnds = 0
        trailer.onDidEndDragging = { trailerEnds += 1 }
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -100)
        XCTAssertEqual(trailer.offset, 100, accuracy: 1e-9)
        link.invalidate()
        XCTAssertEqual(trailerEnds, 1)
        XCTAssertNil(leader.proposedDragOffset)
        XCTAssertTrue(trailer.panGestureRecognizer.isEnabled, "the trailer's pan is its own again")
        leader.tearDown(); trailer.tearDown()
    }

    func testTheTrailersPanIsTheLinksWhileChained() {
        let (leader, trailer, link) = makeChain()
        XCTAssertFalse(trailer.panGestureRecognizer.isEnabled)
        XCTAssertTrue(trailer.isScrollEnabled, "its host's wish")
        XCTAssertTrue(trailer.drivingPanGestureRecognizer === leader.panGestureRecognizer)
        XCTAssertTrue(leader.drivingPanGestureRecognizer === leader.panGestureRecognizer)
        trailer.isScrollEnabled = false
        XCTAssertFalse(trailer.isScrollEnabled)
        link.invalidate()
        XCTAssertFalse(trailer.panGestureRecognizer.isEnabled, "the host's wish holds once unchained")
        trailer.isScrollEnabled = true
        XCTAssertTrue(trailer.panGestureRecognizer.isEnabled)
        XCTAssertTrue(trailer.drivingPanGestureRecognizer === trailer.panGestureRecognizer)
        leader.tearDown(); trailer.tearDown()
    }

    func testATouchOnTheLeaderStopsATrailerGlidingOnItsOwn() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.play(.deceleration(velocity: 2000))
        XCTAssertTrue(trailer.isMoving)
        leader.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(trailer.isMoving)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    // MARK: The release: one motion over both (Task 3)

    private final class Recorder {
        var flights: [ScrollFlight] = []
        init(_ engine: PhysicsScrollEngine) {
            engine.onFlightChanged = { [unowned self] in if let f = $0 { self.flights.append(f) } }
        }
    }

    /// Never both away from the boundary: the leader below it only while the trailer rests at its top.
    private func assertMapped(_ leader: ScrollFlight, _ trailer: ScrollFlight, boundary: CGFloat, trailerMin: CGFloat, file: StaticString = #filePath, line: UInt = #line) {
        let times = (leader.timeline.vertices.map { leader.timeline.beginTime + $0.t } + trailer.timeline.vertices.map { trailer.timeline.beginTime + $0.t }).sorted()
        for t in times {
            let l = leader.timeline.state(at: t)[0]
            let r = trailer.timeline.state(at: t)[0]
            XCTAssertFalse(l < boundary - 0.01 && r > trailerMin + 0.01, "at \(t): leader \(l), trailer \(r)", file: file, line: line)
        }
    }

    func testAFlingUpFromTheLeadersRangeCarriesIntoTheTrailer() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(300)
        let leaderFlights = Recorder(leader)
        let trailerFlights = Recorder(trailer)
        var states: [ScrollReleaseState] = []
        leader.releaseDecision = { states.append($0); return .automatic }
        drag(leader, .began, translation: 0, velocity: -3000)
        drag(leader, .changed, translation: -40, velocity: -3000)
        drag(leader, .ended, translation: -40, velocity: -3000)
        XCTAssertEqual(states.first?.offset ?? .nan, 340, accuracy: 1e-9)
        XCTAssertGreaterThan(states.first?.projectedRest ?? 0, 551, "the combined rest is past the boundary")
        guard let lf = leaderFlights.flights.last, let tf = trailerFlights.flights.last else {
            return XCTFail("both fly")
        }
        XCTAssertEqual(lf.timeline.finalState[0], 551, accuracy: 1e-6, "the leader stops at the boundary")
        XCTAssertGreaterThan(tf.timeline.finalState[0], 1, "the trailer carries on")
        XCTAssertEqual(lf.timeline.beginTime, tf.timeline.beginTime, accuracy: 1e-9, "one clock")
        assertMapped(lf, tf, boundary: 551, trailerMin: 0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAFlingDownFromTheTrailersRangeCarriesIntoTheLeader() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        let leaderFlights = Recorder(leader)
        let trailerFlights = Recorder(trailer)
        var states: [ScrollReleaseState] = []
        leader.releaseDecision = { states.append($0); return .automatic }
        drag(leader, .began, translation: 0, velocity: 3000)
        drag(leader, .changed, translation: 40, velocity: 3000)
        drag(leader, .ended, translation: 40, velocity: 3000)
        XCTAssertEqual(states.first?.offset ?? .nan, 811, accuracy: 1e-9)
        XCTAssertLessThan(states.first?.velocity ?? 0, 0, "toward the leader")
        guard let lf = leaderFlights.flights.last, let tf = trailerFlights.flights.last else {
            return XCTFail("both fly")
        }
        XCTAssertEqual(tf.timeline.finalState[0], 0, accuracy: 1e-6, "the trailer returns to its top")
        XCTAssertLessThan(lf.timeline.finalState[0], 551, "and the leader carries on")
        assertMapped(lf, tf, boundary: 551, trailerMin: 0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testASpringAroundTheBoundaryCrossesItTwice() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(500)
        let leaderFlights = Recorder(leader)
        let trailerFlights = Recorder(trailer)
        leader.releaseDecision = { _ in .motion(.spring(target: 540, spring: ScrollSpring(duration: 0.5, bounce: 0.6), velocity: 1500)) }
        drag(leader, .began, translation: 0)
        drag(leader, .ended, translation: 0)
        guard let lf = leaderFlights.flights.last, let tf = trailerFlights.flights.last else {
            return XCTFail("both fly")
        }
        XCTAssertGreaterThan(tf.timeline.vertices.map { $0.channels[0] }.max() ?? 0, 1, "the overshoot reaches the trailer")
        XCTAssertEqual(tf.timeline.finalState[0], 0, accuracy: 1e-6)
        XCTAssertEqual(lf.timeline.finalState[0], 540, accuracy: 0.1)
        assertMapped(lf, tf, boundary: 551, trailerMin: 0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testASettleInTheLeadersRangeMovesOnlyTheLeader() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(400)
        let leaderFlights = Recorder(leader)
        let trailerFlights = Recorder(trailer)
        leader.releaseDecision = { _ in .motion(.spring(target: 297, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0)) }
        drag(leader, .began, translation: 0)
        drag(leader, .ended, translation: 0)
        XCTAssertEqual(leaderFlights.flights.last?.timeline.finalState[0] ?? .nan, 297, accuracy: 0.1)
        XCTAssertTrue(trailerFlights.flights.isEmpty)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testATouchOnEitherBrakesBoth() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(300)
        leader.releaseDecision = { _ in .automatic }
        drag(leader, .began, translation: 0, velocity: -3000)
        drag(leader, .changed, translation: -40, velocity: -3000)
        drag(leader, .ended, translation: -40, velocity: -3000)
        XCTAssertTrue(leader.isMoving)
        XCTAssertTrue(trailer.isMoving)
        trailer.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(leader.isMoving)
        XCTAssertFalse(trailer.isMoving)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testASlowReleaseInTheTrailersRangeStays() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        let trailerFlights = Recorder(trailer)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -20)
        drag(leader, .ended, translation: -20)
        XCTAssertEqual(trailer.offset, 320, accuracy: 1e-9)
        XCTAssertTrue(trailerFlights.flights.isEmpty)
        XCTAssertFalse(trailer.isMoving)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// A trailer's host hears each time its engine joins or leaves a chain (a link made, invalidated, or its
    /// `sharesDrag` turned), with `isChainedTrailer` already updated: a lock it set before the link (MediaGrid's) is
    /// reconsidered then.
    func testTheTrailersHostHearsItJoinAndLeaveTheChain() {
        let leader = makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let trailer = makeEngine(min: 0, max: 2000)
        var heard: [Bool] = []
        trailer.onChainMembershipChanged = { [unowned trailer] in heard.append(trailer.isChainedTrailer) }
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        XCTAssertEqual(heard, [true])
        link.boundary = 551
        XCTAssertEqual(heard, [true], "a boundary is no membership change")
        link.sharesDrag = false
        XCTAssertEqual(heard, [true, false])
        link.sharesDrag = true
        XCTAssertEqual(heard, [true, false, true])
        link.invalidate()
        XCTAssertEqual(heard, [true, false, true, false])
        link.invalidate()
        XCTAssertEqual(heard, [true, false, true, false], "nothing changed")
        leader.tearDown(); trailer.tearDown()
    }

    /// A leader that cannot scroll (the profile's media-only page, the page held while stories are selected or a tab
    /// reorders) chains nothing: the trailer scrolls on its own pan, as unlinked, until the leader can scroll again.
    func testALeaderThatCannotScrollLeavesTheTrailerItsOwnPan() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        var heard: [Bool] = []
        trailer.onChainMembershipChanged = { [unowned trailer] in heard.append(trailer.isChainedTrailer) }
        leader.isScrollEnabled = false
        XCTAssertFalse(trailer.isChainedTrailer)
        XCTAssertTrue(trailer.panGestureRecognizer.isEnabled, "the trailer's own pan")
        XCTAssertEqual(heard, [false], "its host hears it left the chain")
        drag(trailer, .began, translation: 0)
        drag(trailer, .changed, translation: -200)
        drag(trailer, .ended, translation: -200)
        XCTAssertEqual(trailer.offset, 200, accuracy: 1e-9, "the trailer scrolls by itself")
        XCTAssertEqual(leader.offset, 551)
        leader.isScrollEnabled = true
        XCTAssertTrue(trailer.isChainedTrailer)
        XCTAssertFalse(trailer.panGestureRecognizer.isEnabled)
        XCTAssertEqual(heard, [false, true])
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// The leader's scrolling turned off during a chained drag ends that drag at rest, both hosts told.
    func testALeaderTurnedOffMidChainEndsTheDragAtRest() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        var states: [ScrollReleaseState] = []
        var trailerEnds = 0
        leader.releaseDecision = { states.append($0); return .automatic }
        trailer.onDidEndDragging = { trailerEnds += 1 }
        drag(leader, .began, translation: 0, velocity: -3000)
        drag(leader, .changed, translation: -100, velocity: -3000)
        XCTAssertEqual(trailer.offset, 100, accuracy: 1e-9)
        leader.isScrollEnabled = false
        XCTAssertNil(leader.proposedDragOffset, "the drag ended")
        XCTAssertEqual(states.first?.velocity ?? .nan, 0, "at rest")
        XCTAssertEqual(trailerEnds, 1)
        XCTAssertFalse(trailer.isMoving)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// The leader's host moves it during a chained drag (a relayout): the drag goes on from where it was put; with a drag
    /// mapping (the profile's pull) the re-anchor puts it back under the content. (Plan 2's hand-over pinned the same.)
    func testShiftingTheLeaderDuringAChainedDragKeepsItsDrag() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(100)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 140)
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        XCTAssertEqual(leader.offset, 511, accuracy: 1e-9)
        leader.applyShift(20)
        XCTAssertEqual(leader.offset, 531, accuracy: 1e-9)
        drag(leader, .changed, translation: 160)
        XCTAssertEqual(leader.offset, 511, accuracy: 1e-9, "20 more from where it was put")
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        drag(leader, .ended, translation: 160)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testReanchoringTheLeaderDuringAChainedDragKeepsItUnderAMapping() {
        let (leader, trailer, link) = makeChain()
        leader.dragMapping = ScrollDragMapping(map: { 2.0 * $0 - 551.0 }, inverse: { ($0 + 551.0) / 2.0 })
        leader.setOffset(551)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 40)
        XCTAssertEqual(leader.offset, 471, accuracy: 1e-9)
        leader.applyShift(20)
        leader.reanchorDragToCurrentPosition()
        XCTAssertEqual(leader.offset, 491, accuracy: 1e-9)
        drag(leader, .changed, translation: 60)
        XCTAssertEqual(leader.offset, 451, accuracy: 1e-9, "20 more of the finger, 40 of content, from where it was put")
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        drag(leader, .ended, translation: 60)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    // MARK: - Plan 4's final review

    private func flingInTheTrailer(_ leader: PhysicsScrollEngine, velocity: CGFloat) {
        drag(leader, .began, translation: 0, velocity: velocity)
        drag(leader, .changed, translation: velocity > 0 ? 40 : -40, velocity: velocity)
        drag(leader, .ended, translation: velocity > 0 ? 40 : -40, velocity: velocity)
    }

    /// C1: a touch on the trailer gliding on its own (a fling released in its range) is a catch for the chain's pan, so
    /// it force-begins and absorbs the stopping tap (on the profile the tap opened the photo under the finger).
    func testATouchOnATrailerGlidingAloneIsACatch() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        leader.releaseDecision = { _ in .automatic }
        flingInTheTrailer(leader, velocity: -3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity: the trailer glides")
        XCTAssertFalse(leader.isMoving)
        leader.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(leader.lastTouchCaughtMovingContent, "the chain's pan absorbs the tap")
        XCTAssertFalse(trailer.isMoving)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I1: a gesture that begins while the trailer's wish is off (its pinch began first, a zoom, its selection pan) is
    /// not the chain's: the page stays, the trailer stays; the next gesture is the chain's again.
    func testAGestureThatBeginsWhileTheTrailersWishIsOffIsIgnored() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        var leaderDrags = 0
        leader.onWillBeginDragging = { leaderDrags += 1 }
        trailer.isScrollEnabled = false
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 400)
        drag(leader, .ended, translation: 400)
        XCTAssertEqual(trailer.offset, 300)
        XCTAssertEqual(leader.offset, 551)
        XCTAssertEqual(leaderDrags, 0)
        trailer.isScrollEnabled = true
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 100)
        XCTAssertEqual(trailer.offset, 200, accuracy: 1e-9, "the next gesture is the chain's")
        drag(leader, .ended, translation: 100)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I2: the pin moves during a chained drag in the trailer's range (a card above the tabs arrives): the host keeps the
    /// page pinned at the new pin (a shift) and moves the link's boundary; the drag goes on in the trailer from where it is.
    func testThePinMovingDuringAChainedDragKeepsTheTrailerWhereItIs() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -20)
        XCTAssertEqual(trailer.offset, 320, accuracy: 1e-9)
        leader.applyShift(50)
        leader.reanchorDragToCurrentPosition()
        link.boundary = 601
        drag(leader, .changed, translation: -30)
        XCTAssertEqual(leader.offset, 601, accuracy: 1e-9, "pinned at the new pin")
        XCTAssertEqual(trailer.offset, 330, accuracy: 1e-9, "10 more of the finger, from where it was")
        drag(leader, .changed, translation: 400)
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        XCTAssertEqual(leader.offset, 501, accuracy: 1e-9)
        drag(leader, .cancelled, translation: 400)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I2: a boundary moved while the drag is in the leader's range holds the leader at the new boundary.
    func testABoundaryMovedMidDragIsTheNewCeiling() {
        let (leader, trailer, link) = makeChain(trailerMax: 2000)
        leader.setEdges(min: 0, max: 601)
        leader.setOffset(400)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -50)
        link.boundary = 601
        drag(leader, .changed, translation: -250)
        XCTAssertEqual(leader.offset, 601, accuracy: 1e-9)
        XCTAssertEqual(trailer.offset, 49, accuracy: 1e-9)
        drag(leader, .cancelled, translation: -250)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I3: the trailer's host shifts it during a chained drag in its range (MediaGrid's library change inserting above):
    /// the drag goes on from where it was put.
    func testATrailerShiftDuringAChainedDragKeepsIt() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -20)
        trailer.applyShift(100)
        trailer.reanchorDragToCurrentPosition()
        XCTAssertEqual(trailer.offset, 420, accuracy: 1e-9)
        drag(leader, .changed, translation: -30)
        XCTAssertEqual(trailer.offset, 430, accuracy: 1e-9, "10 more of the finger, from where it was put")
        drag(leader, .cancelled, translation: -30)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// The fix wave's re-review N1: a drag down from the trailer's content crosses the boundary and lands the leader
    /// within half a point below it, the trailer still a little scrolled from the frame before; the leader's host locks
    /// the trailer there and zeroes it (MediaGrid's lock, a shift while dragging). That shift is not the chain's part:
    /// the leader must stay under the finger.
    func testATrailerZeroedAsTheDragCrossesTheBoundaryLeavesTheLeaderUnderTheFinger() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        leader.onScroll = { offset in
            if offset < 551 - 1e-9, trailer.offset > 0 {
                trailer.applyShift(-trailer.offset)
            }
        }
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: 290)
        XCTAssertEqual(trailer.offset, 10, accuracy: 1e-9)
        drag(leader, .changed, translation: 300.3)
        XCTAssertEqual(leader.offset, 550.7, accuracy: 1e-9)
        drag(leader, .changed, translation: 310)
        XCTAssertEqual(leader.offset, 541, accuracy: 1e-9, "the leader follows the finger")
        XCTAssertEqual(trailer.offset, 0, accuracy: 1e-9)
        drag(leader, .cancelled, translation: 310)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I4: a fling from the leader's range into the trailer is plan 1's split: the leader's flight ends at the crossing,
    /// and a halt of the waiting trailer (a grid reload) does not stop the leader mid-header.
    func testAFlingIntoTheTrailerEndsTheLeadersHalfAtTheCrossing() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(300)
        let l = Recorder(leader), t = Recorder(trailer)
        leader.releaseDecision = { _ in .automatic }
        drag(leader, .began, translation: 0, velocity: -3000)
        drag(leader, .changed, translation: -40, velocity: -3000)
        drag(leader, .ended, translation: -40, velocity: -3000)
        guard let lf = l.flights.last, let tf = t.flights.last else {
            leader.tearDown(); trailer.tearDown(); return XCTFail("both fly")
        }
        XCTAssertLessThan(lf.trajectory.duration, tf.trajectory.duration - 0.05, "the leader's half ends at the crossing")
        XCTAssertNotNil(lf.stopArrival)
        trailer.setOffset(0)
        XCTAssertTrue(leader.isMoving, "the leader goes on to the pin")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I4: an edge change on the waiting trailer before the crossing (its data loads) re-bakes the pair as one path: the
    /// fling still carries into it (it stopped dead at the pin).
    func testAnEdgeChangeBeforeTheCrossingRebakesTheChainedFling() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(300)
        let l = Recorder(leader), t = Recorder(trailer)
        leader.releaseDecision = { _ in .automatic }
        drag(leader, .began, translation: 0, velocity: -4000)
        drag(leader, .changed, translation: -40, velocity: -4000)
        drag(leader, .ended, translation: -40, velocity: -4000)
        guard let first = t.flights.first else { leader.tearDown(); trailer.tearDown(); return XCTFail("linked") }
        XCTAssertGreaterThan(first.settledOffset, 600, "non-vacuity: the new edge is on the trailer's path")
        trailer.setEdges(min: 0, max: 600)
        trailer.sampleTick(now: first.beginTime + 0.01)
        XCTAssertEqual(t.flights.count, 2, "the trailer re-emitted")
        XCTAssertEqual(l.flights.count, 2, "the leader re-emitted with it")
        XCTAssertEqual(t.flights.last?.settledOffset ?? .nan, 600, accuracy: 1e-6, "still carried into the trailer")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I4: a fling from the trailer's range back into the leader: the trailer's half ends at the crossing (at its top);
    /// before it, a halt of the trailer (a grid reload) stops the waiting leader too (it would un-pin later with the grid
    /// scrolled), and a halt of the leader leaves the trailer gliding to its top.
    func testAFlingBackIntoTheLeaderEndsTheTrailersHalfAtTheCrossing() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        let l = Recorder(leader), t = Recorder(trailer)
        leader.releaseDecision = { _ in .automatic }
        flingInTheTrailer(leader, velocity: 3000)
        guard let lf = l.flights.last, let tf = t.flights.last else {
            leader.tearDown(); trailer.tearDown(); return XCTFail("both fly")
        }
        XCTAssertEqual(tf.timeline.finalState[0], 0, accuracy: 1e-6)
        XCTAssertLessThan(tf.trajectory.duration, lf.trajectory.duration - 0.05, "the trailer's half ends at the crossing")
        trailer.setOffset(150)
        XCTAssertFalse(leader.isMoving, "the waiting leader stops with the trailer")
        XCTAssertEqual(leader.offset, 551)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// I4: an edge change before the crossing of a fling back from the trailer re-bakes both as one path from the
    /// trailer's live state: the leader, still waiting at the boundary, gets its new part (re-baked on its own it would
    /// start from rest and never leave the boundary).
    func testAnEdgeChangeBeforeTheCrossingBackRebakesBoth() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        let l = Recorder(leader), t = Recorder(trailer)
        leader.releaseDecision = { _ in .automatic }
        flingInTheTrailer(leader, velocity: 3000)
        guard let lf = l.flights.first else { leader.tearDown(); trailer.tearDown(); return XCTFail("both fly") }
        XCTAssertLessThan(lf.settledOffset, 100, "non-vacuity: the new edge is on the leader's path")
        leader.setEdges(min: 100, max: 551)
        leader.sampleTick(now: lf.beginTime + 0.01)
        XCTAssertEqual(l.flights.count, 2, "the leader re-emitted")
        XCTAssertEqual(t.flights.count, 2, "the trailer re-emitted with it")
        XCTAssertEqual(l.flights.last?.settledOffset ?? .nan, 100, accuracy: 0.5, "the leader still comes down, to its new edge")
        XCTAssertEqual(t.flights.last?.timeline.finalState[0] ?? .nan, 0, accuracy: 1e-6)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testHaltingTheWaitingLeaderLeavesTheTrailerGlidingBack() {
        let (leader, trailer, link) = makeChain()
        leader.setOffset(551)
        trailer.setOffset(300)
        leader.releaseDecision = { _ in .automatic }
        flingInTheTrailer(leader, velocity: 3000)
        XCTAssertTrue(trailer.isMoving, "non-vacuity")
        leader.setOffset(551)
        XCTAssertTrue(trailer.isMoving, "the trailer glides on to its top")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testALinkThatDoesNotShareTheDragLeavesTheTrailersPan() {
        let (leader, trailer, link) = makeChain()
        link.sharesDrag = false
        XCTAssertTrue(trailer.panGestureRecognizer.isEnabled)
        leader.setOffset(400)
        drag(leader, .began, translation: 0)
        drag(leader, .changed, translation: -300)
        XCTAssertEqual(trailer.offset, 0, "an unshared link moves only the leader")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }
}

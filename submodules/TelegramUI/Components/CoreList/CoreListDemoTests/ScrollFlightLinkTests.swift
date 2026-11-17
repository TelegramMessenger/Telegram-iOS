import XCTest
import UIKit
@testable import CoreListDemo

/// One deceleration over two engines (`ScrollFlightLink`): a leader (the profile page) whose content hands over at
/// `boundary` (the tabs' pin) to a trailer resting at its top (a pinned grid tab). The leader plays `min(X, boundary)`
/// and the trailer `trailerMin + max(0, X − boundary)` of ONE baked path X, on the same clock; a touch on either
/// brakes both.
final class ScrollFlightLinkTests: XCTestCase {
    private final class Recorder {
        var flights: [ScrollFlight] = []
        var ends = 0
        var brakes: [ScrollFlight] = []
        init(_ engine: PhysicsScrollEngine) {
            engine.onFlightChanged = { [unowned self] in if let f = $0 { self.flights.append(f) } else { self.ends += 1 } }
            engine.onFlightBraked = { [unowned self] in self.brakes.append($0) }
        }
    }

    private func makeEngine(min: CGFloat, max: CGFloat, maxBehavior: ScrollEdgeBehavior = .bounce) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: min, max: max)
        engine.setEdgeBehavior(min: .bounce, max: maxBehavior)
        return engine
    }

    private func makePair() -> (leader: PhysicsScrollEngine, trailer: PhysicsScrollEngine, link: ScrollFlightLink) {
        let leader = makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let trailer = makeEngine(min: 0, max: 2000)
        let link = ScrollFlightLink(leader: leader, trailer: trailer)
        link.boundary = 551
        // The flights only (each engine's own pan); the shared drag is `ScrollChainTests`'.
        link.sharesDrag = false
        return (leader, trailer, link)
    }

    private func fling(_ engine: PhysicsScrollEngine, velocity: CGFloat) {
        for state in [UIGestureRecognizer.State.began, .changed, .ended] {
            engine.applyPanUpdate(state: state, translation: .zero, velocity: CGPoint(x: 0, y: velocity),
                                  forced: false, isIndirect: false)
        }
    }

    private func union(_ a: ScrollFlight, _ b: ScrollFlight) -> [CFTimeInterval] {
        (a.trajectory.samples.map { a.beginTime + $0.t } + b.trajectory.samples.map { b.beginTime + $0.t }).sorted()
    }

    func testALinkedFlingSplitsOneTrajectoryAtTheBoundary() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        guard let lf = l.flights.first, let tf = t.flights.first else {
            leader.tearDown(); trailer.tearDown()
            return XCTFail("both engines fly")
        }
        XCTAssertEqual(lf.beginTime, tf.beginTime, accuracy: 1e-9)
        var previousSum = -CGFloat.infinity
        for time in union(lf, tf) {
            let leaderOffset = lf.timeline.state(at: time)[0]
            let trailerOffset = tf.timeline.state(at: time)[0]
            XCTAssertLessThanOrEqual(leaderOffset, 551.0 + 1e-9)
            if leaderOffset < 551.0 - 1e-6 {
                XCTAssertEqual(trailerOffset, 0.0, accuracy: 1e-9, "the trailer waits until the leader hands over")
            }
            let sum = leaderOffset + trailerOffset
            XCTAssertGreaterThanOrEqual(sum, previousSum - 1e-9, "one forward motion")
            previousSum = sum
        }
        XCTAssertGreaterThan(tf.settledOffset, 0.0, "non-vacuity: the trailer moved")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testTheTrailerTakesTheLeadersVelocityAtTheCrossing() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        guard let lf = l.flights.first, let tf = t.flights.first, let crossing = lf.stopArrival else {
            leader.tearDown(); trailer.tearDown()
            return XCTFail("a linked flight with its crossing")
        }
        let tc = lf.beginTime + crossing.time
        let h = 0.002
        func sum(_ time: CFTimeInterval) -> CGFloat { lf.timeline.state(at: time)[0] + tf.timeline.state(at: time)[0] }
        let before = (sum(tc) - sum(tc - h)) / CGFloat(h)
        let after = (sum(tc + h) - sum(tc)) / CGFloat(h)
        XCTAssertEqual(after / before, 1.0, accuracy: 0.01, "continuous velocity across the hand-off")
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAFlingThatStopsShortOfTheBoundaryLeavesTheTrailerAlone() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        fling(leader, velocity: -500)
        XCTAssertLessThan(l.flights.first?.settledOffset ?? 0, 551.0)
        XCTAssertTrue(t.flights.isEmpty)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testATrailerAwayFromItsTopIsNotLinked() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        trailer.setOffset(40)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        XCTAssertEqual(l.flights.first?.settledOffset, 551.0, "the leader stops dead at its edge")
        XCTAssertTrue(t.flights.isEmpty)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testCatchingTheTrailerBrakesBoth() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        trailer.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertEqual(l.brakes.count, 1)
        XCTAssertEqual(t.brakes.count, 1)
        XCTAssertFalse(leader.isDecelerating)
        XCTAssertFalse(trailer.isDecelerating)
        if let lb = l.brakes.first, let tb = t.brakes.first, let launched = l.flights.first {
            // One stop instant for both; the leader's half cannot run past its own end (the crossing), so a touch that
            // lands after it leaves the leader ending there (real clocks: a slow run can land the touch that late).
            let stop = tb.beginTime + tb.trajectory.duration
            let leaderEnd = launched.beginTime + launched.trajectory.duration
            XCTAssertEqual(lb.beginTime + lb.trajectory.duration, Swift.min(stop, leaderEnd), accuracy: 1e-6,
                           "both halves stop at one instant")
        }
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testCatchingTheLeaderBrakesBoth() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        leader.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertEqual(l.brakes.count, 1)
        XCTAssertEqual(t.brakes.count, 1)
        XCTAssertFalse(trailer.isDecelerating)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAnEdgeChangeOnTheTrailerRebakesThePair() {
        let (leader, trailer, link) = makePair()
        let l = Recorder(leader), t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        guard let first = t.flights.first else { leader.tearDown(); trailer.tearDown(); return XCTFail("linked") }
        XCTAssertGreaterThan(first.settledOffset, 600.0, "non-vacuity: the new edge is on the trailer's path")
        trailer.setEdges(min: 0, max: 600)
        trailer.sampleTick(now: first.beginTime + 0.01)
        XCTAssertEqual(t.flights.count, 2, "the trailer re-emitted")
        XCTAssertEqual(l.flights.count, 2, "the leader re-emitted with it")
        XCTAssertEqual(t.flights.last!.settledOffset, 600.0)
        XCTAssertEqual(l.flights.last!.beginTime, t.flights.last!.beginTime, accuracy: 1e-9)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAReleaseAtTheBoundaryStartsTheTrailerAtOnce() {
        let (leader, trailer, link) = makePair()
        let t = Recorder(trailer)
        leader.setOffset(551)
        fling(leader, velocity: -2000)
        XCTAssertEqual(leader.offset, 551.0)
        guard let tf = t.flights.first else { leader.tearDown(); trailer.tearDown(); return XCTFail("the trailer flies") }
        XCTAssertEqual(tf.trajectory.samples[0].offset, 0.0)
        XCTAssertEqual(tf.trajectory.samples[0].velocity, 2.0, accuracy: 0.02)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testTheReleaseDecisionSeesTheCombinedProjection() {
        let (leader, trailer, link) = makePair()
        var states: [ScrollReleaseState] = []
        leader.releaseDecision = { states.append($0); return .automatic }
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        XCTAssertGreaterThan(states.first?.projectedRest ?? 0, 551.0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAnUnlinkedEngineIsUnchanged() {
        func leaderFlight(linked: Bool) -> Trajectory? {
            let (leader, trailer, link) = makePair()
            if !linked { link.invalidate() }
            let l = Recorder(leader)
            leader.setOffset(300)
            fling(leader, velocity: -4000)
            leader.tearDown(); trailer.tearDown()
            withExtendedLifetime(link) {}
            return l.flights.first?.trajectory
        }
        let plain = makeEngine(min: 0, max: 551, maxBehavior: .stop)
        let p = Recorder(plain)
        plain.setOffset(300)
        fling(plain, velocity: -4000)
        plain.tearDown()
        guard let a = p.flights.first?.trajectory, let b = leaderFlight(linked: false) else { return XCTFail("flights") }
        XCTAssertEqual(a.samples.map(\.offset), b.samples.map(\.offset))
    }

    /// Review I2: a programmatic halt of the leader before the hand-off also stops the trailer, which has not moved yet
    /// (otherwise it would start gliding on its own at the old crossing time).
    func testHaltingTheLeaderBeforeTheHandOffStopsTheWaitingTrailer() {
        let (leader, trailer, link) = makePair()
        let t = Recorder(trailer)
        leader.setOffset(300)
        fling(leader, velocity: -4000)
        XCTAssertEqual(t.flights.count, 1, "non-vacuity: linked")
        leader.setOffset(280)
        XCTAssertFalse(trailer.isMoving)
        XCTAssertNil(trailer.contentHost.layer.animation(forKey: PhysicsScrollEngine.flightKey))
        XCTAssertEqual(trailer.offset, 0.0)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    /// Review I3: the trailer's half carries the leader's repeated-flick multiplier, so a re-bake of its own after
    /// the hand-off continues at the same on-screen speed.
    func testATrailersOwnRebakeKeepsTheLeadersMultiplier() {
        let trailer = makeEngine(min: 0, max: 5000)
        var axis = ScrollAxis(offset: 0, min: 0, max: 5000, range: 844, rate: 0.998, scale: 3, vScale: 3)
        axis.applyRelease(velocity: 2.0)
        let path = Trajectory.build(from: axis)
        var flights: [ScrollFlight] = []
        trailer.onFlightChanged = { if let f = $0 { flights.append(f) } }
        let begin = trailer.contentHost.layer.convertTime(CACurrentMediaTime(), from: nil)
        trailer.installLinkedFlight(path, startTime: begin, vScale: 3)
        guard let first = flights.first else { trailer.tearDown(); return XCTFail("installed") }
        XCTAssertGreaterThan(first.settledOffset, 1500.0, "non-vacuity: the new edge is on the path")
        trailer.setEdges(min: 0, max: 1500)
        let splice = begin + 0.05
        trailer.sampleTick(now: splice)
        guard flights.count == 2 else { trailer.tearDown(); return XCTFail("re-baked") }
        let h = 0.004
        let before = (first.timeline.state(at: splice)[0] - first.timeline.state(at: splice - h)[0]) / CGFloat(h)
        let after = (flights[1].timeline.state(at: splice + h)[0] - flights[1].timeline.state(at: splice)[0]) / CGFloat(h)
        XCTAssertEqual(after / before, 1.0, accuracy: 0.05, "no speed step at the re-bake")
        trailer.tearDown()
    }

    // MARK: - An unlinked trailer's own drag

    private func drag(_ engine: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat = 0) {
        engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity),
                              forced: false, isIndirect: false)
    }

    /// A link that does not share the drag couples the flights only: a trailer dragged past its top rubber-bands as
    /// unlinked, the leader resting on the boundary stays (plan 2's hand-over, which moved it, is gone: the chain's
    /// drag replaces it).
    func testAnUnsharedLinkLeavesATrailersDragItsOwn() {
        let (leader, trailer, link) = makePair()
        leader.setOffset(551)
        drag(trailer, .began, translation: 0)
        drag(trailer, .changed, translation: 100)
        XCTAssertEqual(leader.offset, 551.0)
        XCTAssertNil(leader.proposedDragOffset)
        XCTAssertLessThan(trailer.offset, 0.0, "the trailer's own rubber band")
        drag(trailer, .ended, translation: 100)
        withExtendedLifetime(link) {}
        leader.tearDown(); trailer.tearDown()
    }

    func testAnUnlinkedTrailerDragIsUnchanged() {
        let (leader, trailer, link) = makePair()
        link.invalidate()
        leader.setOffset(551)
        drag(trailer, .began, translation: 0)
        drag(trailer, .changed, translation: 100)
        XCTAssertEqual(leader.offset, 551.0)
        XCTAssertLessThan(trailer.offset, 0.0)
        leader.tearDown(); trailer.tearDown()
    }
}

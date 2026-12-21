import XCTest
import UIKit
@testable import CoreListDemo

/// Motion started without a drag (`PhysicsScrollEngine.play`): a deceleration from a velocity, a deceleration that
/// lands on a chosen offset, a spring and UIKit's animated scroll. Each is baked and played like a fling, so a touch
/// catches it, an edge change re-plans it and a host can bake followers from it.
final class ProgrammaticFlightTests: XCTestCase {
    override func tearDown() {
        UIView.debugAnimationDurationFactorOverride = nil
        super.tearDown()
    }

    private func makeEngine(mode: PhysicsScrollEngine.DecelerationMode = .keyframe, min: CGFloat? = 0,
                            max: CGFloat? = 1000) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = mode
        engine.setEdges(min: min, max: max)
        return engine
    }

    private func now(_ engine: PhysicsScrollEngine) -> CFTimeInterval {
        engine.contentHost.layer.convertTime(CACurrentMediaTime(), from: nil)
    }

    // MARK: - Trajectories

    func testASpringMatchesTheDampedOscillatorClosedForm() {
        let smooth = Trajectory.spring(from: 0, velocity: 0, to: 100, spring: ScrollSpring(duration: 0.45, bounce: 0))
        XCTAssertEqual(smooth.offset(at: 0.1), 40.68766, accuracy: 0.01)
        XCTAssertEqual(smooth.offset(at: 0.2), 76.76463, accuracy: 0.01)
        XCTAssertEqual(smooth.offset(at: 0.45), 98.63991, accuracy: 0.01)
        XCTAssertEqual(smooth.finalOffset, 100.0)

        let thrown = Trajectory.spring(from: 0, velocity: -1.5, to: 265, spring: ScrollSpring(duration: 0.45, bounce: 0))
        XCTAssertEqual(thrown.offset(at: 0.1), 70.69428, accuracy: 0.01)
        XCTAssertEqual(thrown.offset(at: 0.2), 185.04639, accuracy: 0.01)

        let bouncy = Trajectory.spring(from: 0, velocity: 0, to: 100, spring: ScrollSpring(duration: 0.38, bounce: 0.3))
        XCTAssertEqual(bouncy.offset(at: 0.1), 59.55766, accuracy: 0.01)
        XCTAssertEqual(bouncy.offset(at: 0.3), 104.04592, accuracy: 0.01, "an underdamped spring overshoots")
    }

    func testASpringEndsWhereProfileMotionWouldLand() {
        let path = Trajectory.spring(from: 40, velocity: 0.8, to: 265, spring: ScrollSpring(duration: 0.45, bounce: 0))
        XCTAssertEqual(path.finalOffset, 265.0)
        let beforeLast = path.samples[path.samples.count - 2]
        XCTAssertLessThan(abs(beforeLast.offset - 265.0), 0.05)
        XCTAssertLessThan(abs(beforeLast.velocity * 1000.0), 1.0, "under 20ε per second, ε = 0.05 pt")
    }

    func testARetargetedDecelerationKeepsTheReleaseVelocityAndRestsOnTheTarget() {
        let path = Trajectory.retargetedDeceleration(from: 0, velocity: 2.0, to: 300,
                                                     fallback: ScrollSpring(duration: 0.45, bounce: 0))
        XCTAssertEqual(path.samples[0].velocity, 2.0)
        let lambda = -(2.0 - 0.01) / 300.0
        XCTAssertEqual(path.samples[1].offset, 2.0 * (exp(lambda * 1000.0 / 120.0) - 1.0) / lambda, accuracy: 1e-6)
        for i in 1..<path.samples.count {
            XCTAssertGreaterThan(path.samples[i].offset, path.samples[i - 1].offset)
            XCTAssertLessThan(path.samples[i].velocity, path.samples[i - 1].velocity)
        }
        XCTAssertEqual(path.finalOffset, 300.0)
    }

    func testARetargetedDecelerationBehindTheMotionFallsBackToTheSpring() {
        let fallback = ScrollSpring(duration: 0.45, bounce: 0)
        let path = Trajectory.retargetedDeceleration(from: 0, velocity: 2.0, to: -100, fallback: fallback)
        let spring = Trajectory.spring(from: 0, velocity: 2.0, to: -100, spring: fallback)
        XCTAssertEqual(path.samples.map(\.offset), spring.samples.map(\.offset))
    }

    func testARetargetedDecelerationOutOfReachFallsBackToTheSpring() {
        let fallback = ScrollSpring(duration: 0.45, bounce: 0)
        let path = Trajectory.retargetedDeceleration(from: 0, velocity: 0.015, to: 500, fallback: fallback)
        let spring = Trajectory.spring(from: 0, velocity: 0.015, to: 500, spring: fallback)
        XCTAssertEqual(path.samples.map(\.offset), spring.samples.map(\.offset))
    }

    // MARK: - The engine

    func testAPlayedDecelerationMatchesAReleaseAtTheSameVelocity() {
        let released = makeEngine(max: nil)
        var releasedFlight: ScrollFlight?
        released.onFlightChanged = { if let f = $0 { releasedFlight = f } }
        func pan(_ state: UIGestureRecognizer.State, translation: CGFloat) {
            released.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation),
                                    velocity: CGPoint(x: 0, y: -2400), forced: false, isIndirect: false)
        }
        pan(.began, translation: 0)
        pan(.changed, translation: 0)
        pan(.ended, translation: 0)

        let played = makeEngine(max: nil)
        var playedFlight: ScrollFlight?
        played.onFlightChanged = { if let f = $0 { playedFlight = f } }
        played.play(.deceleration(velocity: 2400))

        guard let a = releasedFlight?.trajectory, let b = playedFlight?.trajectory else {
            released.tearDown(); played.tearDown()
            return XCTFail("both launched a flight")
        }
        XCTAssertEqual(a.samples.count, b.samples.count)
        for (x, y) in zip(a.samples, b.samples) {
            XCTAssertEqual(x.offset, y.offset, accuracy: 1e-9)
        }
        released.tearDown(); played.tearDown()
    }

    func testAPlayedSpringIsCaughtLikeAFling() {
        let engine = makeEngine()
        var flights: [ScrollFlight?] = []
        engine.onFlightChanged = { flights.append($0) }
        engine.play(.spring(target: 265, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0))
        guard let launched = flights.last ?? nil else { engine.tearDown(); return XCTFail("a flight was launched") }
        XCTAssertTrue(engine.isDecelerating)

        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertNotNil(flights.last, "non-vacuity")
        XCTAssertNil(flights.last!, "the catch ends the flight")
        XCTAssertFalse(engine.isDecelerating)
        guard let brake = engine.contentHost.layer.animation(forKey: PhysicsScrollEngine.flightKey) as? CAKeyframeAnimation else {
            engine.tearDown(); return XCTFail("the catch swaps in a brake")
        }
        XCTAssertEqual(brake.beginTime, launched.beginTime, accuracy: 1e-9, "the brake plays on the flight's own clock")
        XCTAssertLessThan(engine.offset, 265.0, "caught on the way, not snapped to the target")
        XCTAssertEqual(engine.contentHost.bounds.origin.y, engine.offset, accuracy: 1e-9)
        engine.tearDown()
    }

    func testAPlayedFlightIsReplannedOnAnEdgeChange() {
        let engine = makeEngine()
        var flights: [ScrollFlight] = []
        engine.onFlightChanged = { if let f = $0 { flights.append(f) } }
        engine.play(.scroll(target: 500))
        XCTAssertEqual(flights.count, 1)
        engine.setEdges(min: 0, max: 400)
        engine.sampleTick(now: now(engine))
        XCTAssertEqual(flights.count, 2, "re-emitted after the re-plan")
        XCTAssertEqual(flights.last!.settledOffset, 400.0)
        engine.tearDown()
    }

    func testSlowAnimationsStretchSpringsButNotDecelerations() {
        func duration(_ motion: ScrollMotion, factor: Double) -> TimeInterval {
            UIView.debugAnimationDurationFactorOverride = factor
            let engine = makeEngine(max: nil)
            var flight: ScrollFlight?
            engine.onFlightChanged = { if let f = $0 { flight = f } }
            engine.play(motion)
            engine.tearDown()
            return flight?.trajectory.duration ?? 0
        }
        let spring = ScrollMotion.spring(target: 300, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0)
        XCTAssertEqual(duration(spring, factor: 10) / duration(spring, factor: 1), 10.0, accuracy: 0.05)
        let deceleration = ScrollMotion.deceleration(velocity: 2000)
        XCTAssertEqual(duration(deceleration, factor: 10), duration(deceleration, factor: 1), accuracy: 1e-9)
    }

    func testPlayIsIgnoredWhileDragging() {
        let engine = makeEngine()
        var flights = 0
        engine.onFlightChanged = { if $0 != nil { flights += 1 } }
        engine.applyPanUpdate(state: .began, translation: CGPoint(x: 0, y: -10), velocity: CGPoint(x: 0, y: -100),
                              forced: false, isIndirect: false)
        let offset = engine.offset
        engine.play(.scroll(target: 600))
        XCTAssertEqual(flights, 0)
        XCTAssertEqual(engine.offset, offset)
        engine.tearDown()
    }

    func testSteppedModePlaysTheSameTrajectoryPerFrame() {
        let engine = makeEngine(mode: .stepped)
        var scrolled: [CGFloat] = []
        var ends = 0
        engine.onScroll = { scrolled.append($0) }
        engine.onDidEndDecelerating = { ends += 1 }
        let motion = ScrollMotion.spring(target: 265, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0)
        engine.play(motion)
        guard let motion = engine.programmaticMotion else { engine.tearDown(); return XCTFail("stepping") }
        let trajectory = motion.trajectory
        let start = motion.start
        var t = start
        var expected: [CGFloat] = []
        while engine.programmaticMotion != nil {
            t += 1.0 / 60.0
            engine.stepProgrammaticMotion(at: t)
            expected.append(trajectory.offset(at: Swift.min(t - start, trajectory.duration)))
        }
        XCTAssertEqual(scrolled.count, expected.count)
        for (a, b) in zip(scrolled, expected) {
            XCTAssertEqual(a, b, accuracy: 1e-9)
        }
        XCTAssertEqual(ends, 1)
        XCTAssertEqual(engine.offset, 265.0)
        XCTAssertFalse(engine.isDecelerating)
        engine.tearDown()
    }

    /// Review I4: re-planning an animated scroll whose target did not change keeps the curve's clock (it does not
    /// restart from rest).
    func testAReplannedScrollKeepsItsClock() {
        let engine = makeEngine()
        engine.setOffset(600)
        var flights: [ScrollFlight] = []
        engine.onFlightChanged = { if let f = $0 { flights.append(f) } }
        engine.play(.scroll(target: 0))
        guard let first = flights.first else { engine.tearDown(); return XCTFail("launched") }
        engine.setEdges(min: 0, max: 900)
        engine.sampleTick(now: first.beginTime + 0.1)
        XCTAssertEqual(flights.count, 2, "non-vacuity: re-planned")
        let probe = first.beginTime + 0.15
        XCTAssertEqual(flights[1].timeline.state(at: probe)[0], first.timeline.state(at: probe)[0], accuracy: 0.5)
        XCTAssertEqual(flights[1].settledOffset, 0.0)
        engine.tearDown()
    }

    /// A touch on content moving by a `.stepped` programmatic motion (the profile page's settles) stops it where it is
    /// and counts as a catch, as a flight's would.
    func testATouchStopsASteppedProgrammaticMotion() {
        let engine = makeEngine(mode: .stepped)
        engine.play(.spring(target: 300, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0))
        guard let start = engine.programmaticMotion?.start else { engine.tearDown(); return XCTFail("stepping") }
        engine.stepProgrammaticMotion(at: start + 0.1)
        let caughtAt = engine.offset
        XCTAssertGreaterThan(caughtAt, 0.5)
        XCTAssertTrue(engine.isMoving)
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(engine.isMoving, "the touch stopped it")
        XCTAssertTrue(engine.lastTouchCaughtMovingContent)
        XCTAssertEqual(engine.offset, caughtAt, "where it was")
        engine.tearDown()
    }

    /// Review I5: a `.stepped` programmatic motion is re-planned when an edge moves onto its path.
    func testASteppedMotionIsReplannedOnAnEdgeChange() {
        let engine = makeEngine(mode: .stepped)
        engine.play(.spring(target: 500, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0))
        guard let start = engine.programmaticMotion?.start else { engine.tearDown(); return XCTFail("stepping") }
        engine.stepProgrammaticMotion(at: start + 0.05)
        engine.setEdges(min: 0, max: 400)
        var t = start + 0.05
        var steps = 0
        while engine.programmaticMotion != nil, steps < 2000 {
            t += 1.0 / 60.0
            engine.stepProgrammaticMotion(at: t)
            XCTAssertLessThanOrEqual(engine.offset, 400.0 + 0.5)
            steps += 1
        }
        XCTAssertEqual(engine.offset, 400.0, accuracy: 0.05)
        engine.tearDown()
    }

    /// Review I5: a coordinate shift during a `.stepped` programmatic motion is kept, not undone on the next frame.
    func testASteppedMotionFollowsACoordinateShift() {
        let engine = makeEngine(mode: .stepped, max: nil)
        engine.play(.spring(target: 500, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0))
        guard let motion = engine.programmaticMotion else { engine.tearDown(); return XCTFail("stepping") }
        engine.stepProgrammaticMotion(at: motion.start + 0.05)
        engine.applyShift(50)
        engine.stepProgrammaticMotion(at: motion.start + 0.1)
        XCTAssertEqual(engine.offset, motion.trajectory.offset(at: 0.1) + 50, accuracy: 1e-6)
        engine.tearDown()
    }

    /// Plan 2 (the profile page): a programmatic motion never passes a stopping edge once it is inside the edges (the
    /// page's settle was clamped to its top and end every frame, `profileSettleOffset`); one that starts outside (a
    /// stretch's return) comes in freely.
    func testASpringStopsAtAStoppingEdgeItWouldOvershoot() {
        let engine = makeEngine()
        engine.setEdgeBehavior(min: .stop, max: .stop)
        engine.setOffset(100)
        var flight: ScrollFlight?
        engine.onFlightChanged = { if let f = $0 { flight = f } }
        engine.play(.spring(target: 0, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: -3000))
        guard let path = flight?.trajectory else { engine.tearDown(); return XCTFail("launched") }
        let unclamped = Trajectory.spring(from: 100, velocity: -3.0, to: 0, spring: ScrollSpring(duration: 0.45, bounce: 0))
        XCTAssertLessThan(unclamped.samples.map(\.offset).min()!, -1.0, "non-vacuity: the free spring overshoots the top")
        XCTAssertGreaterThanOrEqual(path.samples.map(\.offset).min()!, 0.0)
        XCTAssertEqual(path.finalOffset, 0.0)
        engine.tearDown()
    }

    func testAMotionFromOutsideAStoppingEdgeComesIn() {
        let engine = makeEngine()
        engine.setEdgeBehavior(min: .stop, max: .stop)
        engine.setOffset(-40)
        var flight: ScrollFlight?
        engine.onFlightChanged = { if let f = $0 { flight = f } }
        engine.play(.spring(target: 0, spring: ScrollSpring(duration: 0.42, bounce: 0), velocity: 0))
        guard let path = flight?.trajectory else { engine.tearDown(); return XCTFail("launched") }
        XCTAssertEqual(path.samples.first!.offset, -40.0)
        XCTAssertEqual(path.finalOffset, 0.0)
        engine.tearDown()
    }

    /// Plan 2 (found on Simulator B: a tab tap did not pin the profile page): a release too slow to decelerate leaves the core's
    /// phase `.dragging`; `play` must still run once the drag has ended.
    func testPlayRunsAfterAReleaseThatDidNotDecelerate() {
        for mode in [PhysicsScrollEngine.DecelerationMode.keyframe, .stepped] {
            let engine = makeEngine(mode: mode)
            for state in [UIGestureRecognizer.State.began, .changed, .ended] {
                engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: -40), velocity: .zero, forced: false, isIndirect: false)
            }
            var flights = 0
            engine.onFlightChanged = { if $0 != nil { flights += 1 } }
            engine.play(.scroll(target: 300))
            XCTAssertTrue(flights == 1 || engine.programmaticMotion != nil, "\(mode): the motion plays")
            engine.tearDown()
        }
    }
}

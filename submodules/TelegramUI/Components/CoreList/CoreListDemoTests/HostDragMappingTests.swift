import XCTest
import UIKit
@testable import CoreListDemo

/// A host may own how a drag maps to the offset (`dragMapping`, in place of the rubber band) and what a release does
/// (`releaseDecision`, consulted once per release). Both are nil for every existing host, which keeps today's path.
final class HostDragMappingTests: XCTestCase {
    private func makeEngine(min: CGFloat? = 0, max: CGFloat? = 300) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: min, max: max)
        return engine
    }

    private func pan(_ engine: PhysicsScrollEngine, _ state: UIGestureRecognizer.State, translation: CGFloat,
                     velocity: CGFloat = 0) {
        engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity),
                              forced: false, isIndirect: false)
    }

    /// Two drag frames at the same recognizer velocity, so the release low-pass returns it, then the release.
    private func fling(_ engine: PhysicsScrollEngine, translation: CGFloat = 0, velocity: CGFloat) {
        pan(engine, .began, translation: translation, velocity: velocity)
        pan(engine, .changed, translation: translation, velocity: velocity)
        pan(engine, .ended, translation: translation, velocity: velocity)
    }

    func testWithoutAMappingTheDragRubberBandsAsBefore() {
        let engine = makeEngine()
        pan(engine, .began, translation: 0)
        pan(engine, .changed, translation: -500)
        XCTAssertEqual(engine.offset, RubberBand.offset(500, min: 0, max: 300, range: 844, c: RubberBand.touchCoefficient),
                       accuracy: 1e-9)
        engine.tearDown()
    }

    func testAMappingReplacesTheRubberBand() {
        let engine = makeEngine()
        engine.dragMapping = ScrollDragMapping(map: { Swift.min(Swift.max($0, -1000), 300) }, inverse: { $0 })
        pan(engine, .began, translation: 0)
        pan(engine, .changed, translation: -500)
        XCTAssertEqual(engine.offset, 300.0)
        engine.tearDown()
    }

    func testADragBeginningOnADisplayedOffsetStartsFromTheInverse() {
        let engine = makeEngine()
        engine.dragMapping = ScrollDragMapping(map: { $0 < 0 ? $0 * 0.5 : $0 }, inverse: { $0 < 0 ? $0 * 2.0 : $0 })
        engine.setOffset(-50)
        pan(engine, .began, translation: 0)
        XCTAssertEqual(engine.offset, -50.0, accuracy: 1e-9, "grabbing a displayed offset does not move it")
        pan(engine, .changed, translation: 10)
        XCTAssertEqual(engine.offset, -55.0, accuracy: 1e-9)
        engine.tearDown()
    }

    func testTheReleaseDecisionIsConsultedOnceWithTheReleaseState() {
        let automatic = makeEngine(max: nil)
        var automaticFlight: ScrollFlight?
        automatic.onFlightChanged = { if let f = $0 { automaticFlight = f } }
        fling(automatic, velocity: -2000)

        let decided = makeEngine(max: nil)
        var states: [ScrollReleaseState] = []
        decided.releaseDecision = { states.append($0); return .automatic }
        fling(decided, velocity: -2000)

        XCTAssertEqual(states.count, 1)
        guard let state = states.first, let rest = automaticFlight?.settledOffset else {
            automatic.tearDown(); decided.tearDown()
            return XCTFail("a decision and a flight")
        }
        XCTAssertEqual(state.velocity, 2000.0, accuracy: 1.0, "points per second, offset-signed, as shown")
        XCTAssertEqual(state.offset, 0.0, accuracy: 1e-9)
        XCTAssertEqual(state.projectedRest, rest, accuracy: 0.5)
        automatic.tearDown(); decided.tearDown()
    }

    func testAMotionReleasePlaysAsAFlight() {
        let engine = makeEngine(max: 1000)
        var flight: ScrollFlight?
        engine.onFlightChanged = { if let f = $0 { flight = f } }
        engine.releaseDecision = { _ in .motion(.spring(target: 0, spring: ScrollSpring(duration: 0.45, bounce: 0), velocity: 0)) }
        fling(engine, translation: -200, velocity: -2000)
        XCTAssertEqual(flight?.settledOffset, 0.0)
        engine.tearDown()
    }

    func testAStopReleaseIdlesInPlace() {
        let engine = makeEngine(max: 1000)
        var flights = 0
        engine.onFlightChanged = { if $0 != nil { flights += 1 } }
        engine.releaseDecision = { _ in .stop }
        fling(engine, translation: -100, velocity: -2000)
        XCTAssertEqual(flights, 0)
        XCTAssertEqual(engine.offset, 100.0, accuracy: 1e-9)
        XCTAssertFalse(engine.isDecelerating)
        engine.tearDown()
    }

    func testAStopReleaseOverscrolledStillSpringsBack() {
        let engine = makeEngine(max: 1000)
        var flight: ScrollFlight?
        engine.onFlightChanged = { if let f = $0 { flight = f } }
        engine.releaseDecision = { _ in .stop }
        fling(engine, translation: 100, velocity: 2000)
        XCTAssertLessThan(engine.offset, 0.0, "non-vacuity: released past the top")
        XCTAssertEqual(flight?.settledOffset, 0.0)
        engine.tearDown()
    }

    func testAHostOwnedReleaseLeavesTheOffsetWhereTheFingerLeftIt() {
        let engine = makeEngine(max: 1000)
        var flights = 0
        engine.onFlightChanged = { if $0 != nil { flights += 1 } }
        engine.releaseDecision = { _ in .hostOwned }
        fling(engine, translation: 100, velocity: 2000)
        let released = engine.offset
        XCTAssertLessThan(released, 0.0)
        XCTAssertEqual(flights, 0)
        XCTAssertFalse(engine.isDecelerating)
        XCTAssertEqual(engine.offset, released)
        engine.tearDown()
    }

    func testNoDecisionKeepsTheEnginesOwnRelease() {
        func flight(withHook: Bool) -> Trajectory? {
            let engine = makeEngine(max: 600)
            var result: ScrollFlight?
            engine.onFlightChanged = { if let f = $0 { result = f } }
            if withHook { engine.releaseDecision = { _ in .automatic } }
            fling(engine, translation: -50, velocity: -3000)
            engine.tearDown()
            return result?.trajectory
        }
        guard let a = flight(withHook: false), let b = flight(withHook: true) else { return XCTFail("both fling") }
        XCTAssertEqual(a.samples.map(\.offset), b.samples.map(\.offset))
    }

    /// Review M3 (re-graded Important): under a host mapping the reported release velocity is the content's, i.e.
    /// the finger's scaled by the mapping's slope where the finger let go (a stretch moves content slower).
    func testTheReleaseVelocityIsScaledByTheMappingsSlope() {
        let engine = makeEngine(max: 1000)
        engine.dragMapping = ScrollDragMapping(map: { $0 < 0 ? $0 * 0.3 : $0 }, inverse: { $0 < 0 ? $0 / 0.3 : $0 })
        var states: [ScrollReleaseState] = []
        engine.releaseDecision = { states.append($0); return .hostOwned }
        fling(engine, translation: 100, velocity: 2000)
        XCTAssertLessThan(engine.offset, 0.0, "non-vacuity: released inside the stretch")
        XCTAssertEqual(states.first?.velocity ?? 0, -2000.0 * 0.3, accuracy: 2.0)
        engine.tearDown()
    }

    // MARK: - Plan 2 (the profile page): the pan, the proposed offset, the raw drag velocity

    func testTheProposedDragOffsetIsWhatTheMappingSees() {
        let engine = makeEngine(max: 1000)
        engine.dragMapping = ScrollDragMapping(map: { $0 * 0.5 }, inverse: { $0 * 2.0 })
        XCTAssertNil(engine.proposedDragOffset)
        pan(engine, .began, translation: 0)
        pan(engine, .changed, translation: -80)
        XCTAssertEqual(engine.proposedDragOffset ?? .nan, 80.0, accuracy: 1e-9)
        XCTAssertEqual(engine.offset, 40.0, accuracy: 1e-9)
        pan(engine, .ended, translation: -80)
        XCTAssertNil(engine.proposedDragOffset)
        engine.tearDown()
    }

    func testTheReleaseStateCarriesTheRawDragVelocity() {
        let engine = makeEngine(max: 1000)
        engine.dragMapping = ScrollDragMapping(map: { $0 < 0 ? $0 * 0.3 : $0 }, inverse: { $0 < 0 ? $0 / 0.3 : $0 })
        var states: [ScrollReleaseState] = []
        engine.releaseDecision = { states.append($0); return .hostOwned }
        fling(engine, translation: 100, velocity: 2000)
        XCTAssertEqual(states.first?.dragVelocity ?? 0, -2000.0, accuracy: 1.0, "the recognizer's, offset-signed")
        XCTAssertEqual(states.first?.velocity ?? 0, -600.0, accuracy: 2.0, "the content's")
        engine.tearDown()
    }

    func testThePanIsTheEnginesOwn() {
        let engine = makeEngine()
        XCTAssertTrue(engine.panGestureRecognizer === engine.contentHost.gestureRecognizers?.first)
        engine.tearDown()
    }
}

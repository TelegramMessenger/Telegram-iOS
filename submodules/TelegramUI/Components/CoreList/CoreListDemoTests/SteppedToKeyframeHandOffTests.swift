import XCTest
import UIKit
@testable import CoreListDemo

/// A host that runs `.stepped` only while it must (chat list v2: while the stories pull is on, the strip must move each
/// frame) switches back to `.keyframe` as soon as it can. A free deceleration already running stepped then becomes a
/// keyframe flight on the path it was on: left stepped, the rest of the fling stayed main-thread driven, and every
/// main-thread turn longer than a frame froze it (measured on iPhone Duo, 2026-11-23: 35-47 ms turns mid-fling).
final class SteppedToKeyframeHandOffTests: XCTestCase {
    private func makeSteppedFling() -> (engine: PhysicsScrollEngine, flights: () -> [ScrollFlight?]) {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .stepped
        engine.setEdges(min: nil, max: nil)
        var published: [ScrollFlight?] = []
        engine.onFlightChanged = { published.append($0) }
        engine.applyPanUpdate(state: .began, translation: CGPoint(x: 0, y: -40),
                              velocity: CGPoint(x: 0, y: -3000), forced: false, isIndirect: false)
        engine.applyPanUpdate(state: .ended, translation: CGPoint(x: 0, y: -40),
                              velocity: CGPoint(x: 0, y: -3000), forced: false, isIndirect: false)
        precondition(engine.isDecelerating, "fixture: the release must leave motion to hand over")
        precondition(published.isEmpty, "fixture: a stepped release publishes no flight")
        return (engine, { published })
    }

    func test_switchingToKeyframeHandsARunningSteppedDecelerationToAFlightOnTheSamePath() {
        let (engine, flights) = makeSteppedFling()
        engine.stepFrame(dtMs: 1000.0 / 120.0, targetTime: 10.0)
        let offset = engine.offset
        let velocity = engine.debugDecelerationVelocity

        engine.decelerationMode = .keyframe

        guard let flight = flights().last ?? nil else {
            return XCTFail("the stepped deceleration became a keyframe flight")
        }
        XCTAssertEqual(flight.beginTime, 10.0, accuracy: 1e-9, "on the time the stepped state describes")
        guard let first = flight.trajectory.samples.first else {
            return XCTFail("a path")
        }
        XCTAssertEqual(first.offset, offset, accuracy: 1e-6, "from where the content is: no jump")
        XCTAssertEqual(first.velocity, velocity, accuracy: 1e-6, "at the speed it had: no hitch")
        XCTAssertGreaterThan(flight.settledOffset, offset + 100.0, "and on with the momentum")
        XCTAssertTrue(engine.isDecelerating)
    }

    func test_aSwitchFromInsideASteppedFrameHandsOverAfterThatFrame() {
        // The host switches inside the frame's scroll callback (chat list v2: the pull ends as the offset passes it), while
        // the frame's step is still running.
        let (engine, flights) = makeSteppedFling()
        var switched = false
        engine.onScroll = { [weak engine] _ in
            guard let engine, !switched else { return }
            switched = true
            engine.decelerationMode = .keyframe
        }

        engine.stepFrame(dtMs: 1000.0 / 120.0, targetTime: 20.0)

        XCTAssertTrue(switched)
        guard let flight = flights().last ?? nil, let first = flight.trajectory.samples.first else {
            return XCTFail("handed over once the frame was stepped")
        }
        XCTAssertEqual(flight.beginTime, 20.0, accuracy: 1e-9, "on that frame's target time")
        XCTAssertEqual(first.offset, engine.offset, accuracy: 1e-6, "from the frame's own state")
        XCTAssertEqual(flights().count, 1, "once")
    }

    func test_aSteppedProgrammaticMotionIsNotHandedOver() {
        // A programmatic motion (chat list v2's snap to the strip's folds, played stepped so the strip follows each
        // frame) keeps its driver; the mode applies from the next release.
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .stepped
        engine.setEdges(min: -300.0, max: 3000.0)
        var published: [ScrollFlight?] = []
        engine.onFlightChanged = { published.append($0) }
        engine.play(.scroll(target: 200.0))
        XCTAssertNotNil(engine.programmaticMotion)

        engine.decelerationMode = .keyframe

        XCTAssertTrue(published.isEmpty)
        XCTAssertNotNil(engine.programmaticMotion)
    }

    func test_switchingToKeyframeAtRestChangesOnlyTheNextRelease() {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .stepped
        engine.setEdges(min: nil, max: nil)
        var published: [ScrollFlight?] = []
        engine.onFlightChanged = { published.append($0) }

        engine.decelerationMode = .keyframe
        XCTAssertTrue(published.isEmpty, "nothing to hand over")

        engine.applyPanUpdate(state: .began, translation: CGPoint(x: 0, y: -40),
                              velocity: CGPoint(x: 0, y: -3000), forced: false, isIndirect: false)
        engine.applyPanUpdate(state: .ended, translation: CGPoint(x: 0, y: -40),
                              velocity: CGPoint(x: 0, y: -3000), forced: false, isIndirect: false)
        XCTAssertEqual(published.count, 1, "the release flies")
    }
}

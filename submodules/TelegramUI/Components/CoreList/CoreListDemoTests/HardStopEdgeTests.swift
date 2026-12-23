import XCTest
import UIKit
@testable import CoreListDemo

/// An edge may stop a deceleration dead instead of bouncing: the profile page's end at the tabs' pin, today a
/// `UIScrollView` with `bounces = false`. The flight comes to rest ON the edge at the exact crossing instant, and
/// reports when and how fast it got there (the page hands that velocity to a pinned tab).
final class HardStopEdgeTests: XCTestCase {
    private func axis(offset: CGFloat = 0, min: CGFloat = 0, max: CGFloat = 200, vScale: CGFloat = 1,
                      minBehavior: ScrollEdgeBehavior = .bounce, maxBehavior: ScrollEdgeBehavior = .bounce,
                      velocity: CGFloat) -> ScrollAxis {
        var a = ScrollAxis(offset: offset, min: min, max: max, range: 800, rate: 0.998, scale: 3, vScale: vScale)
        a.setEdgeBehavior(min: minBehavior, max: maxBehavior)
        a.applyRelease(velocity: velocity)
        return a
    }

    func testAFlingIntoAStoppingMaxEdgeEndsOnTheEdgeWithoutPassingIt() {
        let path = Trajectory.build(from: axis(maxBehavior: .stop, velocity: 3.0))
        XCTAssertTrue(path.samples.allSatisfy { $0.offset <= 200.0 }, "the path never passes a stopping edge")
        XCTAssertEqual(path.finalOffset, 200.0)
        guard let arrival = path.stopArrival else { return XCTFail("a fling past a stopping edge arrives at it") }
        XCTAssertEqual(path.samples.last!.t, arrival.t, accuracy: 1e-12, "the path ends at the arrival")
        XCTAssertGreaterThan(abs(remainder(arrival.t * 120.0, 1.0)), 1e-6,
                             "the crossing is exact, not snapped to the 120 Hz grid")
        XCTAssertGreaterThan(arrival.velocity, 0.0)
    }

    func testTheStopArrivalVelocityIsTheOnScreenVelocity() {
        // With the repeated-flick multiplier the content travels vScale times faster than the axis velocity
        // says. The arrival must report what is on screen: twice the multiplier-free crossing would be about
        // 2.1x (the crossing comes earlier, less decayed); the axis velocity alone only about 1.07x.
        guard let plain = Trajectory.build(from: axis(maxBehavior: .stop, velocity: 3.0)).stopArrival,
              let doubled = Trajectory.build(from: axis(vScale: 2.0, maxBehavior: .stop, velocity: 3.0)).stopArrival else {
            return XCTFail("both flings arrive")
        }
        XCTAssertGreaterThan(doubled.velocity / plain.velocity, 2.0)
        XCTAssertLessThan(doubled.t, plain.t)
    }

    func testABouncingEdgeIsUnchangedByDefault() {
        let path = Trajectory.build(from: axis(velocity: 3.0))
        XCTAssertGreaterThan(path.samples.map(\.offset).max()!, 200.0, "a bouncing edge is overshot")
        XCTAssertEqual(path.finalOffset, 200.0)
        XCTAssertNil(path.stopArrival)
    }

    func testAFlingThatStopsShortOfAStoppingEdgeHasNoArrival() {
        let path = Trajectory.build(from: axis(max: 5000, maxBehavior: .stop, velocity: 1.0))
        XCTAssertNil(path.stopArrival)
        XCTAssertLessThan(path.finalOffset, 5000.0)
    }

    func testAStoppingMinEdgeStopsAFlingTowardTheTop() {
        let path = Trajectory.build(from: axis(offset: 300, max: 1000, minBehavior: .stop, velocity: -3.0))
        XCTAssertTrue(path.samples.allSatisfy { $0.offset >= 0.0 })
        XCTAssertEqual(path.finalOffset, 0.0)
        XCTAssertNotNil(path.stopArrival)
        XCTAssertLessThan(path.stopArrival!.velocity, 0.0, "offset-signed: moving toward the top")
    }

    func testAnEngineFlightIntoAStoppingEdgePublishesTheArrival() {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: 0, max: 200)
        engine.setEdgeBehavior(min: .bounce, max: .stop)
        var flights: [ScrollFlight] = []
        engine.onFlightChanged = { if let f = $0 { flights.append(f) } }
        func pan(_ state: UIGestureRecognizer.State, translation: CGFloat) {
            engine.applyPanUpdate(state: state, translation: CGPoint(x: 0, y: translation),
                                  velocity: CGPoint(x: 0, y: -3000), forced: false, isIndirect: false)
        }
        pan(.began, translation: -20)
        pan(.changed, translation: -60)
        pan(.ended, translation: -60)
        guard let flight = flights.last else { engine.tearDown(); return XCTFail("a flight was launched") }
        XCTAssertEqual(flight.settledOffset, 200.0)
        XCTAssertNotNil(flight.stopArrival)
        XCTAssertGreaterThan(flight.stopArrival!.velocity, 0.0, "points per second, offset-signed")
        XCTAssertGreaterThan(flight.stopArrival!.time, 0.0)
        engine.tearDown()
    }

    /// Review I1: a release so close to a stopping edge that the launch's half-frame settle probe reaches it must
    /// still fly (and report its arrival), not settle silently on the edge.
    func testAReleaseThatReachesAStoppingEdgeWithinTheProbeStillFlies() {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: 0, max: 200)
        engine.setEdgeBehavior(min: .bounce, max: .stop)
        engine.setOffset(198)
        var flights: [ScrollFlight] = []
        engine.onFlightChanged = { if let f = $0 { flights.append(f) } }
        for state in [UIGestureRecognizer.State.began, .changed, .ended] {
            engine.applyPanUpdate(state: state, translation: .zero, velocity: CGPoint(x: 0, y: -3000),
                                  forced: false, isIndirect: false)
        }
        XCTAssertEqual(flights.count, 1, "a flight to the edge")
        XCTAssertNotNil(flights.first?.stopArrival)
        XCTAssertGreaterThan(flights.first?.stopArrival?.velocity ?? 0, 2000.0)
        engine.tearDown()
    }
}

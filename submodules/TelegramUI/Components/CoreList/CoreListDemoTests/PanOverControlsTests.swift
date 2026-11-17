import XCTest
import UIKit
@testable import CoreListDemo

/// A host may let its pan begin over a tracking control (a page whose buttons scroll with a drag, as a
/// `UIScrollView` with `canCancelContentTouches` lets them), and may ask where moving content really is (a flight
/// parks the model at its destination).
final class PanOverControlsTests: XCTestCase {
    private final class TrackingControl: UIControl {
        override var isTracking: Bool { true }
    }

    private func fixture() -> (engine: PhysicsScrollEngine, pan: UIGestureRecognizer) {
        let engine = PhysicsScrollEngine()
        engine.contentHost.frame = CGRect(x: 0, y: 0, width: 390, height: 800)
        // With no live touches the pan's location is the origin; the control covers it.
        engine.contentHost.addSubview(TrackingControl(frame: engine.contentHost.bounds))
        return (engine, engine.contentHost.gestureRecognizers![0])
    }

    func testAPanOverATrackingControlIsRefusedByDefault() {
        let (engine, pan) = fixture()
        XCTAssertFalse(engine.gestureRecognizerShouldBegin(pan))
        engine.tearDown()
    }

    func testAPanOverATrackingControlMayBeginWhenTheHostAllowsIt() {
        let (engine, pan) = fixture()
        engine.panBeginsOverControls = true
        XCTAssertTrue(engine.gestureRecognizerShouldBegin(pan))
        engine.tearDown()
    }

    private func flungEngine() -> (PhysicsScrollEngine, ScrollFlight?) {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: 0, max: nil)
        var flight: ScrollFlight?
        engine.onFlightChanged = { if let f = $0 { flight = f } }
        for state in [UIGestureRecognizer.State.began, .changed, .ended] {
            engine.applyPanUpdate(state: state, translation: .zero, velocity: CGPoint(x: 0, y: -3000),
                                  forced: false, isIndirect: false)
        }
        return (engine, flight)
    }

    func testIsMovingDuringAFlightAndNotAfterACatch() {
        let (engine, flight) = flungEngine()
        XCTAssertNotNil(flight)
        XCTAssertTrue(engine.isMoving)
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(engine.isMoving)
        engine.tearDown()
    }

    func testPresentedOffsetFollowsTheFlightNotTheParkedModel() {
        let (engine, flight) = flungEngine()
        guard let flight else { engine.tearDown(); return XCTFail("a flight") }
        let now = engine.contentHost.layer.convertTime(CACurrentMediaTime(), from: nil)
        let presented = engine.presentedOffset
        XCTAssertEqual(presented, flight.trajectory.offset(at: now - flight.beginTime), accuracy: 1.0)
        XCTAssertGreaterThan(engine.contentHost.bounds.origin.y - presented, 100.0,
                             "the model is parked at the destination, far ahead")
        engine.tearDown()
    }
}

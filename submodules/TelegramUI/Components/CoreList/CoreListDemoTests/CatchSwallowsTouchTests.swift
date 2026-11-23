import XCTest
import UIKit
@testable import CoreListDemo

/// A finger that lands on moving content (a flight or a deceleration) stops it, and the touch is the scroll's: it reaches
/// nothing in the content, as a tap on a decelerating `UIScrollView` selects nothing. The engine's forced `.began`
/// cannot guarantee that: an ancestor's interactive pop recognizer holds the pan until it fails, which a still tap
/// never makes it do before the lift (CLAUDE.md, the limbo gotcha's mirror half), and a row's own recognizers and
/// controls then took the tap. So while content moves the content host's hit test answers the host: its pan (which
/// catches) and the recognizers on it and its ancestors still see the touch; the rows do not.
final class CatchSwallowsTouchTests: XCTestCase {
    private func makeEngine(_ mode: PhysicsScrollEngine.DecelerationMode) -> (PhysicsScrollEngine, UIView) {
        let engine = PhysicsScrollEngine()
        engine.contentHost.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        engine.decelerationMode = mode
        engine.setEdges(min: nil, max: nil)
        let row = UIView()
        engine.contentHost.addSubview(row)
        return (engine, row)
    }

    private func fling(_ engine: PhysicsScrollEngine) {
        func pan(_ state: UIGestureRecognizer.State, translation: CGFloat, velocity: CGFloat) {
            engine.applyPanUpdate(state: state,
                                  translation: CGPoint(x: 0, y: translation),
                                  velocity: CGPoint(x: 0, y: velocity),
                                  forced: false, isIndirect: false)
        }
        pan(.began, translation: -20, velocity: -3000)
        pan(.changed, translation: -60, velocity: -3000)
        pan(.ended, translation: -60, velocity: -3000)
    }

    /// A hit test at the row, whatever the content's offset (the row covers what the host shows), for an event of
    /// `eventType` (a test cannot make a touch event: `UIEvent()` is not one).
    private func hit(_ engine: PhysicsScrollEngine, _ row: UIView, eventType: UIEvent.EventType?) -> UIView? {
        row.frame = engine.contentHost.bounds
        guard let host = engine.contentHost as? ContentMotionHostView else {
            XCTFail("the content host is not the engine's")
            return nil
        }
        return host.hitTest(CGPoint(x: row.frame.midX, y: row.frame.midY), with: nil, eventType: eventType)
    }

    func testAtRest_aTouchReachesTheRow() {
        let (engine, row) = self.makeEngine(.keyframe)
        XCTAssertTrue(self.hit(engine, row, eventType: .touches) === row)
        engine.tearDown()
    }

    func testDuringAFlight_aTouchReachesOnlyTheHost() {
        let (engine, row) = self.makeEngine(.keyframe)
        self.fling(engine)
        XCTAssertTrue(engine.isDecelerating, "precondition: a flight runs")
        XCTAssertTrue(self.hit(engine, row, eventType: .touches) === engine.contentHost)
        engine.tearDown()
    }

    func testDuringASteppedDeceleration_aTouchReachesOnlyTheHost() {
        let (engine, row) = self.makeEngine(.stepped)
        self.fling(engine)
        XCTAssertTrue(engine.isDecelerating, "precondition: the content decelerates")
        XCTAssertTrue(self.hit(engine, row, eventType: .touches) === engine.contentHost)
        engine.tearDown()
    }

    /// A hit test that is not a touch's (a host's own lookup, a context source, a pointer's hover) still finds the row
    /// while content moves.
    func testAHitTestWithoutATouchEvent_findsTheRow() {
        let (engine, row) = self.makeEngine(.keyframe)
        self.fling(engine)
        XCTAssertTrue(self.hit(engine, row, eventType: nil) === row)
        XCTAssertTrue(self.hit(engine, row, eventType: .hover) === row)
        engine.tearDown()
    }

    /// UIKit asks a recognizer's delegate about a touch's EVENT before the touch reaches the recognizer: its
    /// `-[UIGestureRecognizer _shouldReceiveTouch:forEvent:recognizerView:]` (UIKitCore 27) calls `_delegateShouldReceiveEvent:`
    /// (the delegate's `gestureRecognizer(_:shouldReceive: UIEvent)`), then the touch delegate, and only then does the pan
    /// get `touchesBegan` (`noteTouchDown`). The event delegate caught the flight there, so the touch-down found the
    /// content still and recorded no catch: the lift then opened the row under the finger (a chat list row, live).
    func testATouchEventAskedBeforeTheTouchDown_isStillACatch() {
        let (engine, _) = self.makeEngine(.keyframe)
        self.fling(engine)
        XCTAssertTrue(engine.isDecelerating, "precondition: a flight runs")
        XCTAssertTrue(engine.gestureRecognizer(engine.panGestureRecognizer, shouldReceive: EventOfType(.touches)))
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertTrue(engine.lastTouchCaughtMovingContent, "the touch that stopped the flight was not recorded as a catch")
        XCTAssertFalse(engine.isDecelerating, "the touch did not stop the flight")
        engine.tearDown()
    }

    /// An indirect scroll (a trackpad's fingers resting, a wheel notch) gets no touch-down: its event is the catch.
    func testAnIndirectScrollEvent_catchesTheFlight() {
        let (engine, _) = self.makeEngine(.keyframe)
        self.fling(engine)
        XCTAssertTrue(engine.isDecelerating, "precondition: a flight runs")
        XCTAssertTrue(engine.gestureRecognizer(engine.panGestureRecognizer, shouldReceive: EventOfType(.scroll)))
        XCTAssertFalse(engine.isDecelerating, "a trackpad's finger-rest did not stop the flight")
        engine.tearDown()
    }

    /// The catch stops the content: the next touch is a tap on still content and reaches the row.
    func testAfterTheCatch_theNextTouchReachesTheRow() {
        let (engine, row) = self.makeEngine(.keyframe)
        self.fling(engine)
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(engine.isDecelerating, "precondition: the touch caught the flight")
        XCTAssertTrue(self.hit(engine, row, eventType: .touches) === row)
        engine.tearDown()
    }
}

/// An event of a given type: UIKit makes none a test can construct (`UIEvent()` is not a touch event).
private final class EventOfType: UIEvent {
    private let eventType: UIEvent.EventType

    init(_ eventType: UIEvent.EventType) {
        self.eventType = eventType
        super.init()
    }

    override var type: UIEvent.EventType {
        return self.eventType
    }
}

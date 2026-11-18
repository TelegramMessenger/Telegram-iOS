import XCTest
import UIKit
@testable import CoreListDemo

/// Content springing back onto its min edge on its own (`isSpringingBackOntoMinEdge`): today's profile screen hands a
/// touch on such a pane to its own scroll view, as it did with a `UIScrollView` pane decelerating above its top, so that
/// the next drag pulls the pinned tabs back down (`PeerInfoScreen.hitTest`, 2026-11-18).
final class MinEdgeSpringBackTests: XCTestCase {
    private func engine(min: CGFloat?) -> PhysicsScrollEngine {
        let engine = PhysicsScrollEngine()
        engine.contentHost.bounds.size = CGSize(width: 390, height: 844)
        engine.decelerationMode = .keyframe
        engine.setEdges(min: min, max: 2000)
        return engine
    }

    /// A drag of `translation` points (down: positive) let go at `velocity` (points per second, the finger's).
    private func drag(_ engine: PhysicsScrollEngine, translation: CGFloat, velocity: CGFloat) {
        engine.applyPanUpdate(state: .began, translation: .zero, velocity: .zero, forced: false, isIndirect: false)
        engine.applyPanUpdate(state: .changed, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity), forced: false, isIndirect: false)
        engine.applyPanUpdate(state: .ended, translation: CGPoint(x: 0, y: translation), velocity: CGPoint(x: 0, y: velocity), forced: false, isIndirect: false)
    }

    func testContentLetGoPastItsTopSpringsBackOntoIt() {
        let engine = self.engine(min: 0)
        self.drag(engine, translation: 120, velocity: 0)
        XCTAssertTrue(engine.isMoving)
        XCTAssertLessThan(engine.presentedOffset, 0)
        XCTAssertTrue(engine.isSpringingBackOntoMinEdge)
        engine.tearDown()
    }

    func testAFlingInsideTheRangeIsNotSpringingBack() {
        let engine = self.engine(min: 0)
        engine.setOffset(800)
        self.drag(engine, translation: 0, velocity: -1500)
        XCTAssertTrue(engine.isMoving)
        XCTAssertFalse(engine.isSpringingBackOntoMinEdge)
        engine.tearDown()
    }

    func testContentAtRestIsNotSpringingBack() {
        let engine = self.engine(min: 0)
        XCTAssertFalse(engine.isSpringingBackOntoMinEdge)
        engine.tearDown()
    }

    func testACaughtSpringBackIsNotSpringingBack() {
        let engine = self.engine(min: 0)
        self.drag(engine, translation: 120, velocity: 0)
        engine.noteTouchDown(at: CACurrentMediaTime())
        XCTAssertFalse(engine.isSpringingBackOntoMinEdge)
        engine.tearDown()
    }

    func testContentWithNoMinEdgeIsNotSpringingBack() {
        let engine = self.engine(min: nil)
        self.drag(engine, translation: 120, velocity: 0)
        XCTAssertFalse(engine.isSpringingBackOntoMinEdge)
        engine.tearDown()
    }
}

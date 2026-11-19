import XCTest
import UIKit
@testable import CoreListDemo

/// A drag that begins downward with the content at its min edge is an ancestor scroll view's when the host asks for it
/// (`yieldsDownwardDragsAtMinEdge`): today's profile screen takes such a drag on a pinned tab and unpins the tabs, in one
/// gesture (the user, 2026-11-18: "I still can't scroll from media to the profile").
final class DownwardDragYieldTests: XCTestCase {
    func testADownwardDragAtTheTopYields() {
        XCTAssertTrue(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 1, y: 12), presentedOffset: 0, minEdge: 0))
    }

    func testADownwardDragWhileSpringingBackOntoTheTopYields() {
        XCTAssertTrue(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 0, y: 12), presentedOffset: -40, minEdge: 0))
    }

    func testADownwardDragBelowTheTopScrollsTheContent() {
        XCTAssertFalse(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 0, y: 12), presentedOffset: 100, minEdge: 0))
    }

    func testAnUpwardDragAtTheTopScrollsTheContent() {
        XCTAssertFalse(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 0, y: -12), presentedOffset: 0, minEdge: 0))
    }

    func testAMostlyHorizontalDragAtTheTopIsNotTheAncestors() {
        XCTAssertFalse(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 14, y: 6), presentedOffset: 0, minEdge: 0))
    }

    func testContentWithNoMinEdgeNeverYields() {
        XCTAssertFalse(PhysicsScrollEngine.yieldsDragPastMinEdge(translation: CGPoint(x: 0, y: 12), presentedOffset: 0, minEdge: nil))
    }

    func testTheEngineDoesNotYieldUnlessTheHostAsks() {
        let engine = PhysicsScrollEngine()
        XCTAssertFalse(engine.yieldsDownwardDragsAtMinEdge)
        engine.tearDown()
    }
}

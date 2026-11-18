import XCTest
import UIKit
@testable import CoreList
@testable import SparseItemGrid

/// What follows the content rides its motion (spec §2): placed from per-frame callbacks, a follower trails a
/// render-server flight by the commit's frame or two (CoreList measured up to 60 pt).
final class SparseItemGridFollowerTests: XCTestCase {
    private func fling(_ grid: SparseItemGrid, velocity: CGFloat) {
        let step: CGFloat = velocity < 0.0 ? -40.0 : 40.0
        for (state, translation) in [(UIGestureRecognizer.State.began, 0.0), (.changed, step), (.ended, step)] {
            grid.scrollEngine.applyPanUpdate(state: state, translation: CGPoint(x: 0.0, y: translation), velocity: CGPoint(x: 0.0, y: velocity), forced: false, isIndirect: false)
        }
    }

    func testTheHeaderTextRidesTheContent() {
        let (grid, _, _) = makeGrid(count: 3000, insets: UIEdgeInsets(top: 50.0, left: 0.0, bottom: 0.0, right: 0.0), headerText: "Header", testCase: self)
        guard let header = grid.headerTextView else {
            return XCTFail("a header")
        }
        XCTAssertTrue(header.superview === grid.scrollEngine.contentHost, "in the content host")
        XCTAssertEqual(header.frame.minY, 50.0 + 18.0, accuracy: 0.5, "at its content position")
        guard let first = grid.frameForItem(at: 0) else {
            return XCTFail("a layout")
        }
        XCTAssertLessThan(header.frame.maxY, first.minY + 0.5, "above the first row")
        self.fling(grid, velocity: -3000.0)
        XCTAssertTrue(grid.scrollEngine.isMoving, "non-vacuity: a flight")
        XCTAssertTrue(CATransform3DIsIdentity(header.layer.transform), "no per-frame transform")
        XCTAssertEqual(header.frame.minY, 50.0 + 18.0, accuracy: 0.5, "it stays at its content position")
        grid.scrollEngine.haltMotionInPlace()
    }

    func testAGridMirrorRepeatsAFlight() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        let mirror = SparseItemGridContentMirrorView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))
        XCTAssertTrue(grid.addContentMotionMirror(mirror))
        grid.scrollWithDelta(300.0)
        XCTAssertEqual(mirror.bounds.origin.y, 300.0, "it follows the offset")
        self.fling(grid, velocity: -3000.0)
        guard let flight = grid.scrollEngine.contentHost.layer.animation(forKey: PhysicsScrollEngine.flightKey) as? CAKeyframeAnimation else {
            return XCTFail("non-vacuity: a flight")
        }
        guard let mirrored = mirror.layer.animation(forKey: PhysicsScrollEngine.flightKey) as? CAKeyframeAnimation else {
            return XCTFail("the mirror repeats the flight")
        }
        XCTAssertEqual(mirrored.values as? [NSNumber], flight.values as? [NSNumber])
        XCTAssertEqual(mirrored.beginTime, flight.beginTime)
        grid.removeContentMotionMirror(mirror)
        XCTAssertNil(mirror.layer.animation(forKey: PhysicsScrollEngine.flightKey))
        grid.scrollEngine.haltMotionInPlace()
    }

    /// While the content moves the mirror's model sits where the flight will end (a flight parks the content host's
    /// model at its destination), so its followers would take touches where they are not drawn: the mirror passes every
    /// touch to the grid, whose engine catches the motion; at rest its followers take their own again.
    func testAMirrorPassesEveryTouchWhileTheContentMoves() {
        let (grid, _, _) = makeGrid(count: 3000, testCase: self)
        grid.scrollWithDelta(300.0)
        let mirror = SparseItemGridContentMirrorView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))
        // A follower of the content near its top (a folder tab, a map), on screen at 10…60 with the grid at 300.
        let follower = UIView(frame: CGRect(x: 10.0, y: 310.0, width: 50.0, height: 50.0))
        mirror.addSubview(follower)
        XCTAssertTrue(grid.addContentMotionMirror(mirror))
        let onFollower = CGPoint(x: follower.frame.midX, y: follower.frame.midY)
        XCTAssertTrue(mirror.hitTest(onFollower, with: nil) === follower, "at rest the follower takes its touch")
        // A fling back toward the top: the flight parks the mirror's model at 0, where the follower is drawn 300 pt lower
        // than it is now.
        self.fling(grid, velocity: 3000.0)
        XCTAssertTrue(grid.scrollEngine.isMoving, "non-vacuity: a flight")
        XCTAssertEqual(mirror.bounds.minY, 0.0, accuracy: 0.5, "non-vacuity: the model is at the destination")
        XCTAssertNil(mirror.hitTest(onFollower, with: nil), "moving, every touch is the grid's")
        grid.scrollEngine.haltMotionInPlace()
        XCTAssertTrue(mirror.hitTest(onFollower, with: nil) === follower, "at rest again")
    }

    /// The mirror passes touches through to what is under it (the grid), keeping its own followers' touches.
    func testAMirrorPassesTouchesThrough() {
        let mirror = SparseItemGridContentMirrorView(frame: CGRect(x: 0.0, y: 0.0, width: 390.0, height: 844.0))
        let follower = UIView(frame: CGRect(x: 10.0, y: 10.0, width: 50.0, height: 50.0))
        mirror.addSubview(follower)
        XCTAssertNil(mirror.hitTest(CGPoint(x: 200.0, y: 400.0), with: nil))
        XCTAssertTrue(mirror.hitTest(CGPoint(x: 20.0, y: 20.0), with: nil) === follower)
    }
}

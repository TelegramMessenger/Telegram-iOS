import XCTest
import UIKit
@testable import CoreList

/// The header baked on the page's motion (plan 3): the pass recorded at every vertex of the timeline and installed,
/// cut at a brake, re-recorded after a layout, applied when the motion ends.
final class ProfileHeaderBakeTests: XCTestCase {
    private final class Stub {
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        var scale: CGFloat = 1.0
        var passes = 0
        var events = 0

        func pass(_ state: ProfileMotionState, _ writer: ProfileMotionWriter) {
            self.passes += 1
            writer.center(self.view, CGPoint(x: 0, y: state.offset * self.scale))
            writer.alpha(self.view, state.expand)
            writer.event { self.events += 1 }
        }
    }

    private func timeline(_ offsets: [CGFloat], expand: CGFloat = 0.5) -> MotionTimeline {
        MotionTimeline(beginTime: 10.0, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0) * 0.1, channels: [$1, expand]) })
    }

    private func positions(_ view: UIView) -> [CGFloat]? {
        ((view.layer.animation(forKey: MotionFollowerSet.key(for: "position")) as? CAKeyframeAnimation)?.values as? [NSValue])?.map { $0.cgPointValue.y }
    }

    func testBakeInstallsOnTheTimelineAndRunsNoEvent() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([0, 10, 20]))
        XCTAssertTrue(bake.isBaked)
        XCTAssertEqual(self.positions(stub.view), [0, 10, 20])
        XCTAssertEqual(stub.view.layer.position.y, 20, "parked at the end")
        XCTAssertEqual(stub.passes, 3)
        XCTAssertEqual(stub.events, 0)
    }

    func testBrakeKeepsTheSharedPrefixAndRecordsOnlyTheStop() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        let full = self.timeline([0, 10, 20, 30])
        bake.bake(full)
        stub.passes = 0
        bake.brake(to: full.truncated(at: 10.15))
        XCTAssertEqual(stub.passes, 1, "only the stop's vertex is recorded")
        let values = self.positions(stub.view) ?? []
        XCTAssertEqual(values.count, 3)
        for (value, expected) in zip(values, [0.0, 10.0, 15.0] as [CGFloat]) {
            XCTAssertEqual(value, expected, accuracy: 1e-9)
        }
        XCTAssertEqual(stub.view.layer.position.y, 15, accuracy: 1e-9)
    }

    func testRebakeRecordsTheRunningTimelineWithTheNewPass() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([0, 10, 20]))
        stub.scale = 2.0
        bake.rebake()
        XCTAssertEqual(self.positions(stub.view), [0, 20, 40])
    }

    /// A catch: the engine publishes the braked flight, then at once reports the flight ended. The braked bake plays on to
    /// the stop with the content's braked flight (plan 3's final review, Important 1: removing it put the screen-fixed
    /// header at the stop a frame early, tens of points off a fast fling); the pass's events run at the stop.
    func testSettlingWhereTheBakeEndsLeavesItToFinish() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        let full = self.timeline([0, 10, 20, 30])
        bake.bake(full)
        bake.brake(to: full.truncated(at: 10.15))
        bake.settle(at: ProfileMotionState(offset: 15, expand: 0.5))
        XCTAssertFalse(bake.isBaked)
        let values = self.positions(stub.view) ?? []
        XCTAssertEqual(values.count, 3, "the cut plays on")
        XCTAssertEqual(values.last ?? .nan, 15, accuracy: 1e-9)
        XCTAssertEqual(stub.view.layer.position.y, 15, accuracy: 1e-9)
        XCTAssertEqual(stub.events, 1, "the pass's events run at the stop")
    }

    /// A halt elsewhere than where the bake ends (a programmatic stop in place): the bake is removed, as `end`.
    func testSettlingElsewhereRemovesTheBake() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([0, 10, 20]))
        bake.settle(at: ProfileMotionState(offset: 12, expand: 0.5))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
        XCTAssertEqual(stub.view.center.y, 12)
    }

    func testEndRemovesTheBakeAndAppliesAtTheState() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([0, 10, 20]))
        bake.end(at: ProfileMotionState(offset: 12, expand: 0.25))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
        XCTAssertEqual(stub.view.center, CGPoint(x: 0, y: 12))
        XCTAssertEqual(stub.view.alpha, 0.25)
        XCTAssertEqual(stub.events, 1)
    }

    func testAOneVertexTimelineAppliesAtOnce() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([42]))
        XCTAssertFalse(bake.isBaked)
        XCTAssertEqual(stub.view.center, CGPoint(x: 0, y: 42))
        XCTAssertNil(stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
    }

    func testANewBakeDropsTheOldOnesKeys() {
        let stub = Stub()
        let other = UIView()
        var writesOther = true
        let bake = ProfileHeaderBake(pass: { state, writer in
            stub.pass(state, writer)
            if writesOther {
                writer.alpha(other, state.offset / 100.0)
            }
        })
        bake.bake(self.timeline([0, 10, 20]))
        XCTAssertNotNil(other.layer.animation(forKey: MotionFollowerSet.key(for: "opacity")))
        writesOther = false
        bake.bake(self.timeline([20, 30]))
        XCTAssertNil(other.layer.animation(forKey: MotionFollowerSet.key(for: "opacity")), "a key the new pass does not write is not left playing")
    }

    /// The gifts' drops are recorded with the header into their own recording, installed with each of its installs and
    /// ended with it (the gifts' baked motion, 2026-11-18).
    func testEveryInstallAndRemovalIsReported() {
        var installs = 0
        var removals: [Bool] = []
        let bake = ProfileHeaderBake(pass: { _, _ in })
        bake.onInstall = { _ in installs += 1 }
        bake.onRemove = { isLeftToFinish in removals.append(isLeftToFinish) }
        let timeline = MotionTimeline(beginTime: 0, vertices: [.init(t: 0, channels: [0, 0]), .init(t: 0.1, channels: [10, 0])])
        bake.bake(timeline)
        bake.rebake()
        XCTAssertEqual(installs, 2)
        // A halt in place removes the bake.
        bake.end(at: ProfileMotionState(offset: 10, expand: 0))
        XCTAssertEqual(removals, [false])
        // A motion that ends where its bake ends leaves the bake to finish: over for the host too, whose own recording
        // finishes with it (the gifts' drops, 2026-11-18).
        bake.bake(timeline)
        bake.settle(at: ProfileMotionState(offset: 10, expand: 0))
        XCTAssertEqual(installs, 3)
        XCTAssertEqual(removals, [false, true])
        // Ending elsewhere than the bake ends removes it.
        bake.bake(timeline)
        bake.settle(at: ProfileMotionState(offset: 4, expand: 0))
        XCTAssertEqual(removals, [false, true, false])
    }
}

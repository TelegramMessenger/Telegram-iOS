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

    // MARK: - A launch recorded in two turns (the jump at a fling's lift, 2026-11-21)

    private final class Clock {
        var now: CFTimeInterval = 10.0
    }

    private final class Scheduler {
        var blocks: [() -> Void] = []

        func schedule(_ block: @escaping () -> Void) {
            self.blocks.append(block)
        }

        func run() {
            let blocks = self.blocks
            self.blocks = []
            blocks.forEach { $0() }
        }
    }

    /// A 1 s fling launched at 10: a vertex every 1/120 s, 2 pt apart. Its head is the 31 vertices up to 0.25 s.
    private func fling() -> MotionTimeline {
        MotionTimeline(beginTime: 10.0, vertices: (0 ..< 120).map { MotionTimeline.Vertex(t: Double($0) / 120.0, channels: [CGFloat($0) * 2.0, 0.5]) })
    }

    private func makeStaged(_ stub: Stub, clock: Clock, scheduler: Scheduler) -> ProfileHeaderBake {
        ProfileHeaderBake(staging: MotionBakeStaging(now: { [clock] in clock.now }, scheduleAfterCommit: scheduler.schedule), pass: stub.pass)
    }

    func testALaunchPastTheHorizonRecordsItsHeadNowAndTheWholeAfterTheCommit() {
        let stub = Stub()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStaged(stub, clock: clock, scheduler: scheduler)
        var installs = 0
        bake.onInstall = { _ in installs += 1 }
        bake.bake(self.fling())
        XCTAssertEqual(stub.passes, 31, "the launching turn records the head alone")
        let head = self.positions(stub.view) ?? []
        XCTAssertEqual(head.count, 31)
        XCTAssertEqual(installs, 1)
        XCTAssertTrue(bake.isBaked)
        scheduler.run()
        let whole = self.positions(stub.view) ?? []
        XCTAssertEqual(whole.count, 120, "the whole flight after the commit")
        XCTAssertEqual(Array(whole.prefix(31)), head, "on the head's own vertices: the swap is exact")
        XCTAssertEqual(installs, 2, "the drops install the whole with it")
        XCTAssertEqual(stub.view.layer.position.y, 238, "parked at the rest")
    }

    func testABrakeDuringTheHeadKeepsItsPrefixAndDropsTheTail() {
        let stub = Stub()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStaged(stub, clock: clock, scheduler: scheduler)
        let whole = self.fling()
        bake.bake(whole)
        stub.passes = 0
        clock.now = 10.03
        bake.brake(to: whole.truncated(at: 10.05))
        XCTAssertEqual(stub.passes, 1, "only the stop's vertex is recorded")
        let braked = self.positions(stub.view) ?? []
        XCTAssertEqual(braked.count, 7)
        scheduler.run()
        XCTAssertEqual(self.positions(stub.view) ?? [], braked, "the braked recording stays")
    }

    func testARebakeDuringTheHeadRecordsTheWholeMotion() {
        // A layout in the head's window: the bake's motion is the whole flight, not the head it installed.
        let stub = Stub()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStaged(stub, clock: clock, scheduler: scheduler)
        bake.bake(self.fling())
        clock.now = 10.1
        stub.scale = 2.0
        bake.rebake()
        let values = self.positions(stub.view) ?? []
        XCTAssertEqual(values.count, 120)
        XCTAssertEqual(values.last ?? 0.0, 476.0, accuracy: 1e-9)
        scheduler.run()
        XCTAssertEqual(self.positions(stub.view) ?? [], values, "the head's tail no longer runs")
    }

    func testSettleWhileTheTailIsPendingEndsTheBake() {
        // The head's models are parked at its last pose, not at the rest.
        let stub = Stub()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStaged(stub, clock: clock, scheduler: scheduler)
        var removals: [Bool] = []
        bake.onRemove = { removals.append($0) }
        bake.bake(self.fling())
        bake.settle(at: ProfileMotionState(offset: 238, expand: 0.5))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positions(stub.view))
        XCTAssertEqual(removals, [false])
        XCTAssertEqual(stub.view.layer.position.y, 238)
        scheduler.run()
        XCTAssertNil(self.positions(stub.view))
    }
}

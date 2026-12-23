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
        bake.bake(self.timeline([0, 10, 20]), clock: nil)
        XCTAssertTrue(bake.isBaked)
        XCTAssertEqual(self.positions(stub.view), [0, 10, 20])
        XCTAssertEqual(stub.view.layer.position.y, 20, "parked at the end")
        XCTAssertEqual(stub.passes, 3)
        XCTAssertEqual(stub.events, 0)
    }

    /// The page's flight is timed on its content host, 1000 s ahead of the header's clock here: each recorded layer gets
    /// the begin time in its own time, through a re-record and a brake's cut. Real times: Core Animation clamps a time
    /// before a layer's own start to 0.
    func testARecordingBeginsOnThePagesClock_inEachLayersOwnTime() {
        let stub = Stub()
        let contentParent = CALayer()
        contentParent.timeOffset = 1000.0
        let clock = CALayer()
        contentParent.addSublayer(clock)
        let media = CACurrentMediaTime()
        let launch = clock.convertTime(media, from: nil)
        let full = MotionTimeline(beginTime: launch, vertices: self.timeline([0, 10, 20, 30]).vertices)
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(full, clock: clock)
        func beginTime() -> CFTimeInterval {
            return stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position"))?.beginTime ?? 0.0
        }
        XCTAssertEqual(beginTime(), media, accuracy: 1e-6)
        bake.rebake()
        XCTAssertEqual(beginTime(), media, accuracy: 1e-6)
        bake.brake(to: full.truncated(at: launch + 0.15), clock: clock)
        XCTAssertEqual(beginTime(), media, accuracy: 1e-6)
        bake.end(at: ProfileMotionState(channels: [15.0, 0.5]))
    }

    func testBrakeKeepsTheSharedPrefixAndRecordsOnlyTheStop() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        let full = self.timeline([0, 10, 20, 30])
        bake.bake(full, clock: nil)
        stub.passes = 0
        bake.brake(to: full.truncated(at: 10.15), clock: nil)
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
        bake.bake(self.timeline([0, 10, 20]), clock: nil)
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
        bake.bake(full, clock: nil)
        bake.brake(to: full.truncated(at: 10.15), clock: nil)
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
        bake.bake(self.timeline([0, 10, 20]), clock: nil)
        bake.settle(at: ProfileMotionState(offset: 12, expand: 0.5))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(stub.view.layer.animation(forKey: MotionFollowerSet.key(for: "position")))
        XCTAssertEqual(stub.view.center.y, 12)
    }

    func testEndRemovesTheBakeAndAppliesAtTheState() {
        let stub = Stub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([0, 10, 20]), clock: nil)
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
        bake.bake(self.timeline([42]), clock: nil)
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
        bake.bake(self.timeline([0, 10, 20]), clock: nil)
        XCTAssertNotNil(other.layer.animation(forKey: MotionFollowerSet.key(for: "opacity")))
        writesOther = false
        bake.bake(self.timeline([20, 30]), clock: nil)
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
        bake.bake(timeline, clock: nil)
        bake.rebake()
        XCTAssertEqual(installs, 2)
        // A halt in place removes the bake.
        bake.end(at: ProfileMotionState(offset: 10, expand: 0))
        XCTAssertEqual(removals, [false])
        // A motion that ends where its bake ends leaves the bake to finish: over for the host too, whose own recording
        // finishes with it (the gifts' drops, 2026-11-18).
        bake.bake(timeline, clock: nil)
        bake.settle(at: ProfileMotionState(offset: 10, expand: 0))
        XCTAssertEqual(installs, 3)
        XCTAssertEqual(removals, [false, true])
        // Ending elsewhere than the bake ends removes it.
        bake.bake(timeline, clock: nil)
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
        bake.bake(self.fling(), clock: nil)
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
        bake.bake(whole, clock: nil)
        stub.passes = 0
        clock.now = 10.03
        bake.brake(to: whole.truncated(at: 10.05), clock: nil)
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
        bake.bake(self.fling(), clock: nil)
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
        bake.bake(self.fling(), clock: nil)
        bake.settle(at: ProfileMotionState(offset: 238, expand: 0.5))
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positions(stub.view))
        XCTAssertEqual(removals, [false])
        XCTAssertEqual(stub.view.layer.position.y, 238)
        scheduler.run()
        XCTAssertNil(self.positions(stub.view))
    }

    // MARK: - A key keeps keyframes only where its value changes (record only where the header changes, 2026-11-21)

    private func animation(_ view: UIView, _ keyPath: String) -> CAKeyframeAnimation? {
        view.layer.animation(forKey: MotionFollowerSet.key(for: keyPath)) as? CAKeyframeAnimation
    }

    /// The value a keyframe animation plays at `t` seconds after its begin (linear or discrete, as Core Animation does).
    private func played(_ animation: CAKeyframeAnimation, at t: Double, _ value: (Any) -> CGFloat) -> CGFloat {
        let keyTimes = (animation.keyTimes ?? []).map { $0.doubleValue * animation.duration }
        let values = (animation.values ?? []).map(value)
        guard let next = keyTimes.firstIndex(where: { $0 > t + 1e-12 }) else { return values.last ?? 0.0 }
        if next == 0 { return values[0] }
        let a = next - 1
        if animation.calculationMode == .discrete { return values[a] }
        let f = CGFloat((t - keyTimes[a]) / (keyTimes[next] - keyTimes[a]))
        return values[a] + (values[next] - values[a]) * f
    }

    func testARunOfEqualValuesKeepsOnlyItsEnds() {
        // The header settles past its fold: its pose holds while the page goes on.
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let bake = ProfileHeaderBake(pass: { state, writer in
            writer.center(view, CGPoint(x: 0, y: min(state.offset, 30)))
        })
        bake.bake(self.timeline([0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100]), clock: nil)
        guard let anim = self.animation(view, "position") else { return XCTFail("installed") }
        XCTAssertEqual((anim.values as? [NSValue])?.map { $0.cgPointValue.y }, [0, 10, 20, 30, 30])
        let keyTimes = (anim.keyTimes ?? []).map(\.doubleValue)
        XCTAssertEqual(keyTimes.count, 5)
        for (keyTime, expected) in zip(keyTimes, [0.0, 0.1, 0.2, 0.3, 1.0]) {
            XCTAssertEqual(keyTime, expected, accuracy: 1e-9)
        }
        XCTAssertEqual(anim.duration, 1.0, accuracy: 1e-12)
        XCTAssertEqual(view.layer.position.y, 30, "parked at the end")
    }

    func testACompressedKeyPlaysTheSameValueAtEveryVertex() {
        // A key held at its start, changing, then held again: every vertex plays what was recorded there.
        let view = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let recorded: (CGFloat) -> CGFloat = { offset in max(20, min(offset, 60)) }
        let bake = ProfileHeaderBake(pass: { state, writer in
            writer.center(view, CGPoint(x: 0, y: recorded(state.offset)))
            writer.hidden(view, state.offset >= 50)
        })
        let offsets: [CGFloat] = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100]
        bake.bake(self.timeline(offsets), clock: nil)
        guard let position = self.animation(view, "position"), let hidden = self.animation(view, "hidden") else { return XCTFail("installed") }
        XCTAssertLessThan(position.values?.count ?? 0, offsets.count)
        XCTAssertEqual(hidden.values?.count, 4, "the start, the last false, the first true, the end")
        for (index, offset) in offsets.enumerated() {
            let t = Double(index) * 0.1
            XCTAssertEqual(self.played(position, at: t, { ($0 as! NSValue).cgPointValue.y }), recorded(offset), accuracy: 1e-9, "position at vertex \(index)")
            XCTAssertEqual(self.played(hidden, at: t, { CGFloat(($0 as! NSNumber).doubleValue) }), offset >= 50 ? 1 : 0, "hidden at vertex \(index)")
        }
    }

    // MARK: - The header carries the scroll for its children (2026-11-22)

    /// The header's shape: a child's screen pose rides the page up to a lock at 30, then holds (a title docked in the bar).
    /// Without the carry the child adds the scroll (`S + offset`, its place in the content); with it the parent's bounds
    /// origin is `-offset` and the child records `S` alone.
    private final class CarryStub {
        let parent = UIView(frame: CGRect(x: 0, y: 0, width: 300, height: 400))
        let child = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        let lock: CGFloat = 30
        let rest: CGFloat = 100

        init() {
            self.parent.addSubview(self.child)
        }

        func screenY(_ offset: CGFloat) -> CGFloat {
            self.rest - min(max(offset, 0), self.lock)
        }

        func pass(_ state: ProfileMotionState, _ writer: ProfileMotionWriter) {
            writer.center(self.child, CGPoint(x: 5, y: self.screenY(state.offset)))
            writer.boundsOriginY(self.parent, -state.offset)
        }
    }

    func testACarriedChildPlaysItsOldPlaceInTheContentAtEveryVertex() {
        let stub = CarryStub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        let offsets: [CGFloat] = [0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100]
        bake.bake(self.timeline(offsets), clock: nil)
        guard let child = self.animation(stub.child, "position"), let parent = self.animation(stub.parent, "bounds") else {
            return XCTFail("installed")
        }
        XCTAssertEqual(child.values?.count, 5, "the ramp to the lock and the end: the docked run compresses")
        XCTAssertEqual(parent.values?.count, offsets.count, "the carry changes at every vertex")
        for (index, offset) in offsets.enumerated() {
            let t = Double(index) * 0.1
            let childY = self.played(child, at: t, { ($0 as! NSValue).cgPointValue.y })
            let originY = self.played(parent, at: t, { ($0 as! NSValue).cgRectValue.minY })
            XCTAssertEqual(childY - originY, stub.screenY(offset) + offset, accuracy: 1e-9, "the child's place in the content at vertex \(index)")
        }
        XCTAssertEqual(stub.parent.bounds, CGRect(x: 0, y: -100, width: 300, height: 400), "the parent's model parked at the end, its size kept")
    }

    func testAChildDockedThroughoutInstallsNoAnimation() {
        let stub = CarryStub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        bake.bake(self.timeline([200, 260, 320, 380]), clock: nil)
        XCTAssertNil(self.animation(stub.child, "position"), "past the lock the child holds its screen pose")
        XCTAssertEqual(stub.child.layer.position, CGPoint(x: 5, y: 70))
        XCTAssertEqual(self.animation(stub.parent, "bounds")?.values?.count, 4)
    }

    func testABrakeKeepsTheCarryOnTheSharedPrefix() {
        let stub = CarryStub()
        let bake = ProfileHeaderBake(pass: stub.pass)
        let full = self.timeline([0, 10, 20, 30, 40])
        bake.bake(full, clock: nil)
        bake.brake(to: full.truncated(at: 10.25), clock: nil)
        guard let parent = self.animation(stub.parent, "bounds"), let child = self.animation(stub.child, "position") else {
            return XCTFail("installed")
        }
        let origins = (parent.values as? [NSValue])?.map { $0.cgRectValue.minY } ?? []
        XCTAssertEqual(origins.count, 4)
        for (origin, expected) in zip(origins, [0.0, -10.0, -20.0, -25.0] as [CGFloat]) {
            XCTAssertEqual(origin, expected, accuracy: 1e-9)
        }
        let childY = self.played(child, at: 0.25, { ($0 as! NSValue).cgPointValue.y })
        XCTAssertEqual(childY, stub.screenY(25), accuracy: 1e-9)
        XCTAssertEqual(stub.parent.bounds.minY, -25, accuracy: 1e-9)
    }
}

import XCTest
import UIKit
import CoreList
import MotionBake

final class MotionBakeTests: XCTestCase {
    private final class FakeHeader {
        let root = CALayer()
        let child = CALayer()
        var late: CALayer?
        var base: CGFloat = 100.0
        var declines = false
        var addsLateLayerBelow: CGFloat?
        var calls: [(CGFloat, MotionBake.PassMode)] = []

        init() {
            self.root.addSublayer(self.child)
        }

        func pass(_ offset: CGFloat, _ mode: MotionBake.PassMode) -> Bool {
            self.calls.append((offset, mode))
            if self.declines {
                return false
            }
            if mode == .events {
                return true
            }
            self.child.position = CGPoint(x: 10.0, y: self.base - min(offset, 54.0))
            if let threshold = self.addsLateLayerBelow, offset < threshold, self.late == nil {
                let late = CALayer()
                late.position = CGPoint(x: 1.0, y: 2.0)
                self.root.addSublayer(late)
                self.late = late
            }
            return true
        }

        func count(_ mode: MotionBake.PassMode) -> Int {
            return self.calls.filter { $0.1 == mode }.count
        }
    }

    private func makeBake(_ header: FakeHeader) -> MotionBake {
        return MotionBake(
            roots: { [header.root] },
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            pass: { [header] offset, mode in header.pass(offset, mode) }
        )
    }

    private func timeline(_ offsets: [CGFloat], step: Double = 0.1, beginTime: CFTimeInterval = 100.0) -> MotionTimeline {
        return MotionTimeline(beginTime: beginTime, vertices: offsets.enumerated().map { MotionTimeline.Vertex(t: Double($0.offset) * step, channels: [$0.element]) })
    }

    private func positionAnimation(_ layer: CALayer) -> CAKeyframeAnimation? {
        return layer.animation(forKey: MotionFollowerSet.key(for: "position")) as? CAKeyframeAnimation
    }

    private func ys(_ animation: CAKeyframeAnimation?) -> [CGFloat] {
        return (animation?.values as? [NSValue])?.map { $0.cgPointValue.y } ?? []
    }

    /// The content's clock under a superlayer with a time offset of its own: `offset` seconds from media time.
    private func contentClock(offset: CFTimeInterval) -> (parent: CALayer, clock: CALayer) {
        let parent = CALayer()
        parent.timeOffset = offset
        let clock = CALayer()
        parent.addSublayer(clock)
        return (parent, clock)
    }

    func test_aRecordingBeginsOnTheContentsClock_inEachLayersOwnTime() {
        // A flight launched now on the content's clock, which runs 1000 s ahead of the header's (media time). Times are
        // real ones: Core Animation clamps a time before a layer's own start to 0.
        let header = FakeHeader()
        let content = self.contentClock(offset: 1000.0)
        let bake = self.makeBake(header)
        let media = CACurrentMediaTime()
        let launch = content.clock.convertTime(media, from: nil)
        XCTAssertEqual(launch - media, 1000.0, accuracy: 1e-6, "non-vacuity: the clocks differ")
        bake.bake(self.timeline([120, 80, 40, 0], beginTime: launch), clock: content.clock)
        XCTAssertEqual(self.positionAnimation(header.child)?.beginTime ?? 0.0, media, accuracy: 1e-6)
        // A re-record keeps the motion's clock.
        bake.rebake()
        XCTAssertEqual(self.positionAnimation(header.child)?.beginTime ?? 0.0, media, accuracy: 1e-6)
        // A brake names its own: nil is media time.
        bake.brake(to: self.timeline([120, 80, 40, 30], beginTime: launch), clock: nil)
        XCTAssertEqual(self.positionAnimation(header.child)?.beginTime ?? 0.0, launch, accuracy: 1e-6)
    }

    func test_theDefaultStaging_judgesALaunchOnTheContentsClock() {
        // The content's clock is 1000 s behind media time: a flight launched now there began "1000 s ago" in media
        // time, which would not be a launch, so its head would not be split off.
        let header = FakeHeader()
        let content = self.contentClock(offset: -1000.0)
        let bake = self.makeBake(header)
        let now = content.clock.convertTime(CACurrentMediaTime(), from: nil)
        let launch = MotionTimeline(beginTime: now, vertices: self.underTheFold().vertices)
        bake.bake(launch, clock: content.clock)
        // The head reaches 0.25 s past now, which is a moment after the launch here: 31 vertices and the next. On media
        // time the whole flight would be recorded at once.
        XCTAssertLessThan(header.count(.record), 120, "the launching turn records the head alone")
        XCTAssertGreaterThanOrEqual(header.count(.record), 31)
        bake.end(at: 0.0)
    }

    func test_bake_recordsTheVerticesWhereThePoseChanges_withKinkInserted() {
        // 120 and 80 hold the fold's pose (input 54) up to the kink at 54: the run keeps only its ends.
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]), clock: nil)
        XCTAssertTrue(bake.isBaked)
        let values = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(values, [46, 46, 60, 100, 120, 100])
        XCTAssertEqual(bake.timeline?.vertices.count, 6)
        XCTAssertEqual(bake.timeline?.vertices.map { $0.channels[0] }, [120, 54, 40, 0, -20, 0])
        // The model is parked at the final state.
        XCTAssertEqual(header.child.position.y, 100.0, accuracy: 0.001)
    }

    func test_bake_passesOncePerRunOfEqualInputs() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 90, 60, 40]), clock: nil)
        XCTAssertEqual(header.count(.record), 2)
    }

    func test_bake_aboveTheFoldRecordsNothing() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([300, 200, 120]), clock: nil)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.count(.record), 0)
        XCTAssertEqual(header.count(.apply), 1)
        XCTAssertEqual(header.calls.last?.0, 120)
    }

    func test_bake_layerCreatedMidRecordingIsHiddenBefore() {
        let header = FakeHeader()
        header.addsLateLayerBelow = 10.0
        let bake = self.makeBake(header)
        bake.bake(self.timeline([60, 30, 5, 0]), clock: nil)
        guard let late = header.late else {
            XCTFail("no late layer")
            return
        }
        let hidden = late.animation(forKey: MotionFollowerSet.key(for: "hidden")) as? CAKeyframeAnimation
        XCTAssertEqual((hidden?.values as? [NSNumber])?.map(\.boolValue), [true, true, true, false, false])
        XCTAssertFalse(late.isHidden)
    }

    func test_brake_installsTheBrakedTimeline() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]), clock: nil)
        bake.brake(to: self.timeline([120, 80, 40, 30]), clock: nil)
        XCTAssertTrue(bake.isBaked)
        XCTAssertEqual(bake.timeline?.vertices.map { $0.channels[0] }, [120, 54, 40, 30])
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)).last ?? 0.0, 70.0, accuracy: 0.001)
    }

    func test_settle_atTheFinalStateKeepsTheBake() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]), clock: nil)
        bake.settle(at: 0.0)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNotNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.calls.last?.0, 0.0)
        XCTAssertTrue(header.calls.last?.1 == .apply)
    }

    func test_settle_elsewhereRemovesTheBake() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]), clock: nil)
        bake.settle(at: 30.0)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.child.position.y, 70.0, accuracy: 0.001)
    }

    func test_tick_runsEventsAtTheTimelineState() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([60, 0], step: 1.0, beginTime: 100.0), clock: nil)
        bake.tick(at: 100.5)
        XCTAssertTrue(header.calls.last?.1 == .events)
        XCTAssertEqual(header.calls.last?.0 ?? 0.0, 30.0, accuracy: 0.001)
    }

    func test_rebake_recordsWithTheCurrentPass() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]), clock: nil)
        header.base = 200.0
        bake.rebake()
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)).last ?? 0.0, 200.0, accuracy: 0.001)
    }

    func test_declinedPassBakesNothing() {
        let header = FakeHeader()
        header.declines = true
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0]), clock: nil)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
    }

    func test_excludedSubtreeIsNotCaptured() {
        let header = FakeHeader()
        let inner = CALayer()
        let innerChild = CALayer()
        inner.addSublayer(innerChild)
        header.root.addSublayer(inner)
        let bake = MotionBake(
            roots: { [header.root] },
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            excludedSubtrees: { [inner] },
            pass: { [header] offset, mode in
                // The excluded layer's own frame is recorded; what is inside it is not.
                inner.position = CGPoint(x: 0.0, y: offset)
                innerChild.position = CGPoint(x: 0.0, y: offset)
                return header.pass(offset, mode)
            }
        )
        bake.bake(self.timeline([120, 80, 40, 0]), clock: nil)
        XCTAssertNotNil(self.positionAnimation(inner))
        XCTAssertNil(self.positionAnimation(innerChild))
        XCTAssertNotNil(self.positionAnimation(header.child))
    }

    func test_lastCostIsReported() {
        let header = FakeHeader()
        let bake = self.makeBake(header)
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]), clock: nil)
        XCTAssertEqual(bake.lastCost?.vertices, 6, "the keyframes recorded")
        XCTAssertEqual(bake.lastCost?.passes, 5)
        XCTAssertGreaterThanOrEqual(bake.lastCost?.milliseconds ?? -1.0, 0.0)
        // The main thread's own CPU time: what the budget measures, whatever else the machine runs.
        XCTAssertGreaterThan(bake.lastCost?.cpuMilliseconds ?? -1.0, 0.0)
        XCTAssertLessThanOrEqual(bake.lastCost?.cpuMilliseconds ?? 1.0e9, (bake.lastCost?.milliseconds ?? 0.0) + 1.0)
        // Where it went: the passes, the captures, the install (main-thread CPU).
        guard let breakdown = bake.lastCostBreakdown else {
            XCTFail("no breakdown")
            return
        }
        XCTAssertGreaterThan(breakdown.pass, 0.0)
        XCTAssertGreaterThan(breakdown.capture, 0.0)
        XCTAssertGreaterThanOrEqual(breakdown.install, 0.0)
        XCTAssertLessThanOrEqual(breakdown.pass + breakdown.capture + breakdown.install, (bake.lastCost?.cpuMilliseconds ?? 0.0) + 0.5)
    }

    /// The thread CPU clock read lower after a capture than before it on an iPhone 11 on iOS 17.5.1, and the unsigned
    /// difference trapped (an arithmetic overflow in `record`: a pull at the top of chat list v2 crashed, #344).
    func test_cpuClockGoingBackwardsCostsNothing() {
        let header = FakeHeader()
        // Each read 1 ms lower than the one before it.
        var cpuTime: UInt64 = 1_000_000_000
        let bake = MotionBake(
            roots: { [header.root] },
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            threadCPUTime: {
                cpuTime -= 1_000_000
                return cpuTime
            },
            pass: { [header] offset, mode in header.pass(offset, mode) }
        )
        bake.bake(self.timeline([120, 80, 40, 0, -20, 0]), clock: nil)
        XCTAssertTrue(bake.isBaked, "the recording is made")
        XCTAssertNotNil(self.positionAnimation(header.child))
        XCTAssertEqual(bake.lastCost?.passes, 5)
        XCTAssertEqual(bake.lastCost?.cpuMilliseconds, 0.0)
        guard let breakdown = bake.lastCostBreakdown else {
            XCTFail("no breakdown")
            return
        }
        XCTAssertEqual(breakdown.pass, 0.0)
        XCTAssertEqual(breakdown.capture, 0.0)
        XCTAssertEqual(breakdown.install, 0.0)
    }

    // MARK: - A run of equal inputs recorded by its ends (the cost of a fling's header, 2026-11-21)

    /// The animation's keyframes as (time after its begin, value), so recordings compare by when, not by index.
    private func keyframes(_ animation: CAKeyframeAnimation?) -> [(t: Double, y: CGFloat)] {
        guard let animation, let keyTimes = animation.keyTimes else {
            return []
        }
        return zip(keyTimes, self.ys(animation)).map { (Double(truncating: $0) * animation.duration, $1) }
    }

    func test_aRunOfEqualInputs_keepsOnlyItsEnds() {
        // A fling from far down to the top: the header holds the fold's pose until the kink at 54.
        let header = FakeHeader()
        let bake = self.makeBake(header)
        let timeline = self.timeline([200, 180, 160, 140, 120, 100, 80, 60, 40, 20], step: 0.1)
        bake.bake(timeline, clock: nil)
        let frames = self.keyframes(self.positionAnimation(header.child))
        XCTAssertEqual(frames.map(\.y), [46, 46, 60, 80])
        XCTAssertEqual(frames[0].t, 0.0, accuracy: 1e-9)
        XCTAssertEqual(frames[1].t, 0.7 + 0.1 * 6.0 / 20.0, accuracy: 1e-9, "the kink, where 60 -> 40 crosses 54")
        XCTAssertEqual(frames[2].t, 0.8, accuracy: 1e-9)
        XCTAssertEqual(frames[3].t, 0.9, accuracy: 1e-9)
        XCTAssertEqual(header.count(.record), 3, "one pass per distinct input")
    }

    func test_aRunOfEqualInputs_playsTheSamePoseAsEveryVertex() {
        // Every vertex's pose, recorded or not, is where the kept keyframes put it.
        let header = FakeHeader()
        let bake = self.makeBake(header)
        let offsets: [CGFloat] = [200, 180, 160, 140, 120, 100, 80, 60, 40, 20]
        bake.bake(self.timeline(offsets, step: 0.1), clock: nil)
        let frames = self.keyframes(self.positionAnimation(header.child))
        func played(_ t: Double) -> CGFloat {
            guard let next = frames.firstIndex(where: { $0.t >= t - 1e-12 }) else { return frames.last!.y }
            if next == 0 { return frames[0].y }
            let a = frames[next - 1], b = frames[next]
            return a.y + (b.y - a.y) * CGFloat((t - a.t) / (b.t - a.t))
        }
        for (index, offset) in offsets.enumerated() {
            XCTAssertEqual(played(Double(index) * 0.1), 100.0 - min(offset, 54.0), accuracy: 1e-9, "vertex \(index)")
        }
    }

    // MARK: - A launch recorded in two turns (the jump at a fling's lift, 2026-11-21)

    private final class Clock {
        var now: CFTimeInterval = 100.0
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

    private func makeStagedBake(_ header: FakeHeader, clock: Clock, scheduler: Scheduler) -> MotionBake {
        return MotionBake(
            roots: { [header.root] },
            inputKey: { min($0, 54.0) },
            kinks: { [54.0, 0.0] },
            staging: MotionBakeStaging(now: { [clock] in clock.now }, scheduleAfterCommit: scheduler.schedule),
            pass: { [header] offset, mode in header.pass(offset, mode) }
        )
    }

    /// A fling launched at 100: a vertex every 1/120 s, the offset going from `from` by `step` each.
    private func fling(from: CGFloat, step: CGFloat, count: Int) -> MotionTimeline {
        return MotionTimeline(beginTime: 100.0, vertices: (0 ..< count).map { MotionTimeline.Vertex(t: Double($0) / 120.0, channels: [from + step * CGFloat($0)]) })
    }

    /// 1 s under the fold (every vertex its own input): the head is the 31 vertices up to 0.25 s.
    private func underTheFold() -> MotionTimeline {
        return self.fling(from: 50.0, step: -0.2, count: 120)
    }

    func test_aLaunchPastTheHorizon_recordsItsHeadNow_andTheWholeAfterTheCommit() {
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        bake.bake(self.underTheFold(), clock: nil)
        XCTAssertEqual(header.count(.record), 31, "the launching turn records the head alone")
        let head = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(head.count, 31)
        XCTAssertEqual(scheduler.blocks.count, 1)
        scheduler.run()
        let whole = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(whole.count, 120, "the whole flight after the commit")
        XCTAssertEqual(Array(whole.prefix(31)), head, "on the head's own vertices: the swap is exact")
        XCTAssertEqual(header.child.position.y, 100.0 - (50.0 - 0.2 * 119.0), accuracy: 0.001, "parked at the rest")
        XCTAssertEqual((self.positionAnimation(header.child)?.beginTime ?? 0.0), 100.0, "on the flight's begin time")
    }

    func test_aHeadOnOnePose_stillRecordsTheWholeFlightInTheTail() {
        // A fling that starts with the header folded and reaches it later (toward the top): its head holds one pose.
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        bake.bake(self.fling(from: 200.0, step: -1.5, count: 120), clock: nil)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.count(.record), 0)
        scheduler.run()
        XCTAssertNotNil(self.positionAnimation(header.child), "the tail still records where the header unfolds")
        XCTAssertEqual(header.child.position.y, 100.0 - (200.0 - 1.5 * 119.0), accuracy: 0.001)
    }

    func test_endBeforeTheTail_cancelsIt() {
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        bake.bake(self.underTheFold(), clock: nil)
        bake.end(at: 40.0)
        let records = header.count(.record)
        scheduler.run()
        XCTAssertEqual(header.count(.record), records)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.child.position.y, 60.0, accuracy: 0.001)
    }

    func test_aBrakeBeforeTheTail_replacesIt() {
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        let whole = self.underTheFold()
        bake.bake(whole, clock: nil)
        clock.now = 100.03
        let braked = whole.truncated(at: 100.05)
        bake.brake(to: braked, clock: nil)
        let afterBrake = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(afterBrake.count, braked.vertices.count)
        scheduler.run()
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)), afterBrake, "the braked recording stays")
    }

    func test_settleWhileTheTailIsPending_endsTheBake() {
        // The head's models are parked at its last pose, not at the rest.
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        let whole = self.underTheFold()
        bake.bake(whole, clock: nil)
        let rest = whole.finalState[0]
        bake.settle(at: rest)
        XCTAssertFalse(bake.isBaked)
        XCTAssertNil(self.positionAnimation(header.child))
        XCTAssertEqual(header.child.position.y, 100.0 - rest, accuracy: 0.001)
        scheduler.run()
        XCTAssertNil(self.positionAnimation(header.child))
    }

    func test_tickDuringTheHead_readsTheWholeMotion() {
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        bake.bake(self.underTheFold(), clock: nil)
        bake.tick(at: 100.5)
        XCTAssertTrue(header.calls.last?.1 == .events)
        XCTAssertEqual(header.calls.last?.0 ?? 0.0, 50.0 - 0.2 * 60.0, accuracy: 0.001)
    }

    func test_rebakeDuringTheHead_recordsTheWholeMotion() {
        // A layout in the head's window: the bake's motion is the whole flight, not the head it installed.
        let header = FakeHeader()
        let clock = Clock()
        let scheduler = Scheduler()
        let bake = self.makeStagedBake(header, clock: clock, scheduler: scheduler)
        bake.bake(self.underTheFold(), clock: nil)
        clock.now = 100.1
        header.base = 200.0
        bake.rebake()
        let values = self.ys(self.positionAnimation(header.child))
        XCTAssertEqual(values.count, 120)
        XCTAssertEqual(values.last ?? 0.0, 200.0 - (50.0 - 0.2 * 119.0), accuracy: 0.001)
        scheduler.run()
        XCTAssertEqual(self.ys(self.positionAnimation(header.child)), values, "the head's tail no longer runs")
    }
}

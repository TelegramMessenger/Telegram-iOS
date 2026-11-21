import XCTest
import UIKit
@testable import CoreListDemo

/// A recording of a motion that starts now is made in two turns (the jump at a fling's lift, 2026-11-21): the head in the
/// turn that launches it, so that turn commits in time for its first frame, and the whole timeline after that commit.
final class MotionBakeStagingTests: XCTestCase {
    /// Vertices every 1/120 s from `beginTime`, as a flight's are.
    private func timeline(count: Int, beginTime: CFTimeInterval = 10.0) -> MotionTimeline {
        MotionTimeline(beginTime: beginTime, vertices: (0 ..< count).map { MotionTimeline.Vertex(t: Double($0) / 120.0, channels: [CGFloat($0) * 4.0]) })
    }

    private final class Scheduler {
        var blocks: [() -> Void] = []

        func schedule(_ block: @escaping () -> Void) {
            self.blocks.append(block)
        }

        func runAll() {
            let blocks = self.blocks
            self.blocks = []
            blocks.forEach { $0() }
        }
    }

    private func staging(now: CFTimeInterval, scheduler: Scheduler) -> MotionBakeStaging {
        MotionBakeStaging(now: { now }, scheduleAfterCommit: scheduler.schedule)
    }

    // MARK: - prefix(reaching:)

    func testPrefixEndsAtTheFirstVertexAtOrAfterTheTime() {
        let whole = self.timeline(count: 10)
        let prefix = whole.prefix(reaching: 10.0 + 3.5 / 120.0)
        XCTAssertEqual(prefix.beginTime, 10.0)
        XCTAssertEqual(prefix.vertices.map(\.t), whole.vertices[0 ... 4].map(\.t), "an exact prefix: no interpolated vertex")
        XCTAssertEqual(whole.prefix(reaching: 10.0 + 4.0 / 120.0).vertices.count, 5, "a vertex at the time ends it")
    }

    func testPrefixReachingTheEndIsTheWholeTimeline() {
        let whole = self.timeline(count: 10)
        XCTAssertEqual(whole.prefix(reaching: 10.0 + 9.0 / 120.0).vertices.count, 10)
        XCTAssertEqual(whole.prefix(reaching: 20.0).vertices.count, 10)
    }

    // MARK: - stage

    func testALaunchPastTheHorizonRecordsItsHeadNowAndTheWholeAfterTheCommit() {
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.002, scheduler: scheduler)
        let whole = self.timeline(count: 240)                 // a 2 s fling
        var tails = 0
        let now = staging.stage(whole, tail: { tails += 1 })
        let reach = 10.002 + MotionBakeStaging.horizon
        XCTAssertLessThan(now.vertices.count, whole.vertices.count)
        XCTAssertGreaterThanOrEqual(now.beginTime + now.duration, reach - 1e-9, "the head reaches the horizon")
        XCTAssertLessThan(now.beginTime + now.vertices[now.vertices.count - 2].t, reach, "and stops at the first vertex there")
        XCTAssertTrue(staging.isTailPending)
        XCTAssertEqual(tails, 0, "nothing more in the launching turn")
        XCTAssertEqual(scheduler.blocks.count, 1)
        scheduler.runAll()
        XCTAssertEqual(tails, 1)
        XCTAssertFalse(staging.isTailPending)
    }

    func testALaunchWithinTheHorizonIsRecordedWholeAtOnce() {
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.0, scheduler: scheduler)
        let whole = self.timeline(count: 20)                  // 0.16 s
        XCTAssertEqual(staging.stage(whole, tail: { XCTFail("no tail") }).vertices.count, 20)
        XCTAssertFalse(staging.isTailPending)
        XCTAssertTrue(scheduler.blocks.isEmpty)
    }

    func testATimelineThatBeganEarlierIsRecordedWhole() {
        // A splice's republication, a layout's re-record, a brake: the content is already moving, and a head would
        // replace a whole recording with a shorter one.
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.5, scheduler: scheduler)
        let whole = self.timeline(count: 240)
        XCTAssertEqual(staging.stage(whole, tail: { XCTFail("no tail") }).vertices.count, 240)
        XCTAssertFalse(staging.isTailPending)
        XCTAssertTrue(scheduler.blocks.isEmpty)
    }

    func testTheTailRunsInOneTransaction() {
        // The pass a tail records opens a transaction at every vertex; outside one of its own each would commit to the
        // render server by itself.
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.0, scheduler: scheduler)
        var inside: Bool?
        let _ = staging.stage(self.timeline(count: 240), tail: {
            inside = CATransaction.value(forKey: MotionBakeStaging.tailTransactionKey) as? Bool
        })
        scheduler.runAll()
        XCTAssertEqual(inside, true)
        XCTAssertNil(CATransaction.value(forKey: MotionBakeStaging.tailTransactionKey) as? Bool, "and it is closed after")
    }

    func testCancelDropsThePendingTail() {
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.0, scheduler: scheduler)
        let _ = staging.stage(self.timeline(count: 240), tail: { XCTFail("cancelled") })
        staging.cancel()
        XCTAssertFalse(staging.isTailPending)
        scheduler.runAll()
    }

    func testANewStageDropsTheEarlierTail() {
        let scheduler = Scheduler()
        let staging = self.staging(now: 10.0, scheduler: scheduler)
        var second = 0
        let _ = staging.stage(self.timeline(count: 240), tail: { XCTFail("replaced") })
        let _ = staging.stage(self.timeline(count: 200), tail: { second += 1 })
        scheduler.runAll()
        XCTAssertEqual(second, 1)
    }

    // MARK: - afterCommit

    func testAfterCommitRunsInALaterTurnNeverTheCurrentOne() {
        var ran = false
        MotionBakeStaging.afterCommit { ran = true }
        XCTAssertFalse(ran)
        let deadline = Date().addingTimeInterval(1.0)
        while !ran && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertTrue(ran)
    }
}

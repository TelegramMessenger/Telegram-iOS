import Foundation
import XCTest
import BroadcastPlayback
import BroadcastRunnerCore
import BroadcastRunnerHarness

final class RunnerEnvironmentTests: XCTestCase {
    // A server whose answers come late, so a test can stop the environment while they are on their way.
    private final class SlowServer: RunnerServer {
        let delay: Double

        init(delay: Double) {
            self.delay = delay
        }

        func fetch(_ request: BroadcastPartRequest, unified: Bool) -> RunnerFetchResult {
            Thread.sleep(forTimeInterval: self.delay)
            return RunnerFetchResult(status: 0, responseMs: 1000, data: Data(count: 10))
        }

        func edgeMs(unified: Bool) -> Int64 {
            Thread.sleep(forTimeInterval: self.delay)
            return 5000
        }
    }

    func testFetchStatusesMapToOutcomes() {
        let video = BroadcastPartRequest(timestampMs: 5000, kind: .video(channelId: 2, quality: .medium))
        XCTAssertEqual(
            RunnerEnvironment.outcome(for: RunnerFetchResult(status: 0, responseMs: 7250, data: Data(count: 300)), request: video),
            .data(bytes: 300, responseTimestamp: 7.25, info: BroadcastPartInfo())
        )
        XCTAssertEqual(RunnerEnvironment.outcome(for: RunnerFetchResult(status: 1, responseMs: 7250, data: nil), request: video), .notReady)
        XCTAssertEqual(
            RunnerEnvironment.outcome(for: RunnerFetchResult(status: 2, responseMs: 7250, data: nil), request: video),
            .resyncNeeded(responseTimestamp: 7.25)
        )
        XCTAssertEqual(RunnerEnvironment.outcome(for: RunnerFetchResult(status: 3, responseMs: 7250, data: nil), request: video), .rejoinNeeded)
    }

    func testAudioInfoComesFromThePart() throws {
        let ssrcs: [UInt32] = [11, 12]
        var length = 0
        let bytes = "{\"1\":\"ep-a\",\"4\":\"ep-b\"}".withCString { json in
            return BroadcastRunnerHarnessTestAudioPart(ssrcs, Int32(ssrcs.count), json, &length)
        }
        let part = try XCTUnwrap(bytes)
        let data = Data(bytes: part, count: length)
        BroadcastRunnerHarnessFree(part)

        let request = BroadcastPartRequest(timestampMs: 3000, kind: .audio)
        XCTAssertEqual(RunnerEnvironment.info(for: request, data: data), BroadcastPartInfo(videoChannels: ["ep-a": 2, "ep-b": 5], audioDurationMs: 1000))
        // Only audio parts carry the map.
        XCTAssertEqual(RunnerEnvironment.info(for: BroadcastPartRequest(timestampMs: 3000, kind: .video(channelId: 2, quality: .full)), data: data), BroadcastPartInfo())
    }

    func testAnswersAfterStopAreDropped() {
        let queue = DispatchQueue(label: "runner-test.controller")
        let environment = RunnerEnvironment(queue: queue, server: SlowServer(delay: 0.2), format: .listener)
        let noAnswer = expectation(description: "no answer after stop")
        noAnswer.isInverted = true
        let scheduledAfterStop = expectation(description: "no scheduled action after stop")
        scheduledAfterStop.isInverted = true
        queue.sync {
            let _ = environment.loadPart(BroadcastPartRequest(timestampMs: 1000, kind: .audio), progress: { _ in }, completion: { _ in
                noAnswer.fulfill()
            })
            let _ = environment.requestLiveEdge(completion: { _ in
                noAnswer.fulfill()
            })
            let _ = environment.schedule(after: 0.1, {
                scheduledAfterStop.fulfill()
            })
            environment.stop()
        }
        wait(for: [noAnswer, scheduledAfterStop], timeout: 0.6)
        queue.sync {
            XCTAssertTrue(environment.parts.isEmpty)
        }
    }

    func testCancelledLoadsAreDropped() {
        let queue = DispatchQueue(label: "runner-test.controller")
        let environment = RunnerEnvironment(queue: queue, server: SlowServer(delay: 0.1), format: .listener)
        let noAnswer = expectation(description: "no answer after cancel")
        noAnswer.isInverted = true
        let answered = expectation(description: "the other load answers")
        queue.sync {
            let cancelled = environment.loadPart(BroadcastPartRequest(timestampMs: 1000, kind: .audio), progress: { _ in }, completion: { _ in
                noAnswer.fulfill()
            })
            let _ = environment.loadPart(BroadcastPartRequest(timestampMs: 2000, kind: .audio), progress: { _ in }, completion: { outcome in
                XCTAssertEqual(outcome, .data(bytes: 10, responseTimestamp: 1.0, info: BroadcastPartInfo()))
                answered.fulfill()
            })
            cancelled.cancel()
        }
        wait(for: [noAnswer, answered], timeout: 0.5)
        queue.sync {
            XCTAssertEqual(Set(environment.parts.keys), [BroadcastPartRequest(timestampMs: 2000, kind: .audio)])
        }
    }

    // The listener's rejoin is the app's: the call's requestCall sets `none` without keep, then the broadcast join
    // sets `broadcast` again, after the CLI's two round trips.
    func testASessionRejoinSetsNoneThenBroadcastAfterTwiceTheRoundTrip() {
        var scheduled: [(delay: Double, action: () -> Void)] = []
        var modes: [(BroadcastHandoffCoordinator.Mode, Bool)] = []
        let rejoin = RunnerRejoin.session(delayMs: 2 * 120, schedule: { delay, action in
            scheduled.append((delay, action))
        }, setMode: { mode, keep in
            modes.append((mode, keep))
        })

        rejoin.requested()
        XCTAssertEqual(rejoin.count, 1)
        XCTAssertEqual(scheduled.map(\.delay), [0.24])
        XCTAssertTrue(modes.isEmpty)

        scheduled[0].action()
        XCTAssertEqual(modes.map(\.0), [.none, .broadcast])
        XCTAssertEqual(modes.map(\.1), [false, false])
    }

    func testRejoinWaitsTwiceTheRoundTrip() {
        // A fake clock: the scheduled actions wait here until the test runs them.
        var scheduled: [(delay: Double, action: () -> Void)] = []
        var rejoined = 0
        let rejoin = RunnerRejoin(delayMs: 2 * 120, schedule: { delay, action in
            scheduled.append((delay, action))
        }, rejoined: {
            rejoined += 1
        })

        rejoin.requested()
        XCTAssertEqual(rejoin.count, 1)
        XCTAssertEqual(scheduled.map(\.delay), [0.24])
        XCTAssertEqual(rejoined, 0)

        scheduled[0].action()
        XCTAssertEqual(rejoined, 1)
    }
}

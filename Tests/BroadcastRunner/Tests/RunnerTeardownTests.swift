import Foundation
import XCTest
import BroadcastPlayback
import HLSPlayback
import BroadcastRunnerCore
import BroadcastRunnerHarness

// What may still reach the C handles once the runner stops. Finish releases the audio core and the harness right after
// the teardown, so nothing that starts later may touch them. A player that stops resets the core, as the app's will:
// a play announced ahead and never reached would otherwise be reached by the next session.
final class RunnerTeardownTests: XCTestCase {
    private final class CountingServer: RunnerServer {
        private let lock = NSLock()
        private var count = 0

        var calls: Int {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            return self.count
        }

        private func called() {
            self.lock.lock()
            self.count += 1
            self.lock.unlock()
        }

        func fetch(_ request: BroadcastPartRequest, unified: Bool) -> RunnerFetchResult {
            self.called()
            return RunnerFetchResult(status: 1, responseMs: 1000, data: nil)
        }

        func edgeMs(unified: Bool) -> Int64 {
            self.called()
            return 5000
        }
    }

    private func audioPart() throws -> Data {
        let ssrcs: [UInt32] = [11, 12]
        var length = 0
        let bytes = "{\"1\":\"ep-a\",\"4\":\"ep-b\"}".withCString { json in
            return BroadcastRunnerHarnessTestAudioPart(ssrcs, Int32(ssrcs.count), json, &length)
        }
        let part = try XCTUnwrap(bytes)
        let data = Data(bytes: part, count: length)
        BroadcastRunnerHarnessFree(part)
        return data
    }

    // A closed gate (the session stopped, keeping the core or not) drops audio still decoding: its enqueue would land
    // after Finish released the core.
    func testAudioStillDecodingWhenTheGateClosesNeverReachesTheCore() throws {
        let queue = DispatchQueue(label: "runner-test.controller")
        let decodeQueue = DispatchQueue(label: "runner-test.decode")
        var enqueued: [Int64] = []
        let platform = RunnerPlatform(queue: queue, server: CountingServer(), core: nil, video: nil, decodeQueue: decodeQueue, enqueue: { _, timestampMs in
            enqueued.append(timestampMs)
            return true
        }, requestRejoin: {})
        let data = try self.audioPart()
        let gate = BroadcastAudioHandover.Gate()
        let handover = BroadcastAudioHandover(handOver: { _, _ in }, gate: gate)
        queue.sync {
            platform.handOverAudio(segmentTimestampMs: 4000, data: data, gate: gate)
        }
        decodeQueue.sync {}
        queue.sync {
            XCTAssertEqual(enqueued, [4000])
        }

        decodeQueue.suspend()
        queue.sync {
            platform.handOverAudio(segmentTimestampMs: 5000, data: data, gate: gate)
            handover.close()
        }
        decodeQueue.resume()
        decodeQueue.sync {}
        queue.sync {
            XCTAssertEqual(enqueued, [4000])
        }
    }

    // The teardown keeps the core: the session stops with `keepingAudio`, so nothing is reset or deactivated until
    // Finish stops the device.
    func testTheTeardownLeavesTheCoreActive() {
        let queue = DispatchQueue(label: "runner-test.controller")
        var resets = 0
        var deactivations = 0
        let platform = RunnerPlatform(queue: queue, server: CountingServer(), core: nil, video: nil, enqueue: { _, _ in true }, requestRejoin: {})
        platform.onCoreCall = { call in
            switch call {
            case .reset:
                resets += 1
            case .setActive(false):
                deactivations += 1
            default:
                break
            }
        }
        let session = BroadcastListenerSession(platform: platform, bandwidthStore: HLSBandwidthStore())
        queue.sync {
            session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
            platform.stop()
            session.stop(keepingAudio: true)
        }
        queue.sync {
            XCTAssertEqual(resets, 0)
            XCTAssertEqual(deactivations, 0)
        }
    }

    func testPlatformLoadsNotStartedWhenStoppedNeverReachTheServer() {
        let queue = DispatchQueue(label: "runner-test.controller")
        let fetchQueue = DispatchQueue(label: "runner-test.fetch", attributes: .concurrent)
        let server = CountingServer()
        let platform = RunnerPlatform(queue: queue, server: server, core: nil, video: nil, fetchQueue: fetchQueue, enqueue: { _, _ in true }, requestRejoin: {})
        fetchQueue.suspend()
        queue.sync {
            let _ = platform.loadPart(BroadcastPartRequest(timestampMs: 1000, kind: .audio), completion: { _, _ in })
            let _ = platform.requestLiveEdge(completion: { _ in })
            platform.stop()
        }
        fetchQueue.resume()
        fetchQueue.sync(flags: .barrier) {}
        XCTAssertEqual(server.calls, 0)
    }

    func testLoadsNotStartedWhenStoppedNeverReachTheServer() {
        let queue = DispatchQueue(label: "runner-test.controller")
        let fetchQueue = DispatchQueue(label: "runner-test.fetch", attributes: .concurrent)
        let server = CountingServer()
        let environment = RunnerEnvironment(queue: queue, server: server, format: .listener, fetchQueue: fetchQueue)
        // Held back, as by a busy thread pool: they start only after the teardown, when the harness may be gone.
        fetchQueue.suspend()
        queue.sync {
            let _ = environment.loadPart(BroadcastPartRequest(timestampMs: 1000, kind: .audio), progress: { _ in }, completion: { _ in })
            let _ = environment.requestLiveEdge(completion: { _ in })
            environment.stop()
        }
        fetchQueue.resume()
        fetchQueue.sync(flags: .barrier) {}
        XCTAssertEqual(server.calls, 0)
    }
}

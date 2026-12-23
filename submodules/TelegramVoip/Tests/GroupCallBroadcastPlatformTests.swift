import Foundation
import XCTest
import SwiftSignalKit
import TgVoipWebrtc
import BroadcastPlayback
import TelegramVoip

// The listener session's platform inside the call context: once closed (the call leaves, the context is torn down),
// nothing reaches the session, the core or the freed context.
final class GroupCallBroadcastPlatformTests: XCTestCase {
    func testAClosedPlatformDropsLateAnswersAndAudio() throws {
        let queue = Queue()
        let decodeQueue = DispatchQueue(label: "test.broadcast-decode")
        let core = BroadcastAudioCoreCreate()
        defer {
            BroadcastAudioCoreRelease(core)
        }
        let source = GroupCallBroadcastFetcherTests.FakeSource()
        let fetcher = GroupCallBroadcastFetcher(source: source)
        let enqueued = Atomic<[Int64]>(value: [])
        let platform = GroupCallBroadcastPlatform(queue: queue, audioCore: core, fetcher: { fetcher }, videoOutput: GroupCallBroadcastVideoOutput(), rejoinNeeded: {}, decodeQueue: decodeQueue, enqueue: { _, timestampMs in
            let _ = enqueued.modify { $0 + [timestampMs] }
            return true
        })
        let audio = try BroadcastPartTestData.fixture("listener-audio", "ogg", in: GroupCallBroadcastPlatformTests.self)
        let gate = BroadcastAudioHandover.Gate()

        // Open: a hand-over decodes and enqueues.
        queue.sync {
            platform.handOverAudio(segmentTimestampMs: 4000, data: audio, gate: gate)
        }
        decodeQueue.sync {}
        queue.sync {}
        XCTAssertEqual(enqueued.with { $0 }, [4000])

        // A load in flight and a hand-over still decoding when the platform closes.
        let answered = Atomic<Int>(value: 0)
        queue.sync {
            let _ = platform.loadPart(BroadcastPartRequest(timestampMs: 5000, kind: .audio), completion: { _, _ in
                let _ = answered.modify { $0 + 1 }
            })
        }
        decodeQueue.suspend()
        queue.sync {
            platform.handOverAudio(segmentTimestampMs: 5000, data: audio, gate: gate)
            platform.close()
        }
        source.requests.last?.completion(BroadcastPartResponse(timestampMilliseconds: 5000, responseTimestamp: 7.0, status: .success, data: audio))
        decodeQueue.resume()
        decodeQueue.sync {}
        queue.sync {}
        XCTAssertEqual(answered.with { $0 }, 0)
        XCTAssertEqual(enqueued.with { $0 }, [4000])
    }
}

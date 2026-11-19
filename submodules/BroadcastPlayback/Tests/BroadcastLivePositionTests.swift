import Foundation
import XCTest
@testable import BroadcastPlayback

// Values from hls.js v1.7.3 `src/controller/latency-controller.ts`, with a 1 s target duration and our edge never late
// (`edgeStalled` 0):
//   targetLatency    = liveSyncDurationCount × targetduration + min(stallCount × liveSyncOnStallIncrease, targetduration)
//   liveSyncPosition = min(max(edge − totalduration, edge − targetLatency), edge − targetduration)
// Hand-derived rather than generated: `LevelDetails.age` reads the clock, and the formulas are three min/max terms.
final class BroadcastLivePositionTests: XCTestCase {
    func testTargetLatencyGrowsOnceAfterAStall() {
        XCTAssertEqual(BroadcastLivePosition.targetLatencyMs(liveSyncDurationCount: 3.0, stallCount: 0, liveSyncOnStallIncrease: 1.0), 3000)
        XCTAssertEqual(BroadcastLivePosition.targetLatencyMs(liveSyncDurationCount: 3.0, stallCount: 1, liveSyncOnStallIncrease: 1.0), 4000)
        XCTAssertEqual(BroadcastLivePosition.targetLatencyMs(liveSyncDurationCount: 3.0, stallCount: 4, liveSyncOnStallIncrease: 1.0), 4000)
    }

    func testLiveSyncPositionIsClampedToTheWindowAndOnePartBeforeTheEdge() {
        XCTAssertEqual(BroadcastLivePosition.liveSyncPositionMs(edgeMs: 100_500, targetLatencyMs: 3000, windowMs: 30_000), 97_500)
        XCTAssertEqual(BroadcastLivePosition.liveSyncPositionMs(edgeMs: 100_500, targetLatencyMs: 500, windowMs: 30_000), 99_500)
        XCTAssertEqual(BroadcastLivePosition.liveSyncPositionMs(edgeMs: 100_500, targetLatencyMs: 3000, windowMs: 2000), 98_500)
    }

    func testPartTimestampFloorsToTheGrid() {
        XCTAssertEqual(BroadcastLivePosition.partTimestamp(containing: 97_500), 97_000)
        XCTAssertEqual(BroadcastLivePosition.partTimestamp(containing: 97_000), 97_000)
        XCTAssertEqual(BroadcastLivePosition.partTimestamp(containing: -500), -1000)
    }

    func testTheStreamEdgeIsTheNewestPartsEnd() {
        XCTAssertEqual(BroadcastLivePosition.edgeMs(format: .unified, reportedMs: 100_000), 101_000)
        XCTAssertEqual(BroadcastLivePosition.edgeMs(format: .listener, reportedMs: 100_500), 100_500)
    }
}

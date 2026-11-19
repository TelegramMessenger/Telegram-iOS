import Foundation
import XCTest
import BroadcastPlayback

// Where a stream's part plays in ChunkMediaPlayerV2 (its `offsetTime`): AAC frames do not end on the second, so a part
// directly after the last one placed starts where that part's audio ended.
final class BroadcastStreamTimelineTests: XCTestCase {
    func testConsecutivePartsChainOnAudioDuration() {
        var timeline = BroadcastStreamTimeline()
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_000_000, audioDurationSeconds: 1.02), 1_700_000_000.0, accuracy: 1e-9)
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_001_000, audioDurationSeconds: 0.98), 1_700_000_001.02, accuracy: 1e-9)
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_002_000, audioDurationSeconds: 1.0), 1_700_000_002.0, accuracy: 1e-9)
    }

    func testAPartAfterAGapOrWithoutAudioRestarts() {
        var timeline = BroadcastStreamTimeline()
        let _ = timeline.offset(timestampMs: 1_700_000_000_000, audioDurationSeconds: 1.02)
        // A jump: the part after the gap starts at its own timestamp.
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_005_000, audioDurationSeconds: nil), 1_700_000_005.0, accuracy: 1e-9)
        // The part before it had no audio: its own timestamp too.
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_006_000, audioDurationSeconds: 1.0), 1_700_000_006.0, accuracy: 1e-9)
        XCTAssertEqual(timeline.offset(timestampMs: 1_700_000_007_000, audioDurationSeconds: 1.0), 1_700_000_007.0, accuracy: 1e-9)
    }
}

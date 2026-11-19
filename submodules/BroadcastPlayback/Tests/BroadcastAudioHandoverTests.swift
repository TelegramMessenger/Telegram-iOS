import Foundation
import XCTest
import BroadcastPlayback

// Listener audio into the audio core: each segment's audio part is handed over once, nothing after the gate closes,
// and a stop empties the core (the environment contract's reset on stop).
final class BroadcastAudioHandoverTests: XCTestCase {
    private func segments() -> (first: BroadcastSegment, again: BroadcastSegment, primary: BroadcastPartRequest, thumbnail: BroadcastPartRequest, full: BroadcastPartRequest) {
        let primary = BroadcastPartRequest(timestampMs: 4000, kind: .audio)
        let thumbnail = BroadcastPartRequest(timestampMs: 4000, kind: .video(channelId: 2, quality: .thumbnail))
        let full = BroadcastPartRequest(timestampMs: 4000, kind: .video(channelId: 2, quality: .full))
        let info = BroadcastPartInfo(videoChannels: ["ep-a": 2], audioDurationMs: 1000)
        let first = BroadcastSegment(timestampMs: 4000, primary: primary, video: ["ep-a": thumbnail], info: info)
        let again = BroadcastSegment(timestampMs: 4000, primary: primary, video: ["ep-a": full], info: info)
        return (first, again, primary, thumbnail, full)
    }

    func testARedeliveredSegmentEnqueuesItsAudioOnce() {
        var handedOver: [Int64] = []
        let audio = BroadcastAudioHandover(handOver: { timestampMs, _ in
            handedOver.append(timestampMs)
        })
        let (first, again, primary, thumbnail, full) = self.segments()

        audio.deliver(first, data: [primary: Data(count: 100), thumbnail: Data(count: 50)])
        audio.deliver(again, data: [primary: Data(count: 100), full: Data(count: 500)])
        XCTAssertEqual(handedOver, [4000])

        // A dropped audio part delivered again after a resync is new audio for the core.
        audio.discard([primary])
        audio.deliver(first, data: [primary: Data(count: 100), thumbnail: Data(count: 50)])
        XCTAssertEqual(handedOver, [4000, 4000])
    }

    func testAClosedHandoverHandsNothingOverAndLeavesTheCore() {
        var handedOver: [Int64] = []
        var resets = 0
        let gate = BroadcastAudioHandover.Gate()
        let audio = BroadcastAudioHandover(handOver: { timestampMs, _ in
            handedOver.append(timestampMs)
        }, resetCore: {
            resets += 1
        }, gate: gate)
        let (first, _, primary, thumbnail, _) = self.segments()

        audio.close()
        XCTAssertTrue(gate.isClosed)
        audio.deliver(first, data: [primary: Data(count: 100), thumbnail: Data(count: 50)])
        XCTAssertEqual(handedOver, [])
        // The core keeps playing what it has until the device stops.
        XCTAssertEqual(resets, 0)
    }

    func testStopClosesAndResetsTheCoreOnce() {
        var handedOver: [Int64] = []
        var resets = 0
        let gate = BroadcastAudioHandover.Gate()
        let audio = BroadcastAudioHandover(handOver: { timestampMs, _ in
            handedOver.append(timestampMs)
        }, resetCore: {
            resets += 1
        }, gate: gate)
        let (first, _, primary, thumbnail, _) = self.segments()

        audio.stop()
        XCTAssertTrue(gate.isClosed)
        XCTAssertEqual(resets, 1)
        audio.deliver(first, data: [primary: Data(count: 100), thumbnail: Data(count: 50)])
        XCTAssertEqual(handedOver, [])
    }
}

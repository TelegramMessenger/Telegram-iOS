import Foundation
import QuartzCore
import XCTest
import SwiftSignalKit
import BroadcastPlayback
@testable import TelegramVoip

// Listener video as the app shows it: one decoder per endpoint, a part opened when its segment is delivered, frames out
// as `VideoFrameData` for the endpoint once its segment plays.
final class GroupCallBroadcastVideoOutputTests: XCTestCase {
    func testAPlayedPartsFramesReachItsEndpoint() throws {
        // A one-second H.264 slice, 320×180 (BroadcastMedia/Tests/fixtures).
        let slice = try BroadcastPartTestData.fixture("h264", "mp4", in: GroupCallBroadcastVideoOutputTests.self)
        let part = BroadcastPartTestData.header(endpointId: "ep-0") + slice
        let audio = BroadcastPartRequest(timestampMs: 5000, kind: .audio)
        let video = BroadcastPartRequest(timestampMs: 5000, kind: .video(channelId: 1, quality: .full))
        let segment = BroadcastSegment(timestampMs: 5000, primary: audio, video: ["ep-0": video], info: BroadcastPartInfo(videoChannels: ["ep-0": 1], audioDurationMs: 1000))

        let output = GroupCallBroadcastVideoOutput()
        let received = self.expectation(description: "a frame for ep-0")
        received.assertForOverFulfill = false
        let size = Atomic<(Int, Int)?>(value: nil)
        let disposable = output.video(endpointId: "ep-0").start(next: { frame in
            let _ = size.swap((frame.width, frame.height))
            received.fulfill()
        })
        let otherDisposable = output.video(endpointId: "ep-1").start(next: { _ in
            XCTFail("ep-1 has no part")
        })

        output.deliver(segment, data: [video: part])
        output.play(segmentTimestampMs: 5000, hostTime: CACurrentMediaTime(), offsetMs: 0)
        self.wait(for: [received], timeout: 2.0)
        let frameSize = size.with { $0 }
        XCTAssertEqual(frameSize?.0, 320)
        XCTAssertEqual(frameSize?.1, 180)

        output.stop()
        disposable.dispose()
        otherDisposable.dispose()
    }

    // A tile scrolled away stops being requested, so its parts stop coming: once the playhead is past its last part, its
    // decoder, queue and 60 Hz timer go (Plan 6's final review). Requested again, it comes back on the same subscription.
    func testAnEndpointNoLongerDeliveredIsRetired() throws {
        let slice = try BroadcastPartTestData.fixture("h264", "mp4", in: GroupCallBroadcastVideoOutputTests.self)
        func segment(_ timestampMs: Int64, _ endpointIds: [String]) -> (BroadcastSegment, [BroadcastPartRequest: Data]) {
            var video: [String: BroadcastPartRequest] = [:]
            var data: [BroadcastPartRequest: Data] = [:]
            var channels: [String: Int32] = [:]
            for (index, endpointId) in endpointIds.enumerated() {
                let request = BroadcastPartRequest(timestampMs: timestampMs, kind: .video(channelId: Int32(index + 1), quality: .full))
                video[endpointId] = request
                data[request] = BroadcastPartTestData.header(endpointId: endpointId) + slice
                channels[endpointId] = Int32(index + 1)
            }
            let audio = BroadcastPartRequest(timestampMs: timestampMs, kind: .audio)
            return (BroadcastSegment(timestampMs: timestampMs, primary: audio, video: video, info: BroadcastPartInfo(videoChannels: channels, audioDurationMs: 1000)), data)
        }

        let output = GroupCallBroadcastVideoOutput()
        let received = self.expectation(description: "a frame for ep-1 after it came back")
        received.assertForOverFulfill = false
        let comeBack = Atomic<Bool>(value: false)
        let disposable = output.video(endpointId: "ep-1").start(next: { _ in
            if comeBack.with({ $0 }) {
                received.fulfill()
            }
        })

        let now = CACurrentMediaTime()
        let first = segment(5000, ["ep-0", "ep-1"])
        output.deliver(first.0, data: first.1)
        output.play(segmentTimestampMs: 5000, hostTime: now - 3.0, offsetMs: 0)
        XCTAssertEqual(output.endpointIds, ["ep-0", "ep-1"])

        // ep-1 is no longer requested.
        let second = segment(6000, ["ep-0"])
        output.deliver(second.0, data: second.1)
        output.play(segmentTimestampMs: 6000, hostTime: now - 1.0, offsetMs: 0)
        // The next play is announced ahead; 6000 plays now, and ep-1's last part (5000) is behind it.
        output.play(segmentTimestampMs: 7000, hostTime: now + 10.0, offsetMs: 0)
        XCTAssertEqual(output.endpointIds, ["ep-0"])

        // Requested again: a new decoder for the same subscription.
        let _ = comeBack.swap(true)
        let third = segment(8000, ["ep-0", "ep-1"])
        output.deliver(third.0, data: third.1)
        XCTAssertEqual(output.endpointIds, ["ep-0", "ep-1"])
        output.play(segmentTimestampMs: 8000, hostTime: CACurrentMediaTime(), offsetMs: 0)
        self.wait(for: [received], timeout: 2.0)

        output.stop()
        disposable.dispose()
    }
}

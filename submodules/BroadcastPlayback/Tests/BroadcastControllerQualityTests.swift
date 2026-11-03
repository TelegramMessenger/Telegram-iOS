import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

// Quality in the controller: the estimate it samples, the levels it chooses, abandon and the in-place update. Edge
// 100 500 ms: the start position is 97 500.
final class BroadcastControllerQualityTests: XCTestCase {
    private func make(_ configuration: BroadcastPlaybackController.Configuration = BroadcastPlaybackController.Configuration(), store: HLSBandwidthStore = HLSBandwidthStore()) -> (ScriptedEnvironment, BroadcastPlaybackController) {
        let environment = ScriptedEnvironment()
        let controller = BroadcastPlaybackController(format: .listener, environment: environment, bandwidthStore: store, configuration: configuration)
        return (environment, controller)
    }

    private func audio(_ timestampMs: Int64) -> BroadcastPartRequest {
        return BroadcastPartRequest(timestampMs: timestampMs, kind: .audio)
    }

    private func video(_ timestampMs: Int64, _ channelId: Int32, _ quality: BroadcastQuality) -> BroadcastPartRequest {
        return BroadcastPartRequest(timestampMs: timestampMs, kind: .video(channelId: channelId, quality: quality))
    }

    private func tile(_ endpointId: String, _ maxQuality: BroadcastQuality) -> BroadcastVideoChannelRequest {
        return BroadcastVideoChannelRequest(endpointId: endpointId, minQuality: .thumbnail, maxQuality: maxQuality)
    }

    // A store whose one sample reads `bitsPerSecond`.
    private func store(bitsPerSecond: Double) -> HLSBandwidthStore {
        let store = HLSBandwidthStore()
        let _ = store.sample(durationMs: 1000.0, bytes: Int64(bitsPerSecond / 8.0), networkClass: .unknown, defaultEstimate: 500_000.0, now: 0.0)
        return store
    }

    // With no estimator on the class: the network class changed under the first loads, so their samples are dropped.
    func testWithoutAnEstimateEveryChannelLoadsAtItsCeiling() {
        let store = HLSBandwidthStore()
        let (env, controller) = self.make(store: store)
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail), self.tile("ep-1", .medium), self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        controller.setNetworkClass(HLSNetworkClass("wifi"))
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1, "ep-1": 2, "ep-2": 3]))
        XCTAssertEqual(Array(env.pendingRequests.dropFirst(2)), [self.video(99_000, 1, .thumbnail), self.video(99_000, 2, .medium), self.video(99_000, 3, .full)])
        XCTAssertEqual(controller.quality(endpointId: "ep-2"), .full)
        XCTAssertNil(store.estimator(for: HLSNetworkClass("wifi")))
    }

    func testOneSamplePerSegmentChargesOnlyItsDataResponses() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-1", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        // 97 000 opened the link's busy period (issued with nothing in flight): one TTFB (100 ms, the default) comes off.
        env.advance(by: 0.2)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-1": 2]))
        XCTAssertEqual(controller.samples.count, 1)
        XCTAssertEqual(controller.samples[0].durationMs, 100.0, accuracy: 1e-6)
        XCTAssertEqual(controller.samples[0].bytes, 12_300)
        // 98 000 was issued behind 97 000: charged from 97 000's end, nothing comes off.
        env.advance(by: 0.1)
        env.complete(self.audio(98_000), env.data())
        XCTAssertEqual(controller.samples[1].durationMs, 100.0, accuracy: 1e-6)
        // 99 000's video answers NotReady once; that answer is not charged.
        env.advance(by: 0.1)
        env.complete(self.video(99_000, 2, .thumbnail), .notReady)
        env.advance(by: 0.3)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-1": 2]))
        env.advance(by: 0.2)
        env.complete(self.video(99_000, 2, .thumbnail), env.videoData(bytes: 60_000))
        XCTAssertEqual(controller.samples.count, 3)
        XCTAssertEqual(controller.samples[2].durationMs, 600.0, accuracy: 1e-6)
        XCTAssertEqual(controller.samples[2].bytes, 72_300)
    }

    func testASegmentOnAnIdleLinkIsSampledWithoutOneRoundTrip() {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.maxSegmentLoadsInFlight = 1
        let store = HLSBandwidthStore()
        let (env, controller) = self.make(configuration, store: store)
        controller.start()
        env.answerEdge(100_500)
        env.advance(by: 0.3)
        env.complete(self.audio(97_000), .notReady)
        XCTAssertEqual(controller.ttfbEstimateMs, 300.0, accuracy: 1e-9)
        env.advance(by: 0.1)
        env.advance(by: 0.3656)
        env.complete(self.audio(97_000), env.data())
        XCTAssertEqual(controller.samples.last?.durationMs ?? 0.0, 65.6, accuracy: 1e-6)
        XCTAssertEqual(store.estimator(for: .unknown)?.estimate ?? 0.0, 1_500_000.0, accuracy: 1.0)
    }

    func testOnlyRoundTripsOnAnIdleLinkSampleTheTTFB() {
        let (env, controller) = self.make()
        controller.start()
        env.answerEdge(100_500)
        env.advance(by: 0.3)
        // 98 000 was issued with 97 000 in flight: queued behind other bytes, not a round trip.
        env.complete(self.audio(98_000), .notReady)
        XCTAssertEqual(controller.ttfbEstimateMs, 100.0)
        env.advance(by: 0.1)
        env.complete(self.audio(97_000), .notReady)
        XCTAssertEqual(controller.ttfbEstimateMs, 400.0, accuracy: 1e-9)
    }

    // Time-only: with no progress to read, hls.js judges the load by the estimate against the buffer left. At 20 Mbit/s
    // a full part (412 500 bytes) needs 0.265 s, so once less buffer than that remains (at 1.3 s; 98 000 plays until
    // 1.5) the part is reloaded a level lower, and the estimate is reset to that level's bitrate.
    func testAbandonReloadsAVideoPartLowerWhenItWouldNotLandInTime() {
        let store = self.store(bitsPerSecond: 20_000_000.0)
        let (env, controller) = self.make(store: store)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 1.15)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        env.advance(by: 0.1)
        XCTAssertFalse(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .medium)))
        XCTAssertEqual(controller.quality(endpointId: "ep-2"), .medium)
        XCTAssertEqual(store.estimator(for: .unknown)?.estimate ?? 0.0, 1_000_000.0, accuracy: 1.0)
    }

    // An abandon resets the estimate to the lower level's bitrate (hls.js); the estimator then has no weight, but it is
    // an estimate: the next segment is chosen at it, not loaded at its ceiling. Three segments in flight, so 102 000 is
    // requested (at 2.5 s) after 100 000's full part was abandoned (at 2.3 s) and before any segment completed.
    func testAfterAnAbandonTheNextSegmentIsChosenAtTheResetEstimate() {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.maxSegmentLoadsInFlight = 3
        let store = self.store(bitsPerSecond: 20_000_000.0)
        let (env, controller) = self.make(configuration, store: store)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 2.25)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .medium)), "\(env.pendingRequests)")
        XCTAssertEqual(store.estimator(for: .unknown)?.estimate ?? 0.0, 1_000_000.0, accuracy: 1.0)
        env.advance(by: 0.2)
        XCTAssertTrue(env.pendingRequests.contains(self.video(102_000, 3, .thumbnail)), "\(env.pendingRequests)")
    }

    func testAbandonNeverRunsBeforeTheFirstPlay() {
        let store = self.store(bitsPerSecond: 20_000_000.0)
        let (env, controller) = self.make(store: store)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 3.0)
        XCTAssertTrue(env.plays.isEmpty)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertEqual(env.loads.filter({ $0.request.timestampMs == 99_000 && $0.request != self.audio(99_000) }).count, 1)
    }

    func testAudioIsNeverAbandoned() {
        let store = self.store(bitsPerSecond: 20_000_000.0)
        let (env, controller) = self.make(store: store)
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 3.0)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(env.loads.filter({ $0.request == self.audio(99_000) }).count, 1)
        XCTAssertFalse(env.loads.first(where: { $0.request == self.audio(99_000) })?.cancelled ?? true)
    }

    func testARaisedCeilingRefetchesBufferedSegmentsByEndpoint() {
        let (env, controller) = self.make(store: self.store(bitsPerSecond: 20_000_000.0))
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-0": 1]))
        // 99 000's own audio moved ep-0 to channel 5.
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-0": 5]))
        env.complete(self.video(99_000, 5, .thumbnail), env.videoData())
        XCTAssertEqual(env.deliveries.last?.video, ["ep-0": self.video(99_000, 5, .thumbnail)])
        env.advance(by: 0.1)
        controller.setRequestedVideoChannels([self.tile("ep-0", .full)])
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 5, .full)))
        env.complete(self.video(99_000, 5, .full), env.videoData(bytes: 180_000))
        XCTAssertEqual(env.deliveries.last?.timestampMs, 99_000)
        XCTAssertEqual(env.deliveries.last?.video, ["ep-0": self.video(99_000, 5, .full)])
        XCTAssertTrue(env.discards.contains(self.video(99_000, 5, .thumbnail)))
        // Once 99 000 plays it is never fetched again.
        env.advance(by: 1.5)
        XCTAssertEqual(env.plays.last?.timestampMs, 99_000)
        let loads = env.loads.filter({ $0.request.timestampMs == 99_000 }).count
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail)])
        controller.setRequestedVideoChannels([self.tile("ep-0", .full)])
        XCTAssertEqual(env.loads.filter({ $0.request.timestampMs == 99_000 }).count, loads)
    }

    func testALoweredCeilingKeepsBufferedParts() {
        let (env, controller) = self.make(store: self.store(bitsPerSecond: 20_000_000.0))
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.video(99_000, 3, .full), env.videoData(bytes: 180_000))
        let loads = env.loads.count
        controller.setRequestedVideoChannels([self.tile("ep-2", .thumbnail)])
        XCTAssertEqual(env.loads.count, loads)
        XCTAssertTrue(env.discards.isEmpty)
        env.advance(by: 0.5)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .thumbnail)))
    }

    func testARemovedEndpointsInFlightPartsAreCancelled() {
        let (env, controller) = self.make(store: self.store(bitsPerSecond: 20_000_000.0))
        controller.setRequestedVideoChannels([self.tile("ep-1", .medium), self.tile("ep-2", .medium)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-1": 2, "ep-2": 3]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-1": 2, "ep-2": 3]))
        controller.setRequestedVideoChannels([self.tile("ep-1", .medium)])
        XCTAssertTrue(env.loads.first(where: { $0.request == self.video(99_000, 3, .medium) })?.cancelled == true)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-1": 2, "ep-2": 3]))
        env.complete(self.video(99_000, 2, .medium), env.videoData())
        XCTAssertEqual(env.deliveries.last?.timestampMs, 99_000)
        XCTAssertEqual(env.deliveries.last?.video, ["ep-1": self.video(99_000, 2, .medium)])
    }
}

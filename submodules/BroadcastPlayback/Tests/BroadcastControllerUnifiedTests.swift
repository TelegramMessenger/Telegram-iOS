import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

// The controller for an RTMP stream: the player is the clock. The stream's newest part is 100 000 unless stated, so
// its edge is 101 000 and the start position 98 000.
final class BroadcastControllerUnifiedTests: XCTestCase {
    private func make(_ configuration: BroadcastPlaybackController.Configuration = BroadcastPlaybackController.Configuration(), store: HLSBandwidthStore = HLSBandwidthStore()) -> (ScriptedEnvironment, BroadcastPlaybackController) {
        let environment = ScriptedEnvironment()
        let controller = BroadcastPlaybackController(format: .unified, environment: environment, bandwidthStore: store, configuration: configuration)
        return (environment, controller)
    }

    private func part(_ timestampMs: Int64, _ quality: BroadcastQuality = .full) -> BroadcastPartRequest {
        return BroadcastPartRequest(timestampMs: timestampMs, kind: .unified(quality: quality))
    }

    // Starts and hands the player 98 000 and 99 000.
    private func started(_ configuration: BroadcastPlaybackController.Configuration = BroadcastPlaybackController.Configuration()) -> (ScriptedEnvironment, BroadcastPlaybackController) {
        let (env, controller) = self.make(configuration)
        controller.start()
        env.answerEdge(100_000)
        env.complete(self.part(98_000), env.videoData(bytes: 190_000))
        env.complete(self.part(99_000), env.videoData(bytes: 190_000))
        return (env, controller)
    }

    func testAStreamStartsTwoPartsBeforeItsNewestPartsEnd() {
        let (env, controller) = self.make()
        controller.start()
        env.answerEdge(100_000)
        XCTAssertEqual(env.loads.map(\.request), [self.part(98_000), self.part(99_000)])
        env.complete(self.part(98_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.unifiedPositions, [])
        XCTAssertTrue(env.deliveries.isEmpty)
        env.complete(self.part(99_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.unifiedPositions, [98_000])
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [98_000, 99_000])
        XCTAssertEqual(env.deliveries.map(\.primary), [self.part(98_000), self.part(99_000)])
        XCTAssertEqual(controller.state, .starting)
        controller.updatePlayback(positionMs: 98_000, isPlaying: true)
        XCTAssertEqual(controller.state, .playing)
        XCTAssertEqual(controller.positionMs, 98_000)
    }

    func testAStreamNeverCallsPlay() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_300, isPlaying: true)
        env.advance(by: 2.0)
        XCTAssertTrue(env.plays.isEmpty)
    }

    func testAStreamsBufferIsMeasuredFromThePlayersPosition() {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.maxBufferAheadMs = 3000
        let (env, controller) = self.make(configuration)
        controller.start()
        env.answerEdge(110_000)
        env.complete(self.part(108_000), env.videoData(bytes: 190_000))
        env.complete(self.part(109_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.pendingRequests, [self.part(110_000)])
        env.complete(self.part(110_000), env.videoData(bytes: 190_000))
        // 3 s are loaded ahead of the start position: nothing more, whatever the edge allows.
        env.advance(by: 2.0)
        XCTAssertEqual(env.pendingRequests, [])
        controller.updatePlayback(positionMs: 109_500, isPlaying: true)
        XCTAssertEqual(env.pendingRequests.first, self.part(111_000))
    }

    func testAPlayerStallHoldsPartsUntilThreeSecondsAreLoaded() {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.unifiedResumeBufferMs = 3000
        let (env, controller) = self.started(configuration)
        controller.updatePlayback(positionMs: 98_000, isPlaying: true)
        controller.updatePlayback(positionMs: 99_900, isPlaying: false)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(controller.stallCount, 1)
        env.complete(self.part(100_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [98_000, 99_000])
        env.advance(by: 1.0)
        env.complete(self.part(101_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [98_000, 99_000])
        env.advance(by: 1.0)
        env.complete(self.part(102_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [98_000, 99_000, 100_000, 101_000, 102_000])
        controller.updatePlayback(positionMs: 99_900, isPlaying: true)
        XCTAssertEqual(controller.state, .playing)
        XCTAssertEqual(controller.stallCount, 1)
    }

    func testAStreamResyncAsksTheEdgeAgainAndJumpsPastAnOldBuffer() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_200, isPlaying: true)
        env.complete(self.part(100_000), .resyncNeeded(responseTimestamp: 112.0))
        XCTAssertEqual(env.edgeRequests, 2)
        env.answerEdge(110_000)
        XCTAssertEqual(env.pendingRequests, [self.part(108_000), self.part(109_000)])
        env.complete(self.part(108_000), env.videoData(bytes: 190_000))
        // The old buffer keeps playing until the new position has its start buffer.
        XCTAssertEqual(env.unifiedPositions, [98_000])
        env.complete(self.part(109_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.unifiedPositions, [98_000, 108_000])
        XCTAssertEqual(env.discards, [self.part(98_000), self.part(99_000)])
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [98_000, 99_000, 108_000, 109_000])
    }

    func testAStreamEdgeBehindTheBufferContinuesAfterIt() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_200, isPlaying: true)
        env.complete(self.part(100_000), .resyncNeeded(responseTimestamp: 101.0))
        env.answerEdge(99_000)
        XCTAssertEqual(env.pendingRequests, [])
        env.advance(by: 1.0)
        XCTAssertEqual(env.pendingRequests, [self.part(100_000)])
        XCTAssertEqual(env.unifiedPositions, [98_000])
        XCTAssertTrue(env.discards.isEmpty)
    }

    // The player has played everything it was given (it reports the buffer's end) when a resync arrives: the anchor
    // (97 000, after one stall) is behind what was delivered, so fetching continues at 100 000 without a seek.
    func testAStreamResyncAfterThePlayerDrainedItsBufferContinuesAfterIt() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_000, isPlaying: true)
        controller.updatePlayback(positionMs: 100_000, isPlaying: false)
        env.complete(self.part(100_000), .resyncNeeded(responseTimestamp: 101.5))
        env.answerEdge(100_000)
        XCTAssertEqual(env.pendingRequests, [self.part(100_000)])
        XCTAssertEqual(env.unifiedPositions, [98_000])
    }

    // Until the edge asked again answers, nothing is requested: the part that answered the resync is not asked twice.
    func testNoStreamPartIsRequestedWhileTheResyncEdgeIsOutstanding() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_200, isPlaying: true)
        env.complete(self.part(100_000), .resyncNeeded(responseTimestamp: 101.5))
        controller.updatePlayback(positionMs: 98_500, isPlaying: true)
        XCTAssertEqual(env.pendingRequests, [])
        env.answerEdge(99_000)
        env.advance(by: 1.0)
        XCTAssertEqual(env.pendingRequests, [self.part(100_000)])
    }

    // A rejoin that took longer than the server keeps parts: the stream re-anchors and moves the player there.
    func testAStreamRejoinLongerThanTheWindowMovesThePlayer() {
        let (env, controller) = self.started()
        controller.updatePlayback(positionMs: 98_000, isPlaying: true)
        env.complete(self.part(100_000), .rejoinNeeded)
        XCTAssertEqual(env.rejoinRequests, 1)
        env.advance(by: 35.0)
        controller.rejoined()
        XCTAssertEqual(env.pendingRequests, [self.part(133_000), self.part(134_000)])
        env.complete(self.part(133_000), env.videoData(bytes: 190_000))
        env.complete(self.part(134_000), env.videoData(bytes: 190_000))
        XCTAssertEqual(env.unifiedPositions, [98_000, 133_000])
    }

    // An RTMP stream's server serves full and medium and refuses thumbnail: on the
    // simulator (2026-11-03) every thumbnail request for @bbcpersian's stream got FLOOD_WAIT_44, which reads as NotReady,
    // and a stream that had abandoned down to thumbnail after a network blip stayed stalled until the run ended. The
    // floor is medium however slow the link.
    func testAStreamNeverAsksForTheThumbnailLevel() {
        let store = HLSBandwidthStore()
        let _ = store.sample(durationMs: 1000.0, bytes: 5_000, networkClass: .unknown, defaultEstimate: 500_000.0, now: 0.0)
        let (env, controller) = self.make(store: store)
        controller.start()
        env.answerEdge(100_000)
        XCTAssertEqual(env.loads.first?.request, self.part(98_000, .medium))
        XCTAssertEqual(controller.quality(endpointId: "unified"), .medium)
    }

    func testAStreamChoosesAmongAllThreeLevels() {
        let store = HLSBandwidthStore()
        let _ = store.sample(durationMs: 1000.0, bytes: 150_000, networkClass: .unknown, defaultEstimate: 500_000.0, now: 0.0)
        let (env, controller) = self.make(store: store)
        controller.start()
        env.answerEdge(100_000)
        XCTAssertEqual(env.loads.first?.request, self.part(98_000, .medium))
        XCTAssertEqual(controller.quality(endpointId: "unified"), .medium)
    }
}

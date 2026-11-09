import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

// The controller in listener format, on a scripted environment. The live edge is the server's time, 100 500 ms unless
// stated: the start position is 97 500, inside part 97 000.
final class BroadcastControllerListenerTests: XCTestCase {
    // On a 100 Mbit/s estimate, so every channel takes its ceiling and these tests are about scheduling, not quality.
    private func makeListener(_ configuration: BroadcastPlaybackController.Configuration = BroadcastPlaybackController.Configuration()) -> (ScriptedEnvironment, BroadcastPlaybackController) {
        let environment = ScriptedEnvironment()
        let store = HLSBandwidthStore()
        let _ = store.sample(durationMs: 1000.0, bytes: 12_500_000, networkClass: .unknown, defaultEstimate: 500_000.0, now: 0.0)
        let controller = BroadcastPlaybackController(format: .listener, environment: environment, bandwidthStore: store, configuration: configuration)
        return (environment, controller)
    }

    private func audio(_ timestampMs: Int64) -> BroadcastPartRequest {
        return BroadcastPartRequest(timestampMs: timestampMs, kind: .audio)
    }

    private func video(_ timestampMs: Int64, _ channelId: Int32, _ quality: BroadcastQuality) -> BroadcastPartRequest {
        return BroadcastPartRequest(timestampMs: timestampMs, kind: .video(channelId: channelId, quality: quality))
    }

    private let tiles: [BroadcastVideoChannelRequest] = [
        BroadcastVideoChannelRequest(endpointId: "ep-0", minQuality: .thumbnail, maxQuality: .thumbnail),
        BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
        BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .full)
    ]
    private let mapping: [String: Int32] = ["ep-0": 1, "ep-1": 2, "ep-2": 3]

    func testStartsAtTheLiveSyncPositionMidPart() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        XCTAssertEqual(env.loads.map(\.request), [self.audio(97_000), self.audio(98_000)])
        env.complete(self.audio(97_000), env.data())
        XCTAssertTrue(env.plays.isEmpty)
        env.complete(self.audio(98_000), env.data())
        XCTAssertEqual(env.plays.first?.timestampMs, 97_000)
        XCTAssertEqual(env.plays.first?.offsetMs, 500)
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [97_000, 98_000])
        XCTAssertEqual(controller.state, .playing)
        XCTAssertEqual(controller.positionMs, 97_500)
    }

    // The audio core plays each segment from the host time its play names, and only once it has the play: a play that
    // reaches it after that time is silence until it does (the testbench's first runs heard 30–50 ms at every
    // boundary). So the next segment's play goes out as soon as it is ready behind the playing one, once.
    func testTheNextSegmentsPlayGoesOutBeforeItsHostTime() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        // 97 000 plays from 500 ms at 0.0, so 98 000 starts at 0.5; it is known now, at 0.0.
        XCTAssertEqual(env.plays, [
            ScriptedEnvironment.Play(hostTime: 0.0, timestampMs: 97_000, offsetMs: 500),
            ScriptedEnvironment.Play(hostTime: 0.5, timestampMs: 98_000, offsetMs: 0),
        ])
        env.complete(self.audio(99_000), env.data())
        XCTAssertEqual(env.plays.count, 2)
        // At 0.5 98 000 plays (already told) and 99 000 is next, at 1.5.
        env.advance(by: 0.6)
        XCTAssertEqual(env.plays.map(\.timestampMs), [97_000, 98_000, 99_000])
        XCTAssertEqual(env.plays[2].hostTime, 1.5, accuracy: 1e-9)
        XCTAssertEqual(Double(controller.positionMs ?? 0), 98_100, accuracy: 1.0)
        // The transition itself still happens at the boundary: what plays is 98 000 until 1.5.
        env.advance(by: 0.8)
        XCTAssertEqual(Double(controller.positionMs ?? 0), 98_900, accuracy: 1.0)
        XCTAssertEqual(env.plays.count, 3)
        XCTAssertEqual(controller.stallCount, 0)
    }

    func testAnEdgeAtOrBelowTheTargetIsAskedAgainAfterOneSecond() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(2_500)
        XCTAssertTrue(env.loads.isEmpty)
        env.advance(by: 0.99)
        XCTAssertEqual(env.edgeRequests, 1)
        env.advance(by: 0.02)
        XCTAssertEqual(env.edgeRequests, 2)
        env.failEdge()
        env.advance(by: 1.01)
        XCTAssertEqual(env.edgeRequests, 3)
        env.answerEdge(100_500)
        XCTAssertEqual(env.loads.map(\.request), [self.audio(97_000), self.audio(98_000)])
    }

    func testASegmentIsRequestedOnlyOnceItsSecondHasEnded() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        XCTAssertEqual(env.pendingRequests, [self.audio(99_000)])
        env.advance(by: 0.49)
        XCTAssertEqual(env.pendingRequests, [self.audio(99_000)])
        env.advance(by: 0.01)
        XCTAssertEqual(env.pendingRequests, [self.audio(99_000), self.audio(100_000)])
    }

    func testNotReadyRetriesTheSamePartEvery100msForever() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        for _ in 0 ..< 50 {
            env.complete(self.audio(97_000), .notReady)
            env.advance(by: 0.099)
            XCTAssertFalse(env.pendingRequests.contains(self.audio(97_000)))
            env.advance(by: 0.001)
            XCTAssertTrue(env.pendingRequests.contains(self.audio(97_000)))
        }
        XCTAssertEqual(env.loads.filter({ $0.request == self.audio(97_000) }).count, 51)
    }

    func testSegmentsAreDeliveredInOrderWhatEverOrderTheirPartsLand() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(98_000), env.data())
        XCTAssertTrue(env.deliveries.isEmpty)
        env.complete(self.audio(97_000), env.data())
        XCTAssertEqual(env.deliveries.map(\.timestampMs), [97_000, 98_000])
    }

    func testSegmentsFollowEachOtherOnTheHostClockWithoutDrift() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.2)
        env.complete(self.audio(99_000), env.data())
        env.advance(by: 0.4)
        env.complete(self.audio(100_000), env.data())
        env.advance(by: 1.0)
        env.complete(self.audio(101_000), env.data())
        env.advance(by: 1.0)
        // What has played by 2.6 (101 000's play, at 3.5, went out ahead).
        let played = env.plays.filter { $0.hostTime <= env.now }
        XCTAssertEqual(played.map(\.timestampMs), [97_000, 98_000, 99_000, 100_000])
        let times = played.map(\.hostTime)
        for (time, expected) in zip(times, [0.0, 0.5, 1.5, 2.5]) {
            XCTAssertEqual(time, expected, accuracy: 1e-9)
        }
        XCTAssertEqual(played.dropFirst().map(\.offsetMs), [0, 0, 0])
        XCTAssertEqual(controller.stallCount, 0)
    }

    func testAnUnderrunStallsAndResumesOnceThreeSecondsAreReady() {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.resumeBufferMs = 3000
        let (env, controller) = self.makeListener(configuration)
        var states: [BroadcastPlaybackController.State] = []
        controller.onStateChanged = { states.append($0) }
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 1.5)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(controller.stallCount, 1)
        XCTAssertEqual(controller.positionMs, 99_000)
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(100_000), env.data())
        XCTAssertEqual(controller.state, .stalled)
        env.advance(by: 0.1)
        env.complete(self.audio(101_000), env.data())
        XCTAssertEqual(controller.state, .playing)
        XCTAssertEqual(env.plays.first(where: { $0.timestampMs == 99_000 }), ScriptedEnvironment.Play(hostTime: env.now, timestampMs: 99_000, offsetMs: 0))
        XCTAssertEqual(states, [.starting, .playing, .stalled, .playing])
    }

    // "With no active video channel a segment advances as soon as its audio has been played and the next segment is
    // ready" (the spec, after `StreamingMediaContext::render`).
    func testAnAudioOnlySegmentEndsAtItsAudioWhenTheNextIsReady() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data(audioDurationMs: 600))
        env.complete(self.audio(99_000), env.data(audioDurationMs: 600))
        env.advance(by: 1.2)
        // 98 000 plays from 0.5 and its audio ends at 1.1, with 99 000 ready.
        XCTAssertEqual(env.plays.map(\.timestampMs), [97_000, 98_000, 99_000])
        XCTAssertEqual(env.plays[2].hostTime, 1.1, accuracy: 1e-9)
        // 99 000's audio ends at 1.7 with 100 000 not ready; it arrives at 1.8, before 99 000's second ends at 2.1.
        env.advance(by: 0.6)
        env.complete(self.audio(100_000), env.data())
        XCTAssertEqual(env.plays.last?.timestampMs, 100_000)
        XCTAssertEqual(env.plays.last?.hostTime ?? 0.0, 1.8, accuracy: 1e-9)
    }

    func testVideoGoesOnlyToSegmentsRequestedAfterTheFirstAudioPart() {
        let (env, controller) = self.makeListener()
        controller.setRequestedVideoChannels(self.tiles)
        controller.start()
        env.answerEdge(100_500)
        XCTAssertEqual(env.loads.map(\.request), [self.audio(97_000), self.audio(98_000)])
        env.complete(self.audio(97_000), env.data(videoChannels: self.mapping))
        XCTAssertEqual(env.pendingRequests, [self.audio(98_000), self.audio(99_000), self.video(99_000, 1, .thumbnail), self.video(99_000, 2, .medium), self.video(99_000, 3, .full)])
        env.complete(self.audio(98_000), env.data(videoChannels: self.mapping))
        XCTAssertEqual(env.deliveries.map(\.video), [[:], [:]])
    }

    func testVideoPartsUseTheSegmentsOwnMapping() {
        let (env, controller) = self.makeListener()
        controller.setRequestedVideoChannels([
            BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
            BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .medium)
        ])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-1": 2]))
        XCTAssertEqual(env.pendingRequests, [self.audio(98_000), self.audio(99_000), self.video(99_000, 2, .medium)])
        // 99 000's own audio: ep-1 moved to channel 3, and ep-2 now has video on channel 4.
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-1": 3, "ep-2": 4]))
        XCTAssertEqual(env.pendingRequests, [self.audio(98_000), self.video(99_000, 3, .medium), self.video(99_000, 4, .medium)])
        XCTAssertTrue(env.loads.first(where: { $0.request == self.video(99_000, 2, .medium) })?.cancelled == true)
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-1": 2]))
        env.complete(self.video(99_000, 3, .medium), env.videoData())
        env.complete(self.video(99_000, 4, .medium), env.videoData())
        XCTAssertEqual(env.deliveries.last?.timestampMs, 99_000)
        XCTAssertEqual(env.deliveries.last?.video, ["ep-1": self.video(99_000, 3, .medium), "ep-2": self.video(99_000, 4, .medium)])
    }

    func testResyncReanchorsAtTheResponseTimeAfterTheBuffer() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.complete(self.audio(99_000), env.data())
        env.advance(by: 0.5)
        XCTAssertEqual(env.pendingRequests, [self.audio(100_000)])
        // Answered at 100.8 s: the anchor, 97 000, is behind the buffer, so 100 000 follows it once its second has
        // ended by the new edge.
        env.complete(self.audio(100_000), .resyncNeeded(responseTimestamp: 100.8))
        XCTAssertEqual(env.pendingRequests, [])
        env.advance(by: 0.2)
        XCTAssertEqual(env.pendingRequests, [self.audio(100_000)])
        // Answered at 110.5 s: the anchor is 107 000.
        env.complete(self.audio(100_000), .resyncNeeded(responseTimestamp: 110.5))
        XCTAssertEqual(env.pendingRequests.first, self.audio(107_000))
        XCTAssertEqual(controller.stallCount, 0)
    }

    func testRejoinKeepsPlayingTheBufferAndResumesAfterIt() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.complete(self.audio(99_000), .rejoinNeeded)
        XCTAssertEqual(env.rejoinRequests, 1)
        let loadsBefore = env.loads.count
        env.advance(by: 0.6)
        XCTAssertEqual(env.plays.map(\.timestampMs), [97_000, 98_000])
        XCTAssertEqual(env.loads.count, loadsBefore)
        XCTAssertEqual(controller.state, .playing)
        controller.rejoined()
        XCTAssertEqual(env.pendingRequests, [self.audio(99_000), self.audio(100_000)])
        // A second episode asks again, and its first answer cancels the other loads, so it asks once.
        env.complete(self.audio(99_000), .rejoinNeeded)
        XCTAssertEqual(env.rejoinRequests, 2)
        XCTAssertEqual(env.pendingRequests, [])
    }

    // Parts that landed for a segment the controller then drops (a resync) or replaces (its own mapping) are never
    // delivered; the environment is told it can let them go.
    func testPartsThatLandedButAreNeverDeliveredAreDiscarded() {
        let (env, controller) = self.makeListener()
        controller.setRequestedVideoChannels([BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-1": 2]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-1": 2]))
        // 99 000's video lands first; its own audio then moves ep-1 to channel 3.
        env.complete(self.video(99_000, 2, .medium), env.videoData())
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-1": 3]))
        XCTAssertTrue(env.discards.contains(self.video(99_000, 2, .medium)))
        // The replacement answers a resync: 99 000 is dropped with its audio loaded.
        env.complete(self.video(99_000, 3, .medium), .resyncNeeded(responseTimestamp: 101.0))
        XCTAssertTrue(env.discards.contains(self.audio(99_000)))
    }

    // An environment may answer inside `loadPart` (SwiftSignalKit failures often do): a part answered so is neither
    // requested again nor counted in flight afterwards (here: the next load is issued on an idle link, so its NotReady
    // answer is a round trip and samples the TTFB).
    func testALoadThatCompletesSynchronouslyIsNotLeftInFlight() {
        let (env, controller) = self.makeListener()
        let first = self.audio(97_000)
        let second = self.audio(98_000)
        env.synchronousOutcome = { [unowned env] request in
            if request == first || request == second {
                return env.data()
            }
            return nil
        }
        controller.start()
        env.answerEdge(100_500)
        XCTAssertEqual(env.loads.filter({ $0.request == first }).count, 1)
        XCTAssertEqual(env.loads.filter({ $0.request == second }).count, 1)
        XCTAssertEqual(env.plays.first?.timestampMs, 97_000)
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data())
        env.advance(by: 0.4)
        XCTAssertEqual(env.pendingRequests, [self.audio(100_000)])
        env.advance(by: 0.3)
        env.complete(self.audio(100_000), .notReady)
        XCTAssertEqual(controller.ttfbEstimateMs, 300.0, accuracy: 1e-9)
    }

    func testStopCancelsEveryLoadAndDiscardsDeliveredParts() {
        let (env, controller) = self.makeListener()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        XCTAssertEqual(env.pendingRequests, [self.audio(98_000), self.audio(99_000)])
        controller.stop()
        XCTAssertEqual(env.pendingRequests, [])
        XCTAssertEqual(env.discards, [self.audio(97_000)])
        XCTAssertEqual(controller.state, .stopped)
        let loadsAfterStop = env.loads.count
        env.advance(by: 5.0)
        XCTAssertEqual(env.loads.count, loadsAfterStop)
    }
}

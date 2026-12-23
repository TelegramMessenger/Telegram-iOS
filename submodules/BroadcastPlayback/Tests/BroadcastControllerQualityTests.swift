import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

// Quality in the controller: every tile at the level it is capped at (its ceiling until evidence), the TTFB it samples,
// and the in-place update. Edge 100 500 ms: the start position is 97 500.
final class BroadcastControllerQualityTests: XCTestCase {
    // The rules' timings below are worked out for these values (the defaults are the lab's tuning: factor 4, margin
    // 0.15 s, 6 segments), so the tests pin the rules, and the lab the values.
    static var rules: BroadcastPlaybackController.Configuration {
        var configuration = BroadcastPlaybackController.Configuration()
        configuration.lateWaitFactor = 2.0
        configuration.lateMarginSeconds = 0.25
        configuration.stepUpSegments = 4
        return configuration
    }

    private func make(_ configuration: BroadcastPlaybackController.Configuration = BroadcastControllerQualityTests.rules) -> (ScriptedEnvironment, BroadcastPlaybackController) {
        let environment = ScriptedEnvironment()
        let controller = BroadcastPlaybackController(format: .listener, environment: environment, configuration: configuration)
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

    // The shared store's estimate for a class of the test's own, read from one sample.
    private func seedSharedEstimate(_ networkClass: HLSNetworkClass, bitsPerSecond: Double) {
        let _ = HLSBandwidthStore.shared.sample(durationMs: 1000.0, bytes: Int64(bitsPerSecond / 8.0), networkClass: networkClass, defaultEstimate: 500_000.0, now: 0.0)
    }

    // The estimate chooses nothing: with the shared store at 50 kbit/s for the class, every tile still loads at its
    // ceiling.
    func testEveryTileStartsAtItsCeilingWhateverTheEstimate() {
        let networkClass = HLSNetworkClass("broadcast-low-estimate")
        self.seedSharedEstimate(networkClass, bitsPerSecond: 50_000.0)
        let (env, controller) = self.make()
        controller.setNetworkClass(networkClass)
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail), self.tile("ep-1", .medium), self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1, "ep-1": 2, "ep-2": 3]))
        let video = env.pendingRequests.filter({ $0.timestampMs == 99_000 && $0.kind != .audio })
        XCTAssertEqual(Set(video), [self.video(99_000, 1, .thumbnail), self.video(99_000, 2, .medium), self.video(99_000, 3, .full)])
        XCTAssertEqual(controller.quality(endpointId: "ep-2"), .full)
        XCTAssertEqual(controller.quality(endpointId: "ep-1"), .medium)
    }

    // Parts share the link in request order, so the one issued last runs late: the focused (highest ceiling) tile goes
    // first.
    func testASegmentsVideoIsIssuedHighestCeilingFirst() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail), self.tile("ep-1", .medium), self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1, "ep-1": 2, "ep-2": 3]))
        let video = env.pendingRequests.filter({ $0.timestampMs == 99_000 && $0.kind != .audio })
        XCTAssertEqual(video, [self.video(99_000, 3, .full), self.video(99_000, 2, .medium), self.video(99_000, 1, .thumbnail)])
    }

    // Broadcast parts measure the server's wait, not the link: nothing reaches the store HLS videos read.
    func testTheControllerWritesNoSamples() {
        let networkClass = HLSNetworkClass("broadcast-no-samples")
        let (env, controller) = self.make()
        controller.setNetworkClass(networkClass)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        for _ in 0 ..< 60 {
            env.advance(by: 0.2)
            for request in env.pendingRequests where env.pendingRequests.contains(request) {
                env.complete(request, request.kind == .audio ? env.data(videoChannels: ["ep-2": 3]) : env.videoData(bytes: 400_000))
            }
        }
        XCTAssertGreaterThanOrEqual(env.deliveries.count, 10)
        XCTAssertNil(HLSBandwidthStore.shared.estimator(for: networkClass))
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

    func testAbandonNeverRunsBeforeTheFirstPlay() {
        let (env, controller) = self.make()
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
        let (env, controller) = self.make()
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data())
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 3.0)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(env.loads.filter({ $0.request == self.audio(99_000) }).count, 1)
        XCTAssertFalse(env.loads.first(where: { $0.request == self.audio(99_000) })?.cancelled ?? true)
    }

    // A controller that keeps its log lines.
    private func makeLogging() -> (ScriptedEnvironment, BroadcastPlaybackController, () -> [String]) {
        let environment = ScriptedEnvironment()
        var lines: [String] = []
        let controller = BroadcastPlaybackController(format: .listener, environment: environment, configuration: BroadcastControllerQualityTests.rules, log: { lines.append($0) })
        return (environment, controller, { lines })
    }

    // ep-2 at full: 97 000 plays from its 500 ms at 0, 98 000 until 1.5 s; 99 000's full part is in flight from 0 (its
    // audio lands at 0.1), 100 000's from 0.5. The TTFB is the default 100 ms: a part is late once in flight 0.2 s with
    // 0.35 s or less until it is needed.
    private func playWithFullPartInFlight(_ env: ScriptedEnvironment, _ controller: BroadcastPlaybackController) {
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
    }

    func testALatePartIsReplacedOneLevelLower() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.0)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        env.advance(by: 0.15)
        XCTAssertFalse(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertTrue(env.loads.first(where: { $0.request == self.video(99_000, 3, .full) })?.cancelled == true)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .medium)))
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertEqual(lines().filter({ $0.hasPrefix("broadcast: ep-2 down to medium") }).count, 1, "\(lines())")
    }

    // The medium replacement is late too and a stall follows at 1.5 s: still one level.
    func testOneSlowAnswerCostsOneLevel() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        env.advance(by: 1.0)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .medium)))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(99_000, 3, .thumbnail) }))
        XCTAssertEqual(lines().filter({ $0.contains(" down to ") }).count, 1, "\(lines())")
    }

    // 99 000's full part answered NotReady at 1.05 and was asked again at 1.15: at 1.3 the buffer is low (0.2 s), but
    // the request has waited only 0.15 s.
    func testAWaitAloneIsNotLate() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 0.95)
        env.complete(self.video(99_000, 3, .full), .notReady)
        env.advance(by: 0.25)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
    }

    // Answers NotReady (each right away) for 1.5 s while the buffer drains and playback stalls: the server not having
    // the part is not the link's lateness.
    func testNotReadyIsNotEvidence() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.complete(self.video(99_000, 3, .full), .notReady)
        for _ in 0 ..< 15 {
            env.advance(by: 0.1)
            if env.pendingRequests.contains(self.video(99_000, 3, .full)) {
                env.complete(self.video(99_000, 3, .full), .notReady)
            }
        }
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(99_000, 3, .medium) }))
    }

    // Answers every pending request at once every 0.1 s for `ticks` ticks: audio with data, the full level NotReady (a
    // level the server refuses), other video with data, unless `everything` is NotReady (a server burst).
    private func refuseFull(_ env: ScriptedEnvironment, ticks: Int, everything: Bool = false, refusing: Set<BroadcastQuality> = [.full]) {
        for _ in 0 ..< ticks {
            env.advance(by: 0.1)
            for request in env.pendingRequests where env.pendingRequests.contains(request) {
                switch request.kind {
                case .audio:
                    env.complete(request, everything ? .notReady : env.data(videoChannels: ["ep-2": 3]))
                case let .video(_, quality):
                    env.complete(request, everything || refusing.contains(quality) ? .notReady : env.videoData())
                case .unified:
                    break
                }
            }
        }
    }

    // Only NotReady for 3 s while the segment's audio has data and the server serves other parts: a level the server
    // refuses (FLOOD_WAIT reads as NotReady).
    func testALevelRefusedForThreeSecondsStepsDown() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.complete(self.video(99_000, 3, .full), .notReady)
        self.refuseFull(env, ticks: 28)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        self.refuseFull(env, ticks: 4)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertTrue(env.loads.contains(where: { $0.request == self.video(99_000, 3, .medium) }))
    }

    // A refusal is measured over the refused requests (their issue times), not the wait for an answer: requests issued
    // at 0.0, 0.2 and 0.8 answered NotReady (audio issued at 0.5 got data), then one from 0.95 still waiting at 3.25 is
    // 0.8 s of refusals, not 3. The late rule is off here (a negative margin) so only the refused rule judges.
    func testARefusalCountsTheRefusedRequestsNotTheWait() {
        var configuration = BroadcastControllerQualityTests.rules
        configuration.lateMarginSeconds = -100.0
        let (env, controller) = self.make(configuration)
        self.playWithFullPartInFlight(env, controller)
        env.complete(self.video(99_000, 3, .full), .notReady)
        env.advance(by: 0.4)
        env.complete(self.audio(100_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 0.2)
        env.complete(self.video(99_000, 3, .full), .notReady)
        env.advance(by: 0.15)
        env.complete(self.video(99_000, 3, .full), .notReady)
        env.advance(by: 0.1)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        env.advance(by: 2.3)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
    }

    // The full part answered NotReady at the edge while audio was served (0.1-0.6), then everything NotReady (a burst,
    // 0.7-2.6): 2.5 s of NotReady, a burst's, not a refusal (with only video in flight the answers read alike; a burst
    // ends).
    func testANotReadyAtTheEdgeThenABurstIsNotARefusal() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.complete(self.video(99_000, 3, .full), .notReady)
        self.refuseFull(env, ticks: 5)
        self.refuseFull(env, ticks: 20, everything: true)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(99_000, 3, .medium) }))
    }

    // The server refuses full and then medium too. Full steps down at 3 s (audio asked meanwhile got data); its medium
    // replacements block both segments in flight, so nothing new is asked and no data shows the server serving: a
    // refusal twice as long steps them down again, to thumbnail (from where, with segments landing on time, the tile
    // later tries medium again).
    func testAReplacementTheServerAlsoRefusesStepsDownAgain() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.complete(self.video(99_000, 3, .full), .notReady)
        self.refuseFull(env, ticks: 40, refusing: [.full, .medium])
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        self.refuseFull(env, ticks: 60, refusing: [.full, .medium])
        XCTAssertEqual(lines().filter({ $0.hasPrefix("broadcast: ep-2 down to thumbnail: refused at 99000") }).count, 1, "\(lines())")
        XCTAssertTrue(env.loads.contains(where: { $0.request == self.video(99_000, 3, .thumbnail) }))
    }

    // A raise without slack sets the cap to full and leaves 99 000's medium part in flight; that part is late at 1.2.
    // One event, one level: the cap goes to medium (not thumbnail), and the part is asked again one level lower.
    func testALatePartBelowTheCapStepsTheCapDownOneLevel() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-2", .medium)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 0.1)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .medium)))
        env.advance(by: 1.0)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .thumbnail)), "\(env.pendingRequests)")
    }

    // 99 000 landed with 1.5 s ahead, then 100 000 never came and playback stalled at 2.5: a raise during the stall has
    // no slack for re-fetches (they would lengthen the stall), whatever the last landing said.
    func testARaiseDuringAStallDoesNotRefetch() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.video(99_000, 1, .thumbnail), env.videoData())
        env.advance(by: 0.5)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 1, .thumbnail)))
        env.advance(by: 2.1)
        XCTAssertEqual(controller.state, .stalled)
        controller.setRequestedVideoChannels([self.tile("ep-0", .full)])
        XCTAssertEqual(controller.cap(endpointId: "ep-0"), .full)
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(100_000, 1, .full) }))
    }

    // The server answers everything NotReady for 2.5 s (the lab's burst, a server hiccup) after 99 000's audio landed:
    // nothing is refused for good, so nothing steps down.
    func testANotReadyBurstDoesNotStepDown() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        self.refuseFull(env, ticks: 25, everything: true)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        // The burst ends: audio asked after it lands first, while the full part's retry is still in flight.
        env.advance(by: 0.1)
        for request in env.pendingRequests where request.kind == .audio {
            env.complete(request, env.data(videoChannels: ["ep-2": 3]))
        }
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        env.advance(by: 0.1)
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(99_000, 3, .medium) }))
    }

    // ep-1 (medium) and ep-2 (full); 99 000's own audio (at 1.4) moves ep-2 to channel 5, so ep-2's part is asked again
    // then and is in flight, too briefly to be late, when 98 000 ends at 1.5: the stall steps ep-2 down, not ep-1.
    func testAStallWaitingOnVideoStepsThatTile() {
        let (env, controller, lines) = self.makeLogging()
        controller.setRequestedVideoChannels([self.tile("ep-1", .medium), self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-1": 2, "ep-2": 3]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.3)
        env.complete(self.video(99_000, 3, .full), env.videoData(bytes: 400_000))
        env.complete(self.video(99_000, 2, .medium), env.videoData())
        env.advance(by: 1.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-1": 2, "ep-2": 5]))
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 5, .full)))
        env.advance(by: 0.15)
        XCTAssertEqual(controller.state, .stalled)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertNil(controller.cap(endpointId: "ep-1"))
        XCTAssertEqual(lines().filter({ $0.hasPrefix("broadcast: ep-2 down to medium: stall waiting on video") }).count, 1, "\(lines())")
    }

    // When ep-2 steps down at 1.2, 100 000's full part (in flight since 0.5) would be late too: asked again at medium.
    func testLaterSegmentsFollowTheCap() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 0.5)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .full)))
        env.advance(by: 0.65)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertTrue(env.loads.first(where: { $0.request == self.video(100_000, 3, .full) })?.cancelled == true)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .medium)))
    }

    // A tile stepped down whose ceiling the screen raises (lowered, then raised again): back at the new ceiling for the
    // segments asked from then (the last landing left no slack for re-fetches).
    func testARaisedCeilingAfterAStepDownStartsAtTheNewCeiling() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        controller.setRequestedVideoChannels([self.tile("ep-2", .thumbnail)])
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        for request in env.pendingRequests where env.pendingRequests.contains(request) {
            env.complete(request, request.kind == .audio ? env.data(videoChannels: ["ep-2": 3]) : env.videoData())
        }
        env.advance(by: 0.4)
        XCTAssertTrue(env.pendingRequests.contains(self.video(101_000, 3, .full)), "\(env.pendingRequests)")
    }

    // A resync and a rejoin say nothing new about the link: a stepped-down tile stays down (on 3g each reset to the
    // ceilings cost a stall the old engine did not have). A new network class starts at the ceilings.
    func testACapSurvivesAResync() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        env.complete(self.audio(100_000), .resyncNeeded(responseTimestamp: 101.2))
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
    }

    func testACapSurvivesARejoin() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        env.complete(self.audio(100_000), .rejoinNeeded)
        controller.rejoined()
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
    }

    func testACapResetsOnANetworkClassChange() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        controller.setNetworkClass(HLSNetworkClass("broadcast-cap-reset"))
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
    }

    // Answers every pending request at once, every 0.1 s, for `seconds`: a link that keeps up. Audio carries ep-2's
    // mapping; a video part `slowQuality` is left in flight (a link that cannot carry it).
    private func keepUp(_ env: ScriptedEnvironment, seconds: Double, leaving slowQuality: BroadcastQuality? = nil) {
        for _ in 0 ..< Int((seconds * 10.0).rounded()) {
            env.advance(by: 0.1)
            for request in env.pendingRequests where env.pendingRequests.contains(request) {
                switch request.kind {
                case .audio:
                    env.complete(request, env.data(videoChannels: ["ep-2": 3]))
                case let .video(_, quality):
                    if quality != slowQuality {
                        env.complete(request, env.videoData())
                    }
                case .unified:
                    env.complete(request, env.videoData(bytes: 190_000))
                }
            }
        }
    }

    // The video level each segment of ep-2 was last asked at, by timestamp.
    private func levels(_ env: ScriptedEnvironment) -> [Int64: BroadcastQuality] {
        var result: [Int64: BroadcastQuality] = [:]
        for load in env.loads {
            if case let .video(_, quality) = load.request.kind {
                result[load.request.timestampMs] = quality
            }
        }
        return result
    }

    // Stepped down to medium at 1.2 (99 000 late); then every segment lands at once, with over a second ahead. 99 000
    // itself lands with 0.2 s ahead (not on time); 100 000-103 000 are four on time, so 104 000 goes back to full.
    func testFourOnTimeSegmentsStepUpOneLevel() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        self.keepUp(env, seconds: 5.0)
        let levels = self.levels(env)
        XCTAssertEqual(levels[103_000], .medium, "\(levels)")
        XCTAssertEqual(levels[104_000], .full, "\(levels)")
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        XCTAssertEqual(lines().filter({ $0 == "broadcast: ep-2 up to full: 4 segments on time" }).count, 1, "\(lines())")
    }

    // Keeps up until `condition` holds (at most a minute).
    private func keepUp(_ env: ScriptedEnvironment, until condition: () -> Bool) {
        for _ in 0 ..< 600 where !condition() {
            self.keepUp(env, seconds: 0.1)
        }
    }

    // Back at full (at 3.55, 103 000 on time), then the link cannot carry full: 104 000's full part (asked at 4.5) is
    // late at 6.2, before any segment landed at full. A failed step-up: the next try waits 8 on-time segments.
    func testAFailedStepUpDoublesTheWait() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        self.keepUp(env, seconds: 3.2)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        self.keepUp(env, seconds: 2.5, leaving: .full)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
        XCTAssertTrue(lines().contains("broadcast: ep-2 waits 8 segments before trying full again"), "\(lines())")
        self.keepUp(env, seconds: 12.0)
        XCTAssertEqual(lines().filter({ $0 == "broadcast: ep-2 up to full: 8 segments on time" }).count, 1, "\(lines())")
    }

    // A link that carries full for a while and then drains (the Duo on 3G, 2026-11-23: up to full after 6 segments, a
    // stall 12-17 segments later, seven times in two minutes): a step-down before the step-up held `maxStepUpSegments`
    // is a failed step-up too. Up at 3.55, six segments at full land (104 000-109 000), 110 000's full part is late.
    func testAStepUpThatDrainsSlowlyIsAFailedStepUp() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        self.keepUp(env, seconds: 3.2)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        self.keepUp(env, seconds: 6.0)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        self.keepUp(env, seconds: 3.0, leaving: .full)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
    }

    // The wait doubles up to `maxStepUpSegments`, and a step-up that holds for as many segments as it waited resets it.
    func testTheWaitIsCappedAndResetByAStepUpThatHolds() {
        var configuration = BroadcastControllerQualityTests.rules
        configuration.maxStepUpSegments = 8
        let env = ScriptedEnvironment()
        let controller = BroadcastPlaybackController(format: .listener, environment: env, configuration: configuration)
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        // Two failed step-ups: 4 → 8 → 8 (capped).
        for _ in 0 ..< 2 {
            self.keepUp(env, until: { controller.cap(endpointId: "ep-2") == .full })
            self.keepUp(env, seconds: 3.0, leaving: .full)
            XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
            XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
        }
        // Up again, and it holds for 8 segments: back to 4.
        self.keepUp(env, until: { controller.cap(endpointId: "ep-2") == .full })
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        self.keepUp(env, seconds: 9.0)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 4)
    }

    // A new network class starts at the ceilings with the first wait; a resync and a rejoin keep both.
    func testCapsAndWaitsResetOnANetworkClassChangeOnly() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        self.keepUp(env, seconds: 3.2)
        self.keepUp(env, seconds: 2.5, leaving: .full)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
        env.advance(by: 0.6)
        guard let audio = env.pendingRequests.first(where: { $0.kind == .audio }) else {
            XCTFail("no audio in flight")
            return
        }
        env.complete(audio, .resyncNeeded(responseTimestamp: 108.2))
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
        controller.setNetworkClass(HLSNetworkClass("broadcast-reset-wifi"))
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 4)
    }

    // The Duo on 3G (2026-11-25): a tile stepped down to thumbnail, a segment landed on time right after the stall, and
    // the user enlarged the tile: its buffered parts were fetched again at full on a link that had just shown it cannot
    // carry medium (7.6 s answers, a 7.3 s stall). A tile below its ceiling means the link has no slack: the raise
    // applies from the next segment. Here ep-2 (ceiling medium) steps down at 1.2, 100 000 lands on time at 1.35, and the
    // tile is enlarged at 1.45.
    func testARaiseWhileATileIsSteppedDownDoesNotRefetch() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-2", .medium)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .thumbnail)
        self.keepUp(env, seconds: 0.1)
        XCTAssertEqual(env.deliveries.last?.timestampMs, 100_000)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(100_000, 3, .full) || $0.request == self.video(99_000, 3, .full) }), "\(env.pendingRequests)")
    }

    // A tile that leaves the screen and comes back is a new tile: at its ceiling, with the first wait. (It kept a
    // doubled wait and its probation, so its next hiccup doubled the wait again.)
    func testARemovedTileComesBackWithTheFirstWait() {
        let (env, controller) = self.make()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        self.keepUp(env, seconds: 3.2)
        self.keepUp(env, seconds: 2.5, leaving: .full)
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 8)
        controller.setRequestedVideoChannels([])
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertNil(controller.cap(endpointId: "ep-2"))
        XCTAssertEqual(controller.stepUpWait(endpointId: "ep-2"), 4)
    }

    // ep-2 (ceiling full) stepped down to medium at 1.2 and counted three on-time segments (100 000-102 000); the screen
    // lowers its ceiling to medium while 103 000 is loading. The tile is at its ceiling now: 103 000 landing is no step
    // up (it read the segment's old channel, counted a fourth and logged "up to full").
    func testALoweredCeilingStopsTheStepUpCount() {
        let (env, controller, lines) = self.makeLogging()
        self.playWithFullPartInFlight(env, controller)
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        self.keepUp(env, seconds: 2.2)
        env.advance(by: 0.07)
        XCTAssertTrue(env.pendingRequests.contains(self.audio(103_000)), "\(env.pendingRequests)")
        controller.setRequestedVideoChannels([self.tile("ep-2", .medium)])
        self.keepUp(env, seconds: 1.0)
        XCTAssertEqual(lines().filter({ $0.contains(" up to ") }), [], "\(lines())")
    }

    // A raise clears the tile's step-down cooldown: the user asked for more, and the new level's first late part is
    // evidence of its own. With a 5 s cooldown: ep-2 (ceiling medium) steps down at 1.2; enlarged to full at 1.25;
    // 101 000's full part (asked at 1.5) is late at 3.2 and steps down, inside the old cooldown.
    func testARaiseClearsTheCooldown() {
        var configuration = BroadcastControllerQualityTests.rules
        configuration.stepDownCooldownSeconds = 5.0
        let (env, controller) = self.make(configuration)
        controller.setRequestedVideoChannels([self.tile("ep-2", .medium)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.advance(by: 1.15)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .thumbnail)
        for request in env.pendingRequests where env.pendingRequests.contains(request) {
            env.complete(request, request.kind == .audio ? env.data(videoChannels: ["ep-2": 3]) : env.videoData())
        }
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        env.advance(by: 0.3)
        env.complete(self.audio(101_000), env.data(videoChannels: ["ep-2": 3]))
        XCTAssertTrue(env.pendingRequests.contains(self.video(101_000, 3, .full)), "\(env.pendingRequests)")
        env.advance(by: 1.75)
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        XCTAssertTrue(env.pendingRequests.contains(self.video(101_000, 3, .medium)), "\(env.pendingRequests)")
    }

    // A step-down stops the tile's re-fetches above the new cap: they ask again and again for a level the link (here the
    // server) does not give. ep-2 raised with slack at 0.1 re-fetches 98 000 and 99 000 at full; the server refuses full;
    // 100 000's full part is refused long enough at about 1.1 (no data issued meanwhile: twice the span).
    func testAStepDownStopsTheTilesRefetchesAboveTheCap() {
        var configuration = BroadcastControllerQualityTests.rules
        configuration.refusedLevelSeconds = 0.3
        let (env, controller) = self.make(configuration)
        controller.setRequestedVideoChannels([self.tile("ep-2", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.video(99_000, 3, .thumbnail), env.videoData())
        env.advance(by: 0.1)
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)), "\(env.pendingRequests)")
        // Audio is served, full refused, until the step.
        func answer() {
            for request in env.pendingRequests where env.pendingRequests.contains(request) {
                switch request.kind {
                case .audio:
                    env.complete(request, env.data(videoChannels: ["ep-2": 3]))
                case .video(_, .full):
                    env.complete(request, .notReady)
                default:
                    break
                }
            }
        }
        for _ in 0 ..< 14 where controller.cap(endpointId: "ep-2") == .full {
            env.advance(by: 0.1)
            answer()
        }
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .medium)
        let before = env.loads.filter({ $0.request == self.video(99_000, 3, .full) }).count
        for _ in 0 ..< 2 {
            env.advance(by: 0.1)
            answer()
        }
        XCTAssertEqual(env.loads.filter({ $0.request == self.video(99_000, 3, .full) }).count, before)
    }

    // An answer inside a replacement's `loadPart` can resync and drop every segment loading; the poll must not go on to
    // ask for the dropped segment's other tiles. ep-1 and ep-2 at full are both refused in 99 000; ep-1's replacement is
    // answered with a resync at once.
    func testAResyncInsideAReplacementStopsThePoll() {
        var configuration = BroadcastControllerQualityTests.rules
        configuration.refusedLevelSeconds = 0.3
        let (env, controller) = self.make(configuration)
        controller.setRequestedVideoChannels([self.tile("ep-1", .full), self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        let mapping: [String: Int32] = ["ep-1": 2, "ep-2": 3]
        env.complete(self.audio(97_000), env.data(videoChannels: mapping))
        env.complete(self.audio(98_000), env.data())
        env.complete(self.audio(99_000), env.data(videoChannels: mapping))
        let resyncing = self.video(99_000, 2, .medium)
        env.synchronousOutcome = { request in
            return request == resyncing ? .resyncNeeded(responseTimestamp: 104.0) : nil
        }
        for _ in 0 ..< 12 {
            env.advance(by: 0.1)
            for request in env.pendingRequests where env.pendingRequests.contains(request) {
                switch request.kind {
                case .audio:
                    env.complete(request, env.data(videoChannels: mapping))
                case .video(_, .full):
                    env.complete(request, .notReady)
                default:
                    break
                }
            }
        }
        XCTAssertTrue(env.loads.contains(where: { $0.request == resyncing }))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(99_000, 3, .medium) }), "\(env.loads.map(\.request))")
    }

    // The device check reads what the screen asked for: every change of the requested channels is logged, once.
    func testAChannelChangeIsLogged() {
        let (env, controller, lines) = self.makeLogging()
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        controller.start()
        env.answerEdge(100_500)
        controller.setRequestedVideoChannels([self.tile("ep-1", .thumbnail), self.tile("ep-2", .medium)])
        controller.setRequestedVideoChannels([self.tile("ep-1", .thumbnail), self.tile("ep-2", .medium)])
        XCTAssertEqual(lines().filter({ $0.hasPrefix("broadcast: channels") }), ["broadcast: channels ep-2 thumbnail-full", "broadcast: channels ep-1 thumbnail-thumbnail, ep-2 thumbnail-medium"])
    }

    func testARaisedCeilingRefetchesBufferedSegmentsByEndpoint() {
        let (env, controller) = self.make()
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

    // A raised ceiling re-fetches at the new ceiling and sets the tile's cap to it. 99 000 landed with 1.5 s ahead (the
    // link has slack): 100 000's part in flight is replaced in place, 99 000's fetched again.
    func testARaisedCeilingResetsTheTilesCap() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-2", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(98_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-2": 3]))
        env.complete(self.video(99_000, 3, .thumbnail), env.videoData())
        env.advance(by: 0.5)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .thumbnail)))
        controller.setRequestedVideoChannels([self.tile("ep-2", .full)])
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 3, .full)))
        XCTAssertFalse(env.pendingRequests.contains(self.video(100_000, 3, .thumbnail)))
        XCTAssertTrue(env.pendingRequests.contains(self.video(99_000, 3, .full)))
        XCTAssertEqual(controller.cap(endpointId: "ep-2"), .full)
    }

    // 99 000 landed with only 0.3 s ahead: the link has no slack for a burst of re-fetches (on poor-lte the tiles swap
    // stalled on them; the old engine never re-fetched). The raise applies to segments asked from now: 100 000's part
    // in flight and 99 000's stay, 101 000 is asked at full.
    func testARaisedCeilingRefetchesOnlyWhenTheLinkHasSlack() {
        let (env, controller) = self.make()
        controller.setRequestedVideoChannels([self.tile("ep-0", .thumbnail)])
        controller.start()
        env.answerEdge(100_500)
        env.complete(self.audio(97_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.audio(98_000), env.data())
        env.advance(by: 0.1)
        env.complete(self.audio(99_000), env.data(videoChannels: ["ep-0": 1]))
        env.advance(by: 1.1)
        env.complete(self.video(99_000, 1, .thumbnail), env.videoData())
        XCTAssertEqual(env.deliveries.last?.timestampMs, 99_000)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 1, .thumbnail)))
        controller.setRequestedVideoChannels([self.tile("ep-0", .full)])
        XCTAssertEqual(controller.cap(endpointId: "ep-0"), .full)
        XCTAssertTrue(env.pendingRequests.contains(self.video(100_000, 1, .thumbnail)))
        XCTAssertFalse(env.loads.contains(where: { $0.request == self.video(100_000, 1, .full) || $0.request == self.video(99_000, 1, .full) }))
        env.complete(self.audio(100_000), env.data(videoChannels: ["ep-0": 1]))
        env.complete(self.video(100_000, 1, .thumbnail), env.videoData())
        env.advance(by: 0.35)
        XCTAssertTrue(env.pendingRequests.contains(self.video(101_000, 1, .full)), "\(env.pendingRequests)")
    }

    func testALoweredCeilingKeepsBufferedParts() {
        let (env, controller) = self.make()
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
        let (env, controller) = self.make()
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

import Foundation
import XCTest
import HLSPlayback
@testable import BroadcastPlayback

// The listener session on a scripted platform with a manual clock: the composition the testbench runner and the app's
// call context share. Edge 100 500 ms: the start position is 97 500.
final class BroadcastListenerSessionTests: XCTestCase {
    private final class Platform: BroadcastListenerPlatform {
        final class Token: BroadcastCancellable {
            var cancelled = false
            var onCancel: (() -> Void)?

            func cancel() {
                self.cancelled = true
                let onCancel = self.onCancel
                self.onCancel = nil
                onCancel?()
            }
        }

        final class Load {
            let request: BroadcastPartRequest
            let completion: (BroadcastPartOutcome, Data?) -> Void
            let token: Token
            var completed = false

            init(request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void, token: Token) {
                self.request = request
                self.completion = completion
                self.token = token
            }
        }

        struct HandOver {
            let timestampMs: Int64
            let bytes: Int
            let gate: BroadcastAudioHandover.Gate
        }

        private struct Scheduled {
            let id: Int
            let time: Double
            let action: () -> Void
        }

        private(set) var now: Double = 0.0
        private var scheduled: [Scheduled] = []
        private var nextId = 0

        private(set) var edges: [(token: Token, completion: (BroadcastEdgeOutcome) -> Void)] = []
        private(set) var loads: [Load] = []
        private(set) var handOvers: [HandOver] = []
        private(set) var audioPlays: [Int64] = []
        private(set) var videoPlays: [Int64] = []
        private(set) var videoDeliveries: [(segment: BroadcastSegment, data: [BroadcastPartRequest: Data])] = []
        private(set) var volumes: [(UInt32, Float)] = []
        private(set) var events: [String] = []
        private(set) var resets = 0
        private(set) var videoStops = 0
        private(set) var rejoinRequests = 0
        private(set) var levelPolls = 0
        var levels: [BroadcastAudioLevelSample] = []

        var edgeRequests: Int {
            return self.edges.count
        }

        var pendingRequests: [BroadcastPartRequest] {
            return self.loads.filter({ !$0.completed && !$0.token.cancelled }).map(\.request)
        }

        func advance(by duration: Double) {
            let end = self.now + duration
            while true {
                var best: Int?
                for (index, event) in self.scheduled.enumerated() {
                    if let current = best {
                        let other = self.scheduled[current]
                        if event.time < other.time || (event.time == other.time && event.id < other.id) {
                            best = index
                        }
                    } else {
                        best = index
                    }
                }
                guard let index = best, self.scheduled[index].time <= end + 1e-12 else {
                    break
                }
                let event = self.scheduled.remove(at: index)
                self.now = max(self.now, event.time)
                event.action()
            }
            self.now = end
        }

        func schedule(after delay: Double, _ action: @escaping () -> Void) -> BroadcastCancellable {
            let id = self.nextId
            self.nextId += 1
            self.scheduled.append(Scheduled(id: id, time: self.now + max(0.0, delay), action: action))
            let token = Token()
            token.onCancel = { [weak self] in
                self?.scheduled.removeAll(where: { $0.id == id })
            }
            return token
        }

        func requestLiveEdge(completion: @escaping (BroadcastEdgeOutcome) -> Void) -> BroadcastCancellable {
            let token = Token()
            self.edges.append((token, completion))
            return token
        }

        // Answers edge request `index` (0 is the first ever made), cancelled or not.
        func answerEdge(_ index: Int, _ reportedMs: Int64) {
            self.edges[index].completion(.edge(reportedMs: reportedMs))
        }

        func loadPart(_ request: BroadcastPartRequest, completion: @escaping (BroadcastPartOutcome, Data?) -> Void) -> BroadcastCancellable {
            let token = Token()
            self.loads.append(Load(request: request, completion: completion, token: token))
            return token
        }

        // Answers the newest open load of `request`.
        func complete(_ request: BroadcastPartRequest, _ outcome: BroadcastPartOutcome, bytes: Int = 0, file: StaticString = #filePath, line: UInt = #line) {
            guard let load = self.loads.last(where: { $0.request == request && !$0.completed && !$0.token.cancelled }) else {
                XCTFail("no open load of \(request)", file: file, line: line)
                return
            }
            load.completed = true
            var data: Data?
            if case .data = outcome {
                data = Data(count: bytes)
            }
            load.completion(outcome, data)
        }

        func handOverAudio(segmentTimestampMs: Int64, data: Data, gate: BroadcastAudioHandover.Gate) {
            self.handOvers.append(HandOver(timestampMs: segmentTimestampMs, bytes: data.count, gate: gate))
        }

        func playAudio(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
            self.audioPlays.append(segmentTimestampMs)
        }

        func setAudioActive(_ isActive: Bool) {
            self.events.append("active \(isActive)")
        }

        func setAudioVolume(ssrc: UInt32, volume: Float) {
            self.volumes.append((ssrc, volume))
        }

        func resetAudio() {
            self.resets += 1
            self.events.append("reset")
        }

        func takeAudioLevels() -> [BroadcastAudioLevelSample] {
            self.levelPolls += 1
            return self.levels
        }

        func deliverVideo(_ segment: BroadcastSegment, data: [BroadcastPartRequest: Data]) {
            self.videoDeliveries.append((segment, data))
        }

        func playVideo(segmentTimestampMs: Int64, at hostTime: Double, offsetMs: Int) {
            self.videoPlays.append(segmentTimestampMs)
        }

        func stopVideo() {
            self.videoStops += 1
        }

        func requestRejoin() {
            self.rejoinRequests += 1
        }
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

    private func data(_ videoChannels: [String: Int32] = [:]) -> BroadcastPartOutcome {
        return .data(bytes: 12_300, responseTimestamp: 0.0, info: BroadcastPartInfo(videoChannels: videoChannels, audioDurationMs: 1000))
    }

    private func videoData(_ bytes: Int64 = 60_000) -> BroadcastPartOutcome {
        return .data(bytes: bytes, responseTimestamp: 0.0, info: BroadcastPartInfo())
    }

    // On a 20 Mbit/s estimate, so every channel takes its ceiling.
    private func make() -> (Platform, BroadcastListenerSession) {
        let platform = Platform()
        let store = HLSBandwidthStore()
        let _ = store.sample(durationMs: 1000.0, bytes: 2_500_000, networkClass: .unknown, defaultEstimate: 500_000.0, now: 0.0)
        let session = BroadcastListenerSession(platform: platform, bandwidthStore: store)
        return (platform, session)
    }

    // Enters broadcast and plays 97 000 from its 500 ms with 98 000 behind it.
    private func startPlaying(_ platform: Platform, _ session: BroadcastListenerSession) {
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.answerEdge(platform.edgeRequests - 1, 100_500)
        platform.complete(self.audio(97_000), self.data(), bytes: 4000)
        platform.complete(self.audio(98_000), self.data(), bytes: 4000)
    }

    func testEnteringBroadcastStartsAControllerAndActivatesTheCore() {
        let (platform, session) = self.make()
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(platform.edgeRequests, 1)
        XCTAssertEqual(platform.events, ["active true"])
        XCTAssertTrue(session.isBroadcastPlaying)
        platform.answerEdge(0, 100_500)
        platform.complete(self.audio(97_000), self.data(), bytes: 4000)
        platform.complete(self.audio(98_000), self.data(), bytes: 4000)
        XCTAssertEqual(platform.audioPlays, [97_000, 98_000])
        XCTAssertEqual(platform.videoPlays, [97_000, 98_000])
        XCTAssertEqual(platform.handOvers.map(\.timestampMs), [97_000, 98_000])
    }

    func testLeavingBroadcastWithoutKeepStopsAndResetsTheCore() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        let pending = platform.pendingRequests
        XCTAssertFalse(pending.isEmpty)
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        XCTAssertFalse(session.isBroadcastPlaying)
        XCTAssertEqual(platform.events, ["active true", "active false", "reset"])
        XCTAssertEqual(platform.resets, 1)
        XCTAssertTrue(platform.pendingRequests.isEmpty)
        XCTAssertEqual(platform.videoStops, 1)
    }

    func testAKeptBroadcastPlaysUntilRtcConnects() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        platform.advance(by: 0.6)
        session.setMode(.none, keepBroadcastIfWasEnabled: true)
        platform.advance(by: 0.5)
        XCTAssertTrue(session.isBroadcastPlaying)
        XCTAssertEqual(session.networkState, BroadcastHandoffCoordinator.NetworkState(isConnected: true, isTransitioningFromBroadcastToRtc: true, mode: .none))
        session.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(session.isBroadcastPlaying)
        session.setRtcConnected(true)
        XCTAssertFalse(session.isBroadcastPlaying)
        XCTAssertEqual(platform.resets, 1)
        XCTAssertEqual(session.networkState, BroadcastHandoffCoordinator.NetworkState(isConnected: true, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
    }

    func testAnRtcCallShowsTheEnginesConnectivityAndNeverPlays() {
        let (platform, session) = self.make()
        var states: [BroadcastHandoffCoordinator.NetworkState] = []
        session.networkStateUpdated = { state in
            states.append(state)
        }
        session.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        session.setRtcConnected(true)
        platform.advance(by: 2.0)
        XCTAssertEqual(session.networkState, BroadcastHandoffCoordinator.NetworkState(isConnected: true, isTransitioningFromBroadcastToRtc: false, mode: .rtc))
        XCTAssertEqual(states.last, session.networkState)
        XCTAssertEqual(platform.events, [])
        XCTAssertEqual(platform.edgeRequests, 0)
    }

    func testARejoinTheSessionAskedForKeepsPlaying() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        guard let next = platform.pendingRequests.first(where: { $0.kind == .audio }) else {
            XCTFail("no pending audio load")
            return
        }
        platform.complete(next, .rejoinNeeded)
        XCTAssertEqual(platform.rejoinRequests, 1)
        // The call's requestCall sets `none` without keep: the session holds broadcast through it.
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(session.isBroadcastPlaying)
        XCTAssertEqual(platform.resets, 0)
        XCTAssertEqual(platform.loads.filter({ $0.request == next }).count, 1)
        // The broadcast join: the controller continues after its last ready segment, with the same controller.
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(platform.loads.filter({ $0.request == next }).count, 2)
        XCTAssertEqual(platform.edgeRequests, 1)
        XCTAssertEqual(platform.events, ["active true"])
    }

    func testARejoinAnsweredWithRtcStopsAtOnce() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        guard let next = platform.pendingRequests.first(where: { $0.kind == .audio }) else {
            XCTFail("no pending audio load")
            return
        }
        platform.complete(next, .rejoinNeeded)
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        session.setMode(.rtc, keepBroadcastIfWasEnabled: false)
        XCTAssertFalse(session.isBroadcastPlaying)
        XCTAssertEqual(platform.resets, 1)
    }

    func testEveryPlayGetsAFreshControllerAndAResetCore() {
        let (platform, session) = self.make()
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(platform.edges[0].token.cancelled)
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        XCTAssertEqual(platform.edgeRequests, 2)
        XCTAssertEqual(platform.events, ["active true", "active false", "reset", "active true"])
        // The first controller's answer arrives late: nothing.
        platform.answerEdge(0, 100_500)
        XCTAssertTrue(platform.loads.isEmpty)
        platform.answerEdge(1, 100_500)
        XCTAssertEqual(platform.pendingRequests, [self.audio(97_000), self.audio(98_000)])
    }

    func testAudioStillDecodingWhenStoppedNeverReachesTheCore() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        let gates = platform.handOvers.map(\.gate)
        XCTAssertEqual(gates.count, 2)
        XCTAssertFalse(gates[0].isClosed)
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        XCTAssertTrue(gates.allSatisfy(\.isClosed))
    }

    func testAudioIsHandedOverOncePerSegmentAndBytesAreDroppedAtDelivery() {
        let (platform, session) = self.make()
        session.setRequestedVideoChannels([self.tile("ep-0", .thumbnail)])
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.answerEdge(0, 100_500)
        platform.complete(self.audio(97_000), self.data(["ep-0": 1]), bytes: 4000)
        platform.complete(self.audio(98_000), self.data(["ep-0": 1]), bytes: 4000)
        platform.complete(self.audio(99_000), self.data(["ep-0": 5]), bytes: 4000)
        platform.complete(self.video(99_000, 5, .thumbnail), self.videoData(), bytes: 6000)
        XCTAssertEqual(platform.videoDeliveries.last?.segment.timestampMs, 99_000)
        platform.advance(by: 0.1)
        session.setRequestedVideoChannels([self.tile("ep-0", .full)])
        platform.complete(self.video(99_000, 5, .full), self.videoData(180_000), bytes: 18_000)

        let deliveries = platform.videoDeliveries.filter({ $0.segment.timestampMs == 99_000 })
        XCTAssertEqual(deliveries.count, 2)
        XCTAssertEqual(deliveries[0].data[self.video(99_000, 5, .thumbnail)]?.count, 6000)
        XCTAssertEqual(deliveries[0].data[self.audio(99_000)]?.count, 4000)
        // The re-delivery carries only the re-fetched part's bytes.
        XCTAssertEqual(deliveries[1].data.keys.sorted(by: { "\($0)" < "\($1)" }), [self.video(99_000, 5, .full)])
        XCTAssertEqual(platform.handOvers.filter({ $0.timestampMs == 99_000 }).count, 1)
        XCTAssertEqual(session.heldPartCount, 0)
    }

    func testLevelsArePolledEvery100msWhilePlaying() {
        let (platform, session) = self.make()
        var reports: [[BroadcastAudioLevelSample]] = []
        session.levelsUpdated = { levels in
            reports.append(levels)
        }
        platform.levels = [BroadcastAudioLevelSample(ssrc: 11, level: 0.4, voice: true)]
        platform.advance(by: 0.3)
        XCTAssertEqual(platform.levelPolls, 0)
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.advance(by: 0.1)
        XCTAssertEqual(reports.count, 1)
        platform.advance(by: 0.1)
        XCTAssertEqual(reports, [platform.levels, platform.levels])
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        let polls = platform.levelPolls
        platform.advance(by: 0.5)
        XCTAssertEqual(platform.levelPolls, polls)
        // An empty poll reports nothing.
        platform.levels = []
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.advance(by: 0.3)
        XCTAssertEqual(reports.count, 2)
    }

    func testVolumesReachTheCoreWhetherPlayingOrNot() {
        let (platform, session) = self.make()
        session.setVolume(ssrc: 11, volume: 0.5)
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        session.setVolume(ssrc: 12, volume: 2.0)
        XCTAssertEqual(platform.volumes.map(\.0), [11, 12])
        XCTAssertEqual(platform.volumes.map(\.1), [0.5, 2.0])
    }

    func testRequestedChannelsCarryIntoTheNextPlay() {
        let (platform, session) = self.make()
        session.setRequestedVideoChannels([self.tile("ep-0", .medium)])
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        session.setMode(.none, keepBroadcastIfWasEnabled: false)
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.answerEdge(1, 100_500)
        platform.complete(self.audio(97_000), self.data(["ep-0": 1]), bytes: 4000)
        platform.complete(self.audio(98_000), self.data(["ep-0": 1]), bytes: 4000)
        XCTAssertTrue(platform.pendingRequests.contains(where: { request in
            if case .video(1, .medium) = request.kind {
                return true
            }
            return false
        }))
    }

    func testStopKeepingAudioLeavesTheCoreActiveAndUnreset() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        let gates = platform.handOvers.map(\.gate)
        session.stop(keepingAudio: true)
        XCTAssertEqual(platform.events, ["active true"])
        XCTAssertEqual(platform.resets, 0)
        XCTAssertTrue(gates.allSatisfy(\.isClosed))
        XCTAssertTrue(platform.pendingRequests.isEmpty)
        // Nothing moves afterwards.
        session.setMode(.broadcast, keepBroadcastIfWasEnabled: false)
        platform.advance(by: 1.0)
        XCTAssertEqual(platform.edgeRequests, 1)
    }

    func testStopEndsAPlayingSessionAndResetsTheCore() {
        let (platform, session) = self.make()
        self.startPlaying(platform, session)
        session.stop()
        XCTAssertFalse(session.isBroadcastPlaying)
        XCTAssertEqual(platform.events, ["active true", "active false", "reset"])
    }
}

import Foundation
import XCTest
@testable import BroadcastPlayback

// The lab's link, server and baseline table: copies of the Go SFU's broadcast server (`tools/go_sfu/broadcast_server.go`)
// and of the recorded old-engine baseline, so lab numbers compare with the testbench's.
final class BroadcastLabInfrastructureTests: XCTestCase {
    private let start: Int64 = 100_000

    func testAResponseLandsARoundTripPlusItsTransferAfterItsRequest() {
        let link = PartLink(profile: LabProfiles.threeG, startTime: 0.0)
        XCTAssertEqual(link.finishTime(bytes: 18_750, sentAt: 0.0), 0.4, accuracy: 1e-9)
    }

    func testResponsesQueueBehindEachOther() {
        let link = PartLink(profile: LabProfiles.threeG, startTime: 0.0)
        XCTAssertEqual(link.finishTime(bytes: 18_750, sentAt: 0.0), 0.4, accuracy: 1e-9)
        XCTAssertEqual(link.finishTime(bytes: 18_750, sentAt: 0.0), 0.5, accuracy: 1e-9)
    }

    // The server's answer time as the owner's iPhone saw it (2026-11-23): a seeded draw per request, the same every run.
    func testServerWaitIsDeterministicAndCalibrated() {
        let first = (0 ..< 1000).map { LabProfiles.deviceServerWait($0) }
        let second = (0 ..< 1000).map { LabProfiles.deviceServerWait($0) }
        XCTAssertEqual(first, second)
        let sorted = first.sorted()
        XCTAssertEqual(sorted[500], 0.37, accuracy: 0.03)
        XCTAssertEqual(sorted[900], 0.75, accuracy: 0.06)
        XCTAssertGreaterThanOrEqual(sorted.first ?? 0.0, 0.25)
        XCTAssertLessThanOrEqual(sorted.last ?? 0.0, 1.6)
    }

    func testAWaitingResponseStartsAfterItsWait() {
        let profile = LabProfile(name: "test-wait", steps: [(0.0, 50_000_000.0)], roundTrip: 0.02, serverWait: { _ in 0.5 })
        let link = PartLink(profile: profile, startTime: 0.0)
        let transfer = link.transfer(bytes: 12_500, sentAt: 0.0)
        XCTAssertEqual(transfer.begin, 0.52, accuracy: 1e-9)
        XCTAssertEqual(transfer.finish, 0.522, accuracy: 1e-9)
    }

    // The server's wait leaves the link idle and answers come back as the server sends them: a short wait is not queued
    // behind a longer one asked before it.
    func testAShortWaitIsNotQueuedBehindALongerOne() {
        let waits = [1.0, 0.3]
        let profile = LabProfile(name: "test-waits", steps: [(0.0, 50_000_000.0)], roundTrip: 0.02, serverWait: { waits[$0] })
        let link = PartLink(profile: profile, startTime: 0.0)
        let slow = link.transfer(bytes: 12_500, sentAt: 0.0)
        let fast = link.transfer(bytes: 12_500, sentAt: 0.0)
        XCTAssertEqual(slow.begin, 1.02, accuracy: 1e-9)
        XCTAssertEqual(fast.begin, 0.32, accuracy: 1e-9)
        XCTAssertEqual(fast.finish, 0.322, accuracy: 1e-9)
    }

    // The share of video played at its tile's ceiling: each played segment's latest delivery, its parts against the tiles'
    // ceilings at the play time.
    func testTheQualityMetricCountsPlayedPartsAtTheirCeiling() {
        func segment(_ timestampMs: Int64, _ video: [String: BroadcastQuality]) -> BroadcastSegment {
            var parts: [String: BroadcastPartRequest] = [:]
            for (endpointId, quality) in video {
                parts[endpointId] = BroadcastPartRequest(timestampMs: timestampMs, kind: .video(channelId: 1, quality: quality))
            }
            return BroadcastSegment(timestampMs: timestampMs, primary: BroadcastPartRequest(timestampMs: timestampMs, kind: .audio), video: parts, info: BroadcastPartInfo())
        }
        let ceilings: [String: BroadcastQuality] = ["ep-1": .full, "ep-2": .thumbnail]
        let plays: [(time: Double, timestampMs: Int64)] = [(4.0, 4_000), (5.0, 5_000), (6.0, 6_000)]
        let deliveries: [(time: Double, segment: BroadcastSegment)] = [
            (3.5, segment(4_000, ["ep-1": .medium, "ep-2": .thumbnail])),
            // Re-delivered at full: the latest delivery counts.
            (3.8, segment(4_000, ["ep-1": .full, "ep-2": .thumbnail])),
            (4.5, segment(5_000, ["ep-1": .medium, "ep-2": .thumbnail]))
            // 6 000 never delivered: not counted.
        ]
        let share = BroadcastLab.atCeilingShare(plays: plays, deliveries: deliveries, ceilings: { _ in ceilings }, from: 3.0, excluding: nil)
        XCTAssertEqual(share ?? -1.0, 3.0 / 4.0, accuracy: 1e-9)
    }

    func testTheBandwidthIsTheStepInForceWhenTheResponseBegins() {
        let link = PartLink(profile: LabProfiles.stepDown, startTime: 0.0)
        // Sent at 29.95, it begins at 30.03, after the step to 1 Mbit/s.
        XCTAssertEqual(link.finishTime(bytes: 12_500, sentAt: 29.95), 30.13, accuracy: 1e-9)
    }

    func testTheServersPartRules() {
        let server = SimulatedBroadcastServer(scenario: .audio, events: .none, startServerMs: self.start)
        let part = BroadcastPartRequest(timestampMs: 100_000, kind: .audio)
        XCTAssertEqual(server.answer(part, serverNowMs: 101_299).outcome, .notReady)
        let available = server.answer(part, serverNowMs: 101_300)
        XCTAssertEqual(available.outcome, .data(bytes: Int64(SimulatedBroadcastServer.audioBytes), responseTimestamp: 101.3, info: BroadcastPartInfo(videoChannels: [:], audioDurationMs: 1000)))
        XCTAssertEqual(available.bytes, SimulatedBroadcastServer.audioBytes)
        XCTAssertEqual(server.answer(BroadcastPartRequest(timestampMs: 70_000, kind: .audio), serverNowMs: 101_300).outcome, .resyncNeeded(responseTimestamp: 101.3))
        XCTAssertEqual(server.answer(BroadcastPartRequest(timestampMs: 100_500, kind: .audio), serverNowMs: 101_300).outcome, .resyncNeeded(responseTimestamp: 101.3))
        XCTAssertEqual(server.answer(BroadcastPartRequest(timestampMs: 0, kind: .audio), serverNowMs: 101_300).outcome, .resyncNeeded(responseTimestamp: 101.3))
        XCTAssertEqual(server.lastPartMs(serverNowMs: 101_299), 99_000)
        XCTAssertEqual(server.lastPartMs(serverNowMs: 101_300), 100_000)
    }

    func testScriptedEvents() {
        let server = SimulatedBroadcastServer(scenario: .audio, events: .standard, startServerMs: self.start)
        let available = { (nowMs: Int64) -> BroadcastPartRequest in
            return BroadcastPartRequest(timestampMs: BroadcastLivePosition.partTimestamp(containing: nowMs - 1300), kind: .audio)
        }
        func answer(atSecond second: Double) -> BroadcastPartOutcome {
            let nowMs = self.start + Int64((second * 1000.0).rounded())
            return server.answer(available(nowMs), serverNowMs: nowMs).outcome
        }
        if case .data = answer(atSecond: 7.9) {} else { XCTFail("before the burst") }
        XCTAssertEqual(answer(atSecond: 8.0), .notReady)
        XCTAssertEqual(answer(atSecond: 9.99), .notReady)
        if case .data = answer(atSecond: 10.0) {} else { XCTFail("after the burst") }
        if case .data = answer(atSecond: 13.9) {} else { XCTFail("before the resync") }
        XCTAssertEqual(answer(atSecond: 14.2), .resyncNeeded(responseTimestamp: Double(self.start + 14_200) / 1000.0))
        if case .data = answer(atSecond: 14.3) {} else { XCTFail("the resync fires once") }
        XCTAssertEqual(answer(atSecond: 18.5), .rejoinNeeded)
        if case .data = answer(atSecond: 18.6) {} else { XCTFail("the join-missing fires once") }
    }

    func testTilesAudioPartsCarryTheEndpointMapping() {
        let tiles = SimulatedBroadcastServer(scenario: .tiles, events: .none, startServerMs: self.start)
        guard case let .data(_, _, info) = tiles.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .audio), serverNowMs: 101_300).outcome else {
            XCTFail("no data")
            return
        }
        XCTAssertEqual(info.videoChannels, ["ep-0": 1, "ep-1": 2, "ep-2": 3])
        XCTAssertEqual(info.audioDurationMs, 1000)
        let audio = SimulatedBroadcastServer(scenario: .audio, events: .none, startServerMs: self.start)
        guard case let .data(_, _, audioInfo) = audio.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .audio), serverNowMs: 101_300).outcome else {
            XCTFail("no data")
            return
        }
        XCTAssertEqual(audioInfo.videoChannels, [:])
        XCTAssertEqual(tiles.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .video(channelId: 4, quality: .full)), serverNowMs: 101_300).outcome, .resyncNeeded(responseTimestamp: 101.3))
        let video = tiles.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .video(channelId: 3, quality: .full)), serverNowMs: 101_300)
        XCTAssertEqual(video.bytes, SimulatedBroadcastServer.videoBytes[2][0])
    }

    func testStatsUseTheGoServersKeys() {
        let tiles = SimulatedBroadcastServer(scenario: .tiles, events: .none, startServerMs: self.start)
        let _ = tiles.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .audio), serverNowMs: 101_300)
        let _ = tiles.answer(BroadcastPartRequest(timestampMs: 101_000, kind: .audio), serverNowMs: 101_300)
        let notReady = tiles.answer(BroadcastPartRequest(timestampMs: 101_000, kind: .video(channelId: 2, quality: .medium)), serverNowMs: 101_300)
        let _ = tiles.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .video(channelId: 2, quality: .medium)), serverNowMs: 101_300)
        let _ = tiles.answer(BroadcastPartRequest(timestampMs: 100_500, kind: .video(channelId: 2, quality: .thumbnail)), serverNowMs: 101_300)
        XCTAssertEqual(tiles.requests["audio"], ["success": 1, "notReady": 1])
        XCTAssertEqual(tiles.requests["video_q1"], ["success": 1, "notReady": 1])
        XCTAssertEqual(tiles.requests["video_q0"], ["resync": 1])
        XCTAssertEqual(tiles.bytes["audio"], SimulatedBroadcastServer.audioBytes)
        XCTAssertEqual(tiles.bytes["video_q1"], SimulatedBroadcastServer.videoBytes[1][0])
        XCTAssertNil(tiles.bytes["video_q0"])
        XCTAssertEqual(notReady.bytes, 100)

        let unified = SimulatedBroadcastServer(scenario: .unified, events: LabEvents(notReadyBurstAt: nil, resyncAt: nil, joinMissingAt: 18.0), startServerMs: self.start)
        let _ = unified.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .unified(quality: .full)), serverNowMs: self.start + 18_000)
        let _ = unified.answer(BroadcastPartRequest(timestampMs: 100_000, kind: .unified(quality: .thumbnail)), serverNowMs: 101_300)
        XCTAssertEqual(unified.requests["unified_q2"], ["joinMissing": 1])
        XCTAssertEqual(unified.requests["unified_q0"], ["success": 1])
        XCTAssertEqual(unified.bytes["unified_q0"], SimulatedBroadcastServer.unifiedBytes[0][0])
    }

    func testTheLabEnvironmentDeliversThroughTheLink() {
        let server = SimulatedBroadcastServer(scenario: .audio, events: .none, startServerMs: 1_000_000)
        let environment = LabEnvironment(server: server, link: PartLink(profile: LabProfiles.threeG, startTime: 0.0), format: .listener, startServerMs: 1_000_000)
        var outcomes: [(String, Double)] = []
        let _ = environment.loadPart(BroadcastPartRequest(timestampMs: 997_000, kind: .audio), progress: { _ in }, completion: { _ in
            outcomes.append(("first", environment.now))
        })
        let cancelled = environment.loadPart(BroadcastPartRequest(timestampMs: 998_000, kind: .audio), progress: { _ in }, completion: { _ in
            outcomes.append(("cancelled", environment.now))
        })
        let _ = environment.loadPart(BroadcastPartRequest(timestampMs: 996_000, kind: .audio), progress: { _ in }, completion: { _ in
            outcomes.append(("third", environment.now))
        })
        cancelled.cancel()
        environment.advance(by: 5.0)
        let transfer = 8.0 * Double(SimulatedBroadcastServer.audioBytes) / 1_500_000.0
        XCTAssertEqual(outcomes.map(\.0), ["first", "third"])
        XCTAssertEqual(outcomes[0].1, 0.3 + transfer, accuracy: 1e-9)
        // The cancelled response still held the link: the third queued behind it.
        XCTAssertEqual(outcomes[1].1, 0.3 + 3.0 * transfer, accuracy: 1e-9)
        XCTAssertEqual(environment.serverNowMs, 1_005_000)
    }

    func testTheEngineBaselineHasEveryLabCell() {
        for scenario in ["audio", "tiles", "unified"] {
            for profile in ["wifi", "lte", "poor-lte", "3g", "step-down"] {
                for events in ["none", "events"] {
                    XCTAssertNotNil(BroadcastEngineBaseline.cells["\(scenario)-\(profile)-\(events)"], "\(scenario)-\(profile)-\(events)")
                }
            }
        }
        XCTAssertEqual(BroadcastEngineBaseline.cells.count, 30)
        XCTAssertEqual(BroadcastEngineBaseline.cells["audio-wifi-none"]?["audio.startMs"]?.median, 1082.5)
    }
}

import Foundation
import XCTest
@testable import BroadcastPlayback

// The lab's gate: the controller against the old engine's scheduler (`LegacyEngineModel`, calibrated against the
// recorded engine in `BroadcastLabCalibrationTests`) on the testbench's server, link and scenarios, medians over the 10
// join phases. The lab sees start, stalls and latency on the playback clock, and the server's requests; what is heard
// and seen (the audio ring, decode time, frames, heard blocks) is Plan 5's testbench run. Tables print with
// --test_output=all.
final class BroadcastLabTests: XCTestCase {
    private static let gateKeys = ["audio.startMs", "audio.stallCount", "audio.stallMs", "audio.latencyMedianMs"]
    private static let tableKeys = ["audio.startMs", "audio.stallCount", "audio.stallMs", "audio.latencyMedianMs", "server.bytes.audio", "server.bytes.video_q0", "server.bytes.video_q1", "server.bytes.video_q2", "server.bytes.unified_q0", "server.bytes.unified_q1", "server.bytes.unified_q2"]

    private static let controller = LabImplementation.controller(BroadcastPlaybackController.Configuration(), progressChunk: nil)

    // The gate's tolerances, on medians: start at most 50 ms later, no more stalls, at most 250 ms more stall time, at
    // most 100 ms further from live (in a cell with events, against the old engine, beyond the time the candidate itself
    // stalled).
    private func gateFailures(_ cell: LabCell, candidate: [String: Double], reference: [String: Double], againstLegacy: Bool) -> [String] {
        let name = cell.name
        var failures: [String] = []
        func check(_ key: String, slack: Double) {
            guard let value = candidate[key] else {
                failures.append("\(name) \(key): missing")
                return
            }
            let base = reference[key] ?? 0.0
            if value > base + slack {
                failures.append("\(name) \(key): \(value) against \(base)")
            }
        }
        check("audio.startMs", slack: 50.0)
        check("audio.stallCount", slack: 0.0)
        check("audio.stallMs", slack: 250.0)
        // No catch-up (hls.js, the spec): a stall's length stays in the latency, where the old engine takes it back out by
        // restarting at a rejoin and re-anchoring at the server's second at a resync, paying in silence. Only those
        // events excuse it, and only against the old engine.
        let excusedStall = againstLegacy && cell.hasEvents ? (candidate["audio.stallMs"] ?? 0.0) : 0.0
        check("audio.latencyMedianMs", slack: 100.0 + excusedStall)
        return failures
    }

    private static func medians(_ summary: [String: LabSummary]) -> [String: Double] {
        return summary.mapValues(\.median)
    }

    // A cell without events (or the controller against its own baseline) holds latency to +100 ms whatever it stalled;
    // the stall allowance is only for event cells against the old engine.
    func testTheGateHoldsLatencyWhereNoEventExcusesIt() {
        guard let none = BroadcastLab.cells.first(where: { $0.name == "tiles-step-down-none" }), let events = BroadcastLab.cells.first(where: { $0.name == "tiles-step-down-events" }) else {
            XCTFail("no cells")
            return
        }
        let reference: [String: Double] = ["audio.startMs": 100.0, "audio.stallCount": 1.0, "audio.stallMs": 4130.0, "audio.latencyMedianMs": 7226.0]
        var candidate = reference
        candidate["audio.latencyMedianMs"] = 11_000.0
        XCTAssertFalse(self.gateFailures(none, candidate: candidate, reference: reference, againstLegacy: true).isEmpty)
        XCTAssertFalse(self.gateFailures(events, candidate: candidate, reference: reference, againstLegacy: false).isEmpty)
        XCTAssertTrue(self.gateFailures(events, candidate: candidate, reference: reference, againstLegacy: true).isEmpty)
    }

    func testTheControllerIsNoWorseThanTheLegacyModelInAnyCell() {
        var failures: [String] = []
        var rows: [(LabCell, [String: LabSummary])] = []
        for cell in BroadcastLab.cells {
            let legacy = BroadcastLab.summarize(cell, .legacy)
            let candidate = BroadcastLab.summarize(cell, BroadcastLabTests.controller)
            failures += self.gateFailures(cell, candidate: BroadcastLabTests.medians(candidate), reference: BroadcastLabTests.medians(legacy), againstLegacy: true)
            rows.append((cell, candidate))
            rows.append((LabCell(scenario: cell.scenario, profile: LabProfile(name: cell.profile.name + "/old", steps: cell.profile.steps, roundTrip: cell.profile.roundTrip), hasEvents: cell.hasEvents), legacy))
        }
        labPrint("controller and legacy (\"/old\"), medians\n" + BroadcastLab.table(rows, keys: BroadcastLabTests.gateKeys))
        XCTAssertEqual(failures, [])
    }

    func testTilesOnSlowLinksStallLessThanTheLegacyModel() {
        for name in ["tiles-3g-none", "tiles-step-down-none"] {
            guard let cell = BroadcastLab.cells.first(where: { $0.name == name }) else {
                XCTFail("no cell \(name)")
                continue
            }
            let legacy = BroadcastLab.summarize(cell, .legacy)["audio.stallCount"]?.median ?? 0.0
            let candidate = BroadcastLab.summarize(cell, BroadcastLabTests.controller)["audio.stallCount"]?.median ?? 0.0
            XCTAssertLessThan(candidate, legacy, name)
        }
    }

    // After the 10 s swap (ep-0 thumbnail → full, ep-2 full → thumbnail) the segments ep-0 had buffered at thumbnail are
    // fetched again at full on ep-0's own channel, and ep-2's are not fetched again.
    func testTheTilesSwapRefetchesBufferedSegmentsByEndpoint() {
        guard let cell = BroadcastLab.cells.first(where: { $0.name == "tiles-wifi-none" }) else {
            XCTFail("no cell")
            return
        }
        var environment: LabEnvironment?
        let _ = BroadcastLab.run(cell, BroadcastLabTests.controller, phaseMs: 0, inspect: { environment = $0 })
        guard let environment else {
            XCTFail("no run")
            return
        }
        let swap = BroadcastLab.tilesSwapTime
        for (_, segment) in environment.deliveries {
            if let request = segment.video["ep-0"], case let .video(channelId, _) = request.kind {
                XCTAssertEqual(channelId, 1, "\(segment.timestampMs)")
            }
        }
        guard let playing = environment.plays.last(where: { $0.time <= swap })?.timestampMs else {
            XCTFail("nothing played before the swap")
            return
        }
        let queued = Set(environment.deliveries.filter({ $0.time <= swap && $0.segment.timestampMs > playing }).map(\.segment.timestampMs))
        // A re-fetch takes a round trip and the part's transfer: only segments that start playing 0.25 s or more after
        // the swap can have it land in time.
        let refetchable = queued.filter { timestamp in
            environment.plays.first(where: { $0.timestampMs == timestamp }).map { $0.time > swap + 0.25 } ?? true
        }
        XCTAssertFalse(refetchable.isEmpty)
        for timestamp in refetchable {
            let again = environment.deliveries.filter({ $0.time > swap && $0.segment.timestampMs == timestamp })
            XCTAssertTrue(again.contains(where: { $0.segment.video["ep-0"]?.kind == .video(channelId: 1, quality: .full) }), "\(timestamp) not re-delivered at full")
            XCTAssertFalse(environment.loadRequests.contains(where: { load in
                guard load.time > swap, load.request.timestampMs == timestamp, case let .video(channelId, _) = load.request.kind else {
                    return false
                }
                return channelId == 3
            }), "\(timestamp): ep-2 fetched again")
        }
    }

    func testTheResumeBufferSweep() {
        var tables: [String] = []
        var sweep: [Int: [String: [String: LabSummary]]] = [:]
        for resume in [3000, 2000, 1000] {
            var configuration = BroadcastPlaybackController.Configuration()
            configuration.resumeBufferMs = resume
            configuration.unifiedResumeBufferMs = resume
            var rows: [(LabCell, [String: LabSummary])] = []
            for cell in BroadcastLab.cells {
                let summary = BroadcastLab.summarize(cell, .controller(configuration, progressChunk: nil))
                sweep[resume, default: [:]][cell.name] = summary
                rows.append((cell, summary))
            }
            tables.append("resumeBufferMs \(resume)\n" + BroadcastLab.table(rows, keys: ["audio.stallCount", "audio.stallMs", "audio.latencyMedianMs"]))
        }
        labPrint(tables.joined(separator: "\n"))
        // The defaults (2000 for both) against today's 3000. With the stream ladder at medium and full no value wins every
        // cell (the configuration's comment), so the defaults hold 3000's stalls to one more and 250 ms more in any cell.
        guard let base = sweep[3000] else {
            return
        }
        let current = Dictionary(uniqueKeysWithValues: BroadcastLab.cells.map { ($0.name, BroadcastLab.summarize($0, BroadcastLabTests.controller)) })
        for cell in BroadcastLab.cells {
            let value = current[cell.name] ?? [:]
            let reference = base[cell.name] ?? [:]
            XCTAssertLessThanOrEqual(value["audio.stallCount"]?.median ?? 0.0, (reference["audio.stallCount"]?.median ?? 0.0) + 1.0, cell.name)
            XCTAssertLessThanOrEqual(value["audio.stallMs"]?.median ?? 0.0, (reference["audio.stallMs"]?.median ?? 0.0) + 250.0, cell.name)
        }
    }

    // The stream cells with `ChunkMediaPlayerV2` as it is today (it stops below 1 s ahead, \"/1s\": what the stream path
    // costs if Plan 6 cannot give it a live threshold) and with the 0.2 s the gate models, and the gate's player with a
    // 1 s start buffer instead of 2 s (\"/start1s\", for Plan 6).
    func testStreamsAgainstTodaysPlayerThreshold() {
        var rows: [(LabCell, [String: LabSummary])] = []
        var startOneSecond = BroadcastPlaybackController.Configuration()
        startOneSecond.unifiedStartBufferMs = 1000
        func renamed(_ cell: LabCell, _ suffix: String) -> LabCell {
            return LabCell(scenario: cell.scenario, profile: LabProfile(name: cell.profile.name + suffix, steps: cell.profile.steps, roundTrip: cell.profile.roundTrip), hasEvents: cell.hasEvents)
        }
        for cell in BroadcastLab.cells where cell.scenario == .unified {
            rows.append((cell, BroadcastLab.summarize(cell, BroadcastLabTests.controller)))
            rows.append((renamed(cell, "/1s"), BroadcastLab.summarize(cell, BroadcastLabTests.controller, playerMinimumAheadMs: LabPlayerModel.measuredMinimumAheadMs)))
            rows.append((renamed(cell, "/start1s"), BroadcastLab.summarize(cell, .controller(startOneSecond, progressChunk: nil))))
            rows.append((renamed(cell, "/old"), BroadcastLab.summarize(cell, .legacy)))
        }
        labPrint("streams: the gate's player (0.2 s), today's (\"/1s\"), a 1 s start buffer (\"/start1s\"), the old engine (\"/old\"), medians\n" + BroadcastLab.table(rows, keys: BroadcastLabTests.gateKeys))
    }

    // Time-only abandon (whole responses), ranged loads whose progress the abandon rule reads (64 KB), and no abandon at
    // all, in that order per cell.
    func testRangedProgressAgainstTimeOnly() {
        var rows: [(LabCell, [String: LabSummary])] = []
        var noAbandon = BroadcastPlaybackController.Configuration()
        noAbandon.abandonPollInterval = .infinity
        for cell in BroadcastLab.cells {
            rows.append((cell, BroadcastLab.summarize(cell, BroadcastLabTests.controller)))
            let ranged = BroadcastLab.summarize(cell, .controller(BroadcastPlaybackController.Configuration(), progressChunk: 65_536))
            rows.append((LabCell(scenario: cell.scenario, profile: LabProfile(name: cell.profile.name + "/ranged", steps: cell.profile.steps, roundTrip: cell.profile.roundTrip), hasEvents: cell.hasEvents), ranged))
            let none = BroadcastLab.summarize(cell, .controller(noAbandon, progressChunk: nil))
            rows.append((LabCell(scenario: cell.scenario, profile: LabProfile(name: cell.profile.name + "/none", steps: cell.profile.steps, roundTrip: cell.profile.roundTrip), hasEvents: cell.hasEvents), none))
        }
        labPrint("time-only, ranged (\"/ranged\") and no abandon (\"/none\"), medians\n" + BroadcastLab.table(rows, keys: BroadcastLabTests.gateKeys))
    }

    func testBaselineTable() {
        let rows = BroadcastLab.cells.map { ($0, BroadcastLab.summarize($0, BroadcastLabTests.controller)) }
        labPrint("controller, medians\n" + BroadcastLab.table(rows, keys: BroadcastLabTests.tableKeys))
        var lines: [String] = []
        for (cell, summary) in rows {
            let values = BroadcastLabTests.gateKeys.compactMap { key in summary[key].map { "\"\(key)\": \(String(format: "%.1f", $0.median))" } }
            lines.append("        \"\(cell.name)\": [\(values.joined(separator: ", "))],")
        }
        labPrint("BroadcastLabBaseline rows\n" + lines.joined(separator: "\n"))
    }

    func testNoCellIsWorseThanTheLabBaseline() {
        var failures: [String] = []
        for cell in BroadcastLab.cells {
            guard let base = BroadcastLabBaseline.cells[cell.name] else {
                failures.append("\(cell.name): no baseline")
                continue
            }
            failures += self.gateFailures(cell, candidate: BroadcastLabTests.medians(BroadcastLab.summarize(cell, BroadcastLabTests.controller)), reference: base, againstLegacy: false)
        }
        XCTAssertEqual(failures, [])
    }
}

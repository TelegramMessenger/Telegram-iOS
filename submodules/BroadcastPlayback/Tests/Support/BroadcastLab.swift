import Foundation
import HLSPlayback
@testable import BroadcastPlayback

// One cell of the testbench's matrix (`run-broadcast-baseline.sh`), without the handoff scenario.
struct LabCell: Hashable {
    let scenario: LabScenario
    let profile: LabProfile
    let hasEvents: Bool

    var name: String {
        return "\(self.scenario.rawValue)-\(self.profile.name)-\(self.hasEvents ? "events" : "none")"
    }

    static func == (lhs: LabCell, rhs: LabCell) -> Bool {
        return lhs.name == rhs.name
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(self.name)
    }
}

enum LabImplementation {
    case legacy
    // `progressChunk`: ranged loads, whose progress the controller sees every that many bytes; nil: whole responses.
    case controller(BroadcastPlaybackController.Configuration, progressChunk: Int64?)
}

// Prints a table whole: stdout is flushed so XCTest's own lines do not cut into it.
func labPrint(_ text: String) {
    print(text)
    fflush(stdout)
}

struct LabSummary: Equatable {
    let median: Double
    let p10: Double
    let p90: Double
}

// The lab: one listener against the simulated server behind its link, for the testbench's scenarios, profiles and
// events, at the 10 join phases the testbench's runs are staggered over (run i of 10 joins at millisecond i · 100). Its
// metrics carry the testbench report's names; listener cells read the playback clock, unified cells the same values
// under `video.unified.*` too.
enum BroadcastLab {
    static let baseServerMs: Int64 = 1_800_000_000_000
    static let phasesMs: [Int64] = (0 ..< 10).map { Int64($0) * 100 }
    static let sampleStep = 0.01
    static let tilesSwapTime = 10.0

    static let cells: [LabCell] = {
        var result: [LabCell] = []
        for scenario in [LabScenario.audio, .tiles, .unified] {
            for profile in LabProfiles.all {
                for hasEvents in [false, true] {
                    result.append(LabCell(scenario: scenario, profile: profile, hasEvents: hasEvents))
                }
            }
        }
        return result
    }()

    // `broadcast_tiles` in `tools/cli/broadcast_mode.cpp` (at tgcalls 66a4591): ep-0 thumbnail, ep-1 medium, ep-2 full, all from thumbnail; at 10 s
    // ep-0 and ep-2 swap.
    static let initialTiles: [BroadcastVideoChannelRequest] = [
        BroadcastVideoChannelRequest(endpointId: "ep-0", minQuality: .thumbnail, maxQuality: .thumbnail),
        BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
        BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .full)
    ]
    static let swappedTiles: [BroadcastVideoChannelRequest] = [
        BroadcastVideoChannelRequest(endpointId: "ep-0", minQuality: .thumbnail, maxQuality: .full),
        BroadcastVideoChannelRequest(endpointId: "ep-1", minQuality: .thumbnail, maxQuality: .medium),
        BroadcastVideoChannelRequest(endpointId: "ep-2", minQuality: .thumbnail, maxQuality: .thumbnail)
    ]

    static func duration(_ profile: LabProfile) -> Double {
        return profile.name == "step-down" ? 90.0 : 25.0
    }

    // Run i joins at millisecond i · 100 of the server's second, and i seconds after run 0, so that the ten runs' parts
    // fall on all ten fixture slices as the testbench's runs (at arbitrary wall-clock seconds) do. With one base every
    // run used slices 6-9, the largest, and a stream on 3g started 0.15 s late.
    static func startServerMs(phaseMs: Int64) -> Int64 {
        let runIndex = phaseMs / 100
        return BroadcastLab.baseServerMs + runIndex * 1000 + phaseMs
    }

    static func makeEnvironment(_ cell: LabCell, phaseMs: Int64, audioPartBytes: Int = SimulatedBroadcastServer.audioBytes) -> LabEnvironment {
        let startServerMs = BroadcastLab.startServerMs(phaseMs: phaseMs)
        let server = SimulatedBroadcastServer(scenario: cell.scenario, events: cell.hasEvents ? .standard : .none, startServerMs: startServerMs, audioPartBytes: audioPartBytes)
        let format: BroadcastFormat = cell.scenario == .unified ? .unified : .listener
        return LabEnvironment(server: server, link: PartLink(profile: cell.profile, startTime: 0.0), format: format, startServerMs: startServerMs)
    }

    // `inspect` sees the run's environment when it ends.
    // `playerMinimumAheadMs`: the stream player's threshold (`LabPlayerModel`).
    static func run(_ cell: LabCell, _ implementation: LabImplementation, phaseMs: Int64, playerMinimumAheadMs: Int64 = LabPlayerModel.liveMinimumAheadMs, audioPartBytes: Int = SimulatedBroadcastServer.audioBytes, inspect: ((LabEnvironment) -> Void)? = nil, inspectController: ((BroadcastPlaybackController) -> Void)? = nil) -> [String: Double] {
        let environment = BroadcastLab.makeEnvironment(cell, phaseMs: phaseMs, audioPartBytes: audioPartBytes)
        let playback: LabPlayback
        let setTiles: ([BroadcastVideoChannelRequest]) -> Void
        var onStep: ((Double) -> Void)?
        // Kept alive for the run.
        var controller: BroadcastPlaybackController?
        switch implementation {
        case .legacy:
            let model = LegacyEngineModel(environment: environment, format: environment.format, roundTrip: cell.profile.roundTrip)
            setTiles = { model.setRequestedVideoChannels($0) }
            playback = model
            if cell.scenario == .tiles {
                setTiles(BroadcastLab.initialTiles)
            }
            model.start()
        case let .controller(configuration, progressChunk):
            environment.progressChunk = progressChunk
            let instance = BroadcastPlaybackController(format: environment.format, environment: environment, configuration: configuration)
            controller = instance
            let roundTrip = cell.profile.roundTrip
            // `PresentationGroupCall.requestCall`'s order, as the CLI's `runBroadcastRejoin`: rejoined two round trips
            // after the join-missing answer landed.
            environment.onRejoinRequested = { [weak environment, weak instance] in
                let _ = environment?.schedule(after: 2.0 * roundTrip, {
                    instance?.rejoined()
                })
            }
            setTiles = { [weak instance] channels in
                instance?.setRequestedVideoChannels(channels)
            }
            if environment.format == .unified {
                let player = LabPlayerModel(minimumAheadMs: playerMinimumAheadMs)
                player.controller = instance
                environment.onUnifiedPosition = { [weak player] position in
                    player?.setPosition(position)
                }
                environment.onDeliver = { [weak player] segment in
                    player?.deliver(segment)
                }
                environment.onDiscard = { [weak player] requests in
                    player?.discard(requests)
                }
                onStep = { step in
                    player.tick(step: step)
                }
                playback = player
            } else {
                playback = ControllerPlayback(instance)
            }
            if cell.scenario == .tiles {
                setTiles(BroadcastLab.initialTiles)
            }
            instance.start()
        }
        if cell.scenario == .tiles {
            let _ = environment.schedule(after: BroadcastLab.tilesSwapTime, {
                setTiles(BroadcastLab.swappedTiles)
            })
        }
        let metrics = BroadcastLab.measure(cell, environment: environment, playback: playback, onStep: onStep)
        inspect?(environment)
        if let controller {
            inspectController?(controller)
        }
        controller?.stop()
        return metrics
    }

    static func measure(_ cell: LabCell, environment: LabEnvironment, playback: LabPlayback, onStep: ((Double) -> Void)? = nil) -> [String: Double] {
        let duration = BroadcastLab.duration(cell.profile)
        var time = 0.0
        var startMs: Double?
        var wasPlaying = false
        var stallCount = 0
        var stallTime = 0.0
        var latencies: [Double] = []
        while time < duration - 1e-9 {
            environment.advance(by: BroadcastLab.sampleStep)
            time += BroadcastLab.sampleStep
            onStep?(BroadcastLab.sampleStep)
            let isPlaying = playback.isPlaying
            if isPlaying {
                if startMs == nil {
                    startMs = (environment.now * 1000.0).rounded()
                }
                if let position = playback.positionMs {
                    latencies.append(Double(environment.serverNowMs - position))
                }
            } else if startMs != nil {
                if wasPlaying {
                    stallCount += 1
                }
                stallTime += BroadcastLab.sampleStep
            }
            wasPlaying = isPlaying
        }

        var metrics: [String: Double] = [:]
        var playbackMetrics: [String: Double] = [:]
        if let startMs {
            playbackMetrics["startMs"] = startMs
            playbackMetrics["stallCount"] = Double(stallCount)
            playbackMetrics["stallMs"] = (stallTime * 1000.0).rounded()
        }
        if !latencies.isEmpty {
            playbackMetrics["latencyMedianMs"] = BroadcastLab.percentile(latencies, 0.5)
        }
        for (key, value) in playbackMetrics {
            metrics["audio.\(key)"] = value
            if cell.scenario == .unified {
                metrics["video.unified.\(key)"] = value
            }
        }
        for (key, statuses) in environment.server.requests {
            for (status, count) in statuses {
                metrics["server.requests.\(key).\(status)"] = Double(count)
            }
        }
        for (key, bytes) in environment.server.bytes {
            metrics["server.bytes.\(key)"] = Double(bytes)
        }
        switch cell.scenario {
        case .tiles:
            let plays = environment.plays.map { (time: $0.time, timestampMs: $0.timestampMs) }
            let swap = BroadcastLab.tilesSwapTime
            if let share = BroadcastLab.atCeilingShare(plays: plays, deliveries: environment.deliveries, ceilings: BroadcastLab.tileCeilings(at:), from: BroadcastLab.qualityWarmUp, excluding: (swap - 1.0) ... (swap + 1.0)) {
                metrics["video.tiles.atCeilingShare"] = share
            }
        case .unified:
            if let share = BroadcastLab.unifiedAtCeilingShare(deliveries: environment.deliveries, from: BroadcastLab.qualityWarmUp) {
                metrics["video.unified.atCeilingShare"] = share
            }
        case .audio:
            break
        }
        return metrics
    }

    // Quality is measured after the start settled.
    static let qualityWarmUp = 3.0

    // The cells of the device's server wait (`LabProfiles.wifiServerWait`): for the quality gate, outside `cells` (the old
    // engine's recorded baseline has none).
    static let serverWaitCells: [LabCell] = [LabScenario.tiles, LabScenario.unified].flatMap { scenario in
        [false, true].map { LabCell(scenario: scenario, profile: LabProfiles.wifiServerWait, hasEvents: $0) }
    }

    static func tileCeilings(at time: Double) -> [String: BroadcastQuality] {
        let tiles = time < BroadcastLab.tilesSwapTime ? BroadcastLab.initialTiles : BroadcastLab.swappedTiles
        var result: [String: BroadcastQuality] = [:]
        for tile in tiles {
            result[tile.endpointId] = tile.maxQuality
        }
        return result
    }

    // The share of video parts played at their tile's ceiling: for each segment played at or after `from` (outside
    // `excluding`), its latest delivery's video parts against the ceilings at the play time. Nil without any.
    static func atCeilingShare(plays: [(time: Double, timestampMs: Int64)], deliveries: [(time: Double, segment: BroadcastSegment)], ceilings: (Double) -> [String: BroadcastQuality], from: Double, excluding: ClosedRange<Double>?) -> Double? {
        var latest: [Int64: BroadcastSegment] = [:]
        for delivery in deliveries {
            latest[delivery.segment.timestampMs] = delivery.segment
        }
        var total = 0
        var atCeiling = 0
        for play in plays where play.time >= from && !(excluding?.contains(play.time) ?? false) {
            guard let segment = latest[play.timestampMs] else {
                continue
            }
            let current = ceilings(play.time)
            for (endpointId, request) in segment.video {
                guard case let .video(_, quality) = request.kind, let ceiling = current[endpointId] else {
                    continue
                }
                total += 1
                if quality == ceiling {
                    atCeiling += 1
                }
            }
        }
        return total > 0 ? Double(atCeiling) / Double(total) : nil
    }

    // A stream's ceiling is full: the share of its segments delivered at or after `from` (latest delivery each) at full.
    static func unifiedAtCeilingShare(deliveries: [(time: Double, segment: BroadcastSegment)], from: Double) -> Double? {
        var latest: [Int64: BroadcastSegment] = [:]
        for delivery in deliveries where delivery.time >= from {
            latest[delivery.segment.timestampMs] = delivery.segment
        }
        var total = 0
        var atCeiling = 0
        for segment in latest.values {
            guard case let .unified(quality) = segment.primary.kind else {
                continue
            }
            total += 1
            if quality == .full {
                atCeiling += 1
            }
        }
        return total > 0 ? Double(atCeiling) / Double(total) : nil
    }

    // `broadcast_report.py`'s percentile: linear between the closest ranks, at q · (n − 1).
    static func percentile(_ values: [Double], _ q: Double) -> Double {
        let ordered = values.sorted()
        if ordered.count == 1 {
            return ordered[0]
        }
        let position = q * Double(ordered.count - 1)
        let lower = Int(position)
        let upper = min(lower + 1, ordered.count - 1)
        return ordered[lower] + (ordered[upper] - ordered[lower]) * (position - Double(lower))
    }

    // Median, p10 and p90 over the 10 phases. A server count a run lacks is 0; any other metric a run lacks is left out
    // of that metric.
    static func summarize(_ cell: LabCell, _ implementation: LabImplementation, playerMinimumAheadMs: Int64 = LabPlayerModel.liveMinimumAheadMs) -> [String: LabSummary] {
        let runs = BroadcastLab.phasesMs.map { BroadcastLab.run(cell, implementation, phaseMs: $0, playerMinimumAheadMs: playerMinimumAheadMs) }
        var keys = Set<String>()
        for run in runs {
            keys.formUnion(run.keys)
        }
        var result: [String: LabSummary] = [:]
        for key in keys {
            let values: [Double]
            if key.hasPrefix("server.") {
                values = runs.map { $0[key] ?? 0.0 }
            } else {
                values = runs.compactMap { $0[key] }
            }
            if values.isEmpty {
                continue
            }
            result[key] = LabSummary(median: BroadcastLab.percentile(values, 0.5), p10: BroadcastLab.percentile(values, 0.1), p90: BroadcastLab.percentile(values, 0.9))
        }
        return result
    }

    static func table(_ rows: [(LabCell, [String: LabSummary])], keys: [String]) -> String {
        var lines: [String] = [(["cell".padding(toLength: 26, withPad: " ", startingAt: 0)] + keys).joined(separator: " ")]
        for (cell, summary) in rows {
            var parts = [cell.name.padding(toLength: 26, withPad: " ", startingAt: 0)]
            for key in keys {
                let text = summary[key].map { String(format: "%.0f", $0.median) } ?? "-"
                parts.append(text.padding(toLength: max(key.count, 6), withPad: " ", startingAt: 0))
            }
            lines.append(parts.joined(separator: " "))
        }
        return lines.joined(separator: "\n")
    }
}

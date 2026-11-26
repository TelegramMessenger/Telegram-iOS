import Foundation
@testable import BroadcastPlayback

// The testbench's scenarios: listener audio only; listener audio with three speakers' tiles; an RTMP stream.
enum LabScenario: String {
    case audio
    case tiles
    case unified
}

// Scripted failures, in seconds since the listener was added: 2 s of NotReady, one resync, one join-missing.
struct LabEvents {
    var notReadyBurstAt: Double?
    var resyncAt: Double?
    var joinMissingAt: Double?

    static let none = LabEvents(notReadyBurstAt: nil, resyncAt: nil, joinMissingAt: nil)
    // `run-broadcast-baseline.sh`'s `notready-burst@8,resync@14,join-missing@18`.
    static let standard = LabEvents(notReadyBurstAt: 8.0, resyncAt: 14.0, joinMissingAt: 18.0)
}

// The Go SFU's emulated broadcast server (`tools/go_sfu/broadcast_server.go`, `answer`), for one listener: a request is
// decided when it is sent. Part sizes are the testbench's: listener audio as recorded, video and unified from the
// fixture slices (`testdata/broadcast/`).
final class SimulatedBroadcastServer {
    static let notReadyBurstSeconds = 2.0
    static let errorBytes = 100
    // Three speakers' Opus at 32 kbit/s in Ogg: the baseline's `server.bytes.audio` over its successful requests.
    static let audioBytes = 12_300
    // [quality][slice]: `video_q<q>_0<slice>.mp4`.
    static let videoBytes: [[Int]] = [
        [21400, 20284, 22764, 20642, 17177, 17398, 20561, 22235, 17681, 18240],
        [70723, 67371, 65535, 66345, 59852, 61766, 64330, 68550, 59291, 59845],
        [185637, 183903, 181855, 187230, 177395, 187262, 177817, 193393, 182754, 204815]
    ]
    // [quality][slice]: `unified_q<q>_0<slice>.mp4`.
    static let unifiedBytes: [[Int]] = [
        [30971, 29355, 32073, 30098, 26620, 26422, 29455, 31609, 26989, 28036],
        [80685, 76096, 74605, 76601, 68786, 71275, 73611, 77250, 68906, 68862],
        [194801, 193347, 185584, 198532, 185789, 192374, 185184, 204610, 188718, 214490]
    ]
    // Video channel c + 1 is the speaker on audio channel c.
    static let tilesMapping: [String: Int32] = ["ep-0": 1, "ep-1": 2, "ep-2": 3]

    let scenario: LabScenario
    let events: LabEvents
    let startServerMs: Int64
    let availabilityDelayMs: Int64
    let retainMs: Int64

    private var resyncFired = false
    private var joinMissingFired = false
    // Key (`audio`, `video_q1`, `unified_q2`, …) → status (`success`, `notReady`, `resync`, `joinMissing`) → count.
    private(set) var requests: [String: [String: Int]] = [:]
    // Key → bytes of successful answers.
    private(set) var bytes: [String: Int] = [:]

    // An audio part's size: the fixture's 12 300 bytes, or a silent voice chat's (Opus without speech, a few hundred
    // bytes; the owner's iPhone learned 1 760 bit/s for a silent chat's first parts).
    let audioPartBytes: Int

    init(scenario: LabScenario, events: LabEvents, startServerMs: Int64, availabilityDelayMs: Int64 = 300, retainMs: Int64 = 30_000, audioPartBytes: Int = SimulatedBroadcastServer.audioBytes) {
        self.audioPartBytes = audioPartBytes
        self.scenario = scenario
        self.events = events
        self.startServerMs = startServerMs
        self.availabilityDelayMs = availabilityDelayMs
        self.retainMs = retainMs
    }

    // The newest available part: a stream's `last_timestamp_ms`.
    func lastPartMs(serverNowMs: Int64) -> Int64 {
        return BroadcastLivePosition.partTimestamp(containing: serverNowMs - 1000 - self.availabilityDelayMs)
    }

    static func statsKey(_ kind: BroadcastPartKind) -> String {
        switch kind {
        case .audio:
            return "audio"
        case let .video(_, quality):
            return "video_q\(quality.rawValue)"
        case let .unified(quality):
            return "unified_q\(quality.rawValue)"
        }
    }

    // The answer, and the bytes it takes on the link.
    func answer(_ request: BroadcastPartRequest, serverNowMs: Int64) -> (outcome: BroadcastPartOutcome, bytes: Int) {
        let (outcome, size) = self.decide(request, serverNowMs: serverNowMs)
        let key = SimulatedBroadcastServer.statsKey(request.kind)
        let status: String
        switch outcome {
        case .data:
            status = "success"
            self.bytes[key, default: 0] += size
        case .notReady:
            status = "notReady"
        case .resyncNeeded:
            status = "resync"
        case .rejoinNeeded:
            status = "joinMissing"
        }
        self.requests[key, default: [:]][status, default: 0] += 1
        if case .data = outcome {
            return (outcome, size)
        }
        return (outcome, SimulatedBroadcastServer.errorBytes)
    }

    private func decide(_ request: BroadcastPartRequest, serverNowMs: Int64) -> (BroadcastPartOutcome, Int) {
        let responseTimestamp = Double(serverNowMs) / 1000.0
        let elapsed = Double(serverNowMs - self.startServerMs) / 1000.0
        if let at = self.events.notReadyBurstAt, elapsed >= at, elapsed < at + SimulatedBroadcastServer.notReadyBurstSeconds {
            return (.notReady, 0)
        }
        if let at = self.events.resyncAt, !self.resyncFired, elapsed >= at {
            self.resyncFired = true
            return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
        }
        if let at = self.events.joinMissingAt, !self.joinMissingFired, elapsed >= at {
            self.joinMissingFired = true
            return (.rejoinNeeded, 0)
        }

        let timestampMs = request.timestampMs
        if timestampMs <= 0 || timestampMs % 1000 != 0 {
            return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
        }
        if serverNowMs < timestampMs + 1000 + self.availabilityDelayMs {
            return (.notReady, 0)
        }
        if timestampMs < serverNowMs - self.retainMs {
            return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
        }
        let slice = Int((timestampMs / 1000) % 10)
        switch request.kind {
        case .audio:
            if self.scenario == .unified {
                return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
            }
            let mapping = self.scenario == .tiles ? SimulatedBroadcastServer.tilesMapping : [:]
            let size = self.audioPartBytes
            return (.data(bytes: Int64(size), responseTimestamp: responseTimestamp, info: BroadcastPartInfo(videoChannels: mapping, audioDurationMs: 1000)), size)
        case let .video(channelId, quality):
            if self.scenario != .tiles || channelId < 1 || channelId > Int32(SimulatedBroadcastServer.tilesMapping.count) {
                return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
            }
            let size = SimulatedBroadcastServer.videoBytes[quality.rawValue][slice]
            return (.data(bytes: Int64(size), responseTimestamp: responseTimestamp, info: BroadcastPartInfo()), size)
        case let .unified(quality):
            if self.scenario != .unified {
                return (.resyncNeeded(responseTimestamp: responseTimestamp), 0)
            }
            let size = SimulatedBroadcastServer.unifiedBytes[quality.rawValue][slice]
            return (.data(bytes: Int64(size), responseTimestamp: responseTimestamp, info: BroadcastPartInfo()), size)
        }
    }
}

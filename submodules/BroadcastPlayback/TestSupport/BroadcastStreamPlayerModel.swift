import Foundation
import BroadcastPlayback

// `ChunkMediaPlayerV2` for a stream's lab runs and the testbench runner (Tests/BroadcastRunner): its clock moves while the contiguous run of delivered parts from its
// position (gaps up to 0.5 s) holds at least `minimumAheadMs`; otherwise it buffers. Today that is 1.0 s
// (`isBuffering = playableDuration < 1.0`, as `HLSPlayback`'s `PlaybackLab` measured it); the stream path needs 0.2 s for
// a live source (Plan 6), which the lab's gate models. It starts where `setUnifiedPosition` puts it, and reports to the
// controller whenever it has moved 0.25 s or more or its moving state changed, as the stream node will.
public final class BroadcastStreamPlayerModel {
    // `ChunkMediaPlayerV2` today, and what the stream path needs from it.
    public static let measuredMinimumAheadMs: Int64 = 1000
    public static let liveMinimumAheadMs: Int64 = 200
    private static let maximumGapMs: Int64 = 500
    private static let reportDistanceMs: Int64 = 250

    public let minimumAheadMs: Int64
    public weak var controller: BroadcastPlaybackController?
    private var parts = Set<Int64>()
    public private(set) var positionMs: Int64?
    public private(set) var isPlaying = false
    private var reportedPositionMs: Int64?
    private var reportedPlaying = false
    // Fractional milliseconds the clock has moved past `positionMs`.
    private var remainder = 0.0

    public init(minimumAheadMs: Int64) {
        self.minimumAheadMs = minimumAheadMs
    }

    public func setPosition(_ positionMs: Int64) {
        self.positionMs = positionMs
        self.remainder = 0.0
    }

    public func deliver(_ segment: BroadcastSegment) {
        self.parts.insert(segment.timestampMs)
    }

    public func discard(_ requests: [BroadcastPartRequest]) {
        for request in requests {
            self.parts.remove(request.timestampMs)
        }
    }

    // Milliseconds playable from the position.
    private func playableMs(from position: Int64) -> Int64 {
        let sorted = self.parts.sorted()
        guard let current = sorted.last(where: { $0 - BroadcastStreamPlayerModel.maximumGapMs <= position && position < $0 + 1000 }) else {
            return 0
        }
        var runEnd = current + 1000
        for start in sorted where start > current {
            if start > runEnd + BroadcastStreamPlayerModel.maximumGapMs {
                break
            }
            runEnd = max(runEnd, start + 1000)
        }
        return max(0, runEnd - position)
    }

    public func tick(step: Double) {
        guard let position = self.positionMs else {
            return
        }
        let playable = self.playableMs(from: position)
        if playable >= self.minimumAheadMs {
            self.isPlaying = true
            self.remainder += step * 1000.0
            let advance = min(Int64(self.remainder.rounded(.down)), playable)
            self.remainder -= Double(advance)
            self.positionMs = position + advance
        } else {
            self.isPlaying = false
        }
        guard let current = self.positionMs else {
            return
        }
        if self.isPlaying != self.reportedPlaying || abs(current - (self.reportedPositionMs ?? current - BroadcastStreamPlayerModel.reportDistanceMs)) >= BroadcastStreamPlayerModel.reportDistanceMs {
            self.reportedPlaying = self.isPlaying
            self.reportedPositionMs = current
            self.controller?.updatePlayback(positionMs: current, isPlaying: self.isPlaying)
        }
    }
}

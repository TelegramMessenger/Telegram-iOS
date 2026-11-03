import Foundation
import BroadcastPlayback

// The listener session's speaking levels, held for the engine's next levels emission. The engine emits an array every
// 100 ms in any mode (its own level at least), and the call treats each array as a full snapshot, so broadcast levels
// emitted on their own would alternate with arrays without them; the engine's broadcast mode merged them into its tick
// the same way. Several polls between two ticks keep each ssrc's maximum, voice if any had voice. The context's queue
// only.
public struct GroupCallBroadcastLevels {
    private var pending: [UInt32: (level: Float, voice: Bool)] = [:]

    public init() {
    }

    public mutating func add(_ samples: [BroadcastAudioLevelSample]) {
        for sample in samples {
            if let current = self.pending[sample.ssrc] {
                self.pending[sample.ssrc] = (max(current.level, sample.level), current.voice || sample.voice)
            } else {
                self.pending[sample.ssrc] = (sample.level, sample.voice)
            }
        }
    }

    // The engine's levels followed by the broadcast levels held since the last call, which are then dropped.
    public mutating func merged(into engineLevels: [(OngoingGroupCallContext.AudioLevelKey, Float, Bool)]) -> [(OngoingGroupCallContext.AudioLevelKey, Float, Bool)] {
        var result = engineLevels
        for ssrc in self.pending.keys.sorted() {
            if let value = self.pending[ssrc] {
                result.append((.source(ssrc), value.level, value.voice))
            }
        }
        self.pending.removeAll()
        return result
    }
}

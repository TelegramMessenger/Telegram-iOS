#if DEBUG
import Foundation
import UniversalMediaPlayer

/// The file time a dual round video's clip is cut at: the player's last status, extrapolated to `now`
/// (`CACurrentMediaTime()`, the clock `MediaPlayerStatus.generationTimestamp` is in) while it plays.
enum DualRoundVideoPlaybackClock {
    static func playbackTime(status: MediaPlayerStatus?, duration: Double, now: Double) -> Double {
        guard let status else {
            return 0.0
        }
        var time = status.timestamp
        if case .playing = status.status {
            time += (now - status.generationTimestamp) * status.baseRate
        }
        if duration > 0.0 {
            time = time - floor(time / duration) * duration
        }
        return time
    }
}
#endif

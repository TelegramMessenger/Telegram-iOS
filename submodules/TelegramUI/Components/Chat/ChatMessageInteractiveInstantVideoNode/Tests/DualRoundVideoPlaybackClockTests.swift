#if DEBUG
import XCTest
import UniversalMediaPlayer
@testable import ChatMessageInteractiveInstantVideoNode

// The time a dual round video's clip is cut at: the player's status, extrapolated to `now` while it plays.
final class DualRoundVideoPlaybackClockTests: XCTestCase {
    private func status(_ playback: MediaPlayerPlaybackStatus, timestamp: Double, generatedAt: Double, baseRate: Double = 1.0, duration: Double = 4.0) -> MediaPlayerStatus {
        return MediaPlayerStatus(generationTimestamp: generatedAt, duration: duration, dimensions: CGSize(width: 576.0, height: 576.0), timestamp: timestamp, baseRate: baseRate, seekId: 0, status: playback, soundEnabled: false)
    }

    func testTimeAdvancesWhilePlaying() {
        let time = DualRoundVideoPlaybackClock.playbackTime(status: self.status(.playing, timestamp: 1.0, generatedAt: 100.0), duration: 4.0, now: 100.25)
        XCTAssertEqual(time, 1.25, accuracy: 1e-9)

        let fast = DualRoundVideoPlaybackClock.playbackTime(status: self.status(.playing, timestamp: 1.0, generatedAt: 100.0, baseRate: 2.0), duration: 4.0, now: 100.25)
        XCTAssertEqual(fast, 1.5, accuracy: 1e-9)
    }

    func testTimeHoldsWhilePaused() {
        let time = DualRoundVideoPlaybackClock.playbackTime(status: self.status(.paused, timestamp: 1.5, generatedAt: 100.0), duration: 4.0, now: 250.0)
        XCTAssertEqual(time, 1.5, accuracy: 1e-9)
    }

    func testTimeWrapsAtDuration() {
        let time = DualRoundVideoPlaybackClock.playbackTime(status: self.status(.playing, timestamp: 3.5, generatedAt: 100.0), duration: 4.0, now: 101.0)
        XCTAssertEqual(time, 0.5, accuracy: 1e-9)

        let atEnd = DualRoundVideoPlaybackClock.playbackTime(status: self.status(.playing, timestamp: 4.0, generatedAt: 100.0), duration: 4.0, now: 100.0)
        XCTAssertEqual(atEnd, 0.0, accuracy: 1e-9)
    }

    func testNoStatusIsZero() {
        XCTAssertEqual(DualRoundVideoPlaybackClock.playbackTime(status: nil, duration: 4.0, now: 100.0), 0.0)
    }
}
#endif

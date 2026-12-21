import XCTest
import UniversalMediaPlayer
@testable import ChatMessageInteractiveInstantVideoNode

/// While a video message recorder covers the chat, the chat's round videos that play muted hold still; one played with
/// sound goes on, and one already paused is left paused (and is not started when the recorder goes).
final class RoundVideoAutoplaySuspensionTests: XCTestCase {
    func testMutedPlaybackHoldsStill() {
        XCTAssertTrue(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: false, playback: .playing))
    }

    func testBufferingToPlayHoldsStill() {
        XCTAssertTrue(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: false, playback: .buffering(initial: true, whilePlaying: true, progress: 0.0, display: true)))
    }

    func testAPausedOneIsLeftAlone() {
        XCTAssertFalse(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: false, playback: .paused))
        XCTAssertFalse(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: false, playback: .buffering(initial: false, whilePlaying: false, progress: 0.0, display: false)))
    }

    func testOnePlayedWithSoundGoesOn() {
        XCTAssertFalse(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: true, playback: .playing))
    }

    func testNoPlayerYetIsLeftAlone() {
        XCTAssertFalse(ChatMessageInteractiveInstantVideoNode.suspendsAutoplay(isPlayedWithSound: false, playback: nil))
    }
}

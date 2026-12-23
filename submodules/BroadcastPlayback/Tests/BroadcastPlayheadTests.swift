import Foundation
import XCTest
import BroadcastPlayback

// The video's playhead follows the audio core's rule: what plays is the latest play whose host time has been reached,
// so a play sent ahead (the controller announces the next segment as soon as it is ready) takes over only then.
final class BroadcastPlayheadTests: XCTestCase {
    func testAPlaySentAheadTakesOverAtItsHostTime() {
        var playhead = BroadcastPlayhead()
        playhead.add(BroadcastPlayhead.Play(timestampMs: 97_000, hostTime: 10.0, offsetMs: 500))
        playhead.add(BroadcastPlayhead.Play(timestampMs: 98_000, hostTime: 10.5, offsetMs: 0))
        XCTAssertNil(playhead.active(at: 9.9))
        XCTAssertEqual(playhead.active(at: 10.3)?.timestampMs, 97_000)
        XCTAssertEqual(playhead.active(at: 10.5)?.timestampMs, 98_000)
        XCTAssertEqual(playhead.active(at: 11.2)?.timestampMs, 98_000)
        // Once 98 000 plays, 97 000 is gone.
        XCTAssertEqual(playhead.plays.map(\.timestampMs), [98_000])
    }

    func testTheLatestReachedHostTimeWins() {
        var playhead = BroadcastPlayhead()
        playhead.add(BroadcastPlayhead.Play(timestampMs: 99_000, hostTime: 20.0, offsetMs: 0))
        // A restart at an earlier host time than a play still pending (a stop left 99 000 announced).
        playhead.add(BroadcastPlayhead.Play(timestampMs: 105_000, hostTime: 19.0, offsetMs: 300))
        XCTAssertEqual(playhead.active(at: 19.5)?.timestampMs, 105_000)
        XCTAssertEqual(playhead.active(at: 20.1)?.timestampMs, 99_000)
    }

    func testThePositionInsideTheActiveSegment() {
        let play = BroadcastPlayhead.Play(timestampMs: 97_000, hostTime: 10.0, offsetMs: 500)
        XCTAssertEqual(play.secondsIntoSegment(at: 10.25), 0.75, accuracy: 1e-9)
    }
}

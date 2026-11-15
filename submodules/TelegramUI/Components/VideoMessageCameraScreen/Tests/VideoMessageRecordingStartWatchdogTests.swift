import XCTest
@testable import VideoMessageCameraScreen

/// Both round-video recorders write nothing until the microphone delivers its first sample. A microphone that delivers
/// nothing left the camera previewing with the recording timer at 0:00 for good (#256). Counted from the press, the
/// watchdog asks for the audio session again, then gives the recording up.
final class VideoMessageRecordingStartWatchdogTests: XCTestCase {
    func testWaitsWhileTheRecordingIsYoung() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 100.5, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 101.9, duration: 0.0), .none)
    }

    func testReacquiresTheAudioSessionOnceWhenNothingIsRecorded() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 102.5, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 104.9, duration: 0.0), .none)
    }

    func testGivesUpWhenNothingIsRecordedAfterTheAudioSessionWasReacquired() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 105.0, duration: 0.0), .giveUp)
        XCTAssertEqual(watchdog.update(timestamp: 106.0, duration: 0.0), .none)
    }

    /// A main queue that stalled past both deadlines still asks for the audio session before it gives up.
    func testReacquiresBeforeGivingUpAfterALateFirstCheck() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 106.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 108.4, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 108.5, duration: 0.0), .giveUp)
    }

    func testDoesNothingOnceTheRecordingHasStarted() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 100.3, duration: 0.03), .none)
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(watchdog.update(timestamp: 110.0, duration: 0.0), .none)
    }

    func testDoesNotGiveUpWhenTheReacquiredSessionStartsTheRecording() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 102.5, duration: 0.05), .none)
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(watchdog.update(timestamp: 105.0, duration: 0.0), .none)
    }
}

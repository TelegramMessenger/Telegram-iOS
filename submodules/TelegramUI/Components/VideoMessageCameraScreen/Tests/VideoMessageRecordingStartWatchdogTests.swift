import XCTest
@testable import VideoMessageCameraScreen

/// Both round-video recorders write nothing until the microphone delivers its first sample. A microphone that delivers
/// nothing left the camera previewing with the recording timer at 0:00 for good (#256). Counted from the recorder's
/// request, the watchdog asks for the audio session again, then gives the recording up; a camera that never gets as far
/// as the request is given up later, counted from the press.
final class VideoMessageRecordingStartWatchdogTests: XCTestCase {
    private func requestedWatchdog(isResumedSegment: Bool = false) -> VideoMessageRecordingStartWatchdog {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 99.0, isResumedSegment: isResumedSegment)
        watchdog.recorderRequested(timestamp: 100.0)
        return watchdog
    }

    func testWaitsWhileTheRecordingIsYoung() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 100.5, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 101.9, duration: 0.0), .none)
    }

    func testReacquiresTheAudioSessionOnceWhenNothingIsRecorded() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 102.5, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 104.9, duration: 0.0), .none)
    }

    func testGivesUpWhenNothingIsRecordedAfterTheAudioSessionWasReacquired() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 105.0, duration: 0.0), .giveUp)
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(watchdog.update(timestamp: 106.0, duration: 0.0), .none)
    }

    /// A main queue that stalled past both deadlines still asks for the audio session before it gives up.
    func testReacquiresBeforeGivingUpAfterALateFirstCheck() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 106.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 108.4, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 108.5, duration: 0.0), .giveUp)
    }

    func testDoesNothingOnceTheRecordingHasStarted() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 100.3, duration: 0.03), .none)
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(watchdog.update(timestamp: 110.0, duration: 0.0), .none)
    }

    func testDoesNotGiveUpWhenTheReacquiredSessionStartsTheRecording() {
        var watchdog = self.requestedWatchdog()
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 102.5, duration: 0.05), .none)
        XCTAssertTrue(watchdog.isFinished)
        XCTAssertEqual(watchdog.update(timestamp: 105.0, duration: 0.0), .none)
    }

    /// A slow camera start counts against nothing but the camera's own allowance: the microphone's deadlines start at
    /// the recorder's request.
    func testCameraStartTimeDoesNotCountAgainstTheMicrophone() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0, isResumedSegment: false)
        XCTAssertEqual(watchdog.update(timestamp: 103.0, duration: 0.0), .none)
        watchdog.recorderRequested(timestamp: 104.0)
        XCTAssertEqual(watchdog.update(timestamp: 105.9, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 106.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 108.9, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 109.0, duration: 0.0), .giveUp)
    }

    /// The camera is set up only once the audio session is active, so a preview that never starts is not the audio
    /// session's doing: it is given up without asking for the session again.
    func testGivesUpACameraThatNeverRequestsTheRecorder() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0, isResumedSegment: false)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 107.9, duration: 0.0), .none)
        XCTAssertEqual(watchdog.update(timestamp: 108.0, duration: 0.0), .giveUp)
        XCTAssertTrue(watchdog.isFinished)
    }

    /// Closing the screen would discard the segments recorded before the pause.
    func testKeepsTheEarlierSegmentsOfAResumedRecording() {
        var watchdog = self.requestedWatchdog(isResumedSegment: true)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
        XCTAssertEqual(watchdog.update(timestamp: 105.0, duration: 0.0), .stopWatching)
        XCTAssertTrue(watchdog.isFinished)
    }

    func testKeepsTheEarlierSegmentsWhenAResumedSegmentNeverRequestsTheRecorder() {
        var watchdog = VideoMessageRecordingStartWatchdog(startTimestamp: 100.0, isResumedSegment: true)
        XCTAssertEqual(watchdog.update(timestamp: 108.0, duration: 0.0), .stopWatching)
        XCTAssertTrue(watchdog.isFinished)
    }

    /// A late second request (a camera block that fires again) does not move the microphone's deadlines.
    func testIgnoresASecondRecorderRequest() {
        var watchdog = self.requestedWatchdog()
        watchdog.recorderRequested(timestamp: 101.5)
        XCTAssertEqual(watchdog.update(timestamp: 102.0, duration: 0.0), .reacquireAudioSession)
    }
}

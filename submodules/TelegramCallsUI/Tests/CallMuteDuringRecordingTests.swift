import Foundation
import XCTest
@testable import TelegramCallsUI

/// The rule a call follows while a voice message records during it: mute, then restore only what it changed.
final class CallMuteDuringRecordingTests: XCTestCase {
    func testMutesWhileRecordingAndRestoresAfter() {
        var state = CallMuteDuringRecording()
        XCTAssertEqual(state.recordingChanged(isRecording: true, isMuted: false), true)
        XCTAssertEqual(state.recordingChanged(isRecording: false, isMuted: true), false)
    }

    func testAlreadyMutedCallStaysMuted() {
        var state = CallMuteDuringRecording()
        XCTAssertNil(state.recordingChanged(isRecording: true, isMuted: true))
        XCTAssertNil(state.recordingChanged(isRecording: false, isMuted: true))
    }

    func testUserChangeDuringRecordingIsKept() {
        var state = CallMuteDuringRecording()
        XCTAssertEqual(state.recordingChanged(isRecording: true, isMuted: false), true)
        state.muteChangedByUser()
        XCTAssertNil(state.recordingChanged(isRecording: false, isMuted: false))
    }

    func testRepeatedTrueDoesNotReMute() {
        var state = CallMuteDuringRecording()
        XCTAssertEqual(state.recordingChanged(isRecording: true, isMuted: false), true)
        XCTAssertNil(state.recordingChanged(isRecording: true, isMuted: true))
    }
}

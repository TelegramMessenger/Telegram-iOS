import XCTest
@testable import ChatTextInputPanelNode

/// Recording during a call: whether the record button is disabled, and what a press that starts a recording is
/// refused with.
final class MediaRecordingDuringCallTests: XCTestCase {
    // MARK: - The record button during a group call (the input panel's gate)

    func testNoGroupCallDisablesNothing() {
        XCTAssertFalse(mediaInputDisabledByGroupCall(hasActiveGroupCall: false, sessionAdmitsVoiceMessagesDuringCalls: false))
        XCTAssertFalse(mediaInputDisabledByGroupCall(hasActiveGroupCall: false, sessionAdmitsVoiceMessagesDuringCalls: true))
    }

    func testAGroupCallDisablesTheButtonWhenTheSessionDoesNotAdmitVoiceMessages() {
        XCTAssertTrue(mediaInputDisabledByGroupCall(hasActiveGroupCall: true, sessionAdmitsVoiceMessagesDuringCalls: false))
    }

    /// Enabled in both modes: a short tap switches between voice and video, and a disabled button turns every tap
    /// into the refusal tooltip. Starting a video message is refused at the press instead.
    func testAGroupCallLeavesTheButtonEnabledWhenTheSessionAdmitsVoiceMessages() {
        XCTAssertFalse(mediaInputDisabledByGroupCall(hasActiveGroupCall: true, sessionAdmitsVoiceMessagesDuringCalls: true))
    }

    /// The panel asks on every layout. Hosts without a media manager (the composer harness, whose `mediaManager` is a
    /// `fatalError` stub) must not reach the session unless a group call is active.
    func testTheSessionIsNotAskedWithoutAGroupCall() {
        var asked = false
        let disabled = mediaInputDisabledByGroupCall(hasActiveGroupCall: false, sessionAdmitsVoiceMessagesDuringCalls: { asked = true; return true }())
        XCTAssertFalse(disabled)
        XCTAssertFalse(asked)
    }

    // MARK: - A press that starts a recording

    func testNothingIsRefusedWithoutACall() {
        for admits in [false, true] {
            for isVideo in [false, true] {
                XCTAssertEqual(mediaRecordingCallRefusal(isVideo: isVideo, hasOngoingCallFlag: false, hasPersonalCall: false, hasActiveGroupCall: false, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: admits), .none)
            }
        }
    }

    /// The production stack keeps the press gate it had: `sharedContext.hasOngoingCall` alone (never set today, its
    /// setters are commented out), and nothing for a group call, whose gate is the disabled button.
    func testTheProductionStackKeepsItsPressGate() {
        for isVideo in [false, true] {
            XCTAssertEqual(mediaRecordingCallRefusal(isVideo: isVideo, hasOngoingCallFlag: true, hasPersonalCall: true, hasActiveGroupCall: false, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: false), .callVoiceMessage)
            XCTAssertEqual(mediaRecordingCallRefusal(isVideo: isVideo, hasOngoingCallFlag: false, hasPersonalCall: true, hasActiveGroupCall: false, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: false), .none)
            XCTAssertEqual(mediaRecordingCallRefusal(isVideo: isVideo, hasOngoingCallFlag: false, hasPersonalCall: false, hasActiveGroupCall: true, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: false), .none)
        }
    }

    /// The 1:1 call is the call manager's, not `sharedContext.hasOngoingCall`, which stays false during calls.
    func testA1to1CallAdmitsVoiceAndRefusesVideoWhenTheSessionAdmitsVoiceMessages() {
        XCTAssertEqual(mediaRecordingCallRefusal(isVideo: false, hasOngoingCallFlag: false, hasPersonalCall: true, hasActiveGroupCall: false, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: true), .none)
        XCTAssertEqual(mediaRecordingCallRefusal(isVideo: true, hasOngoingCallFlag: false, hasPersonalCall: true, hasActiveGroupCall: false, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: true), .callVideoMessage)
    }

    func testAGroupCallAdmitsVoiceAndRefusesVideoWhenTheSessionAdmitsVoiceMessages() {
        XCTAssertEqual(mediaRecordingCallRefusal(isVideo: false, hasOngoingCallFlag: false, hasPersonalCall: false, hasActiveGroupCall: true, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: true), .none)
        XCTAssertEqual(mediaRecordingCallRefusal(isVideo: true, hasOngoingCallFlag: false, hasPersonalCall: false, hasActiveGroupCall: true, isLiveStream: false, sessionAdmitsVoiceMessagesDuringCalls: true), .groupCallVideoMessage(isLiveStream: false))
        XCTAssertEqual(mediaRecordingCallRefusal(isVideo: true, hasOngoingCallFlag: false, hasPersonalCall: false, hasActiveGroupCall: true, isLiveStream: true, sessionAdmitsVoiceMessagesDuringCalls: true), .groupCallVideoMessage(isLiveStream: true))
    }
}

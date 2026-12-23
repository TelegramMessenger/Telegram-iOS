import Foundation
import XCTest
import AccountContext
import TelegramVoip
@testable import TelegramCallsUI

/// Pins how the other party's video state in a 1:1 call reaches the screens: paused video stays on screen as paused
/// (blurred, "Video is paused") rather than looking active, on the call screen and on the video chat screen alike.
final class PrivateCallRemoteVideoStateTests: XCTestCase {
    func testOnlyPausedVideoIsPaused() {
        XCTAssertFalse(PresentationCallState.RemoteVideoState.inactive.isPaused)
        XCTAssertFalse(PresentationCallState.RemoteVideoState.active(endpointId: "").isPaused)
        XCTAssertTrue(PresentationCallState.RemoteVideoState.paused(endpointId: "").isPaused)
    }

    func testInactiveVideoHasNoVideoChatDescription() {
        XCTAssertNil(PresentationCallState.RemoteVideoState.inactive.conferenceSourceVideoDescription())
    }

    func testActiveVideoIsAnUnpausedVideoChatDescription() {
        let description = PresentationCallState.RemoteVideoState.active(endpointId: "").conferenceSourceVideoDescription()
        XCTAssertEqual(description?.endpointId, "temp-remote")
        XCTAssertEqual(description?.isPaused, false)
    }

    /// Paused video was dropped from the video chat screen altogether; it stays, shown as paused.
    func testPausedVideoIsAPausedVideoChatDescription() {
        let description = PresentationCallState.RemoteVideoState.paused(endpointId: "").conferenceSourceVideoDescription()
        XCTAssertEqual(description?.endpointId, "temp-remote")
        XCTAssertEqual(description?.isPaused, true)
    }

    /// A 1:1 call carried by an inline conference learns the other party's video from their participant entry; its
    /// `isPaused` (sent as `video_paused`) is the pause.
    func testInlineConferenceParticipantVideo() {
        XCTAssertEqual(inlineConferenceRemoteVideoState(hasRequestedVideo: false, isPaused: false), .inactive)
        XCTAssertEqual(inlineConferenceRemoteVideoState(hasRequestedVideo: false, isPaused: true), .inactive)
        XCTAssertEqual(inlineConferenceRemoteVideoState(hasRequestedVideo: true, isPaused: false), .active)
        XCTAssertEqual(inlineConferenceRemoteVideoState(hasRequestedVideo: true, isPaused: true), .paused)
    }
}

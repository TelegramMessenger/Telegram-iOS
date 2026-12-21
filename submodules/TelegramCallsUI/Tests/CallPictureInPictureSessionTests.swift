import Foundation
import XCTest
@testable import TelegramCallsUI

// A call's Picture in Picture session (spec "When it appears and closes"): what started the window decides whether the
// app coming back restores the call screen; an open window blocks pushing the group screen at an upgrade; a call screen
// appearing closes it only while the app is active. And the group-call killswitch.
final class CallPictureInPictureSessionTests: XCTestCase {
    func testStartAfterClosingScreenDoesNotRestoreOnActive() {
        var session = CallPictureInPictureSession()
        session.requestStartAfterScreenClose()
        session.willStart()
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.trigger, .closedScreen)
        XCTAssertFalse(session.restoresScreenWhenAppBecomesActive)
    }

    func testAutomaticStartRestoresOnActive() {
        var session = CallPictureInPictureSession()
        session.willStart()
        XCTAssertTrue(session.isActive)
        XCTAssertEqual(session.trigger, .leftApp)
        XCTAssertTrue(session.restoresScreenWhenAppBecomesActive)
    }

    func testFailedStartResetsEverything() {
        var session = CallPictureInPictureSession()
        session.requestStartAfterScreenClose()
        session.failedToStart()
        XCTAssertFalse(session.isActive)
        XCTAssertNil(session.trigger)
        XCTAssertFalse(session.restoresScreenWhenAppBecomesActive)
        // The dropped request must not label a later automatic start as "closed the screen".
        session.willStart()
        XCTAssertEqual(session.trigger, .leftApp)
    }

    func testDidStopResets() {
        var session = CallPictureInPictureSession()
        session.willStart()
        session.didStop()
        XCTAssertFalse(session.isActive)
        XCTAssertNil(session.trigger)
        XCTAssertFalse(session.restoresScreenWhenAppBecomesActive)
    }

    func testNoGroupScreenPushWhileActive() {
        var session = CallPictureInPictureSession()
        XCTAssertTrue(session.allowsGroupScreenPushOnUpgrade)
        session.willStart()
        XCTAssertFalse(session.allowsGroupScreenPushOnUpgrade)
        session.didStop()
        XCTAssertTrue(session.allowsGroupScreenPushOnUpgrade)
    }

    func testScreenAppearingInBackgroundKeepsWindow() {
        var session = CallPictureInPictureSession()
        XCTAssertFalse(session.stopsWhenScreenAppears(isAppActive: true))
        session.willStart()
        XCTAssertFalse(session.stopsWhenScreenAppears(isAppActive: false))
        XCTAssertTrue(session.stopsWhenScreenAppears(isAppActive: true))
    }

    func testKillswitch() {
        XCTAssertEqual(CallPictureInPictureSwitch.appConfigurationKey, "ios_killswitch_disable_group_call_pip")
        XCTAssertTrue(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: nil, isOnForGroupCalls: true))
        XCTAssertTrue(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: [:], isOnForGroupCalls: true))
        XCTAssertTrue(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: ["ios_calls_group_custom_impl": 1.0], isOnForGroupCalls: true))
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: ["ios_killswitch_disable_group_call_pip": 1.0], isOnForGroupCalls: true))
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: ["ios_killswitch_disable_group_call_pip": 0.0], isOnForGroupCalls: true))
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: ["ios_killswitch_disable_group_call_pip": true], isOnForGroupCalls: true))
    }

    /// Off for now in this build: no group or conference call opens a window, with or without the server's key.
    func testGroupCallsAreOffInThisBuild() {
        XCTAssertFalse(CallPictureInPictureSwitch.isOnForGroupCalls)
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: nil))
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: [:]))
        XCTAssertFalse(CallPictureInPictureSwitch.isEnabledForGroupCalls(appConfigurationData: ["ios_killswitch_disable_group_call_pip": 1.0]))
    }

    // The window's stop asks whether to bring a call screen back: yes when the user returns through it, never when the
    // call ended (the ended screen would open over what the user is doing) or the coordinator was invalidated.
    func testUserStopRestoresScreen() {
        var session = CallPictureInPictureSession()
        session.requestStartAfterScreenClose()
        session.willStart()
        XCTAssertTrue(session.restoresScreenOnStop)
    }

    // A window opened by leaving the app (the trigger that restores on activation), so each assertion can fail.
    func testCallEndStopRestoresNothing() {
        var session = CallPictureInPictureSession()
        session.willStart()
        XCTAssertTrue(session.restoresScreenWhenAppBecomesActive)
        session.callEnded()
        XCTAssertTrue(session.isActive)
        XCTAssertFalse(session.restoresScreenOnStop)
        XCTAssertFalse(session.restoresScreenWhenAppBecomesActive)
    }

    // Invalidation is idle at once, before the window has stopped: an upgrade the killswitch ends pushes the group
    // screen as without a window, and nothing is restored.
    func testInvalidateGoesIdleAndRestoresNothing() {
        var session = CallPictureInPictureSession()
        session.willStart()
        session.invalidate()
        XCTAssertFalse(session.isActive)
        XCTAssertTrue(session.allowsGroupScreenPushOnUpgrade)
        XCTAssertFalse(session.restoresScreenOnStop)
        XCTAssertFalse(session.restoresScreenWhenAppBecomesActive)
    }
}

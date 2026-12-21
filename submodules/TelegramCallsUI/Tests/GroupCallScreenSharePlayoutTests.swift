import XCTest
import TelegramVoip
@testable import TelegramCallsUI

// A viewer's smooth screen share (Debug Settings ▸ "Group calls: smooth screen share (300 ms)"): a share's video waits
// at least 300 ms in the jitter buffer, a camera's keeps WebRTC's own delay.
final class GroupCallScreenSharePlayoutTests: XCTestCase {
    func testTheSmoothSwitchHoldsAShareAtLeast300Ms() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil)
        XCTAssertEqual(playout.minPlayoutDelayMs(isPresentation: true), 300)
    }

    func testACameraKeepsWebRtcsOwnDelayWithTheSwitchOn() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil)
        XCTAssertEqual(playout.minPlayoutDelayMs(isPresentation: false), 0)
    }

    func testWithTheSwitchOffAShareKeepsWebRtcsOwnDelay() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: false, environmentOverride: nil)
        XCTAssertEqual(playout.minPlayoutDelayMs(isPresentation: true), 0)
    }

    func testTheLaunchEnvironmentWinsOverTheSetting() {
        XCTAssertEqual(GroupCallScreenSharePlayout.resolve(debugSetting: false, environmentOverride: true).minPlayoutDelayMs(isPresentation: true), 300)
        XCTAssertEqual(GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: false).minPlayoutDelayMs(isPresentation: true), 0)
    }

    func testTheLaunchEnvironmentTurnsTheSmoothShareOnOrOff() {
        let key = GroupCallScreenSharePlayout.debugEnvironmentKey
        XCTAssertEqual(key, "TG_GROUP_CALL_SMOOTH_SCREEN_SHARE")
        XCTAssertEqual(GroupCallScreenSharePlayout.debugOverride(environment: [key: "1"]), true)
        XCTAssertEqual(GroupCallScreenSharePlayout.debugOverride(environment: [key: "0"]), false)
        XCTAssertNil(GroupCallScreenSharePlayout.debugOverride(environment: [:]))
        XCTAssertNil(GroupCallScreenSharePlayout.debugOverride(environment: [key: "yes"]))
    }

    // The steady video timing (Debug Settings ▸ "Group calls: steady video timing"): with the smooth share only, whose
    // 300 ms the steady model rides on; with the smooth share and without it, WebRTC's timing measured in the log.
    func testWithoutTheSmoothShareVideoKeepsWebRtcsTiming() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: false, environmentOverride: nil, steadyTimingSetting: true, steadyTimingOverride: nil)
        XCTAssertEqual(playout.videoJitterTiming, .webrtc)
    }

    func testTheSmoothShareMeasuresWebRtcsTimingWithoutTheSteadySwitch() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil, steadyTimingSetting: false, steadyTimingOverride: nil)
        XCTAssertEqual(playout.videoJitterTiming, .measure)
    }

    func testTheSteadySwitchWithTheSmoothShareSchedulesVideoSteadily() {
        let playout = GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil, steadyTimingSetting: true, steadyTimingOverride: nil)
        XCTAssertEqual(playout.videoJitterTiming, .steady)
        XCTAssertEqual(playout.minPlayoutDelayMs(isPresentation: true), 300)
    }

    func testTheLaunchEnvironmentWinsOverTheSteadySetting() {
        XCTAssertEqual(GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil, steadyTimingSetting: false, steadyTimingOverride: true).videoJitterTiming, .steady)
        XCTAssertEqual(GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: nil, steadyTimingSetting: true, steadyTimingOverride: false).videoJitterTiming, .measure)
        XCTAssertEqual(GroupCallScreenSharePlayout.resolve(debugSetting: true, environmentOverride: false, steadyTimingSetting: true, steadyTimingOverride: true).videoJitterTiming, .webrtc)
    }

    func testTheLaunchEnvironmentTurnsTheSteadyTimingOnOrOff() {
        let key = GroupCallScreenSharePlayout.steadyTimingEnvironmentKey
        XCTAssertEqual(key, "TG_GROUP_CALL_STEADY_VIDEO_TIMING")
        XCTAssertEqual(GroupCallScreenSharePlayout.steadyTimingOverride(environment: [key: "1"]), true)
        XCTAssertEqual(GroupCallScreenSharePlayout.steadyTimingOverride(environment: [key: "0"]), false)
        XCTAssertNil(GroupCallScreenSharePlayout.steadyTimingOverride(environment: [:]))
    }
}

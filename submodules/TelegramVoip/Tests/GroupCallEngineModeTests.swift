import Foundation
import XCTest
@testable import TelegramVoip

// What the engine is told when the call's connection mode changes, and whether the context asks it for a new join
// payload. The call joins again whenever the payload changes (`PresentationGroupCall`'s `joinPayload` subscription), and
// the engine regenerates its ssrcs every time it enters `none`, even from `none`. Found on the simulator (2026-11-03): a
// listener on the app-side player sent the engine `none` at the broadcast join result, re-emitted the payload, joined
// again with a new ssrc, and the call stopped itself on the stale update about its old one 0.4 s in, silent.
final class GroupCallEngineModeTests: XCTestCase {
    typealias EngineMode = GroupCallModeRouting.EngineMode

    // A context without a session (the screencast contexts): every mode but `rtc` idles the engine in `none` with a new
    // payload, as the engine's own modes did.
    func testWithoutASessionTheEngineIsAlwaysTold() {
        for engineMode: EngineMode in [.none, .rtc] {
            XCTAssertEqual(GroupCallEngineModeChange.change(for: .broadcast, sessionPlaysBroadcast: false, engineMode: engineMode), GroupCallEngineModeChange(mode: .none, emitsJoinPayload: true))
            XCTAssertEqual(GroupCallEngineModeChange.change(for: .none, sessionPlaysBroadcast: false, engineMode: engineMode), GroupCallEngineModeChange(mode: .none, emitsJoinPayload: true))
            XCTAssertEqual(GroupCallEngineModeChange.change(for: .rtc, sessionPlaysBroadcast: false, engineMode: engineMode), GroupCallEngineModeChange(mode: .rtc, emitsJoinPayload: false))
        }
    }

    // The broadcast join result: the engine already idles in `none`, so it is left alone and no new payload is asked for.
    func testABroadcastOnTheSessionAsksForNoNewJoinPayload() {
        XCTAssertNil(GroupCallEngineModeChange.change(for: .broadcast, sessionPlaysBroadcast: true, engineMode: .none))
        // A speaker moved back to listening: the engine leaves RTC, still without a new payload.
        XCTAssertEqual(GroupCallEngineModeChange.change(for: .broadcast, sessionPlaysBroadcast: true, engineMode: .rtc), GroupCallEngineModeChange(mode: .none, emitsJoinPayload: false))
    }

    // `requestCall` (a rejoin or a promotion) sets `none` to get the fresh payload its join sends.
    func testARejoinOnTheSessionStillGetsAFreshPayload() {
        XCTAssertEqual(GroupCallEngineModeChange.change(for: .none, sessionPlaysBroadcast: true, engineMode: .none), GroupCallEngineModeChange(mode: .none, emitsJoinPayload: true))
        XCTAssertEqual(GroupCallEngineModeChange.change(for: .none, sessionPlaysBroadcast: true, engineMode: .rtc), GroupCallEngineModeChange(mode: .none, emitsJoinPayload: true))
    }

    func testRtcOnTheSession() {
        XCTAssertEqual(GroupCallEngineModeChange.change(for: .rtc, sessionPlaysBroadcast: true, engineMode: .none), GroupCallEngineModeChange(mode: .rtc, emitsJoinPayload: false))
    }
}

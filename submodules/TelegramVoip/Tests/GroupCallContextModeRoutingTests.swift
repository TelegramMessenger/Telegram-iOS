import Foundation
import XCTest
@testable import TelegramVoip

// Where a call's connection mode goes once the engine has no broadcast mode: the engine knows only `none` and `rtc`,
// broadcast is the listener session's, and the call's keep flag (a promotion keeps broadcast playing until RTC
// connects) is the session's too. A context without a session (the screencast contexts) idles its engine in `none`.
final class GroupCallContextModeRoutingTests: XCTestCase {
    func testBroadcastIsTheSessionsAndTheEngineIdles() {
        XCTAssertEqual(GroupCallModeRouting.route(.broadcast, keepBroadcastConnectedIfWasEnabled: false, hasSession: true), GroupCallModeRouting(engine: .none, session: .broadcast, keepBroadcast: false))
    }

    // A promotion: the engine leaves for `none` (and its new join payload) while the session keeps playing.
    func testAPromotionKeepsTheSessionsBroadcast() {
        XCTAssertEqual(GroupCallModeRouting.route(.none, keepBroadcastConnectedIfWasEnabled: true, hasSession: true), GroupCallModeRouting(engine: .none, session: OngoingGroupCallContext.ConnectionMode.none, keepBroadcast: true))
    }

    func testRtcGoesToBoth() {
        XCTAssertEqual(GroupCallModeRouting.route(.rtc, keepBroadcastConnectedIfWasEnabled: false, hasSession: true), GroupCallModeRouting(engine: .rtc, session: .rtc, keepBroadcast: false))
    }

    func testWithoutASessionBroadcastIdlesTheEngine() {
        XCTAssertEqual(GroupCallModeRouting.route(.broadcast, keepBroadcastConnectedIfWasEnabled: false, hasSession: false), GroupCallModeRouting(engine: .none, session: nil, keepBroadcast: false))
        XCTAssertEqual(GroupCallModeRouting.route(.rtc, keepBroadcastConnectedIfWasEnabled: false, hasSession: false), GroupCallModeRouting(engine: .rtc, session: nil, keepBroadcast: false))
    }
}

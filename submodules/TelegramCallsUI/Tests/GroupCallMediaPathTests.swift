import Foundation
import XCTest
import SwiftSignalKit
@testable import TelegramCallsUI

// Which media path a group call takes: an RTMP stream gets the app's stream player and no engine, and every other call
// keeps its engine with the app-side listener player inside it.
final class GroupCallMediaPathTests: XCTestCase {
    func testAnRtmpStreamTakesTheStreamPlayer() {
        XCTAssertEqual(GroupCallMediaPath.choose(isRtmp: true), .streamPlayer)
    }

    // A voice chat (whose listeners may be answered with broadcast) and an RTC live story are both not RTMP.
    func testEveryOtherCallKeepsTheEngine() {
        XCTAssertEqual(GroupCallMediaPath.choose(isRtmp: false), .engine)
    }

    // The stream player's own audio session is an RTMP stream's only one (two `.play` sessions would deactivate the
    // call's, which makes a stream leave), so the stream joins at once instead of waiting for the call's session; every
    // other call pushes its session at creation.
    func testTheStreamPlayerOwnsTheStreamsAudioSession() {
        XCTAssertFalse(GroupCallMediaPath.callPushesAudioSession(isRtmp: true))
        XCTAssertTrue(GroupCallMediaPath.joinsWithoutAudioSession(isRtmp: true))
        XCTAssertTrue(GroupCallMediaPath.callPushesAudioSession(isRtmp: false))
        XCTAssertFalse(GroupCallMediaPath.joinsWithoutAudioSession(isRtmp: false))
    }

    // A call context answered with a unified broadcast (a stream whose `isRtmpStream` was wrong at creation) has no
    // engine left that plays unified parts: it plays nothing, and the call logs it.
    func testAUnifiedBroadcastOnACallContextIsNotPlayed() {
        XCTAssertEqual(GroupCallMediaPath.callContextBroadcast(isExternalStream: true), .unsupportedUnified)
        XCTAssertEqual(GroupCallMediaPath.callContextBroadcast(isExternalStream: false), .listener)
    }

    // A joined call's kind decides its path at creation, and a cached call can lack it (read back as nil after a
    // relaunch, or never known when the call was first seen through the channel's full info): an RTMP stream joined
    // that way took the engine path and never played. An unknown kind is asked for first.
    private func resolve(cached: Bool?, lookup: Bool?, lookups: inout Int) -> Bool? {
        var asked = 0
        var result: Bool?
        let _ = GroupCallMediaPath.resolvedStreamKind(cached: cached, lookup: {
            asked += 1
            return .single(lookup)
        }).start(next: { value in
            result = value
        })
        lookups = asked
        return result
    }

    func testAnUnknownKindIsAskedForBeforeTheCallIsCreated() {
        var lookups = 0
        XCTAssertEqual(self.resolve(cached: nil, lookup: true, lookups: &lookups), true)
        XCTAssertEqual(lookups, 1)
        XCTAssertEqual(self.resolve(cached: nil, lookup: false, lookups: &lookups), false)
        XCTAssertEqual(lookups, 1)
    }

    func testAKnownKindIsNotAskedFor() {
        var lookups = 0
        XCTAssertEqual(self.resolve(cached: true, lookup: false, lookups: &lookups), true)
        XCTAssertEqual(lookups, 0)
        XCTAssertEqual(self.resolve(cached: false, lookup: true, lookups: &lookups), false)
        XCTAssertEqual(lookups, 0)
    }

    // A lookup without an answer keeps the guess the join made before (not a stream).
    func testAnUnansweredLookupIsNotAStream() {
        var lookups = 0
        XCTAssertEqual(self.resolve(cached: nil, lookup: nil, lookups: &lookups), false)
        XCTAssertEqual(lookups, 1)
    }
}

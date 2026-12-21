import Foundation
import XCTest
@testable import TelegramCore

/// Concurrent re-keying in secret chats follows core.telegram.org/api/end-to-end/pfs ("Concurrent Re-Keying"), as tdlib
/// does: the larger exchange_id survives, the smaller is dropped without an AbortKey, equal ids drop both.
final class SecretChatConcurrentRekeyTests: XCTestCase {
    func testTheLargerExchangeIdSurvives() {
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: 200, receivedExchangeId: 100), .keepOwn)
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: 100, receivedExchangeId: 200), .acceptReceived)
    }

    func testEqualExchangeIdsAbandonBoth() {
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: 42, receivedExchangeId: 42), .abandonBoth)
    }

    // "Compared as a long, i.e. signed little-endian 64-bit integer": a negative id is the smaller.
    func testIdsCompareAsSignedIntegers() {
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: -5, receivedExchangeId: 3), .acceptReceived)
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: 3, receivedExchangeId: -5), .keepOwn)
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: Int64.min, receivedExchangeId: Int64.max), .acceptReceived)
        XCTAssertEqual(secretChatConcurrentRekeyResolution(ownExchangeId: Int64.max, receivedExchangeId: Int64.min), .keepOwn)
    }

    // Each side, applying the rule to its own and the other's id, ends up in the same single instance: one keeps its own,
    // the other accepts it. (The earlier rule, keeping the smaller, met a spec client with both keeping their own.)
    func testBothSidesAgreeOnOneInstance() {
        for (a, b) in [(Int64(1), Int64(2)), (Int64(-7), Int64(9)), (Int64.min, Int64(0))] {
            let sideA = secretChatConcurrentRekeyResolution(ownExchangeId: a, receivedExchangeId: b)
            let sideB = secretChatConcurrentRekeyResolution(ownExchangeId: b, receivedExchangeId: a)
            XCTAssertEqual(Set([sideA, sideB].map { "\($0)" }), Set(["keepOwn", "acceptReceived"]))
        }
    }
}

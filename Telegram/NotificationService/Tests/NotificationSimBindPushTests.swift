import Foundation
import XCTest
@testable import NotificationServiceExtensionLib

/// SIM binding (Part 3, spec M): the server's silent push that asks the main device to check its SIM is dropped by the
/// extension, under either spelling of its key, so an alert-type delivery never shows as a message. Message pushes are
/// untouched.
final class NotificationSimBindPushTests: XCTestCase {
    func testAVerificationPushIsDroppedUnderBothSpellings() {
        XCTAssertTrue(notificationServiceDropsSimBindPush(["loc_key": "VERIFICATION", "custom": ["sim_bind": 1]]))
        XCTAssertTrue(notificationServiceDropsSimBindPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": 1]]))
        XCTAssertTrue(notificationServiceDropsSimBindPush(["loc_key": "VERIFICATION", "custom": ["sim_bind": "1"]]))
        XCTAssertTrue(notificationServiceDropsSimBindPush(["loc-key": "VERIFICATION", "custom": ["sim_bind": "1"]]))
    }

    func testAMessagePushIsNotDropped() {
        XCTAssertFalse(notificationServiceDropsSimBindPush(["loc-key": "MESSAGE_TEXT", "custom": ["from_id": "123"]]))
        XCTAssertFalse(notificationServiceDropsSimBindPush(["loc-key": "MESSAGE_TEXT", "custom": ["sim_bind": 1]]))
    }

    func testAVerificationPushWithoutSimBindIsNotDropped() {
        XCTAssertFalse(notificationServiceDropsSimBindPush(["loc_key": "VERIFICATION", "custom": [:] as [String: Any]]))
        XCTAssertFalse(notificationServiceDropsSimBindPush(["loc-key": "VERIFICATION"]))
        XCTAssertFalse(notificationServiceDropsSimBindPush(["loc_key": "VERIFICATION", "custom": ["sim_bind": 0]]))
    }
}

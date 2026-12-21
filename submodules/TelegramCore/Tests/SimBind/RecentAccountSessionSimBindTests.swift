import Foundation
import XCTest
import TelegramApi
@testable import TelegramCore

/// SIM binding (India): Active Sessions marks the account's main device for SIM checks, `authorization.sim_bind_primary`
/// (flag 6, layer 239).
final class RecentAccountSessionSimBindTests: XCTestCase {
    private func session(flags: Int32) -> RecentAccountSession {
        return RecentAccountSession(apiAuthorization: .authorization(.init(flags: flags, hash: 1, deviceModel: "iPhone 15", platform: "iOS", systemVersion: "27.2", apiId: 1, appName: "Telegram iOS", appVersion: "12.3", dateCreated: 0, dateActive: 0, ip: "", country: "", region: "")))
    }

    func testTheSimBindPrimaryFlagIsRead() {
        XCTAssertTrue(self.session(flags: 1 << 6).flags.contains(.simBindPrimary))
        XCTAssertFalse(self.session(flags: 0).flags.contains(.simBindPrimary))
        XCTAssertFalse(self.session(flags: 1 << 5).flags.contains(.simBindPrimary), "the unconfirmed flag is another one")
    }
}

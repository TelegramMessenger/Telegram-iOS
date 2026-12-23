import XCTest
@testable import SettingsUI

final class SupportSettingsSearchTests: XCTestCase {
    func testHidesNormalAccountItems() {
        for id in ["edit", "edit/bio", "profile-color/name/use-gift", "calls", "calls/show-tab", "privacy/gifts/never", "data/auto-download/reset", "stars/top-up", "my-profile/posts", "saved-messages"] {
            XCTAssertTrue(supportHidesSettingsSearchItem(id: id), id)
        }
    }

    func testKeepsSharedAndSupportItems() {
        for id in ["edit/add-account", "edit/log-out", "privacy", "privacy/phone-number", "privacy/open-links", "notifications", "notifications/reset", "data", "ton", "faq", "support", "support/silent", "delete-account"] {
            XCTAssertFalse(supportHidesSettingsSearchItem(id: id), id)
        }
    }
}

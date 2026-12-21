import XCTest
@testable import NewsFeedSupport

/// Back from a screen pushed over News, For you only offers a fresh feed. A push whose return never came (popped to the
/// root while another tab was selected) leaves no offer-only open behind it (the review of 2026-12-16).
final class NewsPushReturnTests: XCTestCase {
    func testAReturnFromAPushOnlyOffers() {
        var pushReturn = NewsPushReturn()
        pushReturn.disappeared(pushedOver: true)
        XCTAssertFalse(pushReturn.mayReplace)
        XCTAssertFalse(pushReturn.appeared())
        XCTAssertTrue(pushReturn.mayReplace)
    }

    func testLeavingTheTabEndsAPushsReturn() {
        var pushReturn = NewsPushReturn()
        pushReturn.disappeared(pushedOver: true)
        pushReturn.leftTab()
        XCTAssertTrue(pushReturn.mayReplace)
        XCTAssertTrue(pushReturn.appeared())
    }

    func testATabSwitchIsNoPush() {
        var pushReturn = NewsPushReturn()
        pushReturn.disappeared(pushedOver: false)
        XCTAssertTrue(pushReturn.appeared())
    }
}

import XCTest
import UIKit
@testable import ShareScreen

// The system share sheet opened from the share sheet's corner button reports how it ended. Content that went to
// another app is shared, so the share sheet closes behind it; a cancelled system sheet leaves it open (#254).
final class ShareScreenExternalShareTests: XCTestCase {
    func testCompletedExternalShareClosesTheSheet() {
        XCTAssertTrue(ShareScreen.closesAfterExternalShare(activityType: .copyToPasteboard, completed: true))
        XCTAssertTrue(ShareScreen.closesAfterExternalShare(activityType: UIActivity.ActivityType("ph.telegra.Telegraph.Share"), completed: true))
    }

    func testCancelledSystemSheetKeepsTheSheetOpen() {
        XCTAssertFalse(ShareScreen.closesAfterExternalShare(activityType: nil, completed: false))
    }

    func testCancelledActivityKeepsTheSheetOpen() {
        // An activity with its own interface (Save to Files, a share extension) cancelled from there.
        XCTAssertFalse(ShareScreen.closesAfterExternalShare(activityType: .saveToCameraRoll, completed: false))
    }
}

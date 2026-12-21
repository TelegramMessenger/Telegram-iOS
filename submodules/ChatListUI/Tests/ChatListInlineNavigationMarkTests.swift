import XCTest
import UIKit
import Display
@testable import ChatListUI

/// The inline forum's mark (an accent bar at the forum row's leading edge) once the forum closes: it slides out and goes.
/// Left parked just outside the row, it was hidden only by a list that clips; chat list v2's pages do not, so a folder
/// page beside the current one drew its parked mark at the current page's trailing edge (#356).
final class ChatListInlineNavigationMarkTests: XCTestCase {
    private func makeMark(in row: CALayer) -> CALayer {
        let mark = CALayer()
        mark.frame = CGRect(x: -4.0, y: 13.0, width: 8.0, height: 50.0)
        row.addSublayer(mark)
        return mark
    }

    func test_dismissedMark_leavesTheRow() {
        let row = CALayer()
        row.frame = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 76.0)
        let mark = self.makeMark(in: row)

        chatListDismissInlineNavigationMark(mark, avatarMidY: 38.0, transition: .immediate)

        XCTAssertNil(mark.superlayer, "a closed forum's mark must not stay in its row, where an unclipped page beside the current one shows it")
    }

    func test_dismissedMark_endsPastTheLeadingEdge() {
        let row = CALayer()
        row.frame = CGRect(x: 0.0, y: 0.0, width: 402.0, height: 76.0)
        let mark = self.makeMark(in: row)

        chatListDismissInlineNavigationMark(mark, avatarMidY: 38.0, transition: .immediate)

        XCTAssertEqual(mark.frame.maxX, 0.0)
        XCTAssertEqual(mark.frame.midY, 38.0)
    }
}

import XCTest
import UIKit
@testable import DualVideoMessageCamera

/// The circle keeps 16 pt from a side strip (iPhone Duo's status corner, folded portrait: 84 pt down the right side), as
/// lists do; it used to touch the strip, 16 pt from the other edge. Without a strip, every screen is as it was.
@available(iOS 17.0, *)
final class DualVideoMessageCircleSidesTests: XCTestCase {
    private func sides(width: CGFloat, chatArea: CGRect? = nil, insets: UIEdgeInsets = .zero, strip: (left: CGFloat, right: CGFloat) = (0.0, 0.0)) -> (minX: CGFloat, maxX: CGFloat) {
        let area = chatArea ?? CGRect(x: 0.0, y: 0.0, width: width, height: 800.0)
        return DualVideoMessageCameraController.circleSides(width: width, chatArea: area, safeInsets: insets, stripMargins: strip)
    }

    func testBesideTheDuoStripTheCircleKeepsSixteenPointsFromIt() {
        // Folded portrait, the cover screen: 466 pt wide, the strip 84 pt on the right
        // (`listSideMargins(base: 0)` = (0, 84 + 16)).
        let sides = self.sides(width: 466.0, insets: UIEdgeInsets(top: 0.0, left: 0.0, bottom: 20.0, right: 84.0), strip: (0.0, 100.0))
        XCTAssertEqual(sides.minX, 16.0)
        XCTAssertEqual(sides.maxX, 366.0)
        // (Its middle is the band's, beside the strip.)
        XCTAssertEqual((sides.minX + sides.maxX) / 2.0, (466.0 - 84.0) / 2.0)
    }

    func testAStripOnTheLeftToo() {
        let sides = self.sides(width: 466.0, insets: UIEdgeInsets(top: 0.0, left: 84.0, bottom: 20.0, right: 0.0), strip: (100.0, 0.0))
        XCTAssertEqual(sides.minX, 100.0)
        XCTAssertEqual(sides.maxX, 450.0)
    }

    func testWithoutAStripAsBefore() {
        // A phone: the chat's pane 16 pt in.
        XCTAssertTrue(self.sides(width: 402.0) == (16.0, 386.0))
        // Equal side insets (a phone on its side): clear of them, nothing more.
        XCTAssertTrue(self.sides(width: 874.0, insets: UIEdgeInsets(top: 0.0, left: 62.0, bottom: 21.0, right: 62.0)) == (62.0, 812.0))
        // A big screen beside the list: the chat's pane 16 pt in.
        XCTAssertTrue(self.sides(width: 1024.0, chatArea: CGRect(x: 320.0, y: 0.0, width: 704.0, height: 768.0)) == (336.0, 1008.0))
    }
}

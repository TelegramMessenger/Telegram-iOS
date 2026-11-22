import XCTest
import ContactsPeerItem

/// A sponsored result in global search shows its "Ad" badge to the right of the title. The title kept only the badge's
/// width plus 12 of the row's right side, while the badge sits 33 from the edge, so a long title ran 11 points into the
/// badge ("Новости Калининграда и О..." over "Реклама ⋮"). The title has to end `titleSpacing` before the badge.
final class ContactsPeerItemAdBadgeLayoutTests: XCTestCase {
    private func titleEnd(width: CGFloat, leftInset: CGFloat, rightInset: CGFloat, badgeSize: CGSize) -> CGFloat {
        return width - ContactsPeerItemAdBadgeLayout.titleRightInset(width: width, leftInset: leftInset, rightInset: rightInset, badgeSize: badgeSize)
    }

    func test_badgeKeepsItsPlace() {
        let frame = ContactsPeerItemAdBadgeLayout.badgeFrame(width: 402.0, leftInset: 0.0, rightInset: 0.0, badgeSize: CGSize(width: 61.0, height: 15.0))
        XCTAssertEqual(frame, CGRect(x: 402.0 - 33.0 - 61.0, y: 11.0, width: 61.0, height: 15.0))
    }

    func test_titleEndsAGapBeforeTheBadge_forEveryLabelWidth() {
        // "Ad", "Реклама", and a long translation.
        for badgeWidth: CGFloat in [33.0, 61.0, 104.0] {
            let badgeSize = CGSize(width: badgeWidth, height: 15.0)
            let badge = ContactsPeerItemAdBadgeLayout.badgeFrame(width: 402.0, leftInset: 0.0, rightInset: 0.0, badgeSize: badgeSize)
            XCTAssertEqual(self.titleEnd(width: 402.0, leftInset: 0.0, rightInset: 0.0, badgeSize: badgeSize), badge.minX - ContactsPeerItemAdBadgeLayout.titleSpacing, "badge width \(badgeWidth)")
        }
    }

    func test_titleEndsAGapBeforeTheBadge_withEqualSideInsets() {
        let badgeSize = CGSize(width: 61.0, height: 15.0)
        let badge = ContactsPeerItemAdBadgeLayout.badgeFrame(width: 874.0, leftInset: 62.0, rightInset: 62.0, badgeSize: badgeSize)
        XCTAssertEqual(self.titleEnd(width: 874.0, leftInset: 62.0, rightInset: 62.0, badgeSize: badgeSize), badge.minX - ContactsPeerItemAdBadgeLayout.titleSpacing)
    }

    func test_titleEndsAGapBeforeTheBadge_withAWiderRightInset() {
        // iPhone Duo folded portrait: the camera block's 84 on the right only.
        let badgeSize = CGSize(width: 61.0, height: 15.0)
        let badge = ContactsPeerItemAdBadgeLayout.badgeFrame(width: 480.0, leftInset: 0.0, rightInset: 84.0, badgeSize: badgeSize)
        XCTAssertEqual(badge.maxX, 480.0 - 33.0 - 84.0)
        XCTAssertEqual(self.titleEnd(width: 480.0, leftInset: 0.0, rightInset: 84.0, badgeSize: badgeSize), badge.minX - ContactsPeerItemAdBadgeLayout.titleSpacing)
    }
}

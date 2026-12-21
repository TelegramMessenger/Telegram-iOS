import XCTest
import UIKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent
import HorizontalTabsComponent
@testable import ItemListUI

// The tabs under the title of a `.textWithTabs` screen (channel Statistics, #358) sit on a glass capsule, as
// `.sectionControl`'s do: bare titles with an underline sat on the bar's edge effect, the list showing through them,
// and the underline reached the first row.
final class ItemListControllerTabsContentNodeTests: XCTestCase {
    private func descendants(of view: UIView) -> [UIView] {
        return view.subviews + view.subviews.flatMap { self.descendants(of: $0) }
    }

    private func layOut(segments: [String] = ["Statistics", "Votes", "Monetization"], leftInset: CGFloat = 0.0, rightInset: CGFloat = 0.0) -> (ItemListControllerTabsContentNode, CGSize) {
        let node = ItemListControllerTabsContentNode(theme: defaultPresentationTheme, segments: segments, selectedIndex: 0)
        let size = CGSize(width: 402.0, height: node.nominalHeight)
        node.frame = CGRect(origin: CGPoint(), size: size)
        let _ = node.updateLayout(size: size, leftInset: leftInset, rightInset: rightInset, transition: .immediate)
        return (node, size)
    }

    func testTabsSitOnAGlassCapsule() {
        let (node, _) = self.layOut()
        let views = self.descendants(of: node.view)
        guard let capsule = views.first(where: { $0 is GlassBackgroundView }) else {
            return XCTFail("no glass capsule behind the tabs")
        }
        let tabs = self.descendants(of: capsule).first(where: { $0 is HorizontalTabsComponent.View })
        XCTAssertNotNil(tabs, "the tabs are not on the capsule")
    }

    func testCapsuleIsInsideTheBarAndCentred() {
        let (node, size) = self.layOut()
        guard let capsule = self.descendants(of: node.view).first(where: { $0 is GlassBackgroundView }) else {
            return XCTFail("no glass capsule behind the tabs")
        }
        let frame = capsule.convert(capsule.bounds, to: node.view)
        XCTAssertGreaterThan(frame.width, 0.0)
        XCTAssertGreaterThanOrEqual(frame.minY, 0.0)
        XCTAssertLessThanOrEqual(frame.maxY, size.height, "the tabs reach below the bar, over the list's first row")
        XCTAssertEqual(frame.midX, size.width / 2.0, accuracy: 1.0)
        XCTAssertEqual(frame.midY, size.height / 2.0, accuracy: 1.0)
    }

    // iPhone Duo, folded portrait: the back button is in the side strip (right inset 84) and the bar centres its title
    // on the band beside it; the tabs below the title keep its axis (docs/iphone-duo-layout.md, rule 2). Two tabs, so the
    // capsule is narrower than the band.
    func testCapsuleIsCentredOnTheBandBesideASideStrip() {
        let (node, size) = self.layOut(segments: ["Statistics", "Boosts"], leftInset: 0.0, rightInset: 84.0)
        guard let capsule = self.descendants(of: node.view).first(where: { $0 is GlassBackgroundView }) else {
            return XCTFail("no glass capsule behind the tabs")
        }
        let frame = capsule.convert(capsule.bounds, to: node.view)
        XCTAssertLessThan(frame.width, size.width - 84.0 - 32.0)
        XCTAssertEqual(frame.midX, (size.width - 84.0) / 2.0, accuracy: 1.0)
        XCTAssertLessThanOrEqual(frame.maxX, size.width - 84.0)
    }
}

import XCTest
import UIKit
import Display
import TabBarLayout

final class TabBarBadgeLayoutTests: XCTestCase {
    // iPad's compact bar (#373): 56pt items, the chats icon's alignment rect ending 16.5pt right of the centre.
    private let compactItemWidth: CGFloat = tabBarItemLength
    private let compactIconMaxX: CGFloat = 28.0 + 16.5

    // "12.3K" at 12pt medium is about 37.3pt wide: hung from the icon it ended at 76.8pt, over the next item's icon.
    func test_compactHorizontal_wideBadge_endsAtItemEdge() {
        let badgeWidth: CGFloat = 37.33
        let x = tabBarBadgeOriginX(iconMaxX: self.compactIconMaxX, badgeWidth: badgeWidth, itemWidth: self.compactItemWidth, axis: .horizontal, isCompactBar: true)
        XCTAssertEqual(x + badgeWidth, self.compactItemWidth, accuracy: 0.001)
    }

    // The lens draws its selection frame inset by `tabBarInnerInset` (`LiquidLensView`): the visible pill spans the item.
    func test_compactHorizontal_wideBadge_staysWithinVisiblePillExtent() {
        let badgeWidth: CGFloat = 37.33
        let x = tabBarBadgeOriginX(iconMaxX: self.compactIconMaxX, badgeWidth: badgeWidth, itemWidth: self.compactItemWidth, axis: .horizontal, isCompactBar: true)
        let itemFrame = CGRect(x: tabBarInnerInset, y: tabBarInnerInset, width: self.compactItemWidth, height: tabBarCompactItemThickness)
        let lens = tabBarLensSelectionFrame(axis: .horizontal, barSize: CGSize(width: 232.0, height: tabBarCompactBarThickness), selectedItemFrame: itemFrame, drag: nil)
        let visiblePill = lens.insetBy(dx: tabBarInnerInset, dy: tabBarInnerInset)
        XCTAssertGreaterThanOrEqual(itemFrame.minX + x, visiblePill.minX)
        XCTAssertLessThanOrEqual(itemFrame.minX + x + badgeWidth, visiblePill.maxX + 0.001)
    }

    // A badge that fits the item keeps hanging 5pt into the icon's edge.
    func test_compactHorizontal_fittingBadge_unchanged() {
        let x = tabBarBadgeOriginX(iconMaxX: self.compactIconMaxX, badgeWidth: 16.5, itemWidth: self.compactItemWidth, axis: .horizontal, isCompactBar: true)
        XCTAssertEqual(x, self.compactIconMaxX - 5.0)
    }

    // A badge wider than the item starts at the item's leading edge.
    func test_horizontal_badgeWiderThanItem_startsAtItemEdge() {
        let x = tabBarBadgeOriginX(iconMaxX: self.compactIconMaxX, badgeWidth: 80.0, itemWidth: self.compactItemWidth, axis: .horizontal, isCompactBar: true)
        XCTAssertEqual(x, 0.0)
    }

    // A vertical rail's neighbours are above and below: the badge is not moved.
    func test_vertical_wideBadge_unchanged() {
        let iconMaxX: CGFloat = 20.0 + 16.5
        let x = tabBarBadgeOriginX(iconMaxX: iconMaxX, badgeWidth: 37.33, itemWidth: tabBarCompactItemThickness, axis: .vertical, isCompactBar: true)
        XCTAssertEqual(x, iconMaxX - 5.0)
    }

    // iPhone's system layout keeps UIKit's placement: with five tabs (News and Calls shown) in a 360pt bar every item is
    // narrower than "12.3K" hung from its icon needs, and the compact bar's clamp would move the badge 6-10pt.
    func test_systemLayout_fiveTabs_wideBadge_unchanged() {
        let badgeWidth: CGFloat = 37.33
        let layout = tabBarSystemItemsLayout(fittedItemWidths: [52.0, 30.0, 34.0, 36.0, 48.0], availableLength: 360.0, hasAccessory: false, scale: 3.0)
        XCTAssertEqual(layout.itemFrames.count, 5)
        var clampWouldMove = false
        for frame in layout.itemFrames {
            let iconMaxX = floor(frame.width * 0.5) + 16.5
            let x = tabBarBadgeOriginX(iconMaxX: iconMaxX, badgeWidth: badgeWidth, itemWidth: frame.width, axis: .horizontal, isCompactBar: false)
            XCTAssertEqual(x, iconMaxX - 5.0)
            if tabBarBadgeOriginX(iconMaxX: iconMaxX, badgeWidth: badgeWidth, itemWidth: frame.width, axis: .horizontal, isCompactBar: true) < iconMaxX - 5.0 {
                clampWouldMove = true
            }
        }
        // The case the clamp would change: without the system layout's exception this test fails.
        XCTAssertTrue(clampWouldMove)
    }

    // iPhone in landscape gets the wide bar, neither compact nor the system layout (`usesSystemLayout: !isWide`): it keeps
    // UIKit's placement too. Five tabs share its 500pt, 98.33pt each, and "123.4K" (about 44.7pt) hung from the chats
    // icon would end past the item, so the compact bar's clamp would move it.
    func test_iPhoneLandscapeWideBar_wideBadge_unchanged() {
        let itemWidth: CGFloat = 98.33
        let iconMaxX: CGFloat = 65.5
        let badgeWidth: CGFloat = 44.7
        XCTAssertEqual(tabBarBadgeOriginX(iconMaxX: iconMaxX, badgeWidth: badgeWidth, itemWidth: itemWidth, axis: .horizontal, isCompactBar: false), iconMaxX - 5.0)
        XCTAssertLessThan(tabBarBadgeOriginX(iconMaxX: iconMaxX, badgeWidth: badgeWidth, itemWidth: itemWidth, axis: .horizontal, isCompactBar: true), iconMaxX - 5.0)
    }
}

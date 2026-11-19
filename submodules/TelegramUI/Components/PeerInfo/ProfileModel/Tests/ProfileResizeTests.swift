import XCTest
import CoreGraphics
@testable import ProfileModel

/// The page across a size change (rotation, fold, split-view resize), and where the bar's row sits before the bar has
/// laid out.
final class ProfileResizeTests: XCTestCase {
    func test_relayout_pinnedStaysPinned() {
        // Pinned in portrait, rotated to landscape (the tabs' pinned offset moves up), and back.
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 437.0, previousPinnedOffset: 437.0, pinnedOffset: 300.0, maxOffset: 2000.0), 300.0)
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 300.0, previousPinnedOffset: 300.0, pinnedOffset: 520.0, maxOffset: 2000.0), 520.0)
        // Within half a point of pinned counts as pinned.
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 436.6, previousPinnedOffset: 437.0, pinnedOffset: 300.0, maxOffset: 2000.0), 300.0)
    }

    func test_relayout_unpinnedKeepsOffset() {
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 120.0, previousPinnedOffset: 437.0, pinnedOffset: 300.0, maxOffset: 2000.0), 120.0)
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 0.0, previousPinnedOffset: 437.0, pinnedOffset: 300.0, maxOffset: 2000.0), 0.0)
    }

    func test_relayout_clampsToNewMax() {
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 500.0, previousPinnedOffset: nil, pinnedOffset: nil, maxOffset: 380.0), 380.0)
        // A negative max (content shorter than the screen) clamps to the top.
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 40.0, previousPinnedOffset: nil, pinnedOffset: nil, maxOffset: -20.0), 0.0)
    }

    func test_relayout_noTabs_keepsOffset() {
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 200.0, previousPinnedOffset: nil, pinnedOffset: nil, maxOffset: 900.0), 200.0)
        // Tabs that appear after the change pin nothing by themselves.
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 200.0, previousPinnedOffset: nil, pinnedOffset: 437.0, maxOffset: 900.0), 200.0)
    }

    func test_relayout_equalPinnedOffsets_keepOffset() {
        // No size change: every offset comes back as it was.
        for offset: CGFloat in [0.0, 120.0, 437.0] {
            XCTAssertEqual(profileContentOffsetAfterRelayout(offset: offset, previousPinnedOffset: 437.0, pinnedOffset: 437.0, maxOffset: 1200.0), offset)
        }
    }

    func test_relayout_cardGrowsAbove_pinnedStaysPinned() {
        // Business hours arrive: the pinned offset moves from 437 to 517 at the same size.
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 437.0, previousPinnedOffset: 437.0, pinnedOffset: 517.0, maxOffset: 2000.0), 517.0)
    }

    func test_relayout_cardGrowsAbove_unpinnedKeepsOffset() {
        XCTAssertEqual(profileContentOffsetAfterRelayout(offset: 100.0, previousPinnedOffset: 437.0, pinnedOffset: 517.0, maxOffset: 2000.0), 100.0)
    }

    func test_rowCenterFallback() {
        // The glass bar puts its 44 pt row 2 pt under the status bar in a 60 pt nominal row, whatever the bar's height
        // (`NavigationBarNode`): 86 on 402 × 874, and in a modal's 68 pt bar too.
        XCTAssertEqual(profileRowCenterFallback(navigationHeight: 114.0, barHeight: 60.0), 86.0)
        XCTAssertEqual(profileRowCenterFallback(navigationHeight: 122.0, barHeight: 68.0), 86.0)
    }

    func test_barHeight_glassModal() {
        // `ViewController.navigationLayout`'s: 68 pt in a modal for a glass controller (the profile always is one), so a
        // phone's modal card and the iPad's form sheet alike; 60 pt elsewhere.
        XCTAssertEqual(profileBarHeight(presentedInGlassModal: true), 68.0)
        XCTAssertEqual(profileBarHeight(presentedInGlassModal: false), 60.0)
    }
}

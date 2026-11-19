import XCTest
import CoreGraphics
@testable import ProfileModel

/// The header and cards' band on every screen shape (spec §4.4): the safe-inset band on a phone in portrait, today's
/// section column on wide layouts (cards 674 pt wide, centred), and iPhone Duo's postures (`docs/iphone-duo-layout.md`).
final class ProfileContentBandTests: XCTestCase {
    private func band(_ width: CGFloat, _ left: CGFloat, _ right: CGFloat) -> [CGFloat] {
        let insets = profileContentBandInsets(width: width, safeInsetLeft: left, safeInsetRight: right)
        return [insets.left, insets.right]
    }

    func test_contentBand_402Portrait_unchanged() {
        XCTAssertEqual(self.band(402.0, 0.0, 0.0), [0.0, 0.0])
    }

    func test_contentBand_phoneLandscape_isTodaysSectionColumn() {
        XCTAssertEqual(self.band(874.0, 59.0, 59.0), [84.0, 84.0])
        // The cards: 16 pt inside the band, 674 pt wide.
        let insets = profileContentBandInsets(width: 874.0, safeInsetLeft: 59.0, safeInsetRight: 59.0)
        XCTAssertEqual(insets.left + 16.0, 100.0)
        XCTAssertEqual(874.0 - insets.left - insets.right - 32.0, 674.0)
    }

    func test_contentBand_iPad_capsCardsAt674() {
        XCTAssertEqual(self.band(1024.0, 0.0, 0.0), [159.0, 159.0])
        XCTAssertEqual(self.band(1366.0, 0.0, 0.0), [330.0, 330.0])
        XCTAssertEqual(self.band(834.0, 0.0, 0.0), [64.0, 64.0])
    }

    func test_contentBand_duoPostures() {
        // FP, FL, FR, UP, UL from the postures table.
        XCTAssertEqual(self.band(466.0, 0.0, 84.0), [0.0, 84.0])
        XCTAssertEqual(self.band(678.0, 0.0, 84.0), [0.0, 84.0])
        XCTAssertEqual(self.band(678.0, 84.0, 0.0), [84.0, 0.0])
        XCTAssertEqual(self.band(669.0, 0.0, 0.0), [0.0, 0.0])
        // Unfolded landscape is a regular-width phone: the band follows its width, as today's sections do.
        XCTAssertEqual(self.band(951.0, 0.0, 84.0), [122.0, 122.0])
    }

    func test_contentBand_narrow_isTheSafeBand() {
        XCTAssertEqual(self.band(300.0, 0.0, 0.0), [0.0, 0.0])
        XCTAssertEqual(self.band(375.0, 0.0, 0.0), [0.0, 0.0])
    }

    // The open tab's own navigation content (the Saved tab's search bar) lays out in the bar's width.

    func test_paneNavigationContent_unfoldedPortrait_clearsTheStatusIsland() {
        // UP: 669 wide, the 134 pt island beside the bar's row.
        XCTAssertEqual(profilePaneNavigationContentWidth(width: 669.0, safeInsetLeft: 0.0, safeInsetRight: 0.0, trailingButtonsInset: 134.0), 535.0)
    }

    func test_paneNavigationContent_402Portrait_unchanged() {
        // No island: today's `width − left − right`.
        XCTAssertEqual(profilePaneNavigationContentWidth(width: 402.0, safeInsetLeft: 0.0, safeInsetRight: 0.0, trailingButtonsInset: 0.0), 402.0)
        // FP: the strip is the right safe inset.
        XCTAssertEqual(profilePaneNavigationContentWidth(width: 466.0, safeInsetLeft: 0.0, safeInsetRight: 84.0, trailingButtonsInset: 0.0), 382.0)
    }
}

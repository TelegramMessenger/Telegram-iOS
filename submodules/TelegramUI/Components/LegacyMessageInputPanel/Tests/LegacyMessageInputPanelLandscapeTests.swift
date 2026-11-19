import XCTest
import UIKit
import Display
import LegacyMessageInputPanel

final class LegacyMessageInputPanelLandscapeTests: XCTestCase {
    private func isParked(_ width: CGFloat, _ height: CGFloat, isPad: Bool = false) -> Bool {
        return legacyMessageInputPanelIsParkedOffScreen(containerSize: CGSize(width: width, height: height), isPad: isPad)
    }

    // A phone in landscape: the media editors put their tools in a side column and show no caption.
    func testPhoneLandscapeParksThePanel() {
        XCTAssertTrue(self.isParked(874.0, 402.0))
        XCTAssertTrue(self.isParked(956.0, 440.0))
    }

    // iPhone Duo folded, in landscape (678x466): a compact landscape like any phone's.
    func testDuoFoldedLandscapeParksThePanel() {
        XCTAssertTrue(self.isParked(678.0, 466.0))
    }

    // iPhone Duo unfolded, in landscape (951x669): a regular-width layout, which the chat media editor lays out like an
    // iPad's, with the caption above its bottom row, so the panel stays on screen (#172).
    func testDuoUnfoldedLandscapeKeepsThePanel() {
        XCTAssertFalse(self.isParked(951.0, 669.0))
    }

    func testPortraitKeepsThePanel() {
        XCTAssertFalse(self.isParked(402.0, 874.0))
        XCTAssertFalse(self.isParked(466.0, 678.0))
        XCTAssertFalse(self.isParked(669.0, 951.0))
    }

    // An iPad never parks it, in any size its window takes (#110).
    func testPadKeepsThePanel() {
        XCTAssertFalse(self.isParked(1194.0, 834.0, isPad: true))
        XCTAssertFalse(self.isParked(694.0, 500.0, isPad: true))
    }

    // The panel's rule is the window's: it parks exactly in a landscape that is not regular-width.
    func testParksExactlyInACompactLandscape() {
        for size in [CGSize(width: 874.0, height: 402.0), CGSize(width: 678.0, height: 466.0), CGSize(width: 951.0, height: 669.0), CGSize(width: 466.0, height: 678.0)] {
            let isCompactLandscape = size.width > size.height && !layoutMetricsForWindowSize(size: size, orientation: nil).isTablet
            XCTAssertEqual(legacyMessageInputPanelIsParkedOffScreen(containerSize: size, isPad: false), isCompactLandscape, "\(size)")
        }
    }
}

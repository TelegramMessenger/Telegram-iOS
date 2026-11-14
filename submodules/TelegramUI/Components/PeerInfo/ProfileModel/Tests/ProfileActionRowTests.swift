import XCTest
import CoreGraphics
@testable import ProfileModel

/// An action row follows the app's text size as today's do (`PeerInfoScreenActionItem`: the list font, one line plus
/// 32 pt), keeping the design's 52 pt at the default 17 pt.
final class ProfileActionRowTests: XCTestCase {
    /// The system font's line heights: 17 pt (the default list size), 23 pt (a larger text size), 14 pt.
    private let lineHeight17: CGFloat = 20.287
    private let lineHeight23: CGFloat = 27.447
    private let lineHeight14: CGFloat = 16.706

    func test_actionRow_402Portrait_unchanged() {
        XCTAssertEqual(profileActionRowHeight(lineHeight: self.lineHeight17, defaultLineHeight: self.lineHeight17), 52.0)
    }

    func test_actionRow_largerTextSize_grows() {
        // The row grows by what the line grows, in whole points: 28 − 21.
        XCTAssertEqual(profileActionRowHeight(lineHeight: self.lineHeight23, defaultLineHeight: self.lineHeight17), 59.0)
    }

    func test_actionRow_smallerTextSize_keepsTheDesignHeight() {
        XCTAssertEqual(profileActionRowHeight(lineHeight: self.lineHeight14, defaultLineHeight: self.lineHeight17), 52.0)
    }
}

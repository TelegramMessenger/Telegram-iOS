import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// The feed follows the app's text size (and with it the system's Dynamic Type) as the chat list does.
final class NewsFeedTypographyTests: XCTestCase {
    func testTheDefaultTextSizeKeepsTheDesign() {
        let typography = NewsFeedTypography.standard
        XCTAssertEqual(typography.baseSize, 17.0)
        XCTAssertEqual(typography.fontSize(15.0), 15.0)
        XCTAssertEqual(typography.fontSize(13.0), 13.0)
        XCTAssertEqual(typography.lineMeasure(22.0), 22.0)
        XCTAssertEqual(NewsPostRowMetrics.headerHeight(typography), 22.0)
        XCTAssertEqual(NewsPostRowMetrics.avatarSize(typography), 16.0)
        XCTAssertEqual(NewsPostRowMetrics.textTop(typography), 31.0)
        XCTAssertEqual(NewsExpandedPostMetrics.headerHeight(typography), 18.0)
        XCTAssertEqual(NewsExpandedPostMetrics.textTop(typography), 27.0)
    }

    // Fonts round down as the chat list's (`floor(itemListBaseFontSize * 15 / 17)`); a line holding text rounds up,
    // so it never cuts its text.
    func testFontsRoundDownAndLinesRoundUp() {
        let large = NewsFeedTypography(baseSize: 23.0)
        XCTAssertEqual(large.fontSize(15.0), 20.0)
        XCTAssertEqual(large.fontSize(13.0), 17.0)
        XCTAssertEqual(NewsPostRowMetrics.headerHeight(large), 30.0)
        XCTAssertEqual(NewsPostRowMetrics.avatarSize(large), 21.0)
        XCTAssertEqual(NewsPostRowMetrics.textTop(large), 39.0)
        XCTAssertEqual(NewsExpandedPostMetrics.headerHeight(large), 25.0)

        let small = NewsFeedTypography(baseSize: 14.0)
        XCTAssertEqual(small.fontSize(15.0), 12.0)
        XCTAssertEqual(NewsPostRowMetrics.headerHeight(small), 19.0)
        XCTAssertEqual(NewsPostRowMetrics.avatarSize(small), 13.0)
    }

    func testABaseOfNothingStaysUsable() {
        XCTAssertEqual(NewsFeedTypography(baseSize: 0.0).baseSize, 1.0)
    }
}

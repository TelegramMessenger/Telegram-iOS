import XCTest
import CoreGraphics
@testable import NewsFeedSupport

/// A post row's geometry (Feed2 FeedRow.swift:379-460).
final class NewsPostRowLayoutTests: XCTestCase {
    func testTextColumnLeavesRoomForTheThumbnail() {
        XCTAssertEqual(newsPostTextWidth(width: 402.0, hasThumbnail: true), 272.0)
        XCTAssertEqual(newsPostTextWidth(width: 402.0, hasThumbnail: false), 370.0)
    }

    func testTitleGetsWhatTheHeaderLineLeaves() {
        // 272 − avatar 16 − 4 − (badge 16 + 4) − 4 − time 20
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, credibilityWidth: 16.0, timeWidth: 20.0, typography: .standard), 208.0)
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, credibilityWidth: 0.0, timeWidth: 20.0, typography: .standard), 228.0)
    }

    func testRowWithThumbnailMatchesTheMockup() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: CGSize(width: 16.0, height: 16.0), timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 272.0, height: 60.0), hasThumbnail: true, screenScale: 3.0, typography: .standard)
        // Everything in the header line is centred on y 19 (8 + 22 / 2).
        XCTAssertEqual(layout.avatar, CGRect(x: 16.0, y: 11.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.title, CGRect(x: 36.0, y: 10.0, width: 120.0, height: 18.0))
        XCTAssertEqual(layout.credibility, CGRect(x: 160.0, y: 11.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.time, CGRect(x: 180.0, y: 11.0, width: 20.0, height: 16.0))
        XCTAssertEqual(layout.text.origin, CGPoint(x: 16.0, y: 31.0))
        XCTAssertEqual(layout.thumbnail, CGRect(x: 304.0, y: 8.0, width: 82.0, height: 82.0))
        XCTAssertEqual(layout.height, 98.0)
        XCTAssertEqual(layout.separator, CGRect(x: 16.0, y: 98.0 - 1.0 / 3.0, width: 370.0, height: 1.0 / 3.0))
    }

    // A translated post's "RU → EN" follows the name and its verified badge; the time moves along, and the name gives
    // way to it.
    func testTheTranslationBadgeFollowsTheName() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: CGSize(width: 16.0, height: 16.0), translationBadgeSize: CGSize(width: 50.0, height: 16.0), timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 272.0, height: 60.0), hasThumbnail: true, screenScale: 3.0, typography: .standard)
        XCTAssertEqual(layout.translationBadge, CGRect(x: 180.0, y: 11.0, width: 50.0, height: 16.0))
        XCTAssertEqual(layout.time, CGRect(x: 234.0, y: 11.0, width: 20.0, height: 16.0))
        XCTAssertNil(newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: nil, timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 272.0, height: 60.0), hasThumbnail: true, screenScale: 3.0, typography: .standard).translationBadge)
        // 272 − avatar 16 − 4 − (badge 16 + 4) − (translation 50 + 4) − 4 − time 20
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, credibilityWidth: 16.0, translationBadgeWidth: 50.0, timeWidth: 20.0, typography: .standard), 154.0)
    }

    // A channel's third-party verification icon goes left of its name, after the avatar, as the chat header and the
    // chat list draw it: the check's 16 pt, 3 pt before the name. The verified check and the time follow the name.
    func testTheVerificationIconGoesLeftOfTheName() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), verificationIconSize: CGSize(width: 16.0, height: 16.0), credibilitySize: CGSize(width: 16.0, height: 16.0), timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 272.0, height: 60.0), hasThumbnail: true, screenScale: 3.0, typography: .standard)
        XCTAssertEqual(layout.avatar, CGRect(x: 16.0, y: 11.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.verificationIcon, CGRect(x: 36.0, y: 11.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.title, CGRect(x: 55.0, y: 10.0, width: 120.0, height: 18.0))
        XCTAssertEqual(layout.credibility, CGRect(x: 179.0, y: 11.0, width: 16.0, height: 16.0))
        XCTAssertEqual(layout.time, CGRect(x: 199.0, y: 11.0, width: 20.0, height: 16.0))
        XCTAssertNil(newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: nil, timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 272.0, height: 60.0), hasThumbnail: true, screenScale: 3.0, typography: .standard).verificationIcon)
    }

    // The name truncates before the icon: the icon and its gap come out of the name's width.
    func testTheNameGivesWayToTheVerificationIcon() {
        // 272 − avatar 16 − 4 − (icon 16 + 3) − (badge 16 + 4) − 4 − time 20
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, verificationIconWidth: 16.0, credibilityWidth: 16.0, timeWidth: 20.0, typography: .standard), 189.0)
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, verificationIconWidth: 0.0, credibilityWidth: 16.0, timeWidth: 20.0, typography: .standard), 208.0)
    }

    // The expanded channel line starts at the content column: the icon there, the name after it.
    func testTheNameLineStartsWithTheVerificationIcon() {
        let withIcon = newsNameLineStart(x: 54.0, verificationIconWidth: 16.0)
        XCTAssertEqual(withIcon.iconX, 54.0)
        XCTAssertEqual(withIcon.titleX, 73.0)
        let withoutIcon = newsNameLineStart(x: 54.0, verificationIconWidth: nil)
        XCTAssertNil(withoutIcon.iconX)
        XCTAssertEqual(withoutIcon.titleX, 54.0)
        XCTAssertEqual(NewsPostRowMetrics.verificationIconSize, 16.0)
        XCTAssertEqual(NewsPostRowMetrics.verificationIconSpacing, 3.0)
    }

    func testTextOnlyRowIsAsTallAsItsText() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: nil, timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 300.0, height: 18.0), hasThumbnail: false, screenScale: 3.0, typography: .standard)
        XCTAssertNil(layout.thumbnail)
        XCTAssertNil(layout.credibility)
        XCTAssertEqual(layout.time.minX, 160.0)
        XCTAssertEqual(layout.height, 31.0 + 18.0 + 7.0)
    }

    // The design of 2026-11-27: three 20 pt lines make a text-only row as tall as one with a thumbnail.
    func testThreeLinesOfTextMakeA98PointRow() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 18.0), credibilitySize: nil, timeSize: CGSize(width: 20.0, height: 16.0), textSize: CGSize(width: 370.0, height: 60.0), hasThumbnail: false, screenScale: 3.0, typography: .standard)
        XCTAssertEqual(layout.height, 98.0)
    }

    // The largest text sizes: the header line and its avatar grow with the name, and the text starts under the taller
    // line; the thumbnail keeps its size.
    func testTheHeaderLineGrowsWithTheTextSize() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 160.0, height: 24.0), credibilitySize: nil, timeSize: CGSize(width: 30.0, height: 21.0), textSize: CGSize(width: 272.0, height: 96.0), hasThumbnail: true, screenScale: 3.0, typography: NewsFeedTypography(baseSize: 23.0))
        // Centred on y 23 (8 + 30 / 2).
        XCTAssertEqual(layout.avatar, CGRect(x: 16.0, y: 12.0 + 1.0 / 3.0, width: 21.0, height: 21.0))
        XCTAssertEqual(layout.title, CGRect(x: 41.0, y: 11.0, width: 160.0, height: 24.0))
        XCTAssertEqual(layout.text.origin, CGPoint(x: 16.0, y: 39.0))
        XCTAssertEqual(layout.thumbnail, CGRect(x: 304.0, y: 8.0, width: 82.0, height: 82.0))
        XCTAssertEqual(layout.height, 39.0 + 96.0 + 7.0)
        XCTAssertEqual(newsPostTitleMaxWidth(textWidth: 272.0, credibilityWidth: 0.0, timeWidth: 30.0, typography: NewsFeedTypography(baseSize: 23.0)), 272.0 - 21.0 - 4.0 - 4.0 - 30.0)
    }

    // Large Text Size: a row with a thumbnail grows past 98 when its text needs it.
    func testTallTextGrowsARowWithAThumbnail() {
        let layout = newsPostRowLayout(width: 402.0, titleSize: CGSize(width: 120.0, height: 24.0), credibilitySize: nil, timeSize: CGSize(width: 20.0, height: 20.0), textSize: CGSize(width: 272.0, height: 90.0), hasThumbnail: true, screenScale: 3.0, typography: .standard)
        XCTAssertEqual(layout.height, 31.0 + 90.0 + 7.0)
    }
}

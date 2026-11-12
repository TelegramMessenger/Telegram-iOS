import XCTest
import UIKit
import ChatMessageItemCommon

/// A bubble is at least as wide as its author header, and the header is the name's line: what leads the name, the name,
/// what follows it. A name truncated at its maximum must leave the header within the content's maximum width, which is
/// what keeps room for the share button beside an incoming bubble.
final class ChatMessageAuthorNameLineTests: XCTestCase {
    private let textInsets: CGFloat = 11.0 + 11.0

    /// The reported message: a long name with a boost badge ("2" and the icon, 26pt) after the 8pt gap. Before, the name
    /// took the content's maximum less only the insets, and the header came out 34pt wider than the bubble may be.
    func testLongNameBesideBoostBadgeStaysWithinContentWidth() {
        let line = ChatMessageAuthorNameLine(leadingWidth: 0.0, trailingWidth: 8.0 + 26.0, textInsets: self.textInsets, headerInsets: self.textInsets)
        let contentMaximumWidth: CGFloat = 286.0
        let name = line.nameMaximumWidth(contentMaximumWidth: contentMaximumWidth)
        XCTAssertEqual(name, 286.0 - 22.0 - 34.0)
        XCTAssertEqual(line.headerWidth(nameWidth: name), contentMaximumWidth)
    }

    /// Every combination of what can stand beside the name keeps a truncated name's header within the maximum, unless
    /// the rest of the line is wider than the maximum by itself: then the name gets no width and the header is the rest.
    func testTruncatedNameHeaderNeverExceedsContentWidth() {
        // Nothing; a verification icon; the side panel's title avatar with it; the avatar and the topic navigation.
        let leadingWidths: [CGFloat] = [0.0, 20.0, 51.0, 79.0]
        // The gap alone; with a credibility icon; with a single boost; with boosts and a close button; everything,
        // a rank badge included.
        let trailingWidths: [CGFloat] = [8.0, 32.0, 22.0, 52.0, 119.0]
        for leading in leadingWidths {
            for trailing in trailingWidths {
                for headerInsets: CGFloat in [0.0, self.textInsets] {
                    for contentMaximumWidth: CGFloat in [180.0, 247.0, 286.0, 310.0, 420.0] {
                        let line = ChatMessageAuthorNameLine(leadingWidth: leading, trailingWidth: trailing, textInsets: self.textInsets, headerInsets: headerInsets)
                        let name = line.nameMaximumWidth(contentMaximumWidth: contentMaximumWidth)
                        XCTAssertLessThanOrEqual(line.headerWidth(nameWidth: name), max(contentMaximumWidth, line.headerWidth(nameWidth: 0.0)) + 0.001)
                    }
                }
            }
        }
    }

    /// A name shorter than its maximum keeps the header as wide as its line.
    func testShortNameHeaderIsTheLine() {
        let line = ChatMessageAuthorNameLine(leadingWidth: 20.0, trailingWidth: 8.0 + 24.0, textInsets: self.textInsets, headerInsets: self.textInsets)
        XCTAssertEqual(line.headerWidth(nameWidth: 60.0), 20.0 + 60.0 + 32.0 + 22.0)
    }

    /// In a mosaic the header adds no insets, but the name is still laid out within the text insets.
    func testMosaicNameKeepsTextInsets() {
        let line = ChatMessageAuthorNameLine(leadingWidth: 0.0, trailingWidth: 8.0, textInsets: self.textInsets, headerInsets: 0.0)
        XCTAssertEqual(line.nameMaximumWidth(contentMaximumWidth: 200.0), 200.0 - 22.0 - 8.0)
        XCTAssertEqual(line.headerWidth(nameWidth: 170.0), 178.0)
    }

    /// A line wider than the content gives the name no width, never a negative one.
    func testNeverNegative() {
        let line = ChatMessageAuthorNameLine(leadingWidth: 80.0, trailingWidth: 120.0, textInsets: self.textInsets, headerInsets: self.textInsets)
        XCTAssertEqual(line.nameMaximumWidth(contentMaximumWidth: 150.0), 0.0)
    }
}

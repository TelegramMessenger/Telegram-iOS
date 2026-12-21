import XCTest
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import GlassBackgroundComponent
import ListSectionHeaderNode

// The shared media month header (#318) is the chat's date pill: the title centred on a glass island with the chat date
// header's metrics, the list visible around it.
final class ListSectionHeaderPillNodeTests: XCTestCase {
    private let size = CGSize(width: 402.0, height: 28.0)

    private func makePill(title: String, theme: PresentationTheme = defaultDarkPresentationTheme) -> ListSectionHeaderPillNode {
        let node = ListSectionHeaderPillNode(theme: theme, baseFontSize: 17.0)
        node.title = title
        return node
    }

    private func glass(in node: ListSectionHeaderPillNode) -> GlassBackgroundView? {
        return node.view.subviews.compactMap({ $0 as? GlassBackgroundView }).first
    }

    private func label(in node: ListSectionHeaderPillNode) -> ImmediateTextNode? {
        return node.subnodes?.compactMap({ $0 as? ImmediateTextNode }).first
    }

    func testPillUsesTheChatDatePillMetrics() {
        let labelSize = CGSize(width: 100.0, height: 16.0)
        let pill = ListSectionHeaderPillNode.pillFrame(labelSize: labelSize, size: self.size, leftInset: 0.0, rightInset: 0.0)
        // The chat's date: a 22 pt background 6 pt wider than the label on each side, its glass 6 x 3 pt outside it.
        XCTAssertEqual(pill.width, 100.0 + 6.0 * 2.0 + 6.0 * 2.0, accuracy: 0.001)
        XCTAssertEqual(pill.height, 22.0 + 3.0 * 2.0, accuracy: 0.001)
        XCTAssertEqual(pill.midY, self.size.height / 2.0, accuracy: 0.001)
        XCTAssertEqual(ListSectionHeaderPillNode.titleFont(baseFontSize: 17.0).pointSize, 13.0, accuracy: 0.001)
    }

    func testPillIsCentredBetweenTheInsets() {
        let labelSize = CGSize(width: 100.0, height: 16.0)
        for (leftInset, rightInset) in [(CGFloat(0.0), CGFloat(0.0)), (20.0, 84.0), (84.0, 0.0)] {
            let pill = ListSectionHeaderPillNode.pillFrame(labelSize: labelSize, size: self.size, leftInset: leftInset, rightInset: rightInset)
            XCTAssertEqual(pill.minX - leftInset, self.size.width - rightInset - pill.maxX, accuracy: 1.0, "insets \(leftInset)/\(rightInset)")
        }
    }

    func testCompactGlassPillWithTheTitleOnIt() {
        let node = self.makePill(title: "November 2026")
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)

        guard let glass = self.glass(in: node), let label = self.label(in: node) else {
            return XCTFail("missing glass or title")
        }
        XCTAssertEqual(label.attributedText?.string, "November 2026")
        // Compact: the list stays visible on both sides.
        XCTAssertGreaterThan(glass.frame.minX, 16.0)
        XCTAssertLessThan(glass.frame.maxX, self.size.width - 16.0)
        XCTAssertEqual(glass.frame.midX, self.size.width / 2.0, accuracy: 1.0)
        XCTAssertTrue(glass.frame.contains(label.frame), "the title sits on the pill")
        XCTAssertEqual(label.frame.midX, glass.frame.midX, accuracy: 1.0)
        // Nothing paints the rest of the band.
        XCTAssertNil(node.backgroundColor)
        XCTAssertTrue((node.layer.sublayers ?? []).allSatisfy({ $0.backgroundColor == nil || $0.backgroundColor!.alpha == 0.0 }))
    }

    func testLongTitleKeepsAMarginToTheEdges() {
        let node = self.makePill(title: String(repeating: "November 2026 ", count: 8))
        node.updateLayout(size: CGSize(width: 320.0, height: 28.0), leftInset: 0.0, rightInset: 0.0)

        guard let glass = self.glass(in: node) else {
            return XCTFail("missing glass")
        }
        XCTAssertGreaterThanOrEqual(glass.frame.minX, 8.0 - 0.001)
        XCTAssertLessThanOrEqual(glass.frame.maxX, 320.0 - 8.0 + 0.001)
    }

    func testTitleFollowsTheTextSize() {
        let node = self.makePill(title: "November 2026")
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        let before = self.glass(in: node)?.frame.width ?? 0.0
        node.updateBaseFontSize(21.0)

        let font = self.label(in: node)?.attributedText?.attribute(.font, at: 0, effectiveRange: nil) as? UIFont
        XCTAssertEqual(font?.pointSize ?? 0.0, ListSectionHeaderPillNode.titleFont(baseFontSize: 21.0).pointSize, accuracy: 0.001)
        XCTAssertGreaterThan(self.glass(in: node)?.frame.width ?? 0.0, before, "the pill grows with its title")
    }

    func testTitleColourFollowsTheTheme() {
        let node = self.makePill(title: "November 2026", theme: defaultPresentationTheme)
        node.updateLayout(size: self.size, leftInset: 0.0, rightInset: 0.0)
        node.updateTheme(theme: defaultDarkPresentationTheme)

        let color = self.label(in: node)?.attributedText?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? UIColor
        XCTAssertEqual(color, defaultDarkPresentationTheme.list.itemPrimaryTextColor)
    }
}

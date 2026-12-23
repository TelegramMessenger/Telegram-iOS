import XCTest
import UIKit
import AsyncDisplayKit
import Display
import TelegramPresentationData
import ListSectionHeaderNode

final class ListSectionHeaderNodeLayoutTests: XCTestCase {
    // "Messages in <chat>" in Russian with a long forum name, as reported (#281), and the messages scope switch.
    private let longTitle = "СООБЩЕНИЯ В TELEGRAM DEVBOT LOGS"
    private let scopeAction = "Из всех чатов  <"
    private let headerHeight: CGFloat = 28.0

    private func makeHeader(title: String, action: String?) -> ListSectionHeaderNode {
        let node = ListSectionHeaderNode(theme: defaultPresentationTheme)
        node.title = title
        node.action = action
        return node
    }

    private func textNode(in node: ListSectionHeaderNode, text: String) -> ImmediateTextNode? {
        return node.subnodes?.compactMap({ $0 as? ImmediateTextNode }).first(where: { $0.attributedText?.string == text })
    }

    private func naturalWidth(_ text: String) -> CGFloat {
        let measure = ImmediateTextNode()
        measure.attributedText = NSAttributedString(string: text, font: Font.regular(13.0), textColor: .black)
        return measure.updateLayout(CGSize(width: 10000.0, height: self.headerHeight)).width
    }

    func testLongTitleEndsBeforeTheAction() {
        for (width, leftInset, rightInset) in [(CGFloat(390.0), CGFloat(0.0), CGFloat(0.0)), (320.0, 0.0, 0.0), (390.0, 20.0, 84.0)] {
            let node = self.makeHeader(title: self.longTitle, action: self.scopeAction)
            node.updateLayout(size: CGSize(width: width, height: self.headerHeight), leftInset: leftInset, rightInset: rightInset)

            guard let title = self.textNode(in: node, text: self.longTitle), let action = self.textNode(in: node, text: self.scopeAction) else {
                XCTFail("missing title or action")
                return
            }
            XCTAssertGreaterThan(title.frame.width, 0.0, "width \(width)")
            XCTAssertLessThanOrEqual(title.frame.maxX + 8.0, action.frame.minX, "width \(width), insets \(leftInset)/\(rightInset)")
            // The truncated title still fills the room left of the action, within one glyph.
            XCTAssertGreaterThan(title.frame.maxX, action.frame.minX - 8.0 - 13.0, "width \(width), insets \(leftInset)/\(rightInset)")
            XCTAssertEqual(action.frame.maxX, width - rightInset - 16.0, accuracy: 0.001)
        }
    }

    func testShortTitleIsNotTruncatedByTheAction() {
        let shortTitle = "СООБЩЕНИЯ"
        let node = self.makeHeader(title: shortTitle, action: self.scopeAction)
        node.updateLayout(size: CGSize(width: 390.0, height: self.headerHeight), leftInset: 0.0, rightInset: 0.0)

        guard let title = self.textNode(in: node, text: shortTitle) else {
            XCTFail("missing title")
            return
        }
        XCTAssertEqual(title.frame.width, self.naturalWidth(shortTitle), accuracy: 0.001)
    }

    func testTitleWithoutActionKeepsItsWidth() {
        let width: CGFloat = 320.0
        let node = self.makeHeader(title: self.longTitle + self.longTitle, action: nil)
        node.updateLayout(size: CGSize(width: width, height: self.headerHeight), leftInset: 0.0, rightInset: 0.0)

        guard let title = self.textNode(in: node, text: self.longTitle + self.longTitle) else {
            XCTFail("missing title")
            return
        }
        XCTAssertLessThanOrEqual(title.frame.maxX, width - 2.0)
        XCTAssertGreaterThan(title.frame.maxX, width - 2.0 - 13.0)
    }
}

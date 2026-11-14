import XCTest
import UIKit
@testable import Display

/// An embedded item's colour (a template custom emoji's, `TextNodeWithEntities`): its range's foreground colour, unless
/// the range sets `TextNode.embeddedItemColorKey`, which a host drawing the text white and tinting its layer uses so
/// that the range's own decorations stay white (a strikethrough through the emoji is drawn in the run's colour).
final class TextNodeEmbeddedItemColorTests: XCTestCase {
    private let font = UIFont.systemFont(ofSize: 15.0)

    private func layout(_ string: NSAttributedString) -> TextNodeLayout {
        return TextNode.calculateLayout(
            attributedString: string,
            minimumNumberOfLines: 0,
            maximumNumberOfLines: 1,
            truncationType: .end,
            backgroundColor: nil,
            constrainedSize: CGSize(width: 1000.0, height: .greatestFiniteMagnitude),
            alignment: .natural,
            verticalAlignment: .top,
            lineSpacingFactor: 0.12,
            cutout: nil,
            insets: UIEdgeInsets(),
            lineColor: nil,
            textShadowColor: nil,
            textShadowBlur: nil,
            textStroke: nil,
            displaySpoilers: false,
            displayEmbeddedItemsUnderSpoilers: false,
            customTruncationToken: nil
        )
    }

    private func string(itemColor: UIColor?) -> NSAttributedString {
        let result = NSMutableAttributedString(string: "Peter &", attributes: [.font: self.font, .foregroundColor: UIColor.white])
        let range = NSRange(location: 6, length: 1)
        result.addAttribute(NSAttributedString.Key(rawValue: "Attribute__EmbeddedItem"), value: AnyHashable("emoji"), range: range)
        if let itemColor {
            result.addAttribute(TextNode.embeddedItemColorKey, value: itemColor, range: range)
        }
        return result
    }

    func testAnEmbeddedItemTakesItsRangesColour() {
        XCTAssertEqual(self.layout(self.string(itemColor: nil)).embeddedItems.first?.textColor, .white)
    }

    func testAnEmbeddedItemColourWinsOverTheRangesColour() {
        XCTAssertEqual(self.layout(self.string(itemColor: .red)).embeddedItems.first?.textColor, .red)
    }
}

import XCTest
import UIKit
import Display
import InteractiveTextComponent

/// An RTL segment narrower than the overall layout width (for example, short RTL lines before or after a wider
/// blockquote) must still position its segment layer against the full layout width so its glyphs are right-aligned
/// and its embedded items (custom emojis) are neither shifted onto the text nor clipped by `RenderNode.masksToBounds`.
final class InteractiveTextRTLSegmentTests: XCTestCase {
    private let font = UIFont.systemFont(ofSize: 17.0)
    private let insets = UIEdgeInsets(top: 2.0, left: 2.0, bottom: 5.0, right: 2.0)

    private func makeBlockQuote(isCollapsible: Bool) -> TextNodeBlockQuoteData {
        return TextNodeBlockQuoteData(
            kind: .quote,
            title: nil,
            color: .white,
            secondaryColor: nil,
            tertiaryColor: nil,
            backgroundColor: .clear,
            isCollapsible: isCollapsible
        )
    }

    private func makeRTLLineWithEdgeEmbeddedItems(
        text: String,
        leadingItemId: Int,
        trailingItemId: Int
    ) -> NSAttributedString {
        // Use "&" (Other Neutral bidi class) to match `InteractiveTextNodeWithEntities`, which replaces custom emoji
        // placeholders with "&" so CoreText keeps the line's bidi direction RTL.
        let result = NSMutableAttributedString()
        result.append(NSAttributedString(string: "\u{200F}", attributes: [.font: self.font, .foregroundColor: UIColor.black]))
        result.append(NSAttributedString(string: "&", attributes: [
            .font: self.font,
            .foregroundColor: UIColor.black,
            NSAttributedString.Key("Attribute__EmbeddedItem"): AnyHashable(leadingItemId)
        ]))
        result.append(NSAttributedString(string: " \(text) \u{200F}", attributes: [.font: self.font, .foregroundColor: UIColor.black]))
        result.append(NSAttributedString(string: "&", attributes: [
            .font: self.font,
            .foregroundColor: UIColor.black,
            NSAttributedString.Key("Attribute__EmbeddedItem"): AnyHashable(trailingItemId)
        ]))
        return result
    }

    private func applyLayout(
        _ string: NSAttributedString,
        constrainedWidth: CGFloat = 280.0,
        minWidth: CGFloat? = nil
    ) -> (InteractiveTextNode, InteractiveTextNodeLayout) {
        let node = InteractiveTextNode()
        let (layout, apply) = InteractiveTextNode.asyncLayout(node)(InteractiveTextNodeLayoutArguments(
            attributedString: string,
            maximumNumberOfLines: 0,
            truncationType: .end,
            constrainedSize: CGSize(width: constrainedWidth, height: 10000.0),
            insets: self.insets,
            minWidth: minWidth
        ))
        let _ = apply(InteractiveTextNode.ApplyArguments(
            animation: .None,
            spoilerTextColor: .black,
            spoilerEffectColor: .black,
            areContentAnimationsEnabled: false,
            spoilerExpandRect: nil
        ))
        node.frame = CGRect(origin: CGPoint(), size: layout.size)
        return (node, layout)
    }

    private func assertEmbeddedItemsFitInsideSegmentLayer(
        segment: InteractiveTextNodeSegment,
        layer: CALayer,
        insets: UIEdgeInsets,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertFalse(segment.embeddedItems.isEmpty, "expected embedded items in segment", file: file, line: line)
        let contentOffsetX = -layer.frame.minX + insets.left
        for item in segment.embeddedItems {
            let localMinX = item.rect.minX + contentOffsetX
            let localMaxX = item.rect.maxX + contentOffsetX
            XCTAssertGreaterThanOrEqual(localMinX, -1.0, "embedded item \(item.value) extends past segment layer left edge", file: file, line: line)
            XCTAssertLessThanOrEqual(localMaxX, layer.bounds.width + 1.0, "embedded item \(item.value) is clipped past segment layer right edge", file: file, line: line)
        }
    }

    func testNarrowRTLSegmentAfterCollapsedBlockquoteAlignsRightAndDoesNotClipEmbeddedItems() {
        let string = NSMutableAttributedString()
        string.append(NSAttributedString(
            string: "این یک پاراگراف فارسی طولانی است که عرض کامل حباب پیام را پر می‌کند و در چند خط نمایش داده می‌شود.\n",
            attributes: [.font: self.font, .foregroundColor: UIColor.black]
        ))

        let quoteText = "نقل‌قول طولانی فارسی که در حالت جمع‌شده بیش از سه خط دارد تا به صورت تاشو نمایش داده شود و پیام را به سه سگمنت جداگانه تقسیم کند و عرض کامل پیام را بگیرد."
        let quoteStart = string.length
        string.append(NSAttributedString(string: quoteText, attributes: [.font: self.font, .foregroundColor: UIColor.black]))
        string.addAttribute(
            NSAttributedString.Key("Attribute__Blockquote"),
            value: self.makeBlockQuote(isCollapsible: true),
            range: NSRange(location: quoteStart, length: string.length - quoteStart)
        )
        string.append(NSAttributedString(string: "\n", attributes: [.font: self.font, .foregroundColor: UIColor.black]))
        string.append(self.makeRTLLineWithEdgeEmbeddedItems(text: "متن کوتاه", leadingItemId: 1, trailingItemId: 2))

        let (node, layout) = self.applyLayout(string)
        let segmentLayers = node.layer.sublayers ?? []

        XCTAssertEqual(layout.segments.count, 3)
        XCTAssertEqual(segmentLayers.count, 3)

        let trailingSegment = layout.segments[2]
        let trailingLayer = segmentLayers[2]
        XCTAssertTrue(trailingSegment.hasRTL)
        XCTAssertGreaterThan(trailingLayer.frame.minX, 20.0, "narrow RTL segment after blockquote should be right-aligned, not pinned to x = 0")
        XCTAssertEqual(trailingLayer.frame.maxX, layout.size.width, accuracy: 1.0)
        self.assertEmbeddedItemsFitInsideSegmentLayer(segment: trailingSegment, layer: trailingLayer, insets: self.insets)
    }

    func testNarrowRTLSegmentBeforeBlockquoteAlignsRightAndDoesNotClipEmbeddedItems() {
        let string = NSMutableAttributedString()
        string.append(self.makeRTLLineWithEdgeEmbeddedItems(text: "سلام", leadingItemId: 1, trailingItemId: 2))
        string.append(NSAttributedString(string: "\n", attributes: [.font: self.font, .foregroundColor: UIColor.black]))

        let quoteStart = string.length
        string.append(NSAttributedString(
            string: "A wide blockquote that expands the overall layout width well beyond the short RTL header line above it.",
            attributes: [.font: self.font, .foregroundColor: UIColor.black]
        ))
        string.addAttribute(
            NSAttributedString.Key("Attribute__Blockquote"),
            value: self.makeBlockQuote(isCollapsible: false),
            range: NSRange(location: quoteStart, length: string.length - quoteStart)
        )

        let (node, layout) = self.applyLayout(string)
        let segmentLayers = node.layer.sublayers ?? []

        XCTAssertEqual(layout.segments.count, 2)
        XCTAssertEqual(segmentLayers.count, 2)

        let leadingSegment = layout.segments[0]
        let leadingLayer = segmentLayers[0]
        XCTAssertTrue(leadingSegment.hasRTL)
        XCTAssertGreaterThan(leadingLayer.frame.minX, 20.0)
        XCTAssertEqual(leadingLayer.frame.maxX, layout.size.width, accuracy: 1.0)
        self.assertEmbeddedItemsFitInsideSegmentLayer(segment: leadingSegment, layer: leadingLayer, insets: self.insets)
    }

    func testMixedLTRAndRTLSegmentAfterBlockquoteSpansBothEdges() {
        let string = NSMutableAttributedString()
        let quoteStart = string.length
        string.append(NSAttributedString(
            string: "A wide blockquote spanning the full constrained width of the text layout for testing mixed trailing lines.",
            attributes: [.font: self.font, .foregroundColor: UIColor.black]
        ))
        string.addAttribute(
            NSAttributedString.Key("Attribute__Blockquote"),
            value: self.makeBlockQuote(isCollapsible: false),
            range: NSRange(location: quoteStart, length: string.length - quoteStart)
        )
        string.append(NSAttributedString(string: "\nHello\n", attributes: [.font: self.font, .foregroundColor: UIColor.black]))
        string.append(self.makeRTLLineWithEdgeEmbeddedItems(text: "سلام", leadingItemId: 1, trailingItemId: 2))

        let (node, layout) = self.applyLayout(string)
        let segmentLayers = node.layer.sublayers ?? []

        XCTAssertEqual(layout.segments.count, 2)
        XCTAssertEqual(segmentLayers.count, 2)

        let trailingSegment = layout.segments[1]
        let trailingLayer = segmentLayers[1]
        XCTAssertEqual(trailingLayer.frame.minX, 0.0, accuracy: 1.0)
        XCTAssertEqual(trailingLayer.frame.maxX, layout.size.width, accuracy: 1.0)
        self.assertEmbeddedItemsFitInsideSegmentLayer(segment: trailingSegment, layer: trailingLayer, insets: self.insets)
    }

    func testRTLSegmentRespectsMinWidthForLayerAndEmbeddedItems() {
        let string = self.makeRTLLineWithEdgeEmbeddedItems(text: "سلام", leadingItemId: 1, trailingItemId: 2)
        let (node, layout) = self.applyLayout(string, constrainedWidth: 280.0, minWidth: 240.0)
        let segmentLayers = node.layer.sublayers ?? []

        XCTAssertEqual(layout.segments.count, 1)
        XCTAssertEqual(segmentLayers.count, 1)
        XCTAssertEqual(layout.size.width, 240.0, accuracy: 1.0)

        let segment = layout.segments[0]
        let layer = segmentLayers[0]
        XCTAssertTrue(segment.hasRTL)
        XCTAssertGreaterThan(layer.frame.minX, 20.0)
        XCTAssertEqual(layer.frame.maxX, layout.size.width, accuracy: 1.0)
        self.assertEmbeddedItemsFitInsideSegmentLayer(segment: segment, layer: layer, insets: self.insets)
    }
}

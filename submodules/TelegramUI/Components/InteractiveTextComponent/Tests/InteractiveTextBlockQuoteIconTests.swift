import XCTest
import UIKit
import CoreText
import Display
import InteractiveTextComponent

/// A quote or code block draws its icon (the quote mark, "</>") in its top-right corner, in the band of its first line
/// (its title, when a code block has a language). That line must end before the icon: a short one-line code block had
/// "</>" drawn over its last characters (issue #384).
final class InteractiveTextBlockQuoteIconTests: XCTestCase {
    private let font = UIFont.monospacedSystemFont(ofSize: 15.0, weight: .regular)
    private let titleFont = UIFont.boldSystemFont(ofSize: 13.0)
    /// The line in the icon's band ends 3pt before it, as a quote's first line has always ended before the quote mark.
    private let minimumIconGap: CGFloat = 2.0

    private func makeString(_ text: String, kind: TextNodeBlockQuoteData.Kind, title: String? = nil) -> NSAttributedString {
        let result = NSMutableAttributedString(string: text, attributes: [.font: self.font])
        let titleString = title.flatMap { NSAttributedString(string: $0, attributes: [.font: self.titleFont]) }
        let blockQuote = TextNodeBlockQuoteData(kind: kind, title: titleString, color: .white, secondaryColor: nil, tertiaryColor: nil, backgroundColor: .clear, isCollapsible: false)
        result.addAttribute(NSAttributedString.Key("Attribute__Blockquote"), value: blockQuote, range: NSRange(location: 0, length: result.length))
        return result
    }

    private func layout(_ string: NSAttributedString, width: CGFloat = 300.0, maximumNumberOfLines: Int = 0) -> InteractiveTextNodeLayout {
        return InteractiveTextNode.asyncLayout(nil)(InteractiveTextNodeLayoutArguments(
            attributedString: string,
            maximumNumberOfLines: maximumNumberOfLines,
            truncationType: .end,
            constrainedSize: CGSize(width: width, height: 10000.0)
        )).0
    }

    private func typographicWidth(_ string: NSAttributedString) -> CGFloat {
        return CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string), nil, nil, nil))
    }

    private func characterRect(_ layout: InteractiveTextNodeLayout, at index: Int) -> CGRect? {
        return layout.rangeRects(in: NSRange(location: index, length: 1))?.rects.first
    }

    /// The text's first line: where it starts, where its visible text ends (a wrapped line's trailing space, which
    /// CoreText lets hang past the line's width, draws nothing) and its vertical extent.
    private func firstLineTextRect(_ layout: InteractiveTextNodeLayout, string: NSAttributedString, file: StaticString = #filePath, line: UInt = #line) -> CGRect? {
        guard let firstRect = self.characterRect(layout, at: 0) else {
            XCTFail("no rect for the first character", file: file, line: line)
            return nil
        }
        var firstLineLength = 0
        while firstLineLength < string.length, let rect = self.characterRect(layout, at: firstLineLength), rect.minY == firstRect.minY {
            firstLineLength += 1
        }
        let rawString = string.string as NSString
        while firstLineLength > 0, let scalar = Unicode.Scalar(rawString.character(at: firstLineLength - 1)), CharacterSet.whitespacesAndNewlines.contains(scalar) {
            firstLineLength -= 1
        }
        let width = self.typographicWidth(string.attributedSubstring(from: NSRange(location: 0, length: firstLineLength)))
        return CGRect(x: firstRect.minX, y: firstRect.minY, width: width, height: firstRect.height)
    }

    private func assertFirstLineClearsIcon(_ string: NSAttributedString, width: CGFloat = 300.0, file: StaticString = #filePath, line: UInt = #line) {
        let layout = self.layout(string, width: width)
        guard let segment = layout.segments.first(where: { $0.hasBlockQuote }), let iconFrame = segment.blockQuoteIconFrame, let blockFrame = segment.blockQuoteFrame else {
            XCTFail("no block", file: file, line: line)
            return
        }
        guard let textRect = self.firstLineTextRect(layout, string: string, file: file, line: line) else {
            return
        }
        XCTAssertGreaterThanOrEqual(iconFrame.minX, textRect.maxX + self.minimumIconGap, "the icon \(iconFrame) starts too close to the first line's text, which ends at \(textRect.maxX)", file: file, line: line)
        XCTAssertLessThanOrEqual(blockFrame.maxX, width, "the block \(blockFrame) is wider than the text's \(width)", file: file, line: line)
    }

    func testSingleLineCodeBlockLeavesRoomForTheIcon() {
        self.assertFirstLineClearsIcon(self.makeString("Is there no other way?", kind: .code(language: nil)))
    }

    func testOneCharacterCodeBlockLeavesRoomForTheIcon() {
        self.assertFirstLineClearsIcon(self.makeString("x", kind: .code(language: nil)))
    }

    /// The first line is the block's widest, so it alone sets where the icon goes.
    func testMultiLineCodeBlockLeavesRoomForTheIconOnItsFirstLine() {
        self.assertFirstLineClearsIcon(self.makeString("let anotherValue = x + 1\nlet x = 1", kind: .code(language: nil)))
    }

    func testWrappedCodeBlockLeavesRoomForTheIconOnItsFirstLine() {
        let text = Array(repeating: "word", count: 40).joined(separator: " ")
        for width in stride(from: CGFloat(200.0), through: 260.0, by: 3.0) {
            self.assertFirstLineClearsIcon(self.makeString(text, kind: .code(language: nil)), width: width)
        }
    }

    /// A block's lines are laid out left to right whatever their script, so this pins only that RTL text measures the
    /// same way.
    func testRightToLeftCodeBlockLeavesRoomForTheIcon() {
        self.assertFirstLineClearsIcon(self.makeString("אין דרך אחרת?", kind: .code(language: nil)))
    }

    /// The title takes the icon's band: the code lines under it keep their width.
    func testCodeBlockTitleLeavesRoomForTheIcon() {
        let title = "Javascript"
        let string = self.makeString("x", kind: .code(language: "javascript"), title: title)
        let layout = self.layout(string)
        // A block's title starts where its code does, as in a block without one. (The titled block's own code line can't
        // be measured: `rangeRects` misses it, as `visibleLineCount` does not count the title among the segment's lines.)
        let untitledLayout = self.layout(self.makeString("x", kind: .code(language: nil)))
        guard let segment = layout.segments.first(where: { $0.hasBlockQuote }), let iconFrame = segment.blockQuoteIconFrame, let blockFrame = segment.blockQuoteFrame, let textRect = self.characterRect(untitledLayout, at: 0) else {
            XCTFail("no block")
            return
        }
        let titleMaxX = textRect.minX + self.typographicWidth(NSAttributedString(string: title, attributes: [.font: self.titleFont]))
        XCTAssertGreaterThanOrEqual(iconFrame.minX, titleMaxX + self.minimumIconGap, "the icon \(iconFrame) starts too close to the title, which ends at \(titleMaxX)")
        XCTAssertLessThanOrEqual(blockFrame.maxX, 300.0, "the block \(blockFrame) is wider than the text's")
    }

    /// A preview cut after the block's first line ends it with "…": the line, token included, still ends before the icon.
    func testTruncatedFirstLineLeavesRoomForTheIcon() {
        let code = "Is there no other way?"
        let string = NSMutableAttributedString(attributedString: self.makeString(code, kind: .code(language: nil)))
        string.append(NSAttributedString(string: "\nAnd the text after it", attributes: [.font: self.font]))
        let layout = self.layout(string, maximumNumberOfLines: 1)
        guard let segment = layout.segments.first(where: { $0.hasBlockQuote }), let iconFrame = segment.blockQuoteIconFrame, let textRect = self.characterRect(layout, at: 0) else {
            XCTFail("no block")
            return
        }
        let tokenWidth = self.typographicWidth(NSAttributedString(string: "\u{2026}", attributes: [.font: self.font]))
        let textMaxX = textRect.minX + self.typographicWidth(NSAttributedString(string: code, attributes: [.font: self.font])) + tokenWidth
        XCTAssertGreaterThanOrEqual(iconFrame.minX, textMaxX + self.minimumIconGap, "the icon \(iconFrame) starts too close to the truncated line, which ends at \(textMaxX)")
    }

    func testQuoteLeavesRoomForTheQuoteMark() {
        self.assertFirstLineClearsIcon(self.makeString("Is there no other way?", kind: .quote))
    }
}

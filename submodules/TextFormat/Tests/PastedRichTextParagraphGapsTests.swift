import XCTest
import UIKit
import TextFormat

/// `attributedStringWithParagraphSpacingAsBlankLines`: pasted rich text whose paragraph gaps exist only as
/// paragraph spacing (WebKit's `<p>` margins, a ChatGPT reply copied in Safari) gains a blank line per gap.
final class PastedRichTextParagraphGapsTests: XCTestCase {
    /// One paragraph and the attributes of its text and its terminating newline, as an RTF/HTML import gives them.
    private func paragraph(_ text: String, spacingAfter: CGFloat = 0.0, spacingBefore: CGFloat = 0.0) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = spacingAfter
        style.paragraphSpacingBefore = spacingBefore
        return (text, [.paragraphStyle: style])
    }

    private func joined(_ parts: [(text: String, attributes: [NSAttributedString.Key: Any])]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, part) in parts.enumerated() {
            result.append(NSAttributedString(string: index == parts.count - 1 ? part.text : part.text + "\n", attributes: part.attributes))
        }
        return result
    }

    func test_spacingAfter_becomesBlankLine() {
        let string = joined([paragraph("Heading", spacingAfter: 14.0), paragraph("Body", spacingAfter: 15.0), paragraph("Last", spacingAfter: 15.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "Heading\n\nBody\n\nLast")
    }

    func test_spacingBefore_becomesBlankLine() {
        let string = joined([paragraph("a"), paragraph("b", spacingBefore: 12.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "a\n\nb")
    }

    func test_smallSpacing_isKept() {
        let string = joined([paragraph("a", spacingAfter: 6.0), paragraph("b")])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "a\nb")
    }

    func test_existingBlankLine_isNotDoubled() {
        let string = joined([paragraph("a", spacingAfter: 15.0), paragraph("", spacingAfter: 15.0), paragraph("b", spacingAfter: 15.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "a\n\nb")
    }

    /// A spacer paragraph (`<p>&nbsp;</p>`, `<p><br></p>`) already is the blank line: none is added beside it.
    func test_whitespaceOnlySpacer_isABlankLine() {
        let nbsp = joined([paragraph("a", spacingAfter: 15.0), paragraph("\u{00A0}", spacingAfter: 15.0), paragraph("b", spacingAfter: 15.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(nbsp).string, "a\n\u{00A0}\nb")
        let lineBreak = joined([paragraph("a", spacingAfter: 15.0), paragraph("\u{2028}", spacingAfter: 15.0), paragraph("b", spacingAfter: 15.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(lineBreak).string, "a\n\u{2028}\nb")
    }

    func test_lineSeparator_isNotAParagraphBreak() {
        let string = joined([paragraph("Position: Butler\u{2028}Employment: Full-time", spacingAfter: 15.0), paragraph("Next", spacingAfter: 15.0)])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "Position: Butler\u{2028}Employment: Full-time\n\nNext")
    }

    /// Plain text gains no blank line; its own blank lines are kept one at a time, none at either end.
    func test_plainText_gainsNoBlankLine_blankLinesCollapse() {
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(NSAttributedString(string: "a\nb\n\nc\n")).string, "a\nb\n\nc")
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(NSAttributedString(string: "\n\na\n\n\n\nb\n\n")).string, "a\n\nb")
    }

    /// Dmitry's reply (#70, MR !136 review): no blank line under a bold "Key:" label, whatever its spacing; the gap
    /// between the label's content and the next label stays. A long sentence ending with ":" is not a label.
    func test_boldLabel_noBlankLineUnderIt() {
        let bold = UIFont.boldSystemFont(ofSize: 16.0)
        let regular = UIFont.systemFont(ofSize: 16.0)
        func line(_ text: String, font: UIFont, spacingAfter: CGFloat) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = spacingAfter
            return (text, [.paragraphStyle: style, .font: font])
        }
        let string = joined([
            line("Комплектация:", font: bold, spacingAfter: 16.0),
            line("Форма для льда", font: regular, spacingAfter: 16.0),
            line("Инструкция:", font: bold, spacingAfter: 16.0),
            line("Налейте воду в форму.", font: regular, spacingAfter: 16.0),
            line("They should have a good understanding of:", font: regular, spacingAfter: 16.0),
            line("Formal table setting.", font: regular, spacingAfter: 16.0)
        ])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "Комплектация:\nФорма для льда\n\nИнструкция:\nНалейте воду в форму.\n\nThey should have a good understanding of:\n\nFormal table setting.")
    }

    /// A plain line that ends with ":" is not a label however short ("What you need to bring with you:", 32 characters):
    /// its gap is a blank line as any paragraph's. The same line in bold is one.
    func test_shortPlainLineEndingWithAColon_keepsTheBlankLineUnderIt() {
        let regular = UIFont.systemFont(ofSize: 16.0)
        let bold = UIFont.boldSystemFont(ofSize: 16.0)
        func line(_ text: String, font: UIFont) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 16.0
            return (text, [.paragraphStyle: style, .font: font])
        }
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(joined([line("What you need to bring with you:", font: regular), line("Passport.", font: regular)])).string, "What you need to bring with you:\n\nPassport.")
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(joined([line("What you need to bring with you:", font: bold), line("Passport.", font: regular)])).string, "What you need to bring with you:\nPassport.")
    }

    func test_insertedBlankLine_carriesNoInlineFormatting() {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 15.0
        let string = NSMutableAttributedString(string: "bold\nnext", attributes: [.paragraphStyle: style])
        string.addAttribute(ChatTextInputAttributes.bold, value: true as NSNumber, range: NSRange(location: 0, length: 5))
        let result = attributedStringWithParagraphSpacingAsBlankLines(string)
        XCTAssertEqual(result.string, "bold\n\nnext")
        XCTAssertNil(result.attribute(ChatTextInputAttributes.bold, at: 5, effectiveRange: nil))
    }

    /// The route `chatInputStateStringFromRTF` takes: iOS's own RTF import of what Safari copies from a
    /// ChatGPT-shaped page with no list (`\saN` on every paragraph, `<br>` as U+2028).
    func test_webKitRTF_throughNSAttributedStringImport() throws {
        let rtf = """
        {\\rtf1\\ansi\\ansicpg1252\\cocoartf2907
        {\\fonttbl\\f0\\fnil\\fcharset0 .SFUI-Bold;\\f1\\fnil\\fcharset0 .SFUI-Regular;}
        \\pard\\pardeftab720\\sa280\\partightenfactor0

        \\f0\\b\\fs42 \\cf0 Position Summary\\
        \\pard\\pardeftab720\\sa300\\partightenfactor0

        \\fs46 \\cf0 Position:
        \\f1\\b0  Private Household Butler
        \\fs30 \\uc0\\u8232 
        \\f0\\b\\fs46 Employment:
        \\f1\\b0  Full-time\\
        We are looking for a candidate.\\
        }
        """
        let imported = try NSAttributedString(data: Data(rtf.utf8), options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(imported).string, "Position Summary\nPosition: Private Household Butler\u{2028}Employment: Full-time\n\nWe are looking for a candidate.")
    }

    /// A page whose body is large (a Safari copy, 23pt): a bold sentence at the body size keeps the gap after it; a
    /// bold heading at another size does not.
    func test_boldSentenceAtTheBodySize_isNotAHeading() {
        func line(_ text: String, font: UIFont) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 15.0
            return (text, [.paragraphStyle: style, .font: font])
        }
        let string = joined([
            line("Safety", font: UIFont.boldSystemFont(ofSize: 21.0)),
            line("First paragraph of the page body.", font: UIFont.systemFont(ofSize: 23.0)),
            line("Never mix bleach with ammonia, it is dangerous.", font: UIFont.boldSystemFont(ofSize: 23.0)),
            line("Second paragraph of the page body.", font: UIFont.systemFont(ofSize: 23.0))
        ])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "Safety\nFirst paragraph of the page body.\n\nNever mix bleach with ammonia, it is dangerous.\n\nSecond paragraph of the page body.")
    }

    /// All bold (no regular text to read the body size from): the body size is read from all the text, so the bold
    /// paragraphs at it are not headings and keep their gaps.
    func test_allBoldPaste_keepsItsGaps() {
        func line(_ text: String) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 15.0
            return (text, [.paragraphStyle: style, .font: UIFont.boldSystemFont(ofSize: 23.0)])
        }
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(joined([line("Bold one."), line("Bold two."), line("Bold three.")])).string, "Bold one.\n\nBold two.\n\nBold three.")
    }

    /// A bold heading with more text than the one regular paragraph under it is still a heading.
    func test_boldHeadingLongerThanItsBody_isAHeading() {
        func line(_ text: String, font: UIFont) -> (text: String, attributes: [NSAttributedString.Key: Any]) {
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 15.0
            return (text, [.paragraphStyle: style, .font: font])
        }
        let string = joined([line("Recommended Option", font: UIFont.boldSystemFont(ofSize: 21.0)), line("Option B.", font: UIFont.systemFont(ofSize: 23.0))])
        XCTAssertEqual(attributedStringWithParagraphSpacingAsBlankLines(string).string, "Recommended Option\nOption B.")
    }
}

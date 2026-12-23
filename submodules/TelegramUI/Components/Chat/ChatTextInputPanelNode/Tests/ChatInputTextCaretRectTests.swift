import XCTest
import UIKit
import TextFormat
import ChatInputTextNode

/// The legacy composer's caret is one line of the typing font tall everywhere, next to a collapsed quote too.
///
/// A collapsed quote is ONE attachment character whose bounds are the whole preview (up to three lines plus
/// padding), sitting on the baseline. Its line fragment is that tall, and UIKit's caret beside it took the
/// fragment's height, so the caret before or after a collapsed quote was as tall as the quote (issue #199
/// review, MR !202).
final class ChatInputTextCaretRectTests: XCTestCase {
    private final class TallCollapsedQuoteAttachment: NSTextAttachment, ChatInputTextCollapsedQuoteAttachment {
        let text = NSAttributedString(string: "one\ntwo\nthree")
        static let height: CGFloat = 80.0

        override func attachmentBounds(for textContainer: NSTextContainer?, proposedLineFragment lineFrag: CGRect, glyphPosition position: CGPoint, characterIndex charIndex: Int) -> CGRect {
            return CGRect(origin: CGPoint(), size: CGSize(width: lineFrag.width, height: TallCollapsedQuoteAttachment.height))
        }

        override func image(forBounds imageBounds: CGRect, textContainer: NSTextContainer?, characterIndex charIndex: Int) -> UIImage? {
            return nil
        }
    }

    private var font = UIFont.systemFont(ofSize: 17.0)
    private var topInset: CGFloat = 0.0

    private func makeTextView(_ text: NSAttributedString) -> ChatInputTextView {
        let textView = ChatInputTextView(disableTiling: true)
        textView.frame = CGRect(x: 0.0, y: 0.0, width: 300.0, height: 400.0)
        textView.defaultTextContainerInset = UIEdgeInsets(top: self.topInset, left: 0.0, bottom: 0.0, right: 0.0)
        textView.attributedText = text
        textView.updateTextContainerInset()
        textView.layoutIfNeeded()
        XCTAssertEqual(textView.textContainerInset.top, self.topInset)
        return textView
    }

    private func plain(_ string: String) -> NSAttributedString {
        return NSAttributedString(string: string, attributes: [.font: self.font])
    }

    /// `"Intro\n" + [collapsed quote] + "\nOutro"`.
    private func textWithCollapsedQuote() -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self.plain("Intro\n"))
        let quote = NSMutableAttributedString(attachment: TallCollapsedQuoteAttachment())
        quote.addAttribute(.font, value: self.font, range: NSRange(location: 0, length: quote.length))
        result.append(quote)
        result.append(self.plain("\nOutro"))
        return result
    }

    private func caretRect(_ textView: ChatInputTextView, at offset: Int) -> CGRect {
        let position = textView.position(from: textView.beginningOfDocument, offset: offset)!
        return textView.caretRect(for: position)
    }

    /// The height of the caret in a line of plain text of the same font.
    private func plainLineCaretHeight() -> CGFloat {
        let textView = self.makeTextView(self.plain("Intro"))
        return self.caretRect(textView, at: 2).height
    }

    func testCaretAfterACollapsedQuoteIsOneLineTall() {
        let textView = self.makeTextView(self.textWithCollapsedQuote())
        let caret = self.caretRect(textView, at: 7)
        XCTAssertEqual(caret.height, self.plainLineCaretHeight(), accuracy: 1.0, "caret after a collapsed quote: \(caret)")
    }

    func testCaretBeforeACollapsedQuoteIsOneLineTall() {
        let textView = self.makeTextView(self.textWithCollapsedQuote())
        let caret = self.caretRect(textView, at: 6)
        XCTAssertEqual(caret.height, self.plainLineCaretHeight(), accuracy: 1.0, "caret before a collapsed quote: \(caret)")
    }

    /// The one-line caret sits on the quote's line, at its bottom (the attachment stands on the baseline): it
    /// meets the next line's caret exactly as the carets of two lines of plain text meet.
    func testCaretBesideACollapsedQuoteSitsAtTheBottomOfItsLine() {
        let plainView = self.makeTextView(self.plain("Intro\nOutro"))
        let plainOverlap = self.caretRect(plainView, at: 2).maxY - self.caretRect(plainView, at: 8).minY

        let textView = self.makeTextView(self.textWithCollapsedQuote())
        let outroCaret = self.caretRect(textView, at: 10)
        for offset in [6, 7] {
            let caret = self.caretRect(textView, at: offset)
            XCTAssertEqual(caret.maxY - outroCaret.minY, plainOverlap, accuracy: 1.0, "offset \(offset): \(caret), next line \(outroCaret)")
        }
    }

    /// The field's text starts below a top inset (the composer's vertical insets, more above a quote).
    func testCaretBesideACollapsedQuoteFollowsTheTopInset() {
        self.topInset = 9.0
        self.testCaretBesideACollapsedQuoteSitsAtTheBottomOfItsLine()
        self.testCaretAfterACollapsedQuoteIsOneLineTall()
    }

    /// Settings ▸ Text Size changes the field's font: the caret follows it as a plain line's does.
    func testCaretBesideACollapsedQuoteFollowsTheFontSize() {
        for size in [13.0, 23.0] as [CGFloat] {
            XCTContext.runActivity(named: "\(size)pt") { _ in
                self.font = UIFont.systemFont(ofSize: size)
                self.testCaretBesideACollapsedQuoteSitsAtTheBottomOfItsLine()
                self.testCaretAfterACollapsedQuoteIsOneLineTall()
            }
        }
    }

    /// Text typed right after a collapsed quote, in its paragraph, wraps below it (the quote is as wide as the
    /// line): a caret in that text is UIKit's, including the one right after the quote, which UIKit puts at the
    /// start of the wrapped line and which must not be pulled up onto the quote's line.
    func testCaretInTextWrappedAfterACollapsedQuoteIsUnchanged() {
        let text = NSMutableAttributedString(attributedString: self.plain("Intro\n"))
        let quote = NSMutableAttributedString(attachment: TallCollapsedQuoteAttachment())
        quote.addAttribute(.font, value: self.font, range: NSRange(location: 0, length: quote.length))
        text.append(quote)
        text.append(self.plain("Hi"))
        let textView = self.makeTextView(text)
        for offset in [7, 8, 9] {
            XCTAssertEqual(self.caretRect(textView, at: offset).height, self.plainLineCaretHeight(), accuracy: 0.5, "offset \(offset)")
        }
        XCTAssertEqual(self.caretRect(textView, at: 7).minY, self.caretRect(textView, at: 8).minY, accuracy: 0.5, "the caret after the quote is on the wrapped line")
    }

    // MARK: - Expanded block quotes and code blocks

    /// `"Intro\n" + block("First\nSecond\nThird") + "\nOutro"`: carets on the block's lines at offsets 6...11,
    /// 12...18 and 19...24, on Outro's at 25...30. The block leaves out the last `\n`, which is what puts the
    /// spacing below "Third".
    private func textWithBlock(_ kind: ChatTextInputTextQuoteAttribute.Kind) -> NSAttributedString {
        let result = NSMutableAttributedString(attributedString: self.plain("Intro\nFirst\nSecond\nThird\nOutro"))
        result.addAttribute(ChatTextInputAttributes.block, value: ChatTextInputTextQuoteAttribute(kind: kind, isCollapsed: false), range: NSRange(location: 6, length: 18))
        return result
    }

    /// The layout adds paragraph spacing above a block's first line and below its last, inside those lines'
    /// fragments: the caret on them is as tall as on the block's middle line, and the spacing stays outside it.
    private func checkBlockCarets(_ kind: ChatTextInputTextQuoteAttribute.Kind) {
        let textView = self.makeTextView(self.textWithBlock(kind))
        let middle = self.caretRect(textView, at: 14)
        for offset in [6, 8, 11, 19, 22, 24] {
            XCTAssertEqual(self.caretRect(textView, at: offset).height, middle.height, accuracy: 0.5, "\(kind) offset \(offset)")
        }
        // The first line's caret meets the middle line's as two lines of plain text meet, the last line's too.
        let plainView = self.makeTextView(self.plain("Intro\nOutro"))
        let plainOverlap = self.caretRect(plainView, at: 2).maxY - self.caretRect(plainView, at: 8).minY
        XCTAssertEqual(self.caretRect(textView, at: 8).maxY - middle.minY, plainOverlap, accuracy: 1.0, "\(kind) first line")
        XCTAssertEqual(middle.maxY - self.caretRect(textView, at: 22).minY, plainOverlap, accuracy: 1.0, "\(kind) last line")
    }

    func testCaretOnEveryLineOfAQuoteIsOneLineTall() {
        self.checkBlockCarets(.quote)
    }

    func testCaretOnEveryLineOfACodeBlockIsOneLineTall() {
        self.checkBlockCarets(.code(language: nil))
    }

    func testCaretOnEveryLineOfAQuoteFollowsTheTopInset() {
        self.topInset = 9.0
        self.checkBlockCarets(.quote)
    }

    /// The lines around a block keep UIKit's caret, and so does a line whose previous character sits on a spaced
    /// line: the start of "Second" (after "First\n") and of "Outro" (after "Third\n").
    func testCaretAroundABlockIsUnchanged() {
        let textView = self.makeTextView(self.textWithBlock(.quote))
        XCTAssertEqual(self.caretRect(textView, at: 2).height, self.plainLineCaretHeight(), accuracy: 0.5)
        XCTAssertEqual(self.caretRect(textView, at: 28).height, self.plainLineCaretHeight(), accuracy: 0.5)
        XCTAssertEqual(self.caretRect(textView, at: 12), self.caretRect(textView, at: 14).offsetBy(dx: self.caretRect(textView, at: 12).minX - self.caretRect(textView, at: 14).minX, dy: 0.0))
        XCTAssertEqual(self.caretRect(textView, at: 25).minY, self.caretRect(textView, at: 28).minY, accuracy: 0.5)
        XCTAssertEqual(self.caretRect(textView, at: 25).height, self.plainLineCaretHeight(), accuracy: 0.5)
    }

    /// Lines of plain text around the quote keep UIKit's caret.
    func testCaretInPlainTextIsUnchanged() {
        let textView = self.makeTextView(self.textWithCollapsedQuote())
        XCTAssertEqual(self.caretRect(textView, at: 2).height, self.plainLineCaretHeight(), accuracy: 0.5)
        XCTAssertEqual(self.caretRect(textView, at: 10).height, self.plainLineCaretHeight(), accuracy: 0.5)
    }
}

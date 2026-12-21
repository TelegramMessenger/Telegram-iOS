import XCTest
import UIKit
import TelegramCore
import ChatInputTextNode
@testable import ComposerHarnessLib

/// **What broke.** On the LEGACY composer, a word the keyboard REPLACES (autocorrect `teh`→`the`, an
/// accepted prediction, the double-space period) lost its inline formatting (bold, italic, monospace,
/// strikethrough, underline, spoiler) — the eighth wave's row L4, which could not be reduced because a
/// programmatic `replace(_:withText:)` keeps bold.
///
/// **Mechanism (Simulator A, 2026-09-23, lldb breakpoints on the text-storage mutators during a real
/// software-keyboard correction of " teh " typed after bold "abc"):**
///
///     -[_UIKeyboardStateManager acceptAutocorrectionForWordTerminator:…]
///     -[_UIKeyboardStateManager applyAutocorrection:]
///     -[UIKBInputDelegateManager replaceRange:oldText:withText:forReplaceAction:]
///     -[UITextView replaceRangeWithTextWithoutClosingTyping:replacementText:]      ← not replaceRange:withText:
///     -[UITextInputController _insertText:fromKeyboard:]
///     -[NSConcreteTextStorage replaceCharactersInRange:{4, 3} withAttributedString:"the"]
///
/// Each TYPED letter arrives with `"Attribute__Bold" = 1` (`ChatTextInputAttributes.bold`) and the
/// semibold font. The correction's string carries the semibold FONT but NOT the custom
/// `Attribute__Bold` key. The model reads bold from that key only, so `chatInputTextNodeDidUpdateText`
/// reports "the" plain, and the chat's echo re-renders it `.SFUI-Regular`: bold visibly lost.
///
/// **Fixed:** that entry point asks no `shouldChangeTextIn`, so `ChatInputTextView` takes the formatting from its text
/// storage: the display storage keeps what each character edit replaced (`ChatInputTextLegacyInternal`), and a user's
/// edit whose new text came with no composer key takes the inline formatting that covered the whole replaced text
/// (`restoreReplacementFormatting`). Typing and pasting carry the keys and are left alone.
///
/// **Tier 1**: `replaceRangeWithTextWithoutClosingTyping:replacementText:` is the private
/// `UITextView` entry point the keyboard's correction uses (the public `replace(_:withText:)` is the
/// control, and keeps bold); autocorrection itself needs the software keyboard, which the runner has
/// not. The reduction must fail the way Simulator A does to count: it is asserted on the model, as Simulator A was read.
final class HarnessLegacyAutocorrectFormattingTests: XCTestCase {
    private static let entryPoint = NSSelectorFromString("replaceRangeWithTextWithoutClosingTyping:replacementText:")

    private func correctLastWord(format: (inout ChatInputInlineAttributes) -> Void, usingKeyboardEntryPoint: Bool) throws -> ChatInputContent {
        var attributes = ChatInputInlineAttributes()
        format(&attributes)
        return try self.correctLastWord(in: ChatInputContent(blocks: [.paragraph(ChatInputParagraph(
            style: .body, list: nil, runs: [ChatInputRun(text: "abc teh", attributes: attributes)]))]), usingKeyboardEntryPoint: usingKeyboardEntryPoint)
    }

    /// `teh` → `the` at offsets 4..<7 of `start`, whose text is `abc teh`.
    private func correctLastWord(in start: ChatInputContent, usingKeyboardEntryPoint: Bool) throws -> ChatInputContent {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(start)
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 7, length: 0))
        let textView = value.textView
        XCTAssertTrue(textView.responds(to: Self.entryPoint), "precondition: UITextView no longer has the keyboard's replacement entry point")
        let start = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: 4))
        let end = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: 7))
        let range = try XCTUnwrap(textView.textRange(from: start, to: end))
        if usingKeyboardEntryPoint {
            _ = textView.perform(Self.entryPoint, with: range, with: "the")
        } else {
            textView.replace(range, withText: "the")
        }
        HarnessEngine.settle(value.root)
        let content = HarnessLegacy.content(value)
        XCTAssertEqual(content.plainText, "abc the", "precondition: the replacement did not land")
        return content
    }

    func testTheKeyboardsCorrectionKeepsBold() throws {
        let content = try self.correctLastWord(format: { $0.bold = true }, usingKeyboardEntryPoint: true)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.bold }), "abc the", "the keyboard's correction dropped bold: \(FuzzModel.describe(content))")
    }

    func testTheKeyboardsCorrectionKeepsItalic() throws {
        let content = try self.correctLastWord(format: { $0.italic = true }, usingKeyboardEntryPoint: true)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.italic }), "abc the", "the keyboard's correction dropped italic: \(FuzzModel.describe(content))")
    }

    func testTheKeyboardsCorrectionKeepsMonospace() throws {
        let content = try self.correctLastWord(format: { $0.monospace = true }, usingKeyboardEntryPoint: true)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.monospace }), "abc the", "the keyboard's correction dropped monospace: \(FuzzModel.describe(content))")
    }

    func testTheKeyboardsCorrectionKeepsStrikethroughUnderlineAndSpoiler() throws {
        let content = try self.correctLastWord(format: { $0.strikethrough = true; $0.underline = true; $0.spoiler = true }, usingKeyboardEntryPoint: true)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.strikethrough }), "abc the", "the keyboard's correction dropped strikethrough: \(FuzzModel.describe(content))")
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.underline }), "abc the", "the keyboard's correction dropped underline: \(FuzzModel.describe(content))")
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.spoiler }), "abc the", "the keyboard's correction dropped spoiler: \(FuzzModel.describe(content))")
    }

    /// The formatting is the replaced word's own, not its neighbour's: a bold word after plain text stays bold, and the
    /// plain text plain.
    func testTheKeyboardsCorrectionOfABoldWordAfterPlainText() throws {
        var bold = ChatInputInlineAttributes()
        bold.bold = true
        let content = try self.correctLastWord(in: ChatInputContent(blocks: [.paragraph(ChatInputParagraph(style: .body, list: nil, runs: [
            ChatInputRun(text: "abc "),
            ChatInputRun(text: "teh", attributes: bold)
        ]))]), usingKeyboardEntryPoint: true)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.bold }), "the", "\(FuzzModel.describe(content))")
    }

    /// Undo puts the word back as it was typed, and redo puts the correction back with its formatting.
    func testUndoAndRedoOfTheKeyboardsCorrectionKeepBold() throws {
        var bold = ChatInputInlineAttributes()
        bold.bold = true
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [.paragraph(ChatInputParagraph(
            style: .body, list: nil, runs: [ChatInputRun(text: "abc teh", attributes: bold)]))]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 7, length: 0))
        let textView = value.textView
        let undoManager = try XCTUnwrap(textView.undoManager)
        undoManager.removeAllActions()
        let start = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: 4))
        let end = try XCTUnwrap(textView.position(from: textView.beginningOfDocument, offset: 7))
        _ = textView.perform(Self.entryPoint, with: try XCTUnwrap(textView.textRange(from: start, to: end)), with: "the")
        HarnessEngine.settle(value.root)
        XCTAssertTrue(undoManager.canUndo, "precondition: the correction registered no undo step")
        undoManager.undo()
        HarnessEngine.settle(value.root)
        let undone = HarnessLegacy.content(value)
        XCTAssertEqual(undone.plainText, "abc teh", "precondition: undo did not take the correction back")
        XCTAssertEqual(HarnessLegacy.text(in: undone, where: { $0.bold }), "abc teh", "undo: \(FuzzModel.describe(undone))")
        undoManager.redo()
        HarnessEngine.settle(value.root)
        let redone = HarnessLegacy.content(value)
        XCTAssertEqual(redone.plainText, "abc the", "precondition: redo did not put the correction back")
        XCTAssertEqual(HarnessLegacy.text(in: redone, where: { $0.bold }), "abc the", "redo: \(FuzzModel.describe(redone))")
    }

    /// A word corrected in plain text stays plain: what the fix restores is the replaced text's own formatting.
    func testTheKeyboardsCorrectionOfPlainTextStaysPlain() throws {
        let content = try self.correctLastWord(format: { _ in }, usingKeyboardEntryPoint: true)
        XCTAssertEqual(FuzzModel.normalized(content), FuzzModel.normalized(ChatInputContent(blocks: [HarnessEngine.paragraph("abc the")])), "\(FuzzModel.describe(content))")
    }

    /// A word corrected inside a quote stays in it (a guard: UIKit keeps the quote's key; the fix must not change that).
    func testTheKeyboardsCorrectionKeepsTheQuote() throws {
        let quote = ChatInputContent(blocks: [.blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [HarnessEngine.paragraph("abc teh")]), collapsed: false))])
        let content = try self.correctLastWord(in: quote, usingKeyboardEntryPoint: true)
        let expected = ChatInputContent(blocks: [.blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [HarnessEngine.paragraph("abc the")]), collapsed: false))])
        XCTAssertEqual(FuzzModel.normalized(content), FuzzModel.normalized(expected), "the keyboard's correction left the quote: \(FuzzModel.describe(content))")
    }

    /// A plain paste over a bold word comes in bold: it brings the typing attributes, as a stock `UITextView`'s does. The
    /// same with or without the fix above (measured both ways), which never touches text that carries a composer key.
    func testAPlainPasteOverABoldWordComesInBold() throws {
        var bold = ChatInputInlineAttributes()
        bold.bold = true
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [.paragraph(ChatInputParagraph(
            style: .body, list: nil, runs: [ChatInputRun(text: "abc teh", attributes: bold)]))]))
        arranged = value
        UIPasteboard.general.string = "the"
        HarnessLegacy.select(value, NSRange(location: 4, length: 3))
        value.textView.paste(nil)
        let deadline = Date().addingTimeInterval(2.0)
        while HarnessLegacy.content(value).plainText != "abc the" && Date() < deadline {
            HarnessEngine.settle(value.root)
        }
        let content = HarnessLegacy.content(value)
        XCTAssertEqual(content.plainText, "abc the", "precondition: the paste did not land")
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.bold }), "abc the", "\(FuzzModel.describe(content))")
    }

    /// Control: the public `replace(_:withText:)` keeps bold (why L4 would not reduce before).
    func testControlThePublicReplaceKeepsBold() throws {
        let content = try self.correctLastWord(format: { $0.bold = true }, usingKeyboardEntryPoint: false)
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.bold }), "abc the", "control: the public replace dropped bold")
    }
}

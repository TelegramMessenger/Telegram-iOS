import XCTest
import UIKit
import Display
import TelegramCore
import ChatInputTextNode
@testable import ComposerHarnessLib

/// **What is pinned (#309 regression pass).** Send commits whatever the keyboard has pending before the field is read,
/// on every field that does it, exactly once, and leaves nothing behind:
///
/// - the ENGINE arm (`finalizeComposerMarkedText`): an inline prediction's shape (a marked suffix, caret at its start)
///   and an IME composition are committed once and the field is emptied;
/// - the field TextFieldComponent is built on (a bare `ChatInputTextView`, which story replies, gift messages, media
///   captions and the share sheet send from through `Keyboard.applyAutocorrection`): a prediction is committed once with
///   the caret after it (what fails on the pre-#309 code in the runner is the caret: the runner's keyboard presents
///   nothing again, so the text is right either way);
/// - the caret-move path (`applyKeyboardAutocorrection`'s, which makes the keyboard apply a pending autocorrection): with
///   nothing marked it changes neither text nor caret; a composition with its caret in the MIDDLE is committed once;
/// - after the send's clear, typing starts plain: the cleared field keeps no formatting of the sent text.
///
/// A Pinyin composition is committed as the keyboard displays it, `ni hao` with its U+2006 syllable separator,
/// where iOS Messages sends `nihao` (`docs/findings.md`, 2026-11-24): only the keyboard's own, private, commit gives
/// that, and the field does not call it. A pending autocorrection has nothing marked and goes through the caret move,
/// pinned below as far as the runner can show it.
///
/// **Tier 1**: `setMarkedText(_:selectedRange:)` / `setAttributedMarkedText(_:selectedRange:)` are the calls the keyboard
/// makes; Send is the panel's own `sendMessage`.
final class HarnessPendingKeyboardTextSendTests: XCTestCase {
    // MARK: The engine arm

    private func arrangeEngine(_ text: String, caret: Int) throws -> (root: HarnessRootViewController, host: HarnessPanelHost, input: UIView & UITextInput) {
        let root = try HarnessEngine.root()
        root.setBackend(.engine)
        let host = try XCTUnwrap(root.panelHost)
        let node = try HarnessEngine.node(host)
        host.setInputContent(ChatInputContent(blocks: [HarnessEngine.paragraph(text)]), selectionRange: caret ..< caret)
        HarnessEngine.settle(root)
        _ = node.makeInputFirstResponder()
        HarnessEngine.settle(root)
        let input = try XCTUnwrap(try HarnessEngine.textView(in: root) as? (UIView & UITextInput))
        return (root, host, input)
    }

    private func send(_ root: HarnessRootViewController, _ host: HarnessPanelHost) -> String? {
        let before = root.historyView.entries.count
        host.panel.sendMessage()
        HarnessEngine.settle(root)
        XCTAssertEqual(root.historyView.entries.count, before + 1, "nothing was sent")
        return root.historyView.entries.last?.content.plainText
    }

    func testTheEngineSendsAPredictionShapedSuffixOnceAndEmptiesTheField() throws {
        let value = try self.arrangeEngine("I think probab", caret: 14)
        defer { _ = value.host.panel.richTextInputNode?.resignInputFirstResponder() }
        value.input.setAttributedMarkedText?(NSAttributedString(string: "ly"), selectedRange: NSRange(location: 0, length: 0))
        HarnessEngine.settle(value.root)
        XCTAssertNotNil(value.input.markedTextRange, "precondition: no marked suffix")

        XCTAssertEqual(self.send(value.root, value.host), "I think probably")
        XCTAssertTrue(value.host.panel.inputTextState.content.plainText.isEmpty, "the field was not emptied")
        XCTAssertNil(value.input.markedTextRange, "marked text was left in the field")
    }

    func testTheEngineSendsACompositionOnceAndEmptiesTheField() throws {
        let value = try self.arrangeEngine("abc", caret: 3)
        defer { _ = value.host.panel.richTextInputNode?.resignInputFirstResponder() }
        value.input.setMarkedText("にほんご", selectedRange: NSRange(location: 4, length: 0))
        HarnessEngine.settle(value.root)
        XCTAssertNotNil(value.input.markedTextRange, "precondition: no composition")

        XCTAssertEqual(self.send(value.root, value.host), "abcにほんご")
        XCTAssertTrue(value.host.panel.inputTextState.content.plainText.isEmpty, "the field was not emptied")
        XCTAssertNil(value.input.markedTextRange, "marked text was left in the field")
    }

    // MARK: TextFieldComponent's field

    func testTheTextFieldComponentFieldCommitsAPredictionWithTheCaretAfterIt() throws {
        let root = try HarnessEngine.root()
        let textView = ChatInputTextView(disableTiling: false)
        textView.frame = CGRect(x: 0.0, y: 100.0, width: 320.0, height: 120.0)
        root.view.addSubview(textView)
        defer {
            textView.resignFirstResponder()
            textView.removeFromSuperview()
        }
        XCTAssertTrue(textView.becomeFirstResponder(), "precondition: the field did not focus")
        textView.attributedText = NSAttributedString(string: "I think probab")
        textView.selectedRange = NSRange(location: 14, length: 0)
        textView.setAttributedMarkedText(NSAttributedString(string: "ly"), selectedRange: NSRange(location: 0, length: 0))
        HarnessEngine.settle(root, seconds: 0.1)
        XCTAssertNotNil(textView.markedTextRange, "precondition: no marked suffix")

        Keyboard.applyAutocorrection(textView: textView)

        XCTAssertEqual(textView.text, "I think probably", "the prediction was not committed exactly once")
        XCTAssertNil(textView.markedTextRange, "the prediction is still marked")
        XCTAssertEqual(textView.selectedRange, NSRange(location: 16, length: 0), "the caret is not after the completed word")
    }

    // MARK: The old path

    /// A pending autocorrection is the keyboard's alone (nothing is marked), and the runner's keyboard never has one:
    /// what is pinned is that the caret move which makes a real keyboard apply it changes neither text nor caret.
    func testWithNothingMarkedTheTextAndTheCaretStay() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("I saw teh")]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 9, length: 0))

        value.node.applyAutocorrection()
        HarnessEngine.settle(value.root)

        XCTAssertEqual(value.textView.text, "I saw teh")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 9, length: 0))
        XCTAssertEqual(HarnessLegacy.content(value).plainText, "I saw teh")
    }

    /// A composition whose caret was moved INTO it (a hardware keyboard's arrows) is committed once, the caret staying.
    func testACompositionWithTheCaretInsideIsCommittedOnce() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("abc")]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 3, length: 0))
        value.textView.setMarkedText("にほんご", selectedRange: NSRange(location: 2, length: 0))
        HarnessEngine.settle(value.root)
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 5, length: 0), "precondition: the caret is not inside the composition")

        value.node.applyAutocorrection()
        HarnessEngine.settle(value.root)

        XCTAssertEqual(value.textView.text, "abcにほんご")
        XCTAssertNil(value.textView.markedTextRange, "the composition is still marked")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 5, length: 0))
        XCTAssertEqual(HarnessLegacy.content(value).plainText, "abcにほんご")
    }

    // MARK: After the clear

    func testTypingAfterSendingABoldPredictionStartsPlain() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        var bold = ChatInputInlineAttributes()
        bold.bold = true
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("I think probab", bold)]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 14, length: 0))
        value.textView.setAttributedMarkedText(NSAttributedString(string: "ly", attributes: value.textView.typingAttributes), selectedRange: NSRange(location: 0, length: 0))
        HarnessEngine.settle(value.root)

        value.host.panel.sendMessage()
        HarnessEngine.settle(value.root)
        XCTAssertEqual(value.root.historyView.entries.last?.content.plainText, "I think probably")
        XCTAssertEqual(value.textView.text, "", "precondition: the field was not emptied")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 0, length: 0), "the caret is not at the start of the empty field")

        value.textView.insertText("x")
        HarnessEngine.settle(value.root)

        let content = HarnessLegacy.content(value)
        XCTAssertEqual(content.plainText, "x")
        XCTAssertEqual(HarnessLegacy.text(in: content, where: { $0.bold }), "", "the cleared field kept the sent text's bold: \(FuzzModel.describe(content))")
        XCTAssertNil(value.textView.markedTextRange)
    }
}

import XCTest
import UIKit
import TelegramCore
import ChatInputTextNode
@testable import ComposerHarnessLib

/// **What broke (#309).** With iOS's inline predictions on, Send on the LEGACY composer while the keyboard showed a grey
/// completion (`especi|ally`) sent `especespeciallyially`, and left `especially` in the field as marked text.
///
/// **Mechanism (iPhone 18 Pro / iOS 27 simulator, software keyboard, lldb on the harness, 2026-11-24).** The keyboard
/// presents the completion as a marked SUFFIX with the caret at its start (`I think probab|ly`: marked `{14, 2}`, caret
/// 14), and keeps the prompt in its own state. Before reading the field the chat calls `applyKeyboardAutocorrection`,
/// which `unmarkText`s (committing the suffix: `probably`, caret still 14) and then moves the caret back one character
/// and forward again. The keyboard, still holding its prompt, re-presented the whole word as marked text at the moved
/// caret: `I think proba` + `probably` (marked `{13, 8}`) + `bly`, which is what was sent. When the field was cleared
/// afterwards it presented the word once more, in the empty field. A bare `unmarkText` with no caret move left the
/// same stale prompt (the clear still brought the word back); telling the input delegate the text changed
/// (`textWillChange:`/`textDidChange:`) after the commit ends it, and the caret can then move to the end of the word.
/// iOS Messages sends the completed word once (`See you tomor|row` → `See you tomorrow`, field empty): that is the
/// behaviour kept.
///
/// **Tier 1**: the keyboard's presentation is `setAttributedMarkedText(_:selectedRange:)` with the caret at the
/// suffix's start, the call the keyboard makes; the input delegate is wrapped by a forwarding recorder. The keyboard's
/// re-presentation itself needs the software keyboard, which the runner has not: what is pinned is that the caret never
/// moves back into the word, and that the keyboard is told the text changed after the commit, before the caret moves.
final class HarnessLegacyInlinePredictionSendTests: XCTestCase {
    private typealias Recorder = HarnessInputDelegateContractTests.Recorder

    /// `I think probab` with the keyboard's grey `ly` presented after the caret.
    private func arrangePrediction() throws -> HarnessLegacy.Arranged {
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("I think probab")]))
        HarnessLegacy.select(value, NSRange(location: 14, length: 0))
        value.textView.setAttributedMarkedText(NSAttributedString(string: "ly", attributes: [.foregroundColor: UIColor.gray]), selectedRange: NSRange(location: 0, length: 0))
        HarnessEngine.settle(value.root)
        let marked = try XCTUnwrap(value.textView.markedTextRange, "precondition: no marked suffix")
        XCTAssertEqual(value.textView.offset(from: value.textView.beginningOfDocument, to: marked.start), 14, "precondition: the suffix is not after the caret")
        XCTAssertEqual(value.textView.offset(from: marked.start, to: marked.end), 2, "precondition: the suffix is not `ly`")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 14, length: 0), "precondition: the caret is not at the suffix's start")
        return value
    }

    private func install(_ textView: UITextView) -> Recorder {
        XCTAssertNotNil(textView.inputDelegate, "precondition: UIKit bound no input delegate")
        let recorder = Recorder(input: textView)
        textView.inputDelegate = recorder
        return recorder
    }

    func testCommittingAnInlinePredictionTellsTheKeyboardBeforeMovingTheCaret() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try self.arrangePrediction()
        arranged = value
        let recorder = self.install(value.textView)
        defer { value.textView.inputDelegate = recorder.forward }

        value.node.applyAutocorrection()
        recorder.finish()
        let log = recorder.log.joined(separator: "\n")

        XCTAssertEqual(value.textView.text, "I think probably", "the prediction was not committed exactly once")
        XCTAssertNil(value.textView.markedTextRange, "the prediction is still marked")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 16, length: 0), "the caret is not after the completed word")
        // The caret goes from where the keyboard left it (14) straight to the word's end (16), never back into the word.
        let carets = recorder.log.filter { $0.hasPrefix("selectionDidChange") }.map { $0.components(separatedBy: " sel=").last ?? "" }
        XCTAssertEqual(carets.filter { $0 != "14..<14" && $0 != "16..<16" }, [], "the caret moved into the word\n" + log)
        // `unmarkText` itself reports one text change, inside UIKit's own edit, and the keyboard kept its prompt after
        // it (measured: the cleared field got the word back). The keyboard must hear one more before the caret moves.
        let moved = recorder.log.firstIndex(where: { $0.hasPrefix("selectionDidChange") && $0.hasSuffix("sel=16..<16") }) ?? recorder.log.count
        XCTAssertGreaterThanOrEqual(recorder.log[..<moved].filter { $0.hasPrefix("textDidChange") }.count, 2,
                                    "the keyboard was not told the text changed after the commit, so it still holds its prompt\n" + log)
        XCTAssertEqual(recorder.problems, [], log)
    }

    func testSendingWithAnInlinePredictionSendsTheWordOnceAndEmptiesTheField() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try self.arrangePrediction()
        arranged = value
        let before = value.root.historyView.entries.count
        let recorder = self.install(value.textView)
        defer { value.textView.inputDelegate = recorder.forward }

        value.host.panel.sendMessage()
        HarnessEngine.settle(value.root)
        recorder.finish()

        // Send commits the prediction before it reads the field, as the chat does: the caret reaches the word's end.
        XCTAssertTrue(recorder.log.contains { $0.hasPrefix("selectionDidChange") && $0.hasSuffix("sel=16..<16") },
                      "Send did not commit the prediction before reading the field\n" + recorder.log.joined(separator: "\n"))

        XCTAssertEqual(value.root.historyView.entries.count, before + 1)
        XCTAssertEqual(value.root.historyView.entries.last?.content.plainText, "I think probably")
        XCTAssertEqual(value.textView.text, "", "the field was not emptied")
        XCTAssertNil(value.textView.markedTextRange, "marked text was left in the field")
    }

    /// Control: a composition whose caret is at its END (an IME's, as typed) is committed as before.
    func testAnImeCompositionIsStillCommitted() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("abc")]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 3, length: 0))
        value.textView.setMarkedText("かな", selectedRange: NSRange(location: 2, length: 0))
        HarnessEngine.settle(value.root)
        XCTAssertNotNil(value.textView.markedTextRange, "precondition: no composition")

        value.node.applyAutocorrection()

        XCTAssertEqual(value.textView.text, "abcかな")
        XCTAssertNil(value.textView.markedTextRange, "the composition is still marked")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 5, length: 0))
    }

    /// A composition whose caret was moved to its start has the prediction's shape: committed the same, the caret then
    /// after it (it used to stay at its start).
    func testACompositionWithTheCaretAtItsStartIsCommittedWithTheCaretAfterIt() throws {
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        let value = try HarnessLegacy.arrange(ChatInputContent(blocks: [HarnessEngine.paragraph("abc")]))
        arranged = value
        HarnessLegacy.select(value, NSRange(location: 3, length: 0))
        value.textView.setMarkedText("かな", selectedRange: NSRange(location: 0, length: 0))
        HarnessEngine.settle(value.root)
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 3, length: 0), "precondition: the caret is not at the composition's start")

        value.node.applyAutocorrection()

        XCTAssertEqual(value.textView.text, "abcかな")
        XCTAssertNil(value.textView.markedTextRange, "the composition is still marked")
        XCTAssertEqual(value.textView.selectedRange, NSRange(location: 5, length: 0))
    }
}

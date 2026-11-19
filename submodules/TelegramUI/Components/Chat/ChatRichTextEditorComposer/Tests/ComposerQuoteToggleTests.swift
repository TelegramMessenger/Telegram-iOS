import XCTest
import UIKit
import RichTextEditorCore
import RichTextEditorUIKit
@testable import ChatRichTextEditorComposer

/// The composer's Format ▸ Quote toggles a quote, as the legacy field's does (`chatTextInputAddFormattingAttribute`):
/// text already in a quote leaves it. It called the canvas editor's `wrapInBlockQuote`, which nests a quote in a
/// quote by design, so quoting quoted text in the native composer (always-native, or after the field latched to it)
/// built a nested quote (issue #199). The canvas's own cases are `BlockQuoteToggleTests` in the RichTextEditor
/// package.
final class ComposerQuoteToggleTests: XCTestCase {
    private func editor(_ blocks: [Block]) -> RichTextEditorView {
        let editor = RichTextEditorView(frame: CGRect(x: 0.0, y: 0.0, width: 320.0, height: 600.0))
        editor.document = Document(blocks: blocks)
        editor.layoutIfNeeded()
        return editor
    }

    private func paragraph(_ id: String, _ text: String) -> Block {
        return .paragraph(ParagraphBlock(id: BlockID(id), runs: [TextRun(text: text)]))
    }

    private func quoteDepth(_ blocks: [Block]) -> Int {
        return blocks.map { block -> Int in
            if case let .blockQuote(quote) = block {
                return 1 + self.quoteDepth(quote.children)
            }
            return 0
        }.max() ?? 0
    }

    private func quoteOnly() -> RichTextEditorView {
        return self.editor([.blockQuote(BlockQuote(id: BlockID("q"), children: [self.paragraph("q1", "First line"), self.paragraph("q2", "Second line")], collapsed: false))])
    }

    func testQuoteWithTheCaretInAQuoteRemovesTheQuote() {
        let editor = self.quoteOnly()
        editor.moveCaretToDocumentEnd()
        composerToggleBlockQuote(editor)
        XCTAssertEqual(self.quoteDepth(editor.document.blocks), 0, "\(editor.document.blocks)")
    }

    func testQuoteOnASelectedQuoteRemovesTheQuote() {
        let editor = self.quoteOnly()
        editor.selectAll()
        composerToggleBlockQuote(editor)
        XCTAssertEqual(self.quoteDepth(editor.document.blocks), 0, "\(editor.document.blocks)")
    }

    /// Control: plain text is quoted, one level, and Quote again takes it off.
    func testQuoteOnPlainTextQuotesItOneLevel() {
        let editor = self.editor([self.paragraph("a", "Alpha")])
        editor.moveCaretToDocumentEnd()
        composerToggleBlockQuote(editor)
        XCTAssertEqual(self.quoteDepth(editor.document.blocks), 1, "\(editor.document.blocks)")
        composerToggleBlockQuote(editor)
        XCTAssertEqual(self.quoteDepth(editor.document.blocks), 0, "\(editor.document.blocks)")
    }
}

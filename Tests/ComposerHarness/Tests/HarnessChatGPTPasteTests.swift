import XCTest
import UIKit
import TelegramCore
@testable import ComposerHarnessLib

/// **What broke (#70).** A reply copied with ChatGPT's Copy button is markdown text with one "**Key:** value"
/// per line and blank lines between paragraphs. Markdown on paste read it as CommonMark: the single newlines
/// became spaces ("Position: Private Household Butler Employment: Full-time") and the blank lines were dropped,
/// so the message went out as one block.
///
/// **Now.** The paste reads line breaks as written (`MarkdownSourceLineBreaks.keep`), and the source's blank lines
/// stay blank lines, in a rich message (heading, list) too, except beside a block the renderer already sets apart
/// (a heading). A copied web page (RTF) keeps its paragraph gaps the same way.
///
/// **Tier 1**: `paste(_:)` is what the edit menu calls, and the pasteboard is this process's own.
final class HarnessChatGPTPasteTests: XCTestCase {
    private func paste(_ text: String) throws -> ChatInputContent {
        let root = try HarnessEngine.root()
        let host = try XCTUnwrap(root.panelHost)
        let node = try HarnessEngine.node(host)

        host.setInputContent(ChatInputContent())
        HarnessEngine.settle(root)
        _ = node.makeInputFirstResponder()
        defer { _ = node.resignInputFirstResponder() }

        UIPasteboard.general.string = text
        let textView = try HarnessEngine.textView(in: root)
        _ = textView.perform(#selector(UIResponderStandardEditActions.paste(_:)), with: nil)
        HarnessEngine.settle(root)
        return node.currentInputContent().content
    }

    func testKeyValueLinesAndBlankLinesSurviveAnInlineOnlyPaste() throws {
        let content = try self.paste("**Position Summary**\n\n**Position:** Private Household Butler\n**Employment:** Full-time\n\nWe are looking for a candidate.")
        XCTAssertEqual(content.plainText, "Position Summary\n\nPosition: Private Household Butler\nEmployment: Full-time\n\nWe are looking for a candidate.", "\(content.blocks)")
        XCTAssertTrue(content.isEntityExpressible())
    }

    /// The heading's own spacing is its gap; the blank lines between the paragraph, the list and the last paragraph
    /// stay.
    func testRichPasteKeepsLineBreaksAndBlankLinesBetweenTextBlocks() throws {
        let content = try self.paste("### Position Summary\n\n**Position:** Private Household Butler\n**Employment:** Full-time\n\n- one\n- two\n\nWe are looking for a candidate.")
        XCTAssertEqual(content.plainText, "Position Summary\nPosition: Private Household Butler\nEmployment: Full-time\n\none\ntwo\n\nWe are looking for a candidate.", "\(content.blocks)")
        XCTAssertFalse(content.isEntityExpressible())
    }

    /// #70 reopened: a Claude reply, a list and then the next "Key:" section. The blank line before "Инструкция:"
    /// stays; the list's items stay on consecutive lines.
    func testClaudeReplyKeepsTheBlankLineBetweenAListAndTheNextSection() throws {
        let content = try self.paste("Комплект для льда.\n\n**Комплектация:**\n- Форма для льда\n- Крышка для формы\n\n**Инструкция:**\n1. Налейте воду.\n2. Поставьте в морозилку.\n\nГотово.")
        XCTAssertEqual(content.plainText, "Комплект для льда.\n\nКомплектация:\nФорма для льда\nКрышка для формы\n\nИнструкция:\nНалейте воду.\nПоставьте в морозилку.\n\nГотово.", "\(content.blocks)")
        XCTAssertFalse(content.isEntityExpressible())
    }

    /// MR !136 review, Dmitry's reply (2569 / 2570) as Claude's Copy button writes it: a blank line under each bold
    /// label. The list starts right under its label, as in WhatsApp; the gap between the first list and the next label
    /// stays.
    func testClaudeReplyHasNoBlankLineUnderALabel() throws {
        let content = try self.paste("**Комплектация:**\n\n- Форма для льда\n- Крышка для формы\n- Подставка из нержавеющей стали (собирает талую воду)\n\n**Инструкция:**\n\n1. Налейте воду в форму, не доливая 1,5 см (1/2 дюйма) до верхнего края.\n   - На этом этапе добавьте украшения и накройте крышкой.\n2. Поставьте в морозилку на 24 часа.")
        XCTAssertEqual(content.plainText, "Комплектация:\nФорма для льда\nКрышка для формы\nПодставка из нержавеющей стали (собирает талую воду)\n\nИнструкция:\nНалейте воду в форму, не доливая 1,5 см (1/2 дюйма) до верхнего края.\nНа этом этапе добавьте украшения и накройте крышкой.\nПоставьте в морозилку на 24 часа.", "\(content.blocks)")
    }

    /// A markdown heading and the paragraph under it: no blank line between them. Before the heading there is no empty
    /// paragraph either: in a rich message the renderer's heading spacing is that gap.
    func testMarkdownHeadingIsFollowedDirectlyByItsParagraph() throws {
        let content = try self.paste("Intro paragraph.\n\n### Position Summary\n\nWe are looking for a candidate.\n\n- one\n- two")
        XCTAssertEqual(content.plainText, "Intro paragraph.\nPosition Summary\nWe are looking for a candidate.\n\none\ntwo", "\(content.blocks)")
    }

    /// The same reply copied as rich text (a web page, `public.rtf`) into the legacy composer: WebKit writes its gaps
    /// as paragraph spacing and drops a list's own margin, so the paragraph after the list has only its own space
    /// after. The list markers paste as text and every gap as a blank line.
    func testRichTextCopyKeepsItsParagraphGapsAsBlankLinesInTheLegacyComposer() throws {
        let rtf = "{\\rtf1\\ansi\\pard\\sa320 Intro\\\n\\b Kit:\\b0\\\n\\pard\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Mold\\\n\\ls1\\ilvl0 {\\listtext\t\\u8226 \t}Lid\\\n\\pard\\sa320 \\b Steps:\\b0\\\n\\pard\\ls2\\ilvl0 {\\listtext\t1\t}Pour\\\n\\pard\\sa320 Done\\\n}"
        var arranged: HarnessLegacy.Arranged?
        defer { HarnessLegacy.restore(arranged) }
        arranged = try HarnessLegacy.arrange(ChatInputContent())
        let legacy = try XCTUnwrap(arranged)

        UIPasteboard.general.setItems([["public.rtf": Data(rtf.utf8), "public.utf8-plain-text": "Intro\nKit:\nMold\nLid\nSteps:\nPour\nDone"]])
        _ = legacy.textView.perform(#selector(UIResponderStandardEditActions.paste(_:)), with: nil)
        HarnessEngine.settle(legacy.root)

        XCTAssertEqual(legacy.node.currentInputContent().content.plainText, "Intro\n\nKit:\n• Mold\n• Lid\n\nSteps:\n1. Pour\n\nDone")
    }

    /// A `---` between sections has no source position and no form in the composer: it is the blank line.
    func testThematicBreakBetweenInlineOnlySectionsIsABlankLine() throws {
        let content = try self.paste("**Salary:** Competitive\n\n---\n\n**Day Off:** 1 day per week")
        XCTAssertEqual(content.plainText, "Salary: Competitive\n\nDay Off: 1 day per week", "\(content.blocks)")
    }
}

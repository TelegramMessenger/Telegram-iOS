import XCTest
import Pasteboard
import RichTextEditorCore
import ChatRichTextEditorComposer

/// Telegram's own copy of a text (`storeMessageTextInPasteboard`) pasted into the canvas editor (#70 review): the copy
/// carries a type `richTextEditorHostCopyPasteboardTypes` names beside its RTF, so the editor reads that RTF as written
/// and keeps the author's blank lines, which the copied-page reading collapses. The item is read as built: in this hostless test
/// process a write to the general pasteboard does not land.
final class TelegramCopyRTFPasteTests: XCTestCase {
    func testTelegramsOwnCopyIsMarkedAsAHostCopyAndItsRTFKeepsItsBlankLines() throws {
        let item = messageTextPasteboardItem("Расписание:\n\nПн 10:00\n\n\nВт 11:00", entities: [])
        XCTAssertTrue(richTextEditorHostCopyPasteboardTypes.contains { item[$0] != nil })
        let rtf = Data(try XCTUnwrap(item["public.rtf"] as? String).utf8)

        func paragraphs(_ paragraphSpacing: RTFImport.ParagraphSpacing) throws -> [String] {
            let document = try XCTUnwrap(RTFImport.document(fromRTF: rtf, paragraphSpacing: paragraphSpacing))
            return document.blocks.map { block in
                guard case let .paragraph(paragraph) = block else {
                    return "?"
                }
                return paragraph.text
            }
        }
        XCTAssertEqual(try paragraphs(.ignored), ["Расписание:", "", "Пн 10:00", "", "", "Вт 11:00"])
        XCTAssertEqual(try paragraphs(.blankLinesBetweenBodyParagraphs), ["Расписание:", "", "Пн 10:00", "", "Вт 11:00"])
    }
}

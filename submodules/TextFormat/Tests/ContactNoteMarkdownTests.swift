import XCTest
import TelegramCore
@testable import TextFormat

final class ContactNoteMarkdownTests: XCTestCase {
    func testTypedMarkersBecomeEntities() {
        let note = convertMarkdownToAttributes(NSAttributedString(string: "**bold** text"))
        XCTAssertEqual(note.string, "bold text")
        let entities = generateChatInputTextEntities(note)
        XCTAssertEqual(entities.count, 1)
        XCTAssertEqual(entities.first?.type, .Bold)
        XCTAssertEqual(entities.first?.range.lowerBound, 0)
    }

    func testClosingMarkerConvertsWhileTyping() {
        let text = NSAttributedString(string: "met **Ann** here")
        XCTAssertNil(convertTypedMarkdownToAttributes(text, caret: 10))
        let result = convertTypedMarkdownToAttributes(text, caret: 11)
        XCTAssertEqual(result?.text.string, "met Ann here")
        XCTAssertEqual(result?.caret, 7)
        XCTAssertNil(result?.text.attribute(ChatTextInputAttributes.bold, at: 3, effectiveRange: nil))
        XCTAssertNotNil(result?.text.attribute(ChatTextInputAttributes.bold, at: 4, effectiveRange: nil))
        XCTAssertNil(result?.text.attribute(ChatTextInputAttributes.bold, at: 7, effectiveRange: nil))
    }

    func testUnfinishedCodeBlockIsKeptWhileTyping() {
        for text in ["```", "```code`", "```code``", "_____"] {
            XCTAssertNil(convertTypedMarkdownToAttributes(NSAttributedString(string: text), caret: text.count), text)
        }
        XCTAssertEqual(convertTypedMarkdownToAttributes(NSAttributedString(string: "```code```"), caret: 10)?.text.string, "code")
    }

    func testNumberFollowedByParenthesesIsKept() {
        let text = "met @12 (door code) today"
        XCTAssertEqual(convertMarkdownToAttributes(NSAttributedString(string: text)).string, text)
    }

    func testFormattedTextAfterAConvertedMarkerIsKept() {
        let note = NSMutableAttributedString(string: "**one** then **two** end")
        let formatted = NSRange(location: 15, length: 3)
        note.addAttribute(ChatTextInputAttributes.italic, value: true as NSNumber, range: formatted)
        let result = convertMarkdownToAttributes(note)
        XCTAssertEqual(result.string, "one then **two** end")
        XCTAssertNotNil(result.attribute(ChatTextInputAttributes.italic, at: 11, effectiveRange: nil))
    }
}

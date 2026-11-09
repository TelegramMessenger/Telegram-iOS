import XCTest
import Foundation
import TelegramCore
import TextFormat
import RichTextEditorCore
import RichTextEditorUIKit
@testable import ChatRichTextEditorComposer

/// A quote keeps exactly one level through the composer's hand-offs (issue #199): the plain field's text →
/// `ChatInputContent` → the rich editor's `Document` (opening the expanded editor) → back to the plain field
/// (closing it) and → the message sent. Expanded and collapsed, typed in the field, restored from a draft's
/// entities and reloaded from a sent message.
final class ComposerQuoteRoundTripTests: XCTestCase {
    private func quoteAttribute(collapsed: Bool) -> ChatTextInputTextQuoteAttribute {
        return ChatTextInputTextQuoteAttribute(kind: .quote, isCollapsed: collapsed)
    }

    /// `prefix + quote(body) + suffix` as the plain field holds it after Format ▸ Quote.
    private func fieldText(prefix: String, body: String, suffix: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: prefix + body + suffix)
        result.addAttribute(ChatTextInputAttributes.block, value: self.quoteAttribute(collapsed: false), range: NSRange(location: (prefix as NSString).length, length: (body as NSString).length))
        return result
    }

    /// The same quote after the field's collapse toggle: one placeholder carrying the body.
    private func collapsedFieldText(prefix: String, body: String, suffix: String) -> NSAttributedString {
        let result = NSMutableAttributedString(string: prefix)
        result.append(NSAttributedString(string: " ", attributes: [ChatTextInputAttributes.collapsedBlock: NSAttributedString(string: body)]))
        result.append(NSAttributedString(string: suffix))
        return result
    }

    /// The quote restored from entities (a text draft, a sent message opened for editing).
    private func entityFieldText(prefix: String, body: String, suffix: String, collapsed: Bool) -> NSAttributedString {
        let start = (prefix as NSString).length
        return chatInputStateStringWithAppliedEntities(prefix + body + suffix, entities: [
            MessageTextEntity(range: start ..< start + (body as NSString).length, type: .BlockQuote(isCollapsed: collapsed))
        ])
    }

    /// The deepest quote nesting in `content`, and the number of quotes at any level.
    private func quoteShape(_ content: ChatInputContent) -> (depth: Int, count: Int) {
        var depth = 0
        var count = 0
        for block in content.blocks {
            if case let .blockQuote(quote) = block {
                let inner = self.quoteShape(quote.content)
                depth = max(depth, 1 + inner.depth)
                count += 1 + inner.count
            }
        }
        return (depth, count)
    }

    private func documentQuoteShape(_ blocks: [Block]) -> (depth: Int, count: Int) {
        var depth = 0
        var count = 0
        for block in blocks {
            if case let .blockQuote(quote) = block {
                let inner = self.documentQuoteShape(quote.children)
                depth = max(depth, 1 + inner.depth)
                count += 1 + inner.count
            }
        }
        return (depth, count)
    }

    /// Plain field → rich editor → plain field → send, asserting one quote level at every step.
    private func assertOneQuoteThroughTheComposer(_ fieldText: NSAttributedString, collapsed: Bool, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
        let content = chatInputContent(from: fieldText)
        XCTAssertEqual(self.quoteShape(content).depth, 1, "\(name): field → content", file: file, line: line)
        XCTAssertEqual(self.quoteShape(content).count, 1, "\(name): field → content", file: file, line: line)

        // Opening the rich editor.
        let (document, media, emojiFiles) = documentMediaAndEmoji(fromChatInputContent: content)
        let editorShape = self.documentQuoteShape(document.blocks)
        XCTAssertEqual(editorShape.depth, 1, "\(name): content → editor", file: file, line: line)
        XCTAssertEqual(editorShape.count, 1, "\(name): content → editor", file: file, line: line)

        // The editor holds it (`RichTextAttachmentScreen` sets `editor.document` and reads it back on sync and send):
        // the canvas rebuilds the document from its boxes.
        let editor = RichTextEditorView(frame: CGRect(x: 0.0, y: 0.0, width: 320.0, height: 600.0))
        editor.document = document
        editor.layoutIfNeeded()
        let edited = editor.document
        XCTAssertEqual(self.documentQuoteShape(edited.blocks).depth, 1, "\(name): editor", file: file, line: line)
        XCTAssertEqual(self.documentQuoteShape(edited.blocks).count, 1, "\(name): editor", file: file, line: line)

        // Closing it: the editor's document back to the field.
        let back = chatInputContent(fromDocument: edited, media: media, emojiFiles: emojiFiles)
        XCTAssertEqual(back, content, "\(name): editor → content", file: file, line: line)
        let backField = chatInputContent(from: attributedString(from: back))
        XCTAssertEqual(backField, content, "\(name): content → field → content", file: file, line: line)

        // Sending, from the field and from the editor.
        for (source, sent) in [("field", content), ("editor", back)] {
            XCTAssertEqual(chatComposerSendRoute(content: sent, isNewMessage: true, sendWithoutFormatting: false), .textEntities, "\(name): \(source) send route", file: file, line: line)
            let messages = chatComposerTextMessages(effectiveInputText: expandedInputStateAttributedString(attributedString(from: sent)))
            let quotes = messages.pieces.flatMap { $0.entities }.filter {
                if case .BlockQuote = $0.type { return true }
                return false
            }
            XCTAssertEqual(quotes.map(\.type), [.BlockQuote(isCollapsed: collapsed)], "\(name): \(source) send entities", file: file, line: line)
        }
    }

    private let shapes: [(prefix: String, body: String, suffix: String)] = [
        ("Intro\n", "one\ntwo\nthree", "\nOutro"),
        ("", "one\ntwo\nthree", ""),
        ("Intro\n", "one", ""),
        ("", "one\ntwo", "\nOutro"),
    ]

    func testAnExpandedQuoteTypedInTheFieldKeepsOneLevel() {
        for shape in self.shapes {
            self.assertOneQuoteThroughTheComposer(self.fieldText(prefix: shape.prefix, body: shape.body, suffix: shape.suffix), collapsed: false, "typed \(shape)")
        }
    }

    func testACollapsedQuoteFromTheFieldsToggleKeepsOneLevel() {
        for shape in self.shapes {
            self.assertOneQuoteThroughTheComposer(self.collapsedFieldText(prefix: shape.prefix, body: shape.body, suffix: shape.suffix), collapsed: true, "toggled \(shape)")
        }
    }

    func testAQuoteRestoredFromEntitiesKeepsOneLevel() {
        for shape in self.shapes {
            for collapsed in [false, true] {
                self.assertOneQuoteThroughTheComposer(self.entityFieldText(prefix: shape.prefix, body: shape.body, suffix: shape.suffix, collapsed: collapsed), collapsed: collapsed, "entities collapsed=\(collapsed) \(shape)")
            }
        }
    }
}

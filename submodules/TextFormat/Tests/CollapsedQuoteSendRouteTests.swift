import XCTest
import UIKit
import TelegramCore
@testable import TextFormat

/// A quote collapsed in the composer is sent as a collapsed (expandable) message-entity blockquote,
/// `.BlockQuote(isCollapsed: true)`, like every other client sends it.
///
/// A collapsed quote of flat text (body paragraphs, no author) is entity-expressible like an expanded one,
/// so collapsing it keeps the dual-field composer on the legacy field and the message on the text route.
/// A collapsed quote the entity set cannot express (an author line, anything but body paragraphs inside)
/// takes the rich (InstantPage) path, which keeps the fold too (`CollapsedQuoteWireProbeTests`).
final class CollapsedQuoteSendRouteTests: XCTestCase {
    private func p(_ text: String) -> ChatInputBlock {
        return .paragraph(ChatInputParagraph(style: .body, runs: [ChatInputRun(text: text)]))
    }

    /// What the legacy field's collapse toggle (`ChatTextInputPanelNode.toggleQuoteCollapse`) leaves in
    /// the input text: one " " placeholder carrying the quote's text as `.collapsedBlock`.
    private func legacyCollapsedInput() -> NSAttributedString {
        let result = NSMutableAttributedString(string: "Intro\n")
        result.append(NSAttributedString(string: " ", attributes: [
            ChatTextInputAttributes.collapsedBlock: NSAttributedString(string: "one\ntwo\nthree")
        ]))
        return result
    }

    /// The text route's entities for `content`, as `ChatControllerNode.sendCurrentMessage` builds them.
    private func sentEntities(_ content: ChatInputContent) -> [MessageTextEntity] {
        let messages = chatComposerTextMessages(effectiveInputText: expandedInputStateAttributedString(attributedString(from: content)))
        XCTAssertEqual(messages.pieces.count, 1)
        return messages.pieces.first?.entities ?? []
    }

    func test_legacyCollapsedQuote_mapsToACollapsedBlockQuote() {
        let content = chatInputContent(from: legacyCollapsedInput())
        XCTAssertEqual(content.blocks, [
            p("Intro"),
            .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [p("one"), p("two"), p("three")]), collapsed: true)),
        ])
    }

    /// The composer keeps the legacy field (no latch to the native editor) and sends text + entities.
    func test_flatCollapsedQuote_isEntityExpressible_andSendsAsText() {
        let content = chatInputContent(from: legacyCollapsedInput())
        XCTAssertTrue(content.isEntityExpressible())
        XCTAssertEqual(chatComposerSendRoute(content: content, isNewMessage: true, sendWithoutFormatting: false), .textEntities)
    }

    func test_collapsedQuote_sendsACollapsedBlockQuoteEntity() {
        let content = chatInputContent(from: legacyCollapsedInput())
        let messages = chatComposerTextMessages(effectiveInputText: expandedInputStateAttributedString(attributedString(from: content)))
        XCTAssertEqual(messages.pieces.first?.text.string, "Intro\none\ntwo\nthree")
        XCTAssertEqual(sentEntities(content), [
            MessageTextEntity(range: 6 ..< 19, type: .BlockQuote(isCollapsed: true)),
        ])
    }

    func test_expandedQuote_sendsAnExpandedBlockQuoteEntity() {
        let content = ChatInputContent(blocks: [
            p("Intro"),
            .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [p("one"), p("two"), p("three")]), collapsed: false)),
        ])
        XCTAssertEqual(chatComposerSendRoute(content: content, isNewMessage: true, sendWithoutFormatting: false), .textEntities)
        XCTAssertEqual(sentEntities(content), [
            MessageTextEntity(range: 6 ..< 19, type: .BlockQuote(isCollapsed: false)),
        ])
    }

    /// A collapsed quote loaded back from its entities (a `.textEntities` draft restore, a sent message
    /// opened for editing) is the same flat collapsed quote, not a quote nested in a quote: the nested
    /// form is not entity-expressible, so it would latch the composer to the native editor and send rich.
    func test_collapsedQuoteReloadedFromEntities_isTheSameFlatCollapsedQuote() {
        let content = chatInputContent(from: legacyCollapsedInput())
        let sent = chatComposerTextMessages(effectiveInputText: expandedInputStateAttributedString(attributedString(from: content))).pieces[0]
        let reloaded = chatInputContent(from: chatInputStateStringWithAppliedEntities(sent.text.string, entities: sent.entities))
        XCTAssertEqual(reloaded, content)
        XCTAssertTrue(reloaded.isEntityExpressible())
        XCTAssertEqual(sentEntities(reloaded), sent.entities)
    }

    /// The entity blockquote holds one level of flat text and no author: a collapsed quote beyond that
    /// still needs the rich path.
    func test_collapsedQuoteTheEntitySetCannotExpress_staysRich() {
        let withAuthor = ChatInputContent(blocks: [
            .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [p("one")]), collapsed: true, author: [ChatInputRun(text: "Ada")])),
        ])
        let withHeading = ChatInputContent(blocks: [
            .blockQuote(ChatInputBlockQuote(content: ChatInputContent(blocks: [
                .paragraph(ChatInputParagraph(style: .heading1, runs: [ChatInputRun(text: "one")])),
            ]), collapsed: true)),
        ])
        XCTAssertFalse(withAuthor.isEntityExpressible())
        XCTAssertFalse(withHeading.isEntityExpressible())
        XCTAssertEqual(chatComposerSendRoute(content: withAuthor, isNewMessage: true, sendWithoutFormatting: false), .rich)
    }
}

import XCTest
import TelegramApi
import Postbox
@testable import TelegramCore

/// What survives a send: `blockQuote.collapsed` across `apiInputBlock()` → the wire → `init(apiBlock:)`.
///
/// This matters because a rich message's own page does NOT survive the send — the pending message
/// renders the client's `InstantPage`, and the confirmed one is rebuilt from what the server echoes
/// back (`RichTextMessageAttribute(apiRichMessage:)` in `StoreMessage_Telegram`). Anything the wire
/// drops therefore reappears as "it looked right until I sent it".
final class InstantPageBlockQuoteCollapsedWireTests: XCTestCase {
    /// `block` encoded to its API constructor, serialised, parsed back and decoded — the exact path a
    /// quote takes between the composer and the confirmed message.
    private func wireRoundTrip(_ block: InstantPageBlock) -> InstantPageBlock? {
        guard let apiBlock = block.apiInputBlock() else {
            return nil
        }
        let buffer = Buffer()
        apiBlock.serialize(buffer, true)
        guard let parsed = Api.parse(buffer) as? Api.PageBlock else {
            return nil
        }
        return InstantPageBlock(apiBlock: parsed)
    }

    private func collapsedState(_ block: InstantPageBlock?) -> Bool? {
        guard case let .blockQuote(_, _, collapsed) = block else {
            return nil
        }
        return collapsed
    }

    private func quote(paragraphs: [String], collapsed: Bool) -> InstantPageBlock {
        return .blockQuote(
            blocks: paragraphs.map { .paragraph(.plain($0)) },
            caption: .plain("Attribution"),
            collapsed: collapsed)
    }

    // MARK: The one shape that survives

    /// A quote of exactly ONE paragraph encodes as `pageBlockBlockquote`, which carries `flags.0`.
    func test_singleParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["a long enough quote to be worth collapsing"], collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    func test_singleParagraphQuoteKeepsNotCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["one line"], collapsed: false)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), false)
    }

    func test_multiParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let paragraphs = ["first line", "second line", "third line", "fourth line"]
        for collapsed in [true, false] {
            let sent = self.quote(paragraphs: paragraphs, collapsed: collapsed)
            XCTAssertEqual(self.wireRoundTrip(sent), sent)
        }
    }

    func test_singleNonParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = InstantPageBlock.blockQuote(
            blocks: [.heading(text: .plain("a heading"), level: 2)],
            caption: .plain("Attribution"),
            collapsed: true)
        XCTAssertEqual(self.wireRoundTrip(sent), sent)
    }

    func test_encoderUsesTheMultiBlockConstructorForMultipleParagraphs() {
        guard case .pageBlockBlockquote = self.quote(paragraphs: ["only"], collapsed: true).apiInputBlock() else {
            return XCTFail("a lone paragraph must take pageBlockBlockquote")
        }
        guard case .pageBlockBlockquoteBlocks = self.quote(paragraphs: ["one", "two"], collapsed: true).apiInputBlock() else {
            return XCTFail("more than one block must take pageBlockBlockquoteBlocks")
        }
    }
}

final class RichTypingDraftBlockGroupWireTests: XCTestCase {
    private func paragraph(_ text: String) -> Api.PageBlock {
        return .pageBlockParagraph(.init(text: .textPlain(.init(text: text))))
    }

    func test_groupMetadataIsScopedToStreamingDrafts() throws {
        let payload = Api.RichMessage.richMessage(.init(flags: 2, blocks: [
            self.paragraph("before"),
            .pageBlockGroup(.init(flags: 3, id: "footer", blocks: [self.paragraph("status"), self.paragraph("links")])),
            .pageBlockGroup(.init(flags: 0, id: nil, blocks: [])),
            .pageBlockGroup(.init(flags: 0, id: nil, blocks: [self.paragraph("anonymous")])),
            self.paragraph("after")
        ], photos: [], documents: []))
        let buffer = Buffer()
        payload.serialize(buffer, true)
        let parsed = try XCTUnwrap(Api.parse(buffer) as? Api.RichMessage)
        let (attribute, groups) = RichTextMessageAttribute.parseStreamingDraft(parsed)
        XCTAssertEqual(attribute.instantPage.blocks, [
            .paragraph(.plain("before")), .paragraph(.plain("status")), .paragraph(.plain("links")),
            .paragraph(.plain("anonymous")), .paragraph(.plain("after"))
        ])
        XCTAssertEqual(groups, [
            TypingDraftBlockGroup(id: "footer", noAnimate: true, blockRange: 1 ..< 3),
            TypingDraftBlockGroup(id: nil, noAnimate: false, blockRange: 3 ..< 4)
        ])
        let saved = RichTextMessageAttribute(apiRichMessage: parsed)
        XCTAssertEqual(saved.instantPage, attribute.instantPage)
        guard case let .inputRichMessage(input) = saved.apiInputRichMessage(users: []) else {
            return XCTFail("Expected a rich message")
        }
        XCTAssertEqual(input.blocks.count, 5)
        XCTAssertTrue(input.blocks.allSatisfy {
            if case .pageBlockParagraph = $0 { return true }
            return false
        })
    }

    func test_groupMetadataRoundTripsWithTheTypingDraftAttribute() {
        let groups = [TypingDraftBlockGroup(id: "footer", noAnimate: true, blockRange: 1 ..< 3)]
        let attribute = TypingDraftMessageAttribute(randomId: 4, canStop: true, keepOnStop: true, isStopped: false, blockGroups: groups)
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData()))
        XCTAssertEqual(TypingDraftMessageAttribute(decoder: decoder).blockGroups, groups)
    }
}

import XCTest
import TelegramApi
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
            caption: .empty,
            collapsed: collapsed)
    }

    // MARK: A lone paragraph: `pageBlockBlockquote`

    /// A quote of exactly ONE paragraph encodes as `pageBlockBlockquote`, the form older recipients
    /// understand, which carries `collapsed` in its `flags.0`.
    func test_singleParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["a long enough quote to be worth collapsing"], collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    func test_singleParagraphQuoteKeepsNotCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["one line"], collapsed: false)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), false)
    }

    // MARK: Every other shape: `pageBlockBlockquoteBlocks`

    /// Anything but a lone paragraph encodes as `pageBlockBlockquoteBlocks`, whose `flags.0` is
    /// `collapsed` too. A quote long enough to collapse (four lines and up is usually four Returns,
    /// not one wrapped sentence) takes this form, so it is the shape that matters most.
    func test_multiParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["first line", "second line", "third line", "fourth line"], collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    func test_multiParagraphQuoteKeepsNotCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["first line", "second line"], collapsed: false)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), false)
    }

    /// Not about paragraph COUNT — about the shape. A quote holding one heading takes the same
    /// constructor as a four-paragraph one.
    func test_singleNonParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = InstantPageBlock.blockQuote(
            blocks: [.heading(text: .plain("a heading"), level: 2)],
            caption: .empty,
            collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    /// The inner blocks and the caption travel unchanged beside the flag.
    func test_multiBlockQuoteKeepsItsBlocksAndCaptionAcrossTheWire() {
        let sent = InstantPageBlock.blockQuote(
            blocks: [.paragraph(.plain("one")), .heading(text: .plain("two"), level: 3)],
            caption: .plain("Ada"),
            collapsed: true)
        XCTAssertEqual(self.wireRoundTrip(sent), sent)
    }

    /// The encoder's fork, asserted directly, so a future edit that changes WHICH constructor is
    /// chosen shows up here rather than only as a changed flag above.
    func test_encoderPicksTheLegacyConstructorOnlyForALoneParagraph() {
        guard case .pageBlockBlockquote = self.quote(paragraphs: ["only"], collapsed: true).apiInputBlock() else {
            return XCTFail("a lone paragraph must take pageBlockBlockquote")
        }
        guard case let .pageBlockBlockquoteBlocks(data) = self.quote(paragraphs: ["one", "two"], collapsed: true).apiInputBlock() else {
            return XCTFail("more than one block must take pageBlockBlockquoteBlocks")
        }
        XCTAssertEqual(data.flags & (1 << 0), 1 << 0)
    }

    // MARK: `pageBlockGroup`

    /// This build has no model for a group, so it decodes as `.unsupported` (V2's "please update"
    /// pill) rather than failing the page.
    func test_groupDecodesAsUnsupported() {
        let group = Api.PageBlock.pageBlockGroup(Api.PageBlock.Cons_pageBlockGroup(
            flags: 0,
            id: nil,
            blocks: [.pageBlockParagraph(Api.PageBlock.Cons_pageBlockParagraph(text: .textPlain(Api.RichText.Cons_textPlain(text: "inside"))))]))
        XCTAssertEqual(InstantPageBlock(apiBlock: group), .unsupported)
    }
}

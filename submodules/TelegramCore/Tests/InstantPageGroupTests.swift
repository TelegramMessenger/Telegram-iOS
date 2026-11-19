import XCTest
import Postbox
import FlatBuffers
// The flatc-generated TelegramCore_* types live in this module, not in TelegramCore.
import FlatSerialization
import TelegramApi
@testable import TelegramCore

/// `pageBlockGroup#3382fa83 flags:# no_animate:flags.1?true id:flags.0?string blocks:Vector<PageBlock>`.
///
/// A group has no look of its own: parsing splices its children into the sequence it stands in, and keeps only
/// `InstantPage.noAnimatePaths`, the paths of the blocks a `no_animate` group held, for the streamed reveal. Those paths
/// must be the ones the V2 layout's `pathPrefix` reaches, which is the scheme `instantPageQuotableNodes` also uses
/// (the reply-quote node ids the renderer stamps), so the nested cases are checked against it.
final class InstantPageGroupTests: XCTestCase {
    // The groups' Api cases, parked with `pageBlockGroup` (`TELEGRAM_PAGE_BLOCK_GROUP_API`).
    #if TELEGRAM_PAGE_BLOCK_GROUP_API
    private func paragraph(_ text: String) -> Api.PageBlock {
        return .pageBlockParagraph(Api.PageBlock.Cons_pageBlockParagraph(text: .textPlain(Api.RichText.Cons_textPlain(text: text))))
    }

    private func group(noAnimate: Bool, id: String? = nil, _ blocks: [Api.PageBlock]) -> Api.PageBlock {
        var flags: Int32 = 0
        if id != nil {
            flags |= 1 << 0
        }
        if noAnimate {
            flags |= 1 << 1
        }
        return .pageBlockGroup(Api.PageBlock.Cons_pageBlockGroup(flags: flags, id: id, blocks: blocks))
    }

    /// Through the wire and back, then parsed the way a received rich message (and a streamed draft) is.
    private func page(_ blocks: [Api.PageBlock]) -> InstantPage? {
        let apiRichMessage = Api.RichMessage.richMessage(Api.RichMessage.Cons_richMessage(flags: 0, blocks: blocks, photos: [], documents: []))
        let buffer = Buffer()
        apiRichMessage.serialize(buffer, true)
        guard let parsed = Api.parse(buffer) as? Api.RichMessage else {
            return nil
        }
        return RichTextMessageAttribute(apiRichMessage: parsed).instantPage
    }

    private func nodePath(_ text: String, in page: InstantPage) -> [Int]? {
        return page.quotableNodes.first(where: { $0.flatText == text })?.id.blockPath
    }

    // MARK: Splicing

    func test_aGroupIsReplacedByItsChildren() {
        guard let page = self.page([self.paragraph("a"), self.group(noAnimate: false, id: "g", [self.paragraph("b"), self.paragraph("c")]), self.paragraph("d")]) else {
            return XCTFail("the page did not parse")
        }
        XCTAssertEqual(page.blocks, ["a", "b", "c", "d"].map { .paragraph(.plain($0)) })
        XCTAssertEqual(page.noAnimatePaths, [])
    }

    func test_aNoAnimateGroupMarksTheBlocksItHeld() {
        guard let page = self.page([self.paragraph("a"), self.group(noAnimate: true, [self.paragraph("b"), self.paragraph("c")]), self.paragraph("d")]) else {
            return XCTFail("the page did not parse")
        }
        XCTAssertEqual(page.blocks, ["a", "b", "c", "d"].map { .paragraph(.plain($0)) })
        XCTAssertEqual(page.noAnimatePaths, [[1], [2]])
    }

    /// A group inside a `no_animate` group is spliced too, and its blocks are marked whether or not it has the flag.
    func test_nestedGroupsAreSplicedAndInheritTheMark() {
        guard let page = self.page([
            self.group(noAnimate: true, [self.paragraph("a"), self.group(noAnimate: false, [self.paragraph("b")])]),
            self.group(noAnimate: false, [self.paragraph("c"), self.group(noAnimate: true, [self.paragraph("d")])])
        ]) else {
            return XCTFail("the page did not parse")
        }
        XCTAssertEqual(page.blocks, ["a", "b", "c", "d"].map { .paragraph(.plain($0)) })
        XCTAssertEqual(page.noAnimatePaths, [[0], [1], [3]])
    }

    /// Inside a quote, a details body and a list item, a block's path is its container's plus its index after
    /// splicing (a list item's blocks: the list's path plus `[item, block]`). These are the paths the V2 layout and
    /// the reply-quote node table give the same blocks.
    func test_groupsInsideContainersMarkTheLayoutsPaths() {
        let quote = Api.PageBlock.pageBlockBlockquoteBlocks(Api.PageBlock.Cons_pageBlockBlockquoteBlocks(flags: 0, blocks: [
            self.paragraph("quoted"),
            self.group(noAnimate: true, [self.paragraph("quoted later")])
        ], caption: .textEmpty))
        let details = Api.PageBlock.pageBlockDetails(Api.PageBlock.Cons_pageBlockDetails(flags: 1 << 0, blocks: [
            self.group(noAnimate: true, [self.paragraph("inside details")])
        ], title: .textPlain(Api.RichText.Cons_textPlain(text: "Details"))))
        let list = Api.PageBlock.pageBlockList(Api.PageBlock.Cons_pageBlockList(items: [
            .pageListItemText(Api.PageListItem.Cons_pageListItemText(flags: 0, text: .textPlain(Api.RichText.Cons_textPlain(text: "first item")))),
            .pageListItemBlocks(Api.PageListItem.Cons_pageListItemBlocks(flags: 0, blocks: [
                self.paragraph("second item"),
                self.group(noAnimate: true, [self.paragraph("in a list item")])
            ]))
        ]))
        guard let page = self.page([quote, details, list]) else {
            return XCTFail("the page did not parse")
        }
        XCTAssertEqual(page.noAnimatePaths, [[0, 1], [1, 0], [2, 1, 1]])
        XCTAssertEqual(self.nodePath("quoted later", in: page), [0, 1])
        XCTAssertEqual(self.nodePath("inside details", in: page), [1, 0])
        XCTAssertEqual(self.nodePath("in a list item", in: page), [2, 1, 1])
        for text in ["quoted", "Details", "first item", "second item"] {
            guard let path = self.nodePath(text, in: page) else {
                XCTFail("no node for \(text)")
                continue
            }
            XCTAssertFalse(page.noAnimatePaths.contains(path), text)
        }
    }

    /// A cover holds exactly one block, so a group there is replaced by its lone child, or unsupported.
    func test_aGroupStandingForOneBlockTakesItsLoneChild() {
        let lone = Api.PageBlock.pageBlockCover(Api.PageBlock.Cons_pageBlockCover(cover: self.group(noAnimate: true, [self.paragraph("cover")])))
        let two = Api.PageBlock.pageBlockCover(Api.PageBlock.Cons_pageBlockCover(cover: self.group(noAnimate: false, [self.paragraph("a"), self.paragraph("b")])))
        XCTAssertEqual(InstantPageBlock(apiBlock: lone), .cover(.paragraph(.plain("cover"))))
        XCTAssertEqual(InstantPageBlock(apiBlock: two), .cover(.unsupported))
    }
    #endif

    // MARK: Storage

    private func markedPage() -> InstantPage {
        return InstantPage(blocks: ["a", "b", "c"].map { .paragraph(.plain($0)) }, rawMedia: [:], isComplete: true, rtl: false, url: "", views: nil, noAnimatePaths: [[1], [2, 0, 3], [2]])
    }

    func test_theMarksSurvivePostbox() {
        let page = self.markedPage()
        let encoder = PostboxEncoder()
        page.encode(encoder)
        let decoded = InstantPage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded.noAnimatePaths, page.noAnimatePaths)
        XCTAssertEqual(decoded.blocks, page.blocks)
    }

    func test_theMarksSurviveFlatBuffers() throws {
        let page = self.markedPage()
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = page.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var byteBuffer = ByteBuffer(data: builder.data)
        let object: TelegramCore_InstantPage = FlatBuffers_getRoot(byteBuffer: &byteBuffer)
        let decoded = try InstantPage(flatBuffersObject: object)
        XCTAssertEqual(decoded.noAnimatePaths, page.noAnimatePaths)
        XCTAssertEqual(decoded.blocks, page.blocks)
    }

    /// A page stored before the field existed, or without marks, decodes with none.
    func test_aPageWithoutMarksDecodesWithNone() {
        let page = InstantPage(blocks: [.paragraph(.plain("a"))], rawMedia: [:], isComplete: true, rtl: false, url: "", views: nil)
        let encoder = PostboxEncoder()
        page.encode(encoder)
        let decoded = InstantPage(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(decoded.noAnimatePaths, [])
    }

    /// The marks steer an animation, not content: a page that differs only in them is the same page, so a bubble does
    /// not crossfade over it.
    func test_theMarksAreNotPartOfEquality() {
        let marked = self.markedPage()
        let unmarked = InstantPage(blocks: marked.blocks, rawMedia: [:], isComplete: true, rtl: false, url: "", views: nil)
        XCTAssertEqual(marked, unmarked)
    }
}

import Foundation
import XCTest
import Postbox
@testable import TelegramCore

final class PageContractTests: XCTestCase {
    private let url = "https://example.org/article"

    private func encoded(_ value: PostboxCoding) -> Data {
        let encoder = PostboxEncoder()
        value.encode(encoder)
        return encoder.makeData()
    }

    private func decoder(_ data: Data) -> PostboxDecoder {
        PostboxDecoder(buffer: MemoryBuffer(data: data))
    }

    private func user(_ id: Int64) -> PeerId {
        PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
    }

    private func mention(_ text: String, _ id: Int64) -> RichText {
        .textMentionName(text: .plain(text), peerId: id)
    }

    private func file(_ id: MediaId, mimeType: String) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: id.id),
            previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: mimeType, size: 12, attributes: [], alternativeRepresentations: []
        )
    }

    private func webpage(_ page: InstantPage) -> TelegramMediaWebpageLoadedContent {
        TelegramMediaWebpageLoadedContent(
            url: url, displayUrl: "example.org", hash: 19, type: nil, websiteName: nil,
            title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil,
            duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false,
            image: nil, file: nil, story: nil, attributes: [], instantPage: page
        )
    }

    func testPageBlocksMediaAndReferencesSurviveBothStorageFormats() throws {
        initializeAccountManagement()
        let photoId = MediaId(namespace: Namespaces.Media.CloudImage, id: 21)
        let videoId = MediaId(namespace: Namespaces.Media.CloudFile, id: 22)
        let audioId = MediaId(namespace: Namespaces.Media.CloudFile, id: 23)
        let documentId = MediaId(namespace: Namespaces.Media.CloudFile, id: 9_007_199_254_740_993)
        let missingId = MediaId(namespace: Namespaces.Media.CloudFile, id: 99)
        let webpageId = MediaId(namespace: Namespaces.Media.CloudWebpage, id: 30)
        let image = TelegramMediaImage(imageId: photoId, representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let media: [MediaId: EngineMedia] = [
            photoId: .image(image), videoId: .file(file(videoId, mimeType: "video/mp4")),
            audioId: .file(file(audioId, mimeType: "audio/mpeg")), documentId: .file(file(documentId, mimeType: "application/pdf"))
        ]
        let caption = InstantPageCaption(text: .plain("Caption"), credit: .textCustomEmoji(fileId: 501, alt: "★"))
        let photo = InstantPageBlock.image(id: photoId, caption: caption, url: url, webpageId: webpageId, spoiler: true)
        let document = InstantPageBlock.document(id: documentId, caption: caption)
        let dimensions = PixelDimensions(width: 301, height: 207)
        let rows = [InstantPageTableRow(cells: [
            InstantPageTableCell(text: .textCustomEmoji(fileId: 502, alt: "◆"), header: true, alignment: .right, verticalAlignment: .middle, colspan: 2, rowspan: 3),
            InstantPageTableCell(text: nil, header: false, alignment: .center, verticalAlignment: .bottom, colspan: 1, rowspan: 1)
        ])]
        let articles = [
            InstantPageRelatedArticle(url: url + "/next", webpageId: webpageId, title: "Next", description: "Article", photoId: photoId, author: "Ada", date: 43),
            InstantPageRelatedArticle(url: url + "/other", webpageId: webpageId, title: nil, description: nil, photoId: nil, author: nil, date: nil)
        ]
        let profile = InstantPageButton(text: mention("Profile", 44), action: .openUserProfile(peerId: user(45)), color: .danger, isLink: true)
        let blocks: [InstantPageBlock] = [
            .unsupported,
            .title(.plain("Title")),
            .subtitle(.plain("Subtitle")),
            .authorDate(author: mention("Author", 41), date: 123),
            .header(.plain("Header")),
            .subheader(.plain("Subheader")),
            .paragraph(.concat([.plain("Opening "), mention("Ada", 42)])),
            .preformatted(text: .plain("print(1)"), language: "swift"),
            .footer(.plain("Footer")),
            .divider,
            .anchor("intro"),
            .list(items: [.unknown, .text(.plain("unchecked"), "a", false), .blocks([photo], "b", true), .text(.plain("plain"), nil, nil)], ordered: true),
            .blockQuote(blocks: [.paragraph(.plain("Quoted"))], caption: mention("Source", 43), collapsed: false),
            .pullQuote(text: .plain("Quote"), caption: .plain("Attribution")),
            photo,
            .video(id: videoId, caption: caption, autoplay: true, loop: false, spoiler: true),
            .cover(.details(title: .plain("Cover"), blocks: [document], expanded: true)),
            .webEmbed(url: url + "/embed", html: "<p>Embed</p>", dimensions: dimensions, caption: caption, stretchToWidth: true, allowScrolling: false, coverId: photoId),
            .postEmbed(url: url + "/post", webpageId: webpageId, avatarId: photoId, author: "Ada", date: 456, blocks: [.paragraph(.plain("Embedded"))], caption: caption),
            .collage(items: [.audio(id: audioId, caption: caption), .image(id: missingId, caption: caption, url: nil, webpageId: nil, spoiler: false)], caption: caption),
            .slideshow(items: [photo, .video(id: missingId, caption: caption, autoplay: false, loop: true, spoiler: false)], caption: caption),
            .channelBanner(nil),
            .audio(id: missingId, caption: caption),
            .kicker(.plain("Kicker")),
            .table(title: .plain("Table"), rows: rows, bordered: true, striped: false, compact: true),
            .details(title: .plain("Details"), blocks: [document], expanded: false),
            .relatedArticles(title: .plain("Related"), articles: articles),
            .map(latitude: 41.25, longitude: -71.5, zoom: 9, dimensions: dimensions, caption: caption),
            .heading(text: .plain("Heading"), level: 4),
            .formula(latex: "x^2"),
            .thinking(.plain("Working")),
            .buttonRow(alignment: .right, buttons: [profile]),
            document
        ]
        let paths: Set<[Int]> = [[11, 2, 0], [25, 0]]
        let page = InstantPage(blocks: blocks, media: media, isComplete: false, rtl: true, url: url, views: 73, noAnimatePaths: paths)
        for (tag, block) in blocks.enumerated() {
            let bytes = encoded(block)
            XCTAssertEqual(decoder(bytes).decodeOptionalInt32ForKey("r"), Int32(tag))
            XCTAssertEqual(InstantPageBlock(decoder: decoder(bytes)), block, "Postbox discriminator \(tag)")
        }

        let postboxBytes = encoded(page)
        let rawPostbox = decoder(postboxBytes)
        XCTAssertEqual(rawPostbox.decodeInt32ArrayForKey("nap"), [3, 11, 2, 0, 2, 25, 0])
        XCTAssertEqual(rawPostbox.decodeOptionalInt32ForKey("c"), 0)
        XCTAssertEqual(rawPostbox.decodeOptionalInt32ForKey("r"), 1)
        XCTAssertEqual(rawPostbox.decodeOptionalInt32ForKey("v"), 73)
        let postbox = InstantPage(decoder: decoder(postboxBytes))

        let webpageBytes = encoded(webpage(page))
        XCTAssertFalse(try XCTUnwrap(decoder(webpageBytes).decodeDataForKey("ipd")).isEmpty)
        let stored = try XCTUnwrap(TelegramMediaWebpageLoadedContent(decoder: decoder(webpageBytes)).instantPage)
        let flat = try XCTUnwrap(stored._wrapped)
        XCTAssertEqual(flat.blocksCount, 33)
        XCTAssertEqual(flat.mediaCount, 4)
        XCTAssertEqual(flat.blocks(at: 0)?.valueType, .instantpageblockUnsupported)
        XCTAssertEqual(flat.blocks(at: 32)?.valueType, .instantpageblockDocument)
        XCTAssertEqual(flat.noAnimatePaths, [3, 11, 2, 0, 2, 25, 0])
        for accessor in [InstantPage.Accessor(page), stored] {
            XCTAssertEqual(Set(accessor.media.map { $0.0 }), Set([photoId, videoId, audioId, documentId]))
            XCTAssertEqual(accessor.url, url)
            XCTAssertEqual(accessor.views, 73)
            XCTAssertFalse(accessor.isComplete)
            XCTAssertTrue(accessor.rtl)
        }

        for restored in [postbox, try InstantPage(flatBuffersObject: flat)] {
            XCTAssertEqual(restored.blocks, blocks)
            XCTAssertEqual(restored.noAnimatePaths, paths)
            XCTAssertEqual(restored.allMedia().compactMap(\.id), [photoId, photoId, videoId, documentId, audioId, photoId, documentId, documentId])
            XCTAssertEqual(restored.referencedUserIds, [41, 42, 43, 45, 44].map(user))
            XCTAssertEqual(restored.customEmojiFileIds, [501, 502])
            XCTAssertEqual(restored.plainText, "Opening Ada\nprint(1)\nQuoted")
            guard case let .file(document)? = restored.media[documentId] else {
                XCTFail("Document missing from media index")
                continue
            }
            XCTAssertEqual(document.mimeType, "application/pdf")
            XCTAssertEqual(document.size, 12)
        }
    }

    func testLegacyPostboxListQuoteAndCaptionRecords() {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(11, forKey: "r")
        encoder.encodeInt32(1, forKey: "o")
        encoder.encodeObjectArray([RichText.plain("first"), .bold(.plain("second"))], forKey: "l")
        XCTAssertEqual(InstantPageBlock(decoder: decoder(encoder.makeData())), .list(items: [
            .text(.plain("first"), nil, nil), .text(.bold(.plain("second")), nil, nil)
        ], ordered: true))

        let quote = PostboxEncoder()
        quote.encodeInt32(12, forKey: "r")
        quote.encodeObject(RichText.plain("Legacy quote"), forKey: "t")
        quote.encodeObject(RichText.plain("Credit"), forKey: "c")
        XCTAssertEqual(InstantPageBlock(decoder: decoder(quote.makeData())), .blockQuote(
            blocks: [.paragraph(.plain("Legacy quote"))], caption: .plain("Credit"), collapsed: nil
        ))

        let legacyImage = PostboxEncoder()
        legacyImage.encodeInt32(14, forKey: "r")
        legacyImage.encodeInt32(Namespaces.Media.CloudImage, forKey: "i.n")
        legacyImage.encodeInt64(9_007_199_254_740_993, forKey: "i.i")
        legacyImage.encodeObject(RichText.plain("Old caption"), forKey: "c")
        XCTAssertEqual(InstantPageBlock(decoder: decoder(legacyImage.makeData())), .image(
            id: MediaId(namespace: Namespaces.Media.CloudImage, id: 9_007_199_254_740_993),
            caption: InstantPageCaption(text: .plain("Old caption"), credit: .empty), url: nil, webpageId: nil, spoiler: false
        ))
    }

    func testRawPostboxListStatesAndTableAlignments() {
        let entries: [(InstantPageListItem, Int32, Int32?)] = [
            (.unknown, 0, nil), (.text(.plain("open"), "1", false), 1, 1),
            (.blocks([.divider], "2", true), 2, 2), (.text(.plain("plain"), nil, nil), 1, nil)
        ]
        for (item, discriminator, checked) in entries {
            let bytes = encoded(item)
            XCTAssertEqual(decoder(bytes).decodeInt32ForKey("r", orElse: 0), discriminator)
            XCTAssertEqual(decoder(bytes).decodeOptionalInt32ForKey("ck"), checked)
            XCTAssertEqual(InstantPageListItem(decoder: decoder(bytes)), item)
        }
        let cell = InstantPageTableCell(text: nil, header: true, alignment: .right, verticalAlignment: .bottom, colspan: 4, rowspan: 5)
        let bytes = encoded(cell)
        let raw = decoder(bytes)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("h"), 1)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("ha"), 2)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("va"), 2)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("sc"), 4)
        XCTAssertEqual(raw.decodeOptionalInt32ForKey("sr"), 5)
        XCTAssertEqual(InstantPageTableCell(decoder: decoder(bytes)), cell)
    }
}

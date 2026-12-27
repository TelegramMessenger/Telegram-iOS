import XCTest
import Postbox
@testable import TelegramCore

final class InputInstantPageContracts: XCTestCase {
    private let zero = ChatInputSize(width: 0, height: 0)
    private let empty = InstantPageCaption(text: .empty, credit: .empty)

    private func runs(_ text: String) -> [ChatInputRun] { [.init(text: text)] }

    func testRunBoundariesWrapperOrderAndInlineEntities() {
        let style = ChatInputInlineAttributes(bold: true, italic: true, monospace: true, strikethrough: true, underline: true, spoiler: true)
        let input: [ChatInputRun] = [
            .init(text: "A"), .init(text: "B"), .init(text: "C", attributes: style),
            .init(text: "D", attributes: .init(entity: .mention(PeerId(42)))),
            .init(text: "E", attributes: .init(entity: .url("https://example.org"))),
            .init(text: "F", attributes: .init(entity: .date(101))),
            .init(text: "G", attributes: .init(entity: .customEmoji(fileId: 77, file: nil, enableAnimation: true)))
        ]
        let expected = RichText.concat([
            .plain("A"), .plain("B"), .textSpoiler(text: .underline(.strikethrough(.fixed(.italic(.bold(.plain("C"))))))),
            .textMentionName(text: .plain("D"), peerId: 42),
            .url(text: .plain("E"), url: "https://example.org", webpageId: nil),
            .textDate(text: .plain("F"), date: 101, format: nil), .textCustomEmoji(fileId: 77, alt: "G")
        ])
        XCTAssertEqual(richText(from: input), expected)
        XCTAssertEqual(chatInputRuns(fromRichText: expected), input)
        XCTAssertEqual(chatInputRuns(fromRichText: .textMentionName(text: .plain("X"), peerId: 0)), runs("X"))
        let group = PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(42))
        XCTAssertEqual(richText(from: [.init(text: "group", attributes: .init(entity: .mention(group)))]), .plain("group"))
        XCTAssertEqual(chatInputRuns(fromRichText: .marked(.plain("marked"))), runs("marked"))
        XCTAssertEqual(chatInputRuns(fromRichText: .bold(.empty)), [.init(text: "", attributes: .init(bold: true))])
    }

    func testFormulaOnlyPromotesUnspoiledBodyOutsideLists() {
        let formula = ChatInputRun(text: "x", attributes: .init(formula: "x"))
        let hidden = ChatInputRun(text: "x", attributes: .init(spoiler: true, formula: "x"))
        let content = ChatInputContent(blocks: [
            .paragraph(.init(runs: [formula])), .paragraph(.init(runs: [hidden])),
            .paragraph(.init(style: .heading2, runs: [formula])),
            .paragraph(.init(list: .init(marker: .bullet, level: 0), runs: [formula])),
            .paragraph(.init(runs: []))
        ])
        let page = instantPage(from: content)
        XCTAssertTrue(page.isComplete)
        XCTAssertFalse(page.rtl)
        XCTAssertEqual(page.url, "")
        XCTAssertNil(page.views)
        XCTAssertEqual(page.blocks, [
            .formula(latex: "x"), .paragraph(.textSpoiler(text: .formula(latex: "x"))),
            .heading(text: .formula(latex: "x"), level: 2),
            .list(items: [.text(.formula(latex: "x"), nil, nil)], ordered: false), .paragraph(.empty)
        ])
        XCTAssertEqual(chatInputContent(fromInstantPage: page), content)
        XCTAssertNil(standaloneFormulaLatex(from: .init(runs: [.init(text: "", attributes: .init(formula: ""))])))
    }

    func testHeadingListConflictAdvancesAndSplitsConsecutiveRuns() {
        let bullet = ChatInputListMembership(marker: .bullet, level: 2)
        let page = instantPage(from: .init(blocks: [
            .paragraph(.init(list: bullet, runs: runs("a"))), .paragraph(.init(list: bullet, runs: runs("b"))),
            .paragraph(.init(style: .heading1, list: bullet, runs: runs("title"))),
            .paragraph(.init(list: .init(marker: .ordered, level: 1), runs: runs("c"))),
            .paragraph(.init(style: .heading3, runs: runs("end")))
        ]))
        XCTAssertEqual(page.blocks, [
            .list(items: [.text(.plain("a"), nil, nil), .text(.plain("b"), nil, nil)], ordered: false),
            .heading(text: .plain("title"), level: 1),
            .list(items: [.text(.plain("c"), nil, nil)], ordered: true),
            .heading(text: .plain("end"), level: 3)
        ])
        guard case let .paragraph(first) = chatInputContent(fromInstantPage: page).blocks.first else { return XCTFail() }
        XCTAssertEqual(first.list, .init(marker: .bullet, level: 0))
    }

    func testNestedListChecksOnlyFirstParagraphAndClampsForeignHeadings() {
        let blocks = chatInputBlocks(fromInstantPageBlocks: [
            .heading(text: .plain("before"), level: -1),
            .list(items: [.unknown, .blocks([
                .paragraph(.plain("a")), .list(items: [.text(.plain("b"), nil, nil)], ordered: false),
                .paragraph(.plain("c")), .heading(text: .plain("end"), level: 8)
            ], nil, false)], ordered: true), .divider
        ])
        XCTAssertEqual(blocks, [
            .paragraph(.init(style: .heading1, runs: runs("before"))),
            .paragraph(.init(list: .init(marker: .checklist, level: 0, checked: false), runs: runs("a"))),
            .paragraph(.init(list: .init(marker: .bullet, level: 1), runs: runs("b"))),
            .paragraph(.init(list: .init(marker: .ordered, level: 0), runs: runs("c"))),
            .paragraph(.init(style: .heading3, runs: runs("end")))
        ])
    }

    func testNestedQuoteCaptionsAndCodeLanguageNormalization() {
        let child = ChatInputContent(blocks: [
            .pullQuote(.init(runs: runs("quote"), author: runs("Ada"))),
            .code(.init(language: "  objective c ", runs: runs("code"))), .code(.init(language: "  "))
        ])
        let quote = ChatInputBlock.blockQuote(.init(content: child, collapsed: true, author: runs("Lin")))
        let page = instantPage(from: .init(blocks: [.details(.init(content: .init(blocks: [quote]), title: runs("open"), expanded: false))]))
        XCTAssertEqual(page.blocks, [.details(title: .plain("open"), blocks: [
            .blockQuote(blocks: [
                .pullQuote(text: .plain("quote"), caption: .italic(.bold(.plain("Ada")))),
                .preformatted(text: .plain("code"), language: "objective c"),
                .preformatted(text: .empty, language: nil)
            ], caption: .bold(.plain("Lin")), collapsed: true)
        ], expanded: false)])
        guard case let .details(details) = chatInputContent(fromInstantPage: page).blocks.first,
              case let .blockQuote(restored) = details.content.blocks.first else { return XCTFail() }
        XCTAssertTrue(restored.collapsed)
        XCTAssertFalse(details.expanded)
        XCTAssertEqual(restored.author, runs("Lin"))
        XCTAssertEqual(restored.content.blocks.first, child.blocks.first)
    }

    func testInlineAndRowButtonsPreserveIndependentLinkAndColorFlags() {
        let button = ChatInputButton(label: runs("site"), action: .url("https://example.org"), color: .danger, isLink: true)
        let wire = InstantPageButton(text: .plain("site"), action: .url("https://example.org"), color: .danger, isLink: true)
        let content = ChatInputContent(blocks: [
            .buttonRow(.init(buttons: [button])),
            .paragraph(.init(runs: [.init(text: "\u{FFFC}", attributes: .init(entity: .button(button)))]))
        ])
        let page = instantPage(from: content)
        XCTAssertEqual(page.blocks, [.buttonRow(alignment: .justify, buttons: [wire]), .paragraph(.textButton(wire))])
        XCTAssertEqual(chatInputContent(fromInstantPage: page), content)
    }

    private var photo: TelegramMediaImage {
        TelegramMediaImage(imageId: .init(namespace: Namespaces.Media.CloudImage, id: 11), representations: [
            .init(dimensions: .init(width: 320, height: 160), resource: LocalFileMediaResource(fileId: 8), progressiveSizes: [], immediateThumbnailData: nil)
        ], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    }

    private var file: TelegramMediaFile {
        TelegramMediaFile(fileId: .init(namespace: Namespaces.Media.CloudFile, id: 12), partialReference: nil,
            resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
            mimeType: "video/mp4", size: 800, attributes: [], alternativeRepresentations: [])
    }

    func testSingleMediaResolvesIdsAndRecomputesSize() {
        let image = photo
        let movie = file
        let caption = InstantPageCaption(text: .plain("title"), credit: .empty)
        let cases: [(Media, ChatInputMediaKind, InstantPageBlock, ChatInputSize)] = [
            (image, .image, .image(id: image.imageId, caption: caption, url: nil, webpageId: nil, spoiler: true), .init(width: 320, height: 160)),
            (movie, .video, .video(id: movie.fileId, caption: caption, autoplay: false, loop: false, spoiler: true), zero),
            (movie, .audio, .audio(id: movie.fileId, caption: caption), zero),
            (movie, .document, .document(id: movie.fileId, caption: caption), zero)
        ]
        for (media, kind, wire, size) in cases {
            let item = ChatInputMediaItem(media: media, kind: kind, naturalSize: .init(width: 5, height: 8), isSpoiler: true)
            let input = ChatInputMedia(items: [item], displayWidth: 99, alignment: .right, caption: runs("title"))
            let page = instantPage(from: .init(blocks: [.media(input)]))
            XCTAssertEqual(page.blocks, [wire])
            XCTAssertEqual(chatInputBlocks(fromInstantPageBlocks: [wire]), [])
            let expected = ChatInputMediaItem(media: media, kind: kind, naturalSize: size, isSpoiler: kind == .image || kind == .video)
            XCTAssertEqual(chatInputContent(fromInstantPage: page).blocks, [.media(.init(items: [expected], caption: runs("title")))])
        }
    }

    func testGroupPreservesOrderSpoilersAndSharedCaption() {
        let image = photo
        let movie = file
        let map = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
        let items: [ChatInputMediaItem] = [
            .init(media: image, kind: .image, naturalSize: zero, isSpoiler: true),
            .init(media: movie, kind: .audio, naturalSize: zero),
            .init(media: map, kind: .location, naturalSize: zero),
            .init(media: movie, kind: .video, naturalSize: zero)
        ]
        let inner: [InstantPageBlock] = [
            .image(id: image.imageId, caption: empty, url: nil, webpageId: nil, spoiler: true),
            .video(id: movie.fileId, caption: empty, autoplay: false, loop: false, spoiler: false)
        ]
        let caption = InstantPageCaption(text: .plain("title"), credit: .empty)
        for mode in [ChatInputMediaDisplayMode.mosaic, .slideshow] {
            let group = ChatInputMedia(items: items, displayMode: mode, caption: runs("title"))
            let page = instantPage(from: .init(blocks: [.media(group)]))
            let wire: InstantPageBlock = mode == .mosaic ? .collage(items: inner, caption: caption) : .slideshow(items: inner, caption: caption)
            XCTAssertEqual(page.blocks, [wire])
            XCTAssertEqual(chatInputBlocks(fromInstantPageBlocks: [wire]), [])
            guard case let .media(restored) = chatInputContent(fromInstantPage: page).blocks.first else { return XCTFail() }
            XCTAssertEqual(restored.displayMode, mode)
            XCTAssertEqual(restored.caption, runs("title"))
            XCTAssertEqual(restored.items.map { $0.kind }, [.image, .video])
            XCTAssertEqual(restored.items.map { $0.isSpoiler }, [true, false])
            XCTAssertEqual(restored.items.map { $0.naturalSize }, [.init(width: 320, height: 160), zero])
            XCTAssertTrue((restored.items.first?.media as? TelegramMediaImage) === image)
            XCTAssertTrue((restored.items.last?.media as? TelegramMediaFile) === movie)
        }
        let partial = chatInputBlocks(fromInstantPageBlocks: [.collage(items: inner + [.divider], caption: empty)], media: [movie.fileId: movie])
        XCTAssertEqual(partial, [.media(.init(items: [items[3]]))])
    }

    func testLocationUsesFallbackDimensionsAndNoMediaReference() {
        let map = TelegramMediaMap(latitude: 1.25, longitude: -2.5, heading: nil, accuracyRadius: nil, venue: nil)
        let location = ChatInputMedia(media: map, kind: .location, naturalSize: zero)
        let sized = ChatInputMedia(media: map, kind: .location, naturalSize: .init(width: 200, height: 180))
        let page = instantPage(from: .init(blocks: [
            .media(location), .media(sized), .media(.init(media: map, kind: .image, naturalSize: zero)),
            .media(.init(media: photo, kind: .location, naturalSize: zero))
        ]))
        let foreignId = MediaId(namespace: Namespaces.Media.CloudImage, id: 31)
        let foreign = InstantPageBlock.image(id: foreignId, caption: empty, url: nil, webpageId: nil, spoiler: false)
        let decoded = chatInputBlocks(fromInstantPageBlocks: [foreign], media: [foreignId: map])
        XCTAssertEqual(decoded, [.media(.init(media: map, kind: .image, naturalSize: zero))])
        XCTAssertTrue(page.rawMedia.isEmpty)
        XCTAssertEqual(page.blocks, [
            .map(latitude: 1.25, longitude: -2.5, zoom: 15, dimensions: .init(width: 600, height: 300), caption: empty),
            .map(latitude: 1.25, longitude: -2.5, zoom: 15, dimensions: .init(width: 200, height: 180), caption: empty)
        ])
        XCTAssertEqual(chatInputContent(fromInstantPage: page).blocks, [.media(location), .media(location)])
    }

    func testTableNormalizesAlignmentAndInfersColumnsFromSpans() {
        let cells: [ChatInputTableCell] = [
            .init(runs: runs("a"), horizontalAlignment: .justified, verticalAlignment: .top, isHeader: true, colspan: 2, rowspan: 3),
            .init(runs: runs("b"), horizontalAlignment: .center, verticalAlignment: .middle),
            .init(runs: runs("c"), horizontalAlignment: .right, verticalAlignment: .bottom)
        ]
        let table = ChatInputTable(rows: [.init(height: 99, cells: cells)], compact: true, bordered: false)
        let page = instantPage(from: .init(blocks: [.table(table)]))
        let row = InstantPageTableRow(cells: [
            .init(text: .plain("a"), header: true, alignment: .left, verticalAlignment: .top, colspan: 2, rowspan: 3),
            .init(text: .plain("b"), header: false, alignment: .center, verticalAlignment: .middle, colspan: 1, rowspan: 1),
            .init(text: .plain("c"), header: false, alignment: .right, verticalAlignment: .bottom, colspan: 1, rowspan: 1)
        ])
        XCTAssertEqual(page.blocks, [.table(title: .empty, rows: [row], bordered: false, striped: false, compact: true)])
        let malformed = InstantPageTableRow(cells: [
            .init(text: nil, header: false, alignment: .left, verticalAlignment: .top, colspan: 0, rowspan: -1)
        ])
        let restored = chatInputBlocks(fromInstantPageBlocks: [.table(title: .empty, rows: [row, malformed], bordered: false, striped: true, compact: true)])
        var normalized = cells
        normalized[0].horizontalAlignment = .left
        let rows: [ChatInputTableRow] = [.init(cells: normalized), .init(cells: [.init(horizontalAlignment: .left)])]
        XCTAssertEqual(restored, [.table(.init(columns: Array(repeating: .init(width: 0), count: 4), rows: rows, compact: true, bordered: false))])
    }
}

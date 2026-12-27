import XCTest
import Postbox
@testable import TelegramCore

final class ComposerContracts: XCTestCase {
    func testStructuralEdits() throws {
        try replay("composer", evaluate: observeComposer)
    }
}

extension ComposerContracts {
    func testResolvingCustomEmojiTraversesEveryContainerWithoutReplacingExistingFiles() throws {
        func file(_ id: Int64) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/png", size: 800, attributes: [], alternativeRepresentations: [])
        }
        let existing = file(12)
        func emoji(_ id: Int64, _ file: TelegramMediaFile? = nil) -> ChatInputRun {
            ChatInputRun(text: "🪐", attributes: ChatInputInlineAttributes(bold: true, entity: .customEmoji(fileId: id, file: file, enableAnimation: id % 2 == 0)))
        }
        func child(_ id: Int64) -> ChatInputContent {
            ChatInputContent(blocks: [.paragraph(ChatInputParagraph(runs: [emoji(id)]))])
        }
        let label = ChatInputButton(label: [emoji(11)])
        let inline = ChatInputRun(text: "tap", attributes: ChatInputInlineAttributes(entity: .button(label)))
        let untouched = [ChatInputRun(text: "plain"), ChatInputRun(text: "link", attributes: ChatInputInlineAttributes(entity: .url("url")))]
        let input = ChatInputContent(blocks: [
            .paragraph(ChatInputParagraph(runs: [emoji(1), emoji(1), emoji(12, existing), inline, emoji(13)] + untouched)),
            .code(ChatInputCode(language: "rust", runs: [emoji(2)])),
            .media(ChatInputMedia(items: [], caption: [emoji(3)])),
            .table(ChatInputTable(rows: [ChatInputTableRow(cells: [ChatInputTableCell(runs: [emoji(4)])])])),
            .pullQuote(ChatInputPullQuote(runs: [emoji(5)], author: [emoji(6)])),
            .blockQuote(ChatInputBlockQuote(content: child(7), collapsed: true, author: [emoji(8)])),
            .details(ChatInputDetails(content: child(9), title: [emoji(10)], expanded: false)),
            .buttonRow(ChatInputButtonRow(buttons: [label]))
        ])
        let missing = Set<Int64>(1...11).union([13])
        XCTAssertEqual(input.unresolvedCustomEmojiFileIds(), missing)
        XCTAssertEqual(input.resolvingCustomEmojiFiles([:]).unresolvedCustomEmojiFileIds(), missing)
        let files = Dictionary(uniqueKeysWithValues: (Int64(1)...12).map { ($0, file($0)) })
        let resolved = input.resolvingCustomEmojiFiles(files)
        XCTAssertEqual(input.unresolvedCustomEmojiFileIds(), missing)
        XCTAssertEqual(resolved.unresolvedCustomEmojiFileIds(), [13])
        XCTAssertEqual(input, resolved)
        guard case let .paragraph(p) = resolved.blocks[0],
              case let .button(b) = p.runs[3].attributes.entity,
              case let .code(code) = resolved.blocks[1],
              case let .media(media) = resolved.blocks[2],
              case let .table(table) = resolved.blocks[3],
              case let .pullQuote(pull) = resolved.blocks[4],
              case let .blockQuote(quote) = resolved.blocks[5],
              case let .paragraph(quoted) = quote.content.blocks[0],
              case let .details(details) = resolved.blocks[6],
              case let .paragraph(nested) = details.content.blocks[0],
              case let .buttonRow(row) = resolved.blocks[7] else { return XCTFail("Changed structure") }
        let runs = [p.runs[0], code.runs[0], media.caption[0], table.rows[0].cells[0].runs[0], pull.runs[0], pull.author[0], quoted.runs[0], quote.author[0], nested.runs[0], details.title[0], b.label[0], p.runs[2], p.runs[4], row.buttons[0].label[0], p.runs[1]]
        for (run, id) in zip(runs, Array(Int64(1)...13) + [11, 1]) {
            guard case let .customEmoji(actual, attached, animated) = run.attributes.entity else { return XCTFail("Lost emoji") }
            XCTAssertEqual(actual, id)
            XCTAssertEqual(animated, id % 2 == 0)
            XCTAssertTrue(attached === (id == 12 ? existing : files[id]))
        }
    }
}

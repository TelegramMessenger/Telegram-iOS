#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func pagesRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func pagesOptional(_ value: Any?) -> Any { value ?? NSNull() }

private func pagesInt(_ input: Any?) throws -> Int64 {
    let number: NSNumber = try pagesRead(input)
    return number.int64Value
}

private func pagesText(_ input: Any?) throws -> RichText {
    if let text = input as? String { return .plain(text) }
    let fields: [Any] = try pagesRead(input)
    let tag: String = try pagesRead(fields[0])
    switch tag {
    case "empty": return .empty
    case "b": return try .bold(pagesText(fields[1]))
    case "i": return try .italic(pagesText(fields[1]))
    case "fixed": return try .fixed(pagesText(fields[1]))
    case "strike": return try .strikethrough(pagesText(fields[1]))
    case "u": return try .underline(pagesText(fields[1]))
    case "spoiler": return try .textSpoiler(text: pagesText(fields[1]))
    case "marked": return try .marked(pagesText(fields[1]))
    case "mention": return try .textMentionName(text: pagesText(fields[1]), peerId: pagesInt(fields[2]))
    case "url": return try .url(text: pagesText(fields[1]), url: pagesRead(fields[2]), webpageId: nil)
    case "email": return try .email(text: pagesText(fields[1]), email: pagesRead(fields[2]))
    case "date": return try .textDate(text: pagesText(fields[1]), date: Int32(pagesInt(fields[2])), format: nil)
    case "emoji": return try .textCustomEmoji(fileId: pagesInt(fields[1]), alt: pagesRead(fields[2]))
    case "formula": return try .formula(latex: pagesRead(fields[1]))
    case "concat": return try .concat((pagesRead(fields[1]) as [Any]).map(pagesText))
    case "button": return try .textButton(pagesButton(Array(fields.dropFirst())))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func pagesTextValue(_ value: RichText) -> Any {
    switch value {
    case let .plain(text): return text
    case .empty: return ["empty"]
    case let .bold(text): return ["b", pagesTextValue(text)]
    case let .italic(text): return ["i", pagesTextValue(text)]
    case let .fixed(text): return ["fixed", pagesTextValue(text)]
    case let .strikethrough(text): return ["strike", pagesTextValue(text)]
    case let .underline(text): return ["u", pagesTextValue(text)]
    case let .textSpoiler(text): return ["spoiler", pagesTextValue(text)]
    case let .textMentionName(text, id): return ["mention", pagesTextValue(text), id]
    case let .url(text, url, _): return ["url", pagesTextValue(text), url]
    case let .textDate(text, date, _): return ["date", pagesTextValue(text), date]
    case let .textCustomEmoji(id, alt): return ["emoji", id, alt] as [Any]
    case let .formula(latex): return ["formula", latex]
    case let .concat(parts): return ["concat", parts.map(pagesTextValue)]
    case let .textButton(button): return ["button"] + pagesButtonValue(button)
    default: return [String(describing: value)]
    }
}

private func pagesButton(_ fields: [Any]) throws -> InstantPageButton {
    let color = (fields[2] as? NSNumber).flatMap { ReplyMarkupButton.Style.Color(rawValue: $0.int32Value) }
    return try InstantPageButton(text: pagesText(fields[0]), action: contentAction(fields[1]), color: color, isLink: pagesRead(fields[3]))
}

private func pagesButtonValue(_ button: InstantPageButton) -> [Any] {
    [pagesTextValue(button.text), contentActionValue(button.action), pagesOptional(button.color?.rawValue), button.isLink]
}

private func pagesMediaId(_ kind: String, _ id: Int64) -> MediaId {
    MediaId(namespace: kind == "image" ? Namespaces.Media.CloudImage : Namespaces.Media.CloudFile, id: id)
}

private func pagesReference(_ input: Any?) throws -> MediaId {
    let fields: [Any] = try pagesRead(input)
    return try pagesMediaId(pagesRead(fields[0]), pagesInt(fields[1]))
}

private func pagesReferenceValue(_ id: MediaId) -> [Any] {
    [id.namespace == Namespaces.Media.CloudImage ? "image" : "file", id.id]
}

private func pagesCaption(_ input: Any?) throws -> InstantPageCaption {
    try InstantPageCaption(text: pagesText(input), credit: .empty)
}

private func pagesBlocks(_ input: Any?) throws -> [InstantPageBlock] {
    let values: [Any] = try pagesRead(input)
    return try values.map(pagesBlock)
}

private func pagesItem(_ input: Any) throws -> InstantPageListItem {
    let fields: [Any] = try pagesRead(input)
    switch try pagesRead(fields[0]) as String {
    case "text": return try .text(pagesText(fields[1]), nil, fields[2] as? Bool)
    case "blocks": return try .blocks(pagesBlocks(fields[1]), nil, fields[2] as? Bool)
    default: return .unknown
    }
}

private func pagesBlock(_ input: Any) throws -> InstantPageBlock {
    let fields: [Any] = try pagesRead(input)
    let tag: String = try pagesRead(fields[0])
    switch tag {
    case "p": return try .paragraph(pagesText(fields[1]))
    case "header": return try .header(pagesText(fields[1]))
    case "divider": return .divider
    case "heading": return try .heading(text: pagesText(fields[1]), level: Int32(pagesInt(fields[2])))
    case "list": return try .list(items: (pagesRead(fields[2]) as [Any]).map(pagesItem), ordered: pagesRead(fields[1]))
    case "pre": return try .preformatted(text: pagesText(fields[1]), language: fields[2] as? String)
    case "pull": return try .pullQuote(text: pagesText(fields[1]), caption: pagesText(fields[2]))
    case "quote": return try .blockQuote(blocks: pagesBlocks(fields[1]), caption: pagesText(fields[2]), collapsed: fields[3] as? Bool)
    case "details": return try .details(title: pagesText(fields[1]), blocks: pagesBlocks(fields[2]), expanded: pagesRead(fields[3]))
    case "formula": return try .formula(latex: pagesRead(fields[1]))
    case "image": return try .image(id: pagesReference(fields[1]), caption: pagesCaption(fields[2]), url: nil, webpageId: nil, spoiler: pagesRead(fields[3]))
    case "video": return try .video(id: pagesReference(fields[1]), caption: pagesCaption(fields[2]), autoplay: false, loop: false, spoiler: pagesRead(fields[3]))
    case "audio": return try .audio(id: pagesReference(fields[1]), caption: pagesCaption(fields[2]))
    case "document": return try .document(id: pagesReference(fields[1]), caption: pagesCaption(fields[2]))
    case "map":
        return try .map(latitude: pagesRead(fields[1]), longitude: pagesRead(fields[2]), zoom: 3,
            dimensions: PixelDimensions(width: 7, height: 8), caption: pagesCaption(fields[3]))
    case "collage": return try .collage(items: pagesBlocks(fields[1]), caption: pagesCaption(fields[2]))
    case "slideshow": return try .slideshow(items: pagesBlocks(fields[1]), caption: pagesCaption(fields[2]))
    case "table":
        let rows: [[[Any]]] = try pagesRead(fields[1])
        return try .table(title: .plain("title"), rows: rows.map { row in
            try InstantPageTableRow(cells: row.map { cell in
                let horizontal: [TableHorizontalAlignment] = [.left, .center, .right]
                let vertical: [TableVerticalAlignment] = [.top, .middle, .bottom]
                return try InstantPageTableCell(text: cell[0] is NSNull ? nil : pagesText(cell[0]), header: pagesRead(cell[1]),
                    alignment: horizontal[Int(pagesInt(cell[2]))], verticalAlignment: vertical[Int(pagesInt(cell[3]))],
                    colspan: Int32(pagesInt(cell[4])), rowspan: Int32(pagesInt(cell[5])))
            })
        }, bordered: pagesRead(fields[2]), striped: true, compact: pagesRead(fields[3]))
    case "buttons":
        let alignment = try pagesRead(InstantPageButtonRowAlignment(rawValue: Int32(pagesInt(fields[1])))) as InstantPageButtonRowAlignment
        let buttons: [[Any]] = try pagesRead(fields[2])
        return try .buttonRow(alignment: alignment, buttons: buttons.map(pagesButton))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func pagesBlockValue(_ block: InstantPageBlock) -> [Any] {
    switch block {
    case let .paragraph(text): return ["p", pagesTextValue(text)]
    case let .heading(text, level): return ["heading", pagesTextValue(text), level]
    case let .list(items, ordered):
        return ["list", ordered, items.map { item -> [Any] in
            switch item {
            case let .text(text, number, checked): return ["text", pagesTextValue(text), pagesOptional(checked), pagesOptional(number)]
            default: return [String(describing: item)]
            }
        }] as [Any]
    case let .preformatted(text, language): return ["pre", pagesTextValue(text), pagesOptional(language)]
    case let .pullQuote(text, caption): return ["pull", pagesTextValue(text), pagesTextValue(caption)]
    case let .blockQuote(blocks, caption, collapsed):
        return ["quote", blocks.map(pagesBlockValue), pagesTextValue(caption), pagesOptional(collapsed)]
    case let .details(title, blocks, expanded): return ["details", pagesTextValue(title), blocks.map(pagesBlockValue), expanded]
    case let .formula(latex): return ["formula", latex]
    case let .image(id, caption, url, webpageId, spoiler):
        return ["image", pagesReferenceValue(id), pagesTextValue(caption.text), spoiler, pagesOptional(url), pagesOptional(webpageId?.id)]
    case let .video(id, caption, autoplay, loop, spoiler):
        return ["video", pagesReferenceValue(id), pagesTextValue(caption.text), spoiler, autoplay, loop]
    case let .audio(id, caption): return ["audio", pagesReferenceValue(id), pagesTextValue(caption.text)]
    case let .document(id, caption): return ["document", pagesReferenceValue(id), pagesTextValue(caption.text)]
    case let .map(latitude, longitude, zoom, dimensions, caption):
        return ["map", latitude, longitude, zoom, [dimensions.width, dimensions.height], pagesTextValue(caption.text)]
    case let .collage(items, caption): return ["collage", items.map(pagesBlockValue), pagesTextValue(caption.text)]
    case let .slideshow(items, caption): return ["slideshow", items.map(pagesBlockValue), pagesTextValue(caption.text)]
    case let .table(title, rows, bordered, striped, compact):
        return ["table", pagesTextValue(title), rows.map { row in
            row.cells.map { cell -> [Any] in
                [pagesOptional(cell.text.map(pagesTextValue)), cell.header, cell.alignment.rawValue,
                    cell.verticalAlignment.rawValue, cell.colspan, cell.rowspan]
            }
        }, bordered, striped, compact]
    case let .buttonRow(alignment, buttons): return ["buttons", alignment.rawValue, buttons.map(pagesButtonValue)]
    default: return [String(describing: block)]
    }
}

func observeLinkedInputContentPages(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    switch input["op"] as? String {
    case "forward":
        let content = try contentBody(input["blocks"])
        let page = instantPage(from: content)
        return ["page": page.blocks.map(pagesBlockValue),
            "media": page.rawMedia.keys.sorted().map(pagesReferenceValue),
            "restored": contentBodyValue(chatInputContent(fromInstantPage: page))] as [String: Any]
    case "reverse":
        let values: [Any] = try pagesRead(input["media"])
        var media: [MediaId: Media] = [:]
        for value in values {
            let item = try contentMedia(value)
            media[try pagesRead(item.id)] = item
        }
        let page = try InstantPage(blocks: pagesBlocks(input["page"]), rawMedia: media, isComplete: true, rtl: false, url: "", views: nil)
        return contentBodyValue(chatInputContent(fromInstantPage: page))
    case "equal":
        let pairs: [[Any]] = try pagesRead(input["pairs"])
        return try pairs.map { try contentBody($0[0]) == contentBody($0[1]) }
    case "single":
        let value = try ChatInputMedia(media: contentMedia(input["media"]), kind: .video, naturalSize: ChatInputSize(width: 3, height: 4))
        return ["media": contentMediaValue(value.media), "kind": value.kind.rawValue, "size": [value.naturalSize.width, value.naturalSize.height],
            "items": value.items.count, "width": pagesOptional(value.displayWidth), "align": value.alignment.rawValue,
            "mode": value.displayMode.rawValue, "caption": value.caption.count] as [String: Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

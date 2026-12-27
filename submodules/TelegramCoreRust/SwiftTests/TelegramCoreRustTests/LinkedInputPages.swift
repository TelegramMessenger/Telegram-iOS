#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func pageField(_ value: Any?) -> Any { value ?? NSNull() }

private func pageText(_ value: RichText) -> [Any] {
    switch value {
    case .empty: return ["empty"]
    case let .plain(text): return ["plain", text]
    case let .concat(parts): return ["concat", parts.map(pageText)]
    case let .bold(inner): return ["bold", pageText(inner)]
    case let .italic(inner): return ["italic", pageText(inner)]
    case let .fixed(inner): return ["fixed", pageText(inner)]
    case let .strikethrough(inner): return ["strike", pageText(inner)]
    case let .underline(inner): return ["underline", pageText(inner)]
    case let .textSpoiler(inner): return ["spoiler", pageText(inner)]
    case let .formula(latex): return ["formula", latex]
    case let .textMentionName(inner, id): return ["mention", pageText(inner), id]
    case let .url(inner, url, id): return ["url", pageText(inner), url, pageField(id?.id)]
    case let .textDate(inner, date, format): return ["date", pageText(inner), date, pageField(format?.rawValue)]
    case let .textCustomEmoji(id, alt): return ["emoji", id, alt] as [Any]
    default: return [String(describing: value)]
    }
}

private func pageBlock(_ block: InstantPageBlock) -> [Any] {
    switch block {
    case let .paragraph(text): return ["paragraph", pageText(text)]
    case let .formula(latex): return ["formula", latex]
    case let .heading(text, level): return ["heading", pageText(text), level]
    case let .preformatted(text, language): return ["code", pageText(text), pageField(language)]
    case let .pullQuote(text, caption): return ["pull", pageText(text), pageText(caption)]
    case let .blockQuote(blocks, caption, collapsed):
        return ["quote", blocks.map(pageBlock), pageText(caption), pageField(collapsed)]
    case let .details(title, blocks, expanded):
        return ["details", pageText(title), blocks.map(pageBlock), expanded]
    case let .list(items, ordered):
        return ["list", ordered, items.map { item -> [Any] in
            switch item {
            case let .text(text, number, checked): return [pageText(text), pageField(number), pageField(checked)]
            default: return [String(describing: item)]
            }
        }] as [Any]
    case let .table(title, rows, bordered, striped, compact):
        return ["table", pageText(title), bordered, striped, compact, rows.map { row in
            row.cells.map { cell -> [Any] in
                [pageField(cell.text.map(pageText)), cell.header, cell.alignment.rawValue,
                 cell.verticalAlignment.rawValue, cell.colspan, cell.rowspan]
            }
        }]
    default: return [String(describing: block)]
    }
}

private func importPageBlock(_ fields: [Any]) throws -> InstantPageBlock {
    switch fields[0] as? String {
    case "heading": return .heading(text: .plain(fields[1] as! String), level: fields[2] as! Int32)
    case "paragraph": return .paragraph(.plain(fields[1] as! String))
    case "divider": return .divider
    case "list":
        let items = try (fields[2] as! [[Any]]).map { item -> InstantPageListItem in
            switch item[0] as? String {
            case "unknown": return .unknown
            case "text": return .text(.plain(item[1] as! String), item[2] as? String, item[3] as? Bool)
            case "blocks": return .blocks(try (item[1] as! [[Any]]).map(importPageBlock), item[2] as? String, item[3] as? Bool)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        return .list(items: items, ordered: fields[1] as! Bool)
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedInputPages(_ input: [String: Any]) throws -> Any {
    func object<T: Encodable>(_ value: T) throws -> Any {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
    }
    if let blocks = input["import"] as? [[Any]] {
        return try object(chatInputBlocks(fromInstantPageBlocks: blocks.map(importPageBlock)))
    }
    let data = try JSONSerialization.data(withJSONObject: input["content"]!)
    let content = try JSONDecoder().decode(ChatInputContent.self, from: data)
    switch input["op"] as? String {
    case "draft":
        let stored = try AdaptedPostboxEncoder().encode(content)
        return try object(AdaptedPostboxDecoder().decode(ChatInputContent.self, from: stored))
    case "page":
        let page = instantPage(from: content)
        let storage = PostboxEncoder()
        page.encode(storage)
        let decoded = InstantPage(decoder: PostboxDecoder(buffer: storage.makeReadBufferAndReset()))
        return [
            "blocks": page.blocks.map(pageBlock),
            "restored": try object(chatInputContent(fromInstantPage: page)),
            "storedBlocks": decoded.blocks.map(pageBlock),
            "storedContent": try object(chatInputContent(fromInstantPage: decoded)),
            "metadata": [decoded.isComplete, decoded.rtl, decoded.url, pageField(decoded.views), decoded.rawMedia.count] as [Any]
        ] as [String: Any]
    default: throw CocoaError(.featureUnsupported)
    }
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func quoteRead<T>(_ input: Any?) throws -> T {
    guard let value = input as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func quoteOptional(_ value: Any?) -> Any { value ?? NSNull() }

private func quoteInt(_ input: Any?) throws -> Int {
    let number: NSNumber = try quoteRead(input)
    return number.intValue
}

private func quoteAction(_ input: Any) -> ReplyMarkupButtonAction {
    (input as? NSNumber).map { .openUserProfile(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value($0.int64Value))) } ?? .url("u")
}

private let quoteMediaId = MediaId(namespace: Namespaces.Media.CloudImage, id: 1)

private func quoteText(_ input: Any?) throws -> RichText {
    if let text = input as? String { return .plain(text) }
    let fields: [Any] = try quoteRead(input)
    let tag: String = try quoteRead(fields[0])
    let child: () throws -> RichText = { try quoteText(fields[1]) }
    switch tag {
    case "empty": return .empty
    case "b": return try .bold(child())
    case "i": return try .italic(child())
    case "u": return try .underline(child())
    case "s": return try .strikethrough(child())
    case "fixed": return try .fixed(child())
    case "sub": return try .subscript(child())
    case "sup": return try .superscript(child())
    case "marked": return try .marked(child())
    case "url": return try .url(text: child(), url: quoteRead(fields[2]), webpageId: nil)
    case "email": return try .email(text: child(), email: quoteRead(fields[2]))
    case "phone": return try .phone(text: child(), phone: quoteRead(fields[2]))
    case "anchor": return try .anchor(text: child(), name: quoteRead(fields[2]))
    case "autoEmail": return try .textAutoEmail(text: child())
    case "autoPhone": return try .textAutoPhone(text: child())
    case "autoUrl": return try .textAutoUrl(text: child())
    case "card": return try .textBankCard(text: child())
    case "ton": return try .textTonAddress(text: child())
    case "command": return try .textBotCommand(text: child())
    case "cashtag": return try .textCashtag(text: child())
    case "hashtag": return try .textHashtag(text: child())
    case "mention": return try .textMention(text: child())
    case "name": return try .textMentionName(text: child(), peerId: Int64(quoteInt(fields[2])))
    case "spoiler": return try .textSpoiler(text: child())
    case "date": return try .textDate(text: child(), date: Int32(quoteInt(fields[2])), format: nil)
    case "emoji": return try .textCustomEmoji(fileId: Int64(quoteInt(fields[1])), alt: quoteRead(fields[2]))
    case "custom": return try .textCustom(text: child(), type: Int32(quoteInt(fields[2])))
    case "formula": return try .formula(latex: quoteRead(fields[1]))
    case "image": return .image(id: quoteMediaId, dimensions: PixelDimensions(width: 1, height: 1))
    case "button": return try .textButton(InstantPageButton(text: child(), action: quoteAction(fields[2]), color: nil, isLink: false))
    case "concat": return try .concat((quoteRead(fields[1]) as [Any]).map(quoteText))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func quoteTextValue(_ value: RichText) -> Any {
    func wrap(_ tag: String, _ child: RichText) -> Any { [tag, quoteTextValue(child)] }
    switch value {
    case let .textCustom(text, type): return ["custom", quoteTextValue(text), type] as [Any]
    case let .plain(text): return text
    case .empty: return ["empty"]
    case let .bold(text): return wrap("b", text)
    case let .italic(text): return wrap("i", text)
    case let .underline(text): return wrap("u", text)
    case let .strikethrough(text): return wrap("s", text)
    case let .fixed(text): return wrap("fixed", text)
    case let .subscript(text): return wrap("sub", text)
    case let .superscript(text): return wrap("sup", text)
    case let .marked(text): return wrap("marked", text)
    case let .url(text, url, _): return ["url", quoteTextValue(text), url]
    case let .email(text, email): return ["email", quoteTextValue(text), email]
    case let .phone(text, phone): return ["phone", quoteTextValue(text), phone]
    case let .anchor(text, name): return ["anchor", quoteTextValue(text), name]
    case let .textAutoEmail(text): return wrap("autoEmail", text)
    case let .textAutoPhone(text): return wrap("autoPhone", text)
    case let .textAutoUrl(text): return wrap("autoUrl", text)
    case let .textBankCard(text): return wrap("card", text)
    case let .textTonAddress(text): return wrap("ton", text)
    case let .textBotCommand(text): return wrap("command", text)
    case let .textCashtag(text): return wrap("cashtag", text)
    case let .textHashtag(text): return wrap("hashtag", text)
    case let .textMention(text): return wrap("mention", text)
    case let .textMentionName(text, id): return ["name", quoteTextValue(text), id]
    case let .textSpoiler(text): return wrap("spoiler", text)
    case let .textDate(text, date, _): return ["date", quoteTextValue(text), date]
    case let .textCustomEmoji(id, alt): return ["emoji", id, alt] as [Any]
    case let .formula(latex): return ["formula", latex]
    case .image: return ["image"]
    case let .textButton(button): return ["button", quoteTextValue(button.text), NSNull()]
    case let .concat(parts): return ["concat", parts.map(quoteTextValue)]
    }
}

private func quoteBlocks(_ input: Any?) throws -> [InstantPageBlock] {
    let values: [Any] = try quoteRead(input)
    return try values.map(quoteBlock)
}

private func quoteBlock(_ input: Any) throws -> InstantPageBlock {
    let fields: [Any] = try quoteRead(input)
    let tag: String = try quoteRead(fields[0])
    let text: () throws -> RichText = { try quoteText(fields[1]) }
    let caption: (Int) throws -> InstantPageCaption = { index in
        try InstantPageCaption(text: quoteText(fields[index]), credit: quoteText(fields[index + 1]))
    }
    let dimensions = PixelDimensions(width: 1, height: 1)
    switch tag {
    case "p": return try .paragraph(text())
    case "title": return try .title(text())
    case "subtitle": return try .subtitle(text())
    case "header": return try .header(text())
    case "subheader": return try .subheader(text())
    case "footer": return try .footer(text())
    case "kicker": return try .kicker(text())
    case "thinking": return try .thinking(text())
    case "heading": return try .heading(text: text(), level: 2)
    case "pre": return try .preformatted(text: text(), language: nil)
    case "authorDate": return try .authorDate(author: text(), date: 1)
    case "formula": return try .formula(latex: quoteRead(fields[1]))
    case "divider": return .divider
    case "anchor": return .anchor("a")
    case "banner": return .channelBanner(nil)
    case "unsupported": return .unsupported
    case "list":
        let items = try (quoteRead(fields[1]) as [[Any]]).map { item -> InstantPageListItem in
            switch try quoteRead(item[0]) as String {
            case "text": return try .text(quoteText(item[1]), nil, nil)
            case "blocks": return try .blocks(quoteBlocks(item[1]), nil, nil)
            default: return .unknown
            }
        }
        return .list(items: items, ordered: false)
    case "quote": return try .blockQuote(blocks: quoteBlocks(fields[1]), caption: quoteText(fields[2]), collapsed: nil)
    case "pull": return try .pullQuote(text: text(), caption: quoteText(fields[2]))
    case "image": return try .image(id: quoteMediaId, caption: caption(1), url: nil, webpageId: nil, spoiler: false)
    case "video": return try .video(id: quoteMediaId, caption: caption(1), autoplay: false, loop: false, spoiler: false)
    case "audio": return try .audio(id: quoteMediaId, caption: caption(1))
    case "document": return try .document(id: quoteMediaId, caption: caption(1))
    case "map": return try .map(latitude: 1, longitude: 2, zoom: 3, dimensions: dimensions, caption: caption(1))
    case "embed":
        return try .webEmbed(url: nil, html: nil, dimensions: nil, caption: caption(1), stretchToWidth: false, allowScrolling: false, coverId: nil)
    case "buttons":
        let buttons = try (quoteRead(fields[1]) as [[Any]]).map {
            try InstantPageButton(text: quoteText($0[0]), action: quoteAction($0[1]), color: nil, isLink: false)
        }
        return .buttonRow(alignment: .justify, buttons: buttons)
    case "cover": return try .cover(quoteBlock(fields[1]))
    case "post":
        return try .postEmbed(url: "u", webpageId: nil, avatarId: nil, author: "a", date: 1, blocks: quoteBlocks(fields[1]), caption: caption(2))
    case "collage": return try .collage(items: quoteBlocks(fields[1]), caption: caption(2))
    case "slideshow": return try .slideshow(items: quoteBlocks(fields[1]), caption: caption(2))
    case "table":
        let rows: [[Any]] = try quoteRead(fields[2])
        return try .table(title: text(), rows: rows.map { row in
            try InstantPageTableRow(cells: row.map { cell in
                try InstantPageTableCell(text: cell is NSNull ? nil : quoteText(cell), header: false, alignment: .left,
                    verticalAlignment: .top, colspan: 1, rowspan: 1)
            })
        }, bordered: false, striped: false, compact: false)
    case "details": return try .details(title: text(), blocks: quoteBlocks(fields[2]), expanded: false)
    case "related": return try .relatedArticles(title: text(), articles: [])
    default: throw CocoaError(.featureUnsupported)
    }
}

private func quoteNodeId(_ id: InstantPageTextNodeId) -> [Any] {
    let part: Any
    switch id.part {
    case .text: part = "text"
    case .captionText: part = "caption"
    case .captionCredit: part = "credit"
    case .title: part = "title"
    case let .cell(row, column): part = [row, column]
    }
    return [id.blockPath, part]
}

private func quoteEntity(_ entity: MessageTextEntity) -> [Any] {
    let name: Any
    switch entity.type {
    case .Bold: name = "bold"
    case .Italic: name = "italic"
    case .Underline: name = "underline"
    case .Strikethrough: name = "strike"
    case .Spoiler: name = "spoiler"
    case let .CustomEmoji(_, fileId): name = fileId
    default: name = String(describing: entity.type)
    }
    return [entity.range.lowerBound, entity.range.upperBound, name]
}

private func quoteValue(_ quote: EngineMessageReplyQuote?) -> Any {
    guard let quote else { return NSNull() }
    return ["text": quote.text, "offset": quoteOptional(quote.offset), "entities": quote.entities.map(quoteEntity),
        "rich": quoteOptional(quote.richText.map { $0.map(quoteTextValue) }), "media": quote.media != nil] as [String: Any]
}

private func quoteBoundary(_ input: Any?, _ nodes: [InstantPageQuotableNode]) throws -> RichQuoteBoundary {
    let fields: [Any] = try quoteRead(input)
    let index = try quoteInt(fields[0])
    let id = nodes.indices.contains(index) ? nodes[index].id : InstantPageTextNodeId(blockPath: [99], part: .text)
    return try RichQuoteBoundary(node: id, flatOffset: quoteInt(fields[1]))
}

func observeLinkedInputRichQuote(_ input: [String: Any]) throws -> Any {
    let blocks = try quoteBlocks(input["blocks"] ?? [Any]())
    let page = InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)
    let nodes = page.quotableNodes
    switch input["op"] as? String {
    case "walk":
        let known: [NSNumber] = try quoteRead(input["users"])
        let hidden: [NSNumber] = try quoteRead(input["hidden"])
        let users = apiInputRichMessageUsers(page) { peerId in
            let value = peerId.id._internalGetInt64Value()
            guard known.contains(NSNumber(value: value)) else { return nil }
            return TelegramUser(id: peerId, accessHash: hidden.contains(NSNumber(value: value)) ? nil : .personal(value * 10), firstName: nil,
                lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [],
                storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                subscriberCount: nil, verificationIconFileId: nil)
        }
        return ["emoji": page.customEmojiFileIds,
            "runs": page.customEmojiTextRuns.map { [$0.text, quoteOptional($0.customEmojiFileId)] as [Any] },
            "users": page.referencedUserIds.map { $0.id._internalGetInt64Value() },
            "inputUsers": users.map { user -> [Any] in
                guard case let .inputUser(data) = user else { return [] }
                return [data.userId, data.accessHash]
            }] as [String: Any]
    case "nodes":
        return ["nodes": nodes.map { quoteNodeId($0.id) + [$0.flatText, $0.followsOpaqueContent] },
            "sources": blocks.map(\.isRichQuoteSource),
            "flat": richReplyQuoteFlatText(nodes)] as [String: Any]
    case "make":
        let requests: [[Any]] = try quoteRead(input["requests"])
        return try requests.map { fields in
            try quoteValue(makeRichReplyQuote(nodes: nodes, start: quoteBoundary(fields[0], nodes), end: quoteBoundary(fields[1], nodes),
                maxLength: quoteInt(fields[2])))
        }
    case "whole":
        let lengths: [Int] = try quoteRead(input["lengths"])
        let media = TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil)
        return lengths.map { quoteValue(page.wholeRichReplyQuote(maxLength: $0, media: media)) }
    case "ranges":
        let requests: [[Any]] = try quoteRead(input["requests"])
        return try requests.map { fields in
            try richReplyQuoteNodeRanges(nodes: nodes, quoteText: quoteRead(fields[0]), offset: (fields[1] as? NSNumber)?.intValue).map { result in
                [quoteNodeId(result.id), result.range.lowerBound, result.range.upperBound] as [Any]
            }
        }
    case "match":
        let requests: [[String: Any]] = try quoteRead(input["requests"])
        return try requests.map { fields in
            let fragments = try (quoteRead(fields["fragments"]) as [Any]).map(quoteText)
            return richReplyQuoteMatches(fragments, nodes: nodes, isPartialPage: fields["partial"] as? Bool ?? false,
                offset: (fields["offset"] as? NSNumber)?.intValue)
        }
    case "selection":
        let requests: [[[Any]]] = try quoteRead(input["requests"])
        return try requests.map { runs -> Any in
            let values = try runs.map { run -> (id: InstantPageTextNodeId, range: Range<Int>) in
                let boundary = try quoteBoundary([run[0], run[1]], nodes)
                return try (id: boundary.node, range: boundary.flatOffset ..< quoteInt(run[2]))
            }
            guard let result = richQuoteSelectionBoundaries(nodes: nodes, runs: values) else { return NSNull() }
            return [result.start, result.end].map { [quoteOptional(nodes.firstIndex(where: { [id = $0.node] in $0.id == id })), $0.flatOffset] as [Any] }
        }
    case "flatten":
        let fragments: [[Any]] = try quoteRead(input["fragments"])
        return try fragments.map { values in
            try quoteValue(EngineMessageReplyQuote(richText: values.map(quoteText), offset: nil, media: nil))
        }
    default:
        throw CocoaError(.featureUnsupported)
    }
}
#endif

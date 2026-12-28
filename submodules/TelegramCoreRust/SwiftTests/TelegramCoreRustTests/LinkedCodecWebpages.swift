#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedEncoded(_ value: PostboxCoding) -> String {
    linkedHex(linkedRecord { value.encode($0) })
}

private func linkedWebpageCodecs() -> [String: LinkedCodec] {
    var webpage = linkedPostbox(TelegramMediaWebpage.self)
    webpage.probe = { value, _ in
        let value = value as! TelegramMediaWebpage
        var page: Any = NSNull()
        if case let .Loaded(content) = value.content, let instantPage = content.instantPage?._parse() {
            page = [
                "url": instantPage.url,
                "blocks": instantPage.blocks.count,
                "complete": instantPage.isComplete,
                "views": instantPage.views.map { $0 as Any } ?? NSNull()
            ] as [String: Any]
        }
        return [
            "url": value.content.url.map { $0 as Any } ?? NSNull(),
            "id": linkedDump(value.id as Any),
            "mediaIds": linkedDump(value.mediaIds),
            "storyIds": value.storyIds.map { [linkedDump($0.peerId), $0.id] as [Any] },
            "peerIds": linkedDump(value.peerIds),
            "updates": value.isLikelyToBeUpdated(),
            "operator": value == value,
            "foreign": linkedSame(value, TelegramMediaDice(emoji: "x")),
            "page": page
        ] as [String: Any]
    }
    var attribute = linkedPostbox(TelegramMediaWebpageAttribute.self)
    attribute.probe = { value, _ in linkedDump((value as! TelegramMediaWebpageAttribute).mediaIds) }
    return ["webpage": webpage, "attribute": attribute]
}

private func linkedRebuiltWebpage(_ record: Data, _ page: Data?) -> String {
    let value = TelegramMediaWebpage(decoder: linkedDecoder(record))
    guard case let .Loaded(content) = value.content else {
        return linkedEncoded(TelegramMediaWebpage(webpageId: value.webpageId, content: value.content))
    }
    let rebuilt = TelegramMediaWebpageLoadedContent(url: content.url, displayUrl: content.displayUrl, hash: content.hash, type: content.type, websiteName: content.websiteName, title: content.title, text: content.text, embedUrl: content.embedUrl, embedType: content.embedType, embedSize: content.embedSize, duration: content.duration, author: content.author, isMediaLargeByDefault: content.isMediaLargeByDefault, imageIsVideoCover: content.imageIsVideoCover, image: content.image, file: content.file, story: content.story, attributes: content.attributes, instantPage: page.map { InstantPage(decoder: linkedDecoder($0)) })
    return linkedEncoded(TelegramMediaWebpage(webpageId: value.webpageId, content: .Loaded(rebuilt)))
}

private func linkedRebuiltAttribute(_ record: Data) -> String {
    let value = TelegramMediaWebpageAttribute(decoder: linkedDecoder(record))
    let rebuilt: TelegramMediaWebpageAttribute
    switch value {
    case .unsupported:
        rebuilt = .unsupported
    case let .theme(value):
        rebuilt = .theme(TelegraMediaWebpageThemeAttribute(files: value.files, settings: value.settings))
    case let .stickerPack(value):
        rebuilt = .stickerPack(TelegramMediaWebpageStickerPackAttribute(flags: value.flags, files: value.files))
    case let .starGift(value):
        rebuilt = .starGift(TelegramMediaWebpageStarGiftAttribute(gift: value.gift))
    case let .giftCollection(value):
        rebuilt = .giftCollection(TelegramMediaWebpageGiftCollectionAttribute(files: value.files))
    case let .giftAuction(value):
        rebuilt = .giftAuction(TelegramMediaWebpageGiftAuctionAttribute(gift: value.gift, endDate: value.endDate))
    case let .aiTextStyle(value):
        rebuilt = .aiTextStyle(TelegramMediaWebpageAITextStyleAttribute(emojiFileId: value.emojiFileId))
    }
    return linkedEncoded(rebuilt)
}

func observeLinkedCodecWebpages(_ input: [String: Any]) throws -> Any {
    _ = contractLogger
    initializeAccountManagement()
    if let made = input["made"] as? String {
        let records = (input["records"] as! [String]).map(linkedData)
        if made == "attributes" {
            let flags: [TelegramMediaWebpageStickerPackAttribute.Flags] = [TelegramMediaWebpageStickerPackAttribute.Flags(), .isEmoji, .isTemplate]
            return ["bytes": records.map(linkedRebuiltAttribute), "flags": flags.map { $0.rawValue }] as [String: Any]
        }
        if made == "operator" {
            let first = TelegramMediaWebpage(decoder: linkedDecoder(records[0]))
            return records.map { first == TelegramMediaWebpage(decoder: linkedDecoder($0)) }
        }
        let page = (input["page"] as? String).map(linkedData)
        return records.map { linkedRebuiltWebpage($0, page) }
    }
    return try linkedCodecRun(input, linkedWebpageCodecs())
}
#endif

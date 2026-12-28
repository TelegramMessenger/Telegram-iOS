#if RUST_REFERENCE
import Foundation
import Postbox
@testable import TelegramCore

private func linkedRecentCodecs() -> [String: LinkedCodec] {
    var media = linkedCodable(RecentMediaItem.self)
    media.probe = { value, _ in linkedDump((value as! RecentMediaItem).media.fileId) }
    var reaction = linkedCodable(RecentReactionItem.self)
    reaction.probe = { value, _ in
        let id = (value as! RecentReactionItem).id
        return [linkedHex(id.rawValue.makeData()), linkedDump(id.id)]
    }
    var gift = linkedCodable(RecentStarGiftItem.self)
    gift.probe = { value, _ in (value as! RecentStarGiftItem).starGift.id }
    return ["media": media, "emoji": linkedCodable(RecentEmojiItem.self), "reaction": reaction, "gift": gift]
}

private func linkedMediaId(_ value: Any) -> MediaId {
    let parts = value as! [NSNumber]
    return MediaId(namespace: parts[0].int32Value, id: parts[1].int64Value)
}

private func linkedRecentId(_ item: [String: Any]) -> [Any] {
    let raw = (item["raw"] as? String).map { MemoryBuffer(data: linkedData($0)) }
    switch item["kind"] as! String {
    case "media":
        let value = raw.map { RecentMediaItemId($0) } ?? RecentMediaItemId(linkedMediaId(item["media"]!))
        return [linkedHex(value.rawValue.makeData()), linkedDump(value.mediaId)]
    case "emoji":
        let value = raw.map { RecentEmojiItemId($0) } ?? (item["text"] as? String).map { RecentEmojiItemId($0) } ?? RecentEmojiItemId(linkedMediaId(item["media"]!))
        return [linkedHex(value.rawValue.makeData()), linkedDump(value.id)]
    case "reaction":
        let value = raw.map { RecentReactionItemId($0) } ?? (item["text"] as? String).map { RecentReactionItemId($0) } ?? (item["media"].map { RecentReactionItemId(linkedMediaId($0)) }) ?? RecentReactionItemId(.stars)
        return [linkedHex(value.rawValue.makeData()), linkedDump(value.id)]
    default:
        let value = raw.map { RecentStarGiftItemId($0) } ?? RecentStarGiftItemId((item["id"] as! NSNumber).int64Value)
        return [linkedHex(value.rawValue.makeData()), value.id]
    }
}

private func linkedRebuiltRecent(_ type: String, _ record: Data) throws -> String {
    let encoder = AdaptedPostboxEncoder()
    let decoder = AdaptedPostboxDecoder()
    if type == "emoji" {
        return linkedHex(try encoder.encode(RecentEmojiItem(try decoder.decode(RecentEmojiItem.self, from: record).content)))
    } else {
        return linkedHex(try encoder.encode(RecentStarGiftItem(try decoder.decode(RecentStarGiftItem.self, from: record).starGift)))
    }
}

func observeLinkedCodecRecentItems(_ input: [String: Any]) throws -> Any {
    if input["made"] as? String == "rebuilt" {
        _ = contractLogger
        initializeAccountManagement()
        return try (input["records"] as! [String]).map { try linkedRebuiltRecent(input["type"] as! String, linkedData($0)) }
    }
    if input["made"] != nil {
        return (input["ids"] as! [[String: Any]]).map(linkedRecentId)
    }
    return try linkedCodecRun(input, linkedRecentCodecs())
}
#endif

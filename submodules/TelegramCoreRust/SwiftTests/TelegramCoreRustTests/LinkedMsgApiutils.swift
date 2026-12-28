#if RUST_REFERENCE
import Foundation
import Postbox
import TelegramApi
@testable import TelegramCore

private func msgApiParse(_ value: Any?) -> Any? {
    (value as? [UInt8]).flatMap { Api.parse(Buffer(data: Data($0))) }
}

private func msgApiHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func msgApiWire(_ value: TypeConstructorDescription?) -> Any {
    guard let value else { return NSNull() }
    let buffer = Buffer()
    Api.serializeObject(value, buffer: buffer, boxed: true)
    return msgApiHex(buffer.makeData())
}

private func msgApiStored(_ value: PostboxCoding) -> Data {
    let encoder = PostboxEncoder()
    value.encode(encoder)
    return encoder.makeData()
}

private func msgApiParticipant(_ value: Any?) -> ChannelParticipant {
    ChannelParticipant(apiParticipant: msgApiParse(value) as! Api.ChannelParticipant)
}

private func msgApiMatrix<T: Equatable>(_ values: [T]) -> [String] {
    values.map { lhs in values.map { lhs == $0 ? "1" : "0" }.joined() }
}

private func msgApiEntities(_ value: Any?) -> [Api.MessageEntity] {
    ((value as? [Any]) ?? []).map { msgApiParse($0) as! Api.MessageEntity }
}

private func msgApiRich(_ value: Any?) -> [Api.RichText]? {
    (value as? [Any])?.map { msgApiParse($0) as! Api.RichText }
}

private func msgApiFile(_ input: [String: Any]) -> TelegramMediaFile? {
    let alternatives = (input["alternatives"] as? [Any])?.map { msgApiParse($0) as! Api.Document }
    return telegramMediaFileFromApiDocument(msgApiParse(input["bytes"]) as! Api.Document, altDocuments: alternatives)
}

private func msgApiPeer(_ id: PeerId) -> Peer? {
    guard id.id._internalGetInt64Value() == 1000 else { return nil }
    return TelegramUser(id: id, accessHash: .personal(5), firstName: "a", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil, linkedCommunityId: nil)
}

func observeLinkedMsgApiutils(_ input: [String: Any]) throws -> Any {
    initializeAccountManagement()
    let parsed = msgApiParse(input["bytes"])
    switch input["op"] as! String {
    case "participant":
        let value = msgApiParticipant(input["bytes"])
        let data = msgApiStored(value)
        let restored = ChannelParticipant(decoder: PostboxDecoder(buffer: MemoryBuffer(data: data)))
        return [msgStoreDump(value) ?? "-", msgStorePeer(value.peerId), value.rank ?? "-", msgApiHex(data), restored == value, msgStoreDump(value.withUpdated(rank: "new")) ?? "-"] as [Any]
    case "participantEquals":
        return msgApiMatrix((input["list"] as! [Any]).map(msgApiParticipant))
    case "participantList":
        let api = (input["list"] as! [Any]).map { msgApiParse($0) as! Api.ChannelParticipant }
        let value = CachedChannelParticipants(apiParticipants: api)
        let restored = CachedChannelParticipants(decoder: PostboxDecoder(buffer: MemoryBuffer(data: msgApiStored(value))))
        return [value.participants.map { msgStorePeer($0.peerId) }.joined(separator: " "), restored == value, restored == CachedChannelParticipants(participants: [])] as [Any]
    case "participantDecode":
        let value = ChannelParticipant(decoder: PostboxDecoder(buffer: MemoryBuffer(data: Data(input["bytes"] as! [UInt8]))))
        return [msgStoreDump(value) ?? "-", msgApiHex(msgApiStored(value))]
    case "bot":
        return msgStoreDump(BotInfo(apiBotInfo: parsed as! Api.BotInfo)) ?? "-"
    case "webpage":
        return telegramMediaWebpageFromApiWebpage(parsed as! Api.WebPage).flatMap { msgStoreDump($0) } ?? "-"
    case "preview":
        let values = (input["list"] as! [[Any]]).map { item in
            WebpagePreviewMessageAttribute(leadingPreview: item[0] as! Bool, forceLargeMedia: item[1] as? Bool, isManuallyAdded: item[2] as! Bool, isSafe: item[3] as! Bool)
        }
        let stored = values.map { msgApiHex(msgApiStored($0)) }
        let restored = values.map { WebpagePreviewMessageAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: msgApiStored($0)))) }
        return [stored, restored.map { restored in values.map { restored == $0 ? "1" : "0" }.joined() }] as [Any]
    case "file":
        return msgApiFile(input).flatMap { msgStoreDump($0) } ?? "-"
    case "fileMeta":
        let attributes = msgApiFile(input)!.attributes
        return [dimensionsForFileAttributes(attributes).map { "\($0.width)x\($0.height)" } ?? "-", durationForFileAttributes(attributes).map { "\($0)" } ?? "-", fileNameFromFileAttributes(attributes) ?? "-"]
    case "attributes":
        return msgApiFile(input)!.attributes.map { msgStoreDump($0) ?? "-" }.joined(separator: " ")
    case "wallpaper":
        let value = TelegramWallpaper(apiWallpaper: parsed as! Api.WallPaper)
        let outgoing = value.apiInputWallpaperAndSettings
        return [msgStoreDump(value) ?? "-", msgApiWire(outgoing?.0), msgApiWire(outgoing?.1)] as [Any]
    case "wallpaperLocal":
        let value: TelegramWallpaper
        switch input["kind"] as! String {
        case "builtin":
            value = .builtin(WallpaperSettings())
        case "image":
            value = .image([], WallpaperSettings())
        default:
            value = .gradient(TelegramWallpaper.Gradient(id: nil, colors: [1, 2], settings: WallpaperSettings()))
        }
        let outgoing = value.apiInputWallpaperAndSettings
        return [msgApiWire(outgoing?.0), msgApiWire(outgoing?.1)]
    case "geo":
        let live = (input["live"] as? Int).map(Int32.init)
        let value = telegramMediaMapFromApiGeoPoint(parsed as! Api.GeoPoint, title: input["title"] as? String, address: input["title"].map { _ in "Road 1" }, provider: nil, venueId: nil, venueType: nil, liveBroadcastingTimeout: live, liveProximityNotificationRadius: (input["radius"] as? Int).map(Int32.init), heading: (input["heading"] as? Int).map(Int32.init))
        return msgStoreDump(value) ?? "-"
    case "address":
        return msgStoreDump(mapGeoAddressFromApiGeoPointAddress(parsed as! Api.GeoPointAddress)) ?? "-"
    case "textEntities":
        let entities = messageTextEntitiesFromApiEntities(msgApiEntities(input["entities"]))
        return try JSONSerialization.jsonObject(with: JSONEncoder().encode(entities))
    case "quote":
        let quote = (input["text"] as? String).map { text in
            EngineMessageReplyQuote(text: text, offset: input["offset"] as? Int, entities: messageTextEntitiesFromApiEntities(msgApiEntities(input["entities"])), media: nil, richText: msgApiRich(input["rich"])?.map { RichText(apiText: $0) })
        }
        let value = apiReplyQuoteFields(quote, peer: msgApiPeer)
        return [value.flags, value.text ?? "-", value.entities.map { $0.map { msgApiWire($0) } } as Any? ?? NSNull(), value.offset as Any? ?? NSNull(), value.rich.map { $0.map { msgApiWire($0) } } as Any? ?? NSNull()] as [Any]
    case "headerQuote":
        let media: Media? = input["media"] == nil ? nil : TelegramMediaDice(emoji: "d")
        let value = engineReplyQuote(text: input["text"] as? String, entities: input["apiEntities"].map { msgApiEntities($0) }, offset: (input["offset"] as? Int).map(Int32.init), rich: msgApiRich(input["rich"]), media: media)
        return value.flatMap { msgStoreDump($0) } ?? "-"
    case "reactions":
        var value = ReactionsMessageAttribute(apiReactions: parsed as! Api.MessageReactions)
        if let update = msgApiParse(input["update"]) as? Api.MessageReactions {
            value = value.withUpdatedResults(update)
        }
        return msgStoreDump(value) ?? "-"
    case "extended":
        return TelegramExtendedMedia(apiExtendedMedia: parsed as! Api.MessageExtendedMedia, peerId: PeerId(1000)).flatMap { msgStoreDump($0) } ?? "-"
    default:
        return "unknown"
    }
}
#endif

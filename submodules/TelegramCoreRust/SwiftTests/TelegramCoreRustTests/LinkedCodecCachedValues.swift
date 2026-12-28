#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

private func linkedJSONCodec<T: Codable>(_ type: T.Type) -> LinkedCodec {
    LinkedCodec(
        decode: { try JSONDecoder().decode(T.self, from: $0) },
        encode: { try JSONEncoder().encode($0 as! T) }
    )
}

private var linkedCachedValueTypes: [String: LinkedCodec] {
    let status = linkedFlat(
        linkedJSONCodec(PeerEmojiStatus.self),
        TelegramCore_PeerEmojiStatus.self,
        { (value: PeerEmojiStatus, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerEmojiStatus(flatBuffersObject: $0) }
    ).probing { (value: PeerEmojiStatus) -> Any in
        [
            "fileId": value.fileId,
            "emojiFileId": linkedDump(value.emojiFileId as Any),
            "associated": value.associatedFileIds,
            "color": linkedDump(value.color as Any)
        ] as [String: Any]
    }
    let content = linkedFlat(
        linkedJSONCodec(PeerEmojiStatus.Content.self),
        TelegramCore_PeerEmojiStatusContent.self,
        { (value: PeerEmojiStatus.Content, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerEmojiStatus.Content(flatBuffersObject: $0) }
    )
    let collectible = linkedFlat(
        linkedJSONCodec(PeerCollectibleColor.self),
        TelegramCore_PeerCollectibleColor.self,
        { (value: PeerCollectibleColor, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerCollectibleColor(flatBuffersObject: $0) }
    )
    let nameColor = linkedFlat(
        LinkedCodec(
            decode: { PeerNameColor(rawValue: try JSONDecoder().decode(Int32.self, from: $0)) },
            encode: { try JSONEncoder().encode(($0 as! PeerNameColor).rawValue) }
        ),
        TelegramCore_PeerNameColor.self,
        { (value: PeerNameColor, builder) in value.encodeToFlatBuffers(builder: &builder) },
        { try PeerNameColor(flatBuffersObject: $0) }
    ).probing { (value: PeerNameColor) -> Any in "\(value)" }
    return [
        "status": status,
        "content": content,
        "collectible": collectible,
        "nameColor": nameColor,
        "hours": linkedJSONCodec(TelegramBusinessHours.self),
        "location": linkedJSONCodec(TelegramBusinessLocation.self),
        "link": linkedJSONCodec(TelegramBusinessChatLinks.Link.self),
        "links": linkedJSONCodec(TelegramBusinessChatLinks.self),
        "rating": linkedJSONCodec(TelegramStarRating.self),
        "pending": linkedJSONCodec(TelegramStarPendingRating.self),
        "program": linkedJSONCodec(TelegramStarRefProgram.self),
        "item": linkedJSONCodec(CachedUserData.BotPreview.Item.self),
        "preview": linkedJSONCodec(CachedUserData.BotPreview.self),
        "note": linkedJSONCodec(CachedUserData.Note.self)
    ]
}

private func linkedParsed<T>(_ hex: Any, _ type: T.Type) throws -> T {
    guard let value = Api.parse(TelegramApi.Buffer(data: linkedData(hex as! String))) as? T else {
        throw CocoaError(.fileReadCorruptFile)
    }
    return value
}

private func linkedWire(_ body: (TelegramApi.Buffer) -> Void) -> String {
    let buffer = TelegramApi.Buffer()
    body(buffer)
    return linkedHex(buffer.makeData())
}

private func linkedJSONHex<T: Encodable>(_ value: T) throws -> String {
    linkedHex(try JSONEncoder().encode(value))
}

private func linkedApiValues(_ input: [String: Any]) throws -> Any {
    var result: [String: Any] = [:]
    result["emoji"] = try (input["emoji"] as! [Any]).map { hex -> Any in
        try PeerEmojiStatus(apiStatus: linkedParsed(hex, Api.EmojiStatus.self)).map { try linkedJSONHex($0) } ?? NSNull()
    }
    result["rating"] = try (input["rating"] as! [Any]).map { hex in
        try linkedJSONHex(TelegramStarRating(apiRating: linkedParsed(hex, Api.StarsRating.self)))
    }
    result["hours"] = try (input["hours"] as! [Any]).map { hex -> Any in
        let value = TelegramBusinessHours(apiWorkingHours: try linkedParsed(hex, Api.BusinessWorkHours.self))
        return [try linkedJSONHex(value), linkedWire { value.apiBusinessHours.serialize($0, true) }]
    }
    result["location"] = try (input["location"] as! [Any]).map { hex -> Any in
        let value = TelegramBusinessLocation(apiLocation: try linkedParsed(hex, Api.BusinessLocation.self))
        return [
            try linkedJSONHex(value),
            value.coordinates.map { point in linkedWire { point.apiInputGeoPoint.serialize($0, true) } } ?? NSNull()
        ] as [Any]
    }
    return result
}

private func linkedLinkOutcome(_ signal: Signal<TelegramBusinessChatLinks.Link, AddBusinessChatLinkError>, _ host: OfflineAccountCase) throws -> Any {
    let result = signal
    |> map { link -> (TelegramBusinessChatLinks.Link?, String?) in (link, nil) }
    |> `catch` { error -> Signal<(TelegramBusinessChatLinks.Link?, String?), NoError> in .single((nil, "\(error)")) }
    let (link, error) = try host.first(result)
    if let link {
        return try linkedJSONHex(link)
    }
    return ["error": error!]
}

private func linkedBusinessLinks(_ input: [String: Any], _ host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [String]] = [:]
    try host.withAccount { account, engine in
        let replies = input["replies"] as! [String: [Any]]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? [String] {
                    return .error(error[0])
                }
                return .value(linkedData(value as! String))
            })
        }
        for action in input["actions"] as! [[Any]] {
            let entities = action.count > 3 && (action[3] as! Bool) ? [MessageTextEntity(range: 0 ..< 4, type: .Bold)] : []
            switch action[0] as! String {
            case "create":
                trace.append(try linkedLinkOutcome(_internal_createBusinessChatLink(account: account, message: action[1] as! String, entities: entities, title: action[2] as? String), host))
            case "edit":
                trace.append(try linkedLinkOutcome(_internal_editBusinessChatLink(account: account, url: action[4] as! String, message: action[1] as! String, entities: entities, title: action[2] as? String), host))
            case "delete":
                trace.append(try host.terminal(_internal_deleteBusinessChatLink(account: account, url: action[1] as! String)))
            case "refresh":
                trace.append(try host.terminal(_internal_refreshBusinessChatLinks(postbox: account.postbox, network: account.network, accountPeerId: account.peerId)))
            default:
                let stored = try host.first(account.postbox.transaction { transaction -> [TelegramBusinessChatLinks.Link]? in
                    transaction.getPreferencesEntry(key: PreferencesKeys.businessLinks())?.get(TelegramBusinessChatLinks.self)?.links
                })
                trace.append(try stored.map { try $0.map { try linkedJSONHex($0) } } ?? NSNull())
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map(linkedHex)
        }
    }
    return ["trace": trace, "requests": requests]
}

func observeLinkedCodecCachedValues(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    _ = contractLogger
    switch input["made"] as? String {
    case "api":
        return try linkedApiValues(input)
    case "tabs":
        return try (0 ..< 8).map { raw -> Any in
            let tab = TelegramProfileTab(rawValue: Int32(raw))!
            let wire = linkedWire { tab.apiTab.serialize($0, true) }
            return [wire, TelegramProfileTab(apiTab: try linkedParsed(wire, Api.ProfileTab.self)).rawValue] as [Any]
        }
    case "foreign":
        return [
            CachedUserData().isEqual(to: CachedUserData()),
            CachedUserData().isEqual(to: CachedGroupData()),
            CachedUserData().isEqual(to: CachedUserData().withUpdatedPinnedMessageId(MessageId(peerId: PeerId(1), namespace: 0, id: 1))),
            CachedUserData().isEqual(to: CachedUserData().withUpdatedCanPinMessages(true))
        ]
    case "built":
        let rating = try JSONDecoder().decode(TelegramStarRating.self, from: linkedData(input["rating"] as! String))
        return [
            try linkedJSONHex(TelegramStarPendingRating(rating: rating, timestamp: Int32(input["timestamp"] as! Int))),
            try linkedJSONHex(CachedUserData.Note(text: input["text"] as! String, entities: []))
        ]
    case "links":
        return try linkedBusinessLinks(input, host)
    default:
        return try linkedCodecRun(input, linkedCachedValueTypes)
    }
}
#endif

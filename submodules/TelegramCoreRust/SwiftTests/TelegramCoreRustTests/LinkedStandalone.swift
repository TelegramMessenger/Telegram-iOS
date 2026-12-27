#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStandaloneFields = [String: Any]

private func linkedStandaloneField<T>(_ value: Any?) throws -> T {
    guard let value = value as? T else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStandaloneOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStandalonePeer(_ value: Any?) throws -> PeerId {
    let packed: Int64 = try linkedStandaloneField(value)
    return PeerId(packed)
}

private func linkedStandaloneId(_ fields: LinkedStandaloneFields) throws -> MessageId {
    try MessageId(peerId: linkedStandalonePeer(fields["peer"]), namespace: linkedStandaloneField(fields["namespace"]),
        id: linkedStandaloneField(fields["id"]))
}

private func linkedStandaloneEntities(_ entries: [LinkedStandaloneFields]) throws -> [MessageTextEntity] {
    try entries.map { fields in
        let kind: String = try linkedStandaloneField(fields["kind"])
        let start: Int = try linkedStandaloneField(fields["from"])
        let end: Int = try linkedStandaloneField(fields["through"])
        guard start <= end else { throw CocoaError(.fileReadCorruptFile) }
        switch kind {
        case "bold": return MessageTextEntity(range: start ..< end, type: .Bold)
        default: throw CocoaError(.featureUnsupported)
        }
    }
}

private func linkedStandaloneSchedule(_ fields: LinkedStandaloneFields) throws -> OutgoingScheduleInfoMessageAttribute {
    try OutgoingScheduleInfoMessageAttribute(scheduleTime: linkedStandaloneField(fields["time"]), repeatPeriod: fields["repeat"] as? Int32)
}

private func linkedStandaloneSendAttributes(_ fields: LinkedStandaloneFields) throws -> [MessageAttribute] {
    var attributes: [MessageAttribute] = []
    if let id = fields["uniqueId"] as? Int64 {
        attributes.append(OutgoingMessageInfoAttribute(uniqueId: id, flags: [], acknowledged: false, correlationId: nil,
            bubbleUpEmojiOrStickersets: [], partialReference: nil))
    }
    if let reply = fields["replyAttribute"] as? LinkedStandaloneFields {
        attributes.append(try ReplyMessageAttribute(messageId: linkedStandaloneId(reply), threadMessageId: nil,
            quote: nil, isQuote: false, innerSubject: nil))
    }
    if let entities = fields["entities"] as? [LinkedStandaloneFields] {
        attributes.append(try TextEntitiesMessageAttribute(entities: linkedStandaloneEntities(entities)))
    }
    if let flags = fields["contentFlags"] as? Int32 {
        attributes.append(OutgoingContentInfoMessageAttribute(flags: .init(rawValue: flags)))
    }
    if let schedule = fields["schedule"] as? LinkedStandaloneFields {
        attributes.append(try linkedStandaloneSchedule(schedule))
    }
    if let peer = fields["sendAs"] as? Int64 {
        attributes.append(SendAsMessageAttribute(peerId: PeerId(peer)))
    }
    return attributes
}

private func linkedStandaloneMap(_ fields: LinkedStandaloneFields) throws -> TelegramMediaMap {
    try TelegramMediaMap(latitude: linkedStandaloneField(fields["latitude"]), longitude: linkedStandaloneField(fields["longitude"]),
        heading: fields["heading"] as? Int32, accuracyRadius: fields["radius"] as? Double, venue: nil,
        liveBroadcastingTimeout: fields["timeout"] as? Int32, liveProximityNotificationRadius: fields["proximity"] as? Int32)
}

private func linkedStandalonePhoto(_ fields: LinkedStandaloneFields) throws -> TelegramMediaImage {
    let id: Int64 = try linkedStandaloneField(fields["id"])
    let hash: Int64 = try linkedStandaloneField(fields["hash"])
    let namespace: Int32 = try linkedStandaloneField(fields["namespace"])
    let bytes: [UInt8] = try linkedStandaloneField(fields["reference"])
    let reference = Data(bytes)
    let resource = try CloudPhotoSizeMediaResource(datacenterId: linkedStandaloneField(fields["dc"]), photoId: id,
        accessHash: hash, sizeSpec: linkedStandaloneField(fields["sizeSpec"]), size: fields["size"] as? Int64, fileReference: reference)
    let dimensions = try PixelDimensions(width: linkedStandaloneField(fields["width"]), height: linkedStandaloneField(fields["height"]))
    let representation = TelegramMediaImageRepresentation(dimensions: dimensions, resource: resource,
        progressiveSizes: [], immediateThumbnailData: nil)
    return TelegramMediaImage(imageId: MediaId(namespace: namespace, id: id), representations: [representation],
        immediateThumbnailData: nil, reference: .cloud(imageId: id, accessHash: hash, fileReference: reference),
        partialReference: nil, flags: [])
}

private func linkedStandaloneEnqueue(_ fields: LinkedStandaloneFields) throws -> StandaloneSendEnqueueMessage {
    let kind: String = try linkedStandaloneField(fields["kind"])
    let entities = try linkedStandaloneEntities(fields["entities"] as? [LinkedStandaloneFields] ?? [])
    let text = try StandaloneSendEnqueueMessage.Text(string: linkedStandaloneField(fields["text"]), entities: entities)
    let content: StandaloneSendEnqueueMessage.Content
    switch kind {
    case "text": content = .text(text: text)
    case "photo":
        content = try .arbitraryMedia(media: .standalone(media: linkedStandalonePhoto(linkedStandaloneField(fields["photo"]))), text: text)
    default: throw CocoaError(.featureUnsupported)
    }
    let reply = try (fields["reply"] as? LinkedStandaloneFields).map(linkedStandaloneId)
    var message = StandaloneSendEnqueueMessage(content: content, replyToMessageId: reply)
    message.groupingKey = fields["group"] as? Int64
    message.isSilent = try linkedStandaloneField(fields["silent"])
    return message
}

private func linkedStandaloneStore(_ fields: LinkedStandaloneFields) throws -> StoreMessage {
    let mediaFields = fields["map"] as? LinkedStandaloneFields
    let media: [Media] = try mediaFields.map { [try linkedStandaloneMap($0)] } ?? []
    return try StoreMessage(id: linkedStandaloneId(fields), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: fields["thread"] as? Int64, timestamp: linkedStandaloneField(fields["date"]),
        flags: StoreMessageFlags(rawValue: linkedStandaloneField(fields["flags"])), tags: [], globalTags: [],
        localTags: LocalMessageTags(rawValue: linkedStandaloneField(fields["localTags"])), forwardInfo: nil,
        authorId: linkedStandalonePeer(fields["author"]), text: linkedStandaloneField(fields["text"]), attributes: [], media: media)
}

private func linkedStandaloneRow(_ value: Message) -> LinkedStandaloneFields {
    let media = value.media.map { item -> [Any] in
        guard let map = item as? TelegramMediaMap else { return ["other"] }
        return ["map", map.latitude, map.longitude, linkedStandaloneOptional(map.accuracyRadius),
            linkedStandaloneOptional(map.liveBroadcastingTimeout)]
    }
    return ["text": value.text, "date": value.timestamp, "incoming": value.flags.contains(.Incoming),
        "localTags": value.localTags.rawValue, "thread": linkedStandaloneOptional(value.threadId), "media": media]
}

private func linkedStandaloneObserve<T, E>(_ signal: Signal<T, E>, host: OfflineAccountCase,
    event: @escaping (T) -> Any, error: @escaping (E) -> Any = { String(describing: $0) }) throws -> LinkedStandaloneFields {
    let values = Atomic<[Any]>(value: [])
    let failure = Atomic<Any?>(value: nil)
    let completed = try host.terminal(signal |> beforeNext { result in
        _ = values.modify { $0 + [event(result)] }
    } |> mapError { result -> E in
        _ = failure.swap(error(result))
        return result
    })
    return ["completed": completed, "values": values.with { $0 }, "error": linkedStandaloneOptional(failure.with { $0 })]
}

private func linkedStandaloneAction(_ fields: LinkedStandaloneFields, account: Account, host: OfflineAccountCase) throws -> Any {
    let op: String = try linkedStandaloneField(fields["op"])
    let messages = TelegramEngine(account: account).messages
    switch op {
    case "sendText":
        let attributes = try linkedStandaloneSendAttributes(fields)
        let reply = try (fields["reply"] as? LinkedStandaloneFields).map(linkedStandaloneId)
        return try linkedStandaloneObserve(standaloneSendMessage(account: account, peerId: linkedStandalonePeer(fields["peer"]),
            text: linkedStandaloneField(fields["text"]), attributes: attributes, media: nil, replyToMessageId: reply,
            threadId: fields["thread"] as? Int32), host: host, event: { $0 })
    case "sendBatch":
        let entries: [LinkedStandaloneFields] = try linkedStandaloneField(fields["messages"])
        let queued = try entries.map(linkedStandaloneEnqueue)
        let signal = try standaloneSendEnqueueMessages(accountPeerId: account.peerId, postbox: account.postbox,
            network: account.network, stateManager: account.stateManager, auxiliaryMethods: account.auxiliaryMethods,
            peerId: linkedStandalonePeer(fields["peer"]), threadId: fields["thread"] as? Int64, messages: queued)
        return try linkedStandaloneObserve(signal, host: host, event: { result in
            switch result {
            case let .progress(progress): return ["progress", progress] as [Any]
            case .done: return ["done"]
            }
        }, error: { error in
            ["peer": error.peerId.toInt64(), "reason": linkedStandaloneOptional(error.reason.map { String(describing: $0) })] as LinkedStandaloneFields
        })
    case "edit":
        let id = try linkedStandaloneId(fields)
        let entities = try (fields["entities"] as? [LinkedStandaloneFields]).map {
            try TextEntitiesMessageAttribute(entities: linkedStandaloneEntities($0))
        }
        let schedule = try (fields["schedule"] as? LinkedStandaloneFields).map(linkedStandaloneSchedule)
        let invert: Bool = try linkedStandaloneField(fields["invert"])
        let signal = try messages.requestEditMessage(messageId: id, text: linkedStandaloneField(fields["text"]), media: .keep,
            entities: entities, richText: nil, inlineStickers: [:], invertMediaAttribute: invert ? InvertMediaMessageAttribute() : nil,
            disableUrlPreview: linkedStandaloneField(fields["disablePreview"]), scheduleInfoAttribute: schedule)
        return try linkedStandaloneObserve(signal, host: host, event: { result in
            switch result {
            case let .progress(progress): return ["progress", progress] as [Any]
            case let .done(done): return ["done", done] as [Any]
            }
        })
    case "liveLocation":
        let id = try linkedStandaloneId(fields)
        let coordinate: (Double, Double, Int32?)? = try (fields["coordinate"] as? LinkedStandaloneFields).map {
            try (linkedStandaloneField($0["latitude"]), linkedStandaloneField($0["longitude"]), $0["accuracy"] as? Int32)
        }
        return try host.terminal(messages.requestEditLiveLocation(messageId: id, stop: linkedStandaloneField(fields["stop"]),
            coordinate: coordinate, heading: fields["heading"] as? Int32, proximityNotificationRadius: fields["proximity"] as? Int32,
            extendPeriod: fields["extend"] as? Int32))
    case "row":
        let id = try linkedStandaloneId(fields)
        return try host.first(account.postbox.transaction { tx in
            linkedStandaloneOptional(tx.getMessage(id).map(linkedStandaloneRow))
        })
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedStandaloneReply(_ value: Any?) throws -> ScriptedEngine.Reply {
    if let message = value as? String { return .error(message) }
    let bytes: [UInt8] = try linkedStandaloneField(value)
    return .value(Data(bytes))
}

func observeLinkedStandalone(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: LinkedStandaloneFields = [:]
    try host.withAccount { account, engine in
        let users: [Int64] = try linkedStandaloneField(input["users"])
        try host.seedUsers(users, in: account)
        let rows: [LinkedStandaloneFields] = try linkedStandaloneField(input["rows"])
        let stored = try rows.map(linkedStandaloneStore)
        if !stored.isEmpty {
            _ = try host.first(account.postbox.transaction { $0.addMessages(stored, location: .Random) })
        }
        let replies: [String: [Any]] = try linkedStandaloneField(input["replies"])
        for (method, values) in replies {
            engine.enqueue(method, try values.map { try linkedStandaloneReply($0) })
        }
        let order = Atomic<[String]>(value: [])
        let routes: LinkedStandaloneFields = try linkedStandaloneField(input["routes"])
        for (method, value) in routes {
            let reply = try linkedStandaloneReply(value)
            engine.route(method) { _ in
                _ = order.modify { $0 + [method] }
                return reply
            }
        }
        let methods: [String] = try linkedStandaloneField(input["methods"])
        let actions: [LinkedStandaloneFields] = try linkedStandaloneField(input["actions"])
        let trace = try actions.map { try linkedStandaloneAction($0, account: account, host: host) }
        result = ["trace": trace, "routeOrder": order.with { $0 },
            "payloads": Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })]
    }
    return result
}
#endif

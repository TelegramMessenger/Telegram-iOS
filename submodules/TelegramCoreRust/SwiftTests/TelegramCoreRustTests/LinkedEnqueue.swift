#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedEnqueueFields = [String: Any]

private func linkedEnqueueRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedEnqueueField<T>(_ input: LinkedEnqueueFields, _ key: String) throws -> T {
    try linkedEnqueueRequire(input[key] as? T)
}

private func linkedEnqueueOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedEnqueueJSON<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value), options: [.fragmentsAllowed])
}

private func linkedEnqueuePeer(_ input: LinkedEnqueueFields, _ key: String = "peer") throws -> PeerId {
    PeerId(try linkedEnqueueField(input, key) as Int64)
}

private func linkedEnqueueId(_ input: LinkedEnqueueFields) throws -> MessageId {
    MessageId(peerId: try linkedEnqueuePeer(input), namespace: try linkedEnqueueField(input, "namespace"), id: try linkedEnqueueField(input, "id"))
}

private func linkedEnqueueStory(_ input: LinkedEnqueueFields) throws -> StoryId {
    StoryId(peerId: try linkedEnqueuePeer(input), id: try linkedEnqueueField(input, "id"))
}

private func linkedEnqueueIdValue(_ id: MessageId) -> LinkedEnqueueFields {
    ["peer": id.peerId.toInt64(), "namespace": id.namespace, "id": id.id]
}

private func linkedEnqueueStoryValue(_ id: StoryId) -> LinkedEnqueueFields {
    ["peer": id.peerId.toInt64(), "id": id.id]
}

private func linkedEnqueueMedia(_ input: LinkedEnqueueFields) throws -> TelegramMediaImage {
    TelegramMediaImage(imageId: MediaId(namespace: try linkedEnqueueField(input, "namespace"), id: try linkedEnqueueField(input, "id")),
                       representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
}

private func linkedEnqueueMediaValue(_ id: MediaId) -> LinkedEnqueueFields {
    ["namespace": id.namespace, "id": id.id]
}

private func linkedEnqueueEntities(_ input: LinkedEnqueueFields) throws -> [MessageTextEntity] {
    let entities: [LinkedEnqueueFields] = try linkedEnqueueField(input, "entities")
    return try JSONDecoder().decode([MessageTextEntity].self, from: JSONSerialization.data(withJSONObject: entities))
}

private func linkedEnqueueInner(_ input: LinkedEnqueueFields) throws -> EngineMessageReplyInnerSubject {
    switch input["kind"] as? String {
    case "todo": return .todoItem(try linkedEnqueueField(input, "id"))
    case "poll": return .pollOption(Data(try linkedEnqueueField(input, "bytes") as [UInt8]))
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedEnqueueReply(_ input: LinkedEnqueueFields) throws -> EngineMessageReplySubject {
    let target: LinkedEnqueueFields = try linkedEnqueueField(input, "message")
    let quote = try (input["quote"] as? LinkedEnqueueFields).map { quote in
        EngineMessageReplyQuote(text: try linkedEnqueueField(quote, "text"), offset: quote["offset"] as? Int,
                                entities: try linkedEnqueueEntities(quote), media: nil)
    }
    return EngineMessageReplySubject(messageId: try linkedEnqueueId(target), quote: quote,
                                    innerSubject: try (input["inner"] as? LinkedEnqueueFields).map(linkedEnqueueInner))
}

private func linkedEnqueueAttributes(_ inputs: [LinkedEnqueueFields]) throws -> [MessageAttribute] {
    try inputs.map { input in
        switch input["kind"] as? String {
        case "schedule":
            return OutgoingScheduleInfoMessageAttribute(scheduleTime: try linkedEnqueueField(input, "time"), repeatPeriod: input["repeat"] as? Int32)
        case "entities":
            return TextEntitiesMessageAttribute(entities: try linkedEnqueueEntities(input))
        case "autoclear":
            return AutoclearTimeoutMessageAttribute(timeout: try linkedEnqueueField(input, "timeout"), countdownBeginTime: input["begin"] as? Int32)
        case "autoremove":
            return AutoremoveTimeoutMessageAttribute(timeout: try linkedEnqueueField(input, "timeout"), countdownBeginTime: input["begin"] as? Int32)
        case "quick":
            return OutgoingQuickReplyMessageAttribute(shortcut: try linkedEnqueueField(input, "shortcut"))
        case "rich":
            let text = RichText.plain(try linkedEnqueueField(input, "text"))
            let italic: Bool = try linkedEnqueueField(input, "italic")
            let page = InstantPage(blocks: [.paragraph(italic ? .italic(text) : text)], media: [:],
                                   isComplete: true, rtl: false, url: "", views: nil)
            return RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)
        case "paid":
            let stars = StarsAmount(value: try linkedEnqueueField(input, "value"), nanos: try linkedEnqueueField(input, "nanos"))
            return PaidStarsMessageAttribute(stars: stars, postponeSending: try linkedEnqueueField(input, "postpone"))
        case "derived":
            let entries: [String: [UInt8]] = try linkedEnqueueField(input, "entries")
            return DerivedDataMessageAttribute(data: entries.mapValues { CodableEntry(data: Data($0)) })
        case "deferred":
            return DeferredCloudIdMessageAttribute(id: try linkedEnqueueField(input, "id"), pts: input["pts"] as? Int32)
        case "forwardOptions":
            return ForwardOptionsMessageAttribute(hideNames: try linkedEnqueueField(input, "hideNames"), hideCaptions: try linkedEnqueueField(input, "hideCaptions"))
        case "videoTimestamp":
            return ForwardVideoTimestampAttribute(timestamp: try linkedEnqueueField(input, "timestamp"))
        case "replyStory":
            return ReplyStoryAttribute(storyId: try linkedEnqueueStory(input))
        case "ephemeral":
            let rawState: Int32 = try linkedEnqueueField(input, "state")
            let state = try linkedEnqueueRequire(EphemeralOutgoingMessageAttribute.State(rawValue: rawState))
            return EphemeralOutgoingMessageAttribute(botPeerId: try linkedEnqueuePeer(input), randomId: try linkedEnqueueField(input, "random"),
                                                    state: state, isWelcomeTemplate: try linkedEnqueueField(input, "welcome"))
        case "spoiler":
            return MediaSpoilerMessageAttribute()
        case "sendAs":
            return SendAsMessageAttribute(peerId: try linkedEnqueuePeer(input))
        default:
            throw CocoaError(.featureUnsupported)
        }
    }
}

private func linkedEnqueueItem(_ input: LinkedEnqueueFields) throws -> EnqueueMessage {
    let attributes = try linkedEnqueueAttributes(input["attributes"] as? [LinkedEnqueueFields] ?? [])
    let thread = input["thread"] as? Int64
    let correlation = input["correlation"] as? Int64
    if let source = input["source"] as? LinkedEnqueueFields {
        let autoGroup: Bool = try linkedEnqueueField(input, "autoGroup")
        return .forward(source: try linkedEnqueueId(source), threadId: thread, grouping: autoGroup ? .auto : .none,
                        attributes: attributes, correlationId: correlation)
    }
    return .message(text: try linkedEnqueueField(input, "text"), attributes: attributes, inlineStickers: [:], mediaReference: nil, threadId: thread,
                    replyToMessageId: try (input["reply"] as? LinkedEnqueueFields).map(linkedEnqueueReply),
                    replyToStoryId: try (input["story"] as? LinkedEnqueueFields).map(linkedEnqueueStory),
                    localGroupingKey: input["grouping"] as? Int64, correlationId: correlation, bubbleUpEmojiOrStickersets: [])
}

private func linkedEnqueueStored(_ input: LinkedEnqueueFields) throws -> StoreMessage {
    let id: LinkedEnqueueFields = try linkedEnqueueField(input, "message")
    let flags: UInt32 = try linkedEnqueueField(input, "flags")
    let attributes = try linkedEnqueueAttributes(input["attributes"] as? [LinkedEnqueueFields] ?? [])
    let media: [Media] = try (input["images"] as? [LinkedEnqueueFields] ?? []).map(linkedEnqueueMedia)
    return StoreMessage(id: try linkedEnqueueId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: input["grouping"] as? Int64,
                        threadId: input["thread"] as? Int64, timestamp: try linkedEnqueueField(input, "timestamp"),
                        flags: StoreMessageFlags(rawValue: flags), tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: try linkedEnqueuePeer(input, "author"), text: try linkedEnqueueField(input, "text"), attributes: attributes, media: media)
}

private func linkedEnqueueFixturePeer(_ input: LinkedEnqueueFields) throws -> Peer {
    let id = try linkedEnqueuePeer(input)
    let title: String = try linkedEnqueueField(input, "title")
    switch input["kind"] as? String {
    case "group":
        return TelegramGroup(id: id, title: title, photo: [], participantCount: try linkedEnqueueField(input, "participants"),
                             role: .creator(rank: nil), membership: .Member, flags: [], defaultBannedRights: nil,
                             migrationReference: nil, creationDate: 0, version: 1)
    case "broadcast", "forum":
        let flags: Int32 = try linkedEnqueueField(input, "infoFlags")
        let info: TelegramChannelInfo = input["kind"] as? String == "broadcast"
            ? .broadcast(.init(flags: .init(rawValue: flags))) : .group(.init(flags: .init(rawValue: flags)))
        return TelegramChannel(id: id, accessHash: .personal(try linkedEnqueueField(input, "accessHash")), title: title, username: nil,
                               photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info,
                               flags: .init(rawValue: try linkedEnqueueField(input, "flags")), restrictionInfo: nil, adminRights: nil,
                               bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
                               backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                               approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                               sendPaidMessageStars: nil, linkedMonoforumId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedEnqueueAttribute<T: MessageAttribute>(_ type: T.Type, _ message: Message) -> T? {
    message.attributes.lazy.compactMap { $0 as? T }.first
}

private func linkedEnqueueReplyValue(_ reply: ReplyMessageAttribute) throws -> LinkedEnqueueFields {
    let quote = try reply.quote.map { value -> LinkedEnqueueFields in
        ["text": value.text, "offset": linkedEnqueueOptional(value.offset), "entities": try linkedEnqueueJSON(value.entities),
         "media": linkedEnqueueOptional(value.media.flatMap { $0.id }.map(linkedEnqueueMediaValue)),
         "rich": linkedEnqueueOptional(value.richText?.map(\.plainText))]
    }
    let inner: LinkedEnqueueFields?
    switch reply.innerSubject {
    case let .todoItem(id): inner = ["kind": "todo", "id": id]
    case let .pollOption(data): inner = ["kind": "poll", "bytes": Array(data)]
    case nil: inner = nil
    }
    return ["message": linkedEnqueueIdValue(reply.messageId), "thread": linkedEnqueueOptional(reply.threadMessageId.map(linkedEnqueueIdValue)),
            "quote": linkedEnqueueOptional(quote), "inner": linkedEnqueueOptional(inner), "isQuote": reply.isQuote]
}

private func linkedEnqueueRow(_ message: Message, fields: [String]) throws -> LinkedEnqueueFields {
    var output: LinkedEnqueueFields = [:]
    for field in fields {
        switch field {
        case "id": output[field] = linkedEnqueueIdValue(message.id)
        case "text": output[field] = message.text
        case "timestamp": output[field] = message.timestamp
        case "author": output[field] = linkedEnqueueOptional(message.author?.id.toInt64())
        case "incoming": output[field] = message.flags.contains(.Incoming)
        case "grouping": output[field] = linkedEnqueueOptional(message.groupingKey)
        case "thread": output[field] = linkedEnqueueOptional(message.threadId)
        case "media": output[field] = message.media.compactMap { $0.id.map(linkedEnqueueMediaValue) }
        case "schedule":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(OutgoingScheduleInfoMessageAttribute.self, message).map {
                ["time": $0.scheduleTime, "repeat": linkedEnqueueOptional($0.repeatPeriod)] as LinkedEnqueueFields
            })
        case "quick": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(OutgoingQuickReplyMessageAttribute.self, message)?.shortcut)
        case "autoclear":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(AutoclearTimeoutMessageAttribute.self, message).map {
                ["timeout": $0.timeout, "begin": linkedEnqueueOptional($0.countdownBeginTime)] as LinkedEnqueueFields
            })
        case "autoremove":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(AutoremoveTimeoutMessageAttribute.self, message).map {
                ["timeout": $0.timeout, "begin": linkedEnqueueOptional($0.countdownBeginTime)] as LinkedEnqueueFields
            })
        case "correlation": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(OutgoingMessageInfoAttribute.self, message)?.correlationId)
        case "unique": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(OutgoingMessageInfoAttribute.self, message)?.uniqueId)
        case "reply":
            output[field] = try linkedEnqueueOptional(linkedEnqueueAttribute(ReplyMessageAttribute.self, message).map(linkedEnqueueReplyValue))
        case "story":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(ReplyStoryAttribute.self, message).map { linkedEnqueueStoryValue($0.storyId) })
        case "forwardAuthor": output[field] = linkedEnqueueOptional(message.forwardInfo?.author?.id.toInt64())
        case "forwardSource":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(ForwardSourceInfoAttribute.self, message).map { linkedEnqueueIdValue($0.messageId) })
        case "sourceReference":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(SourceReferenceMessageAttribute.self, message).map { linkedEnqueueIdValue($0.messageId) })
        case "videoTimestamp": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(ForwardVideoTimestampAttribute.self, message)?.timestamp)
        case "paid":
            output[field] = message.attributes.compactMap { $0 as? PaidStarsMessageAttribute }.map {
                ["value": $0.stars.value, "nanos": $0.stars.nanos, "postpone": $0.postponeSending] as LinkedEnqueueFields
            }
        case "derived":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(DerivedDataMessageAttribute.self, message)?.data.mapValues { Array($0.data) })
        case "spoiler": output[field] = linkedEnqueueAttribute(MediaSpoilerMessageAttribute.self, message) != nil
        case "ephemeral":
            output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(EphemeralOutgoingMessageAttribute.self, message).map {
                ["peer": $0.botPeerId.toInt64(), "random": $0.randomId, "state": $0.state.rawValue, "welcome": $0.isWelcomeTemplate] as LinkedEnqueueFields
            })
        case "signature": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(AuthorSignatureMessageAttribute.self, message)?.signature)
        case "views": output[field] = linkedEnqueueOptional(linkedEnqueueAttribute(ViewCountMessageAttribute.self, message)?.count)
        default: throw CocoaError(.featureUnsupported)
        }
    }
    return output
}

func observeLinkedEnqueue(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let users: [Int64] = try linkedEnqueueField(input, "users")
    let peers = try (input["peers"] as? [LinkedEnqueueFields] ?? []).map(linkedEnqueueFixturePeer)
    let replies: [String: [Any]] = try linkedEnqueueField(input, "replies")
    let methods: [String] = try linkedEnqueueField(input, "methods")
    let actions: [LinkedEnqueueFields] = try linkedEnqueueField(input, "actions")
    var result: LinkedEnqueueFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        if !peers.isEmpty {
            _ = try host.first(account.postbox.transaction { updatePeersCustom(transaction: $0, peers: peers, update: { _, new in new }) })
        }
        for (method, values) in replies {
            engine.enqueue(method, try values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try linkedEnqueueRequire(value as? [UInt8])))
            })
        }
        var dispatched: [String: ValuePromise<Bool>] = [:]
        for (method, error) in input["dispatchErrors"] as? [String: String] ?? [:] {
            let notification = ValuePromise<Bool>(false)
            dispatched[method] = notification
            engine.route(method) { _ in
                notification.set(true)
                return .error(error)
            }
        }
        var batches: [String: [MessageId?]] = [:]
        let trace: [Any] = try actions.map { action in
            let operation: String = try linkedEnqueueField(action, "op")
            let fields = action["fields"] as? [String] ?? []
            switch operation {
            case "store":
                let rows: [LinkedEnqueueFields] = try linkedEnqueueField(action, "rows")
                let messages = try rows.map(linkedEnqueueStored)
                return try host.terminal(account.postbox.transaction { $0.addMessages(messages, location: .Random) })
            case "cache":
                let peer = try linkedEnqueuePeer(action)
                let flags = action["flags"] as? Int32
                let timer = action["timer"] as? Int32
                return try host.terminal(account.postbox.transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peer], update: { _, _ in
                        let data = CachedUserData().withUpdatedAutoremoveTimeout(.known(timer.map { .init(peerValue: $0) }))
                        return flags.map { data.withUpdatedPeerStatusSettings(PeerStatusSettings(flags: .init(rawValue: $0))) } ?? data
                    })
                })
            case "status":
                let peer = try linkedEnqueuePeer(action)
                let flags = try host.first(account.postbox.transaction { ($0.getPeerCachedData(peerId: peer) as? CachedUserData)?.peerStatusSettings?.flags.rawValue })
                return linkedEnqueueOptional(flags)
            case "presence":
                let peer = try linkedEnqueuePeer(action)
                let presence = TelegramUserPresence(status: .present(until: try linkedEnqueueField(action, "until")), lastActivity: try linkedEnqueueField(action, "last"))
                return try host.terminal(account.postbox.transaction {
                    $0.updatePeerPresencesInternal(presences: [peer: presence], merge: { _, new in new })
                })
            case "enqueue", "welcome":
                let peer = try linkedEnqueuePeer(action)
                let entries: [LinkedEnqueueFields] = try linkedEnqueueField(action, "items")
                let messages = try entries.map(linkedEnqueueItem)
                let signal = operation == "welcome"
                    ? enqueueWelcomeMessages(account: account, peerId: peer, messages: messages)
                    : enqueueMessages(account: account, peerId: peer, messages: messages)
                let ids = try host.first(signal)
                if let name = action["save"] as? String { batches[name] = ids }
                let rows = try host.first(account.postbox.transaction { transaction in ids.map { $0.flatMap { transaction.getMessage($0) } } })
                return try zip(ids, rows).map { id, row -> Any in
                    guard let id else { return NSNull() }
                    return ["namespace": id.namespace, "row": try linkedEnqueueOptional(row.map { try linkedEnqueueRow($0, fields: fields) })] as LinkedEnqueueFields
                }
            case "resend", "read":
                let entries: [LinkedEnqueueFields] = try linkedEnqueueField(action, "ids")
                let ids = try entries.map(linkedEnqueueId)
                if operation == "resend" { return try host.terminal(resendMessages(account: account, messageIds: ids)) }
                let rows = try host.first(account.postbox.transaction { transaction in ids.map { transaction.getMessage($0) } })
                return try rows.map { try linkedEnqueueOptional($0.map { try linkedEnqueueRow($0, fields: fields) }) }
            case "top":
                let peer = try linkedEnqueuePeer(action)
                let namespace: Int32 = try linkedEnqueueField(action, "namespace")
                let message = try host.first(account.postbox.transaction { transaction in
                    transaction.getTopPeerMessageIndex(peerId: peer, namespace: namespace).flatMap { transaction.getMessage($0.id) }
                })
                return try linkedEnqueueOptional(message.map { try linkedEnqueueRow($0, fields: fields) })
            case "waitDispatch":
                let method: String = try linkedEnqueueField(action, "method")
                let notification = try linkedEnqueueRequire(dispatched[method])
                return try host.first(notification.get() |> filter { $0 })
            case "waitEphemeral":
                let batch: String = try linkedEnqueueField(action, "batch")
                let index: Int = try linkedEnqueueField(action, "index")
                let ids = try linkedEnqueueRequire(batches[batch])
                guard ids.indices.contains(index), let id = ids[index] else { throw CocoaError(.fileReadCorruptFile) }
                let state: Int32 = try linkedEnqueueField(action, "state")
                let message = try host.first(account.postbox.messageView(id)
                |> map { $0.message }
                |> filter { row in row.flatMap { linkedEnqueueAttribute(EphemeralOutgoingMessageAttribute.self, $0)?.state.rawValue } == state })
                return try linkedEnqueueOptional(message.map { try linkedEnqueueRow($0, fields: fields) })
            case "hashtags":
                return try host.first(_internal_recentlyUsedHashtags(postbox: account.postbox))
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
    }
    return result
}
#endif

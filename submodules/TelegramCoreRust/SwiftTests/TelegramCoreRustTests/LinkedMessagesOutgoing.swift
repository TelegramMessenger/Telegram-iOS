#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func outgoingNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func outgoingInt(_ value: Any?) -> Int32 {
    Int32(truncatingIfNeeded: outgoingNumber(value))
}

private func outgoingPeerId(_ value: Any?) -> PeerId {
    PeerId(outgoingNumber(value))
}

private func outgoingOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func outgoingPeer(_ fields: Fields, host: OfflineAccountCase) -> Peer {
    let id = outgoingPeerId(fields["id"])
    return host.fixtureUser(id.toInt64())
}

private func outgoingRepresentation(_ fileId: Int64) -> TelegramMediaImageRepresentation {
    TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: LocalFileMediaResource(fileId: fileId), progressiveSizes: [], immediateThumbnailData: nil)
}

private func outgoingFile(_ fields: Fields) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: outgoingNumber(fields["file"])), partialReference: nil, resource: LocalFileMediaResource(fileId: outgoingNumber(fields["file"])), previewRepresentations: (fields["previews"] as? [Any] ?? []).map { outgoingRepresentation(outgoingNumber($0)) }, videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: nil, attributes: [], alternativeRepresentations: [])
}

private func outgoingMedia(_ fields: Fields) -> Media {
    if fields["image"] != nil {
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: outgoingNumber(fields["image"])), representations: (fields["sizes"] as! [Any]).map { outgoingRepresentation(outgoingNumber($0)) }, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: (fields["video"] as? Fields).map(outgoingFile))
    }
    if let items = fields["paid"] as? [Any] {
        return TelegramMediaPaidContent(amount: 5, extendedMedia: items.map { item -> TelegramExtendedMedia in
            if let media = item as? Fields {
                return .full(media: outgoingMedia(media))
            }
            return .preview(dimensions: nil, immediateThumbnailData: nil, videoDuration: nil)
        })
    }
    if fields["contact"] != nil {
        return TelegramMediaContact(firstName: "C", lastName: "", phoneNumber: "1", peerId: nil, vCardData: nil)
    }
    return outgoingFile(fields)
}

private func outgoingPage(_ values: [Fields]) -> InstantPage {
    var media: [MediaId: Media] = [:]
    for (index, fields) in values.enumerated() {
        media[MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(index))] = outgoingMedia(fields)
    }
    return InstantPage(blocks: [], rawMedia: media, isComplete: true, rtl: false, url: "", views: nil)
}

private func outgoingSeed(_ input: Fields, transaction: Transaction) {
    for message in input["messages"] as? [Fields] ?? [] {
        let id = message["id"] as! [NSNumber]
        let peerId = PeerId(id[0].int64Value)
        var attributes: [MessageAttribute] = []
        if let rich = message["rich"] as? [Fields] {
            attributes.append(RichTextMessageAttribute(instantPage: outgoingPage(rich), fullInstantPage: (message["full"] as? [Fields]).map(outgoingPage)))
        }
        let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: id[1].int32Value, id: id[2].int32Value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: StoreMessageFlags(rawValue: UInt32(outgoingNumber(message["flags"]))), tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: peerId, text: "", attributes: attributes, media: (message["media"] as? [Fields] ?? []).map(outgoingMedia))], location: .UpperHistoryBlock)
    }
}

private func outgoingAttribute(_ attribute: MessageAttribute) -> [Any] {
    switch attribute {
    case let value as NotificationInfoMessageAttribute:
        return ["notification", Int(value.flags.rawValue)]
    case let value as OutgoingScheduleInfoMessageAttribute:
        return ["schedule", Int(value.scheduleTime), outgoingOptional(value.repeatPeriod.map { Int($0) })]
    case let value as PaidStarsMessageAttribute:
        return ["paid", value.stars.value, value.postponeSending]
    case let value as TextEntitiesMessageAttribute:
        return ["entities", value.entities.map { [$0.range.lowerBound, $0.range.upperBound] }]
    case let value as ReplyMessageAttribute:
        return ["reply", Int(value.messageId.id)]
    case let value as ReplyStoryAttribute:
        return ["story", value.storyId.peerId.toInt64(), Int(value.storyId.id)]
    case let value as InlineBotMessageAttribute:
        return ["via", outgoingOptional(value.peerId?.toInt64()), outgoingOptional(value.title)]
    case let value as OutgoingChatContextResultMessageAttribute:
        return ["context", value.queryId, value.id, value.hideVia]
    case is OutgoingMessageInfoAttribute:
        return ["info"]
    default:
        return ["other", String(describing: type(of: attribute))]
    }
}

private func outgoingStored(_ message: Message?) -> Any {
    guard let message else {
        return NSNull()
    }
    let media = message.media.map { item -> Any in
        if let file = item as? TelegramMediaFile {
            return ["file", file.resource.id.stringRepresentation]
        }
        return "other"
    }
    let scheduled = message.id.namespace == Namespaces.Message.ScheduledLocal
    return [
        [Int(message.id.namespace), Int(message.id.id)],
        Int(message.flags.rawValue),
        message.text,
        outgoingOptional(message.threadId),
        scheduled ? Int(message.timestamp) as Any : NSNull(),
        message.attributes.map(outgoingAttribute),
        media
    ] as [Any]
}

private func outgoingResult(_ fields: Fields) -> ChatContextResult {
    let message: ChatContextResultMessage = .auto(caption: fields["caption"] as! String, entities: nil, replyMarkup: nil)
    let file = (fields["file"] as? NSNumber).map { _ in outgoingFile(fields) }
    return .internalReference(ChatContextResult.InternalReference(queryId: outgoingNumber(fields["query"]), id: fields["id"] as! String, type: fields["type"] as! String, title: nil, description: nil, image: nil, file: file, message: message))
}

private func outgoingContent(_ fields: Fields) -> EngineOutgoingMessageContent {
    switch fields["kind"] as! String {
    case "text":
        let entities = (fields["entities"] as? [[NSNumber]] ?? []).map { MessageTextEntity(range: $0[0].intValue ..< $0[1].intValue, type: .Bold) }
        return .text(fields["text"] as! String, entities)
    case "file":
        return .file(.standalone(media: outgoingFile(fields)))
    case "context":
        let result = outgoingResult(fields)
        let collection = ChatContextResultCollection(botId: outgoingPeerId(fields["bot"]), peerId: outgoingPeerId(fields["bot"]), query: "q", geoPoint: nil, queryId: outgoingNumber(fields["query"]), nextOffset: nil, presentation: .list, switchPeer: nil, webView: nil, results: [result], cacheTimeout: 0)
        return .contextResult(collection, result)
    default:
        return .preparedInlineMessage(PreparedInlineMessage(botId: outgoingPeerId(fields["bot"]), queryId: outgoingNumber(fields["query"]), result: outgoingResult(fields), peerTypes: []))
    }
}

func observeLinkedMessagesOutgoing(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Fields] ?? []).map { outgoingPeer($0, host: host) }, update: { _, updated in updated })
            outgoingSeed(input, transaction: transaction)
            return true
        })
        let messages = TelegramEngine(account: account).messages
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "resources":
                trace.append(try host.first(messages.unsentAndFailedMessageResources()).map { $0.id.stringRepresentation })
            case "send":
                let to = outgoingPeerId(action["to"])
                let reply = (action["reply"] as? NSNumber).map { EngineMessageReplySubject(messageId: MessageId(peerId: to, namespace: Namespaces.Message.Cloud, id: $0.int32Value), quote: nil, innerSubject: nil) }
                let story = (action["story"] as? [NSNumber]).map { StoryId(peerId: PeerId($0[0].int64Value), id: $0[1].int32Value) }
                let signal = messages.enqueueOutgoingMessage(to: to, replyTo: reply, threadId: (action["thread"] as? NSNumber)?.int64Value, storyId: story, content: outgoingContent(action["content"] as! Fields), silentPosting: action["silent"] as? Bool ?? false, scheduleTime: (action["schedule"] as? NSNumber)?.int32Value, sendPaidMessageStars: (action["stars"] as? NSNumber).map { StarsAmount(value: $0.int64Value, nanos: 0) })
                switch try host.first(dematerialize(signal: signal)) {
                case let .Next(ids):
                    trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                        ids.map { id in outgoingStored(id.flatMap { transaction.getMessage($0) }) }
                    }))
                case .Completion:
                    trace.append("completed")
                case .Error:
                    trace.append("failed")
                }
            default:
                trace.append("unknown")
            }
        }
    }
    return trace
}
#endif

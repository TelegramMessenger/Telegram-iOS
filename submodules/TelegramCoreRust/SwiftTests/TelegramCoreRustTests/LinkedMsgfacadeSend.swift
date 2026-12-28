#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import XCTest
@testable import TelegramCore

private func msgfacadeSendNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeSendInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeSendOptionalInt(_ value: Any?) -> Int64? {
    (value as? NSNumber)?.int64Value
}

private func msgfacadeSendPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeSendInt(value))
}

private func msgfacadeSendId(_ peer: Any?, _ id: Any?, _ namespace: Int32 = 0) -> MessageId {
    MessageId(peerId: msgfacadeSendPeerId(peer), namespace: namespace, id: Int32(msgfacadeSendInt(id)))
}

private func msgfacadeSendPeer(_ fields: [String: Any]) -> Peer {
    let id = msgfacadeSendPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let kind = fields["kind"] as! String
    if kind == "user" || kind == "bot" {
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "bot" ? BotUserInfo(flags: [.canEdit], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    var flags = TelegramChannelFlags()
    if kind == "forum" { flags.insert(.isForum) }
    return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func msgfacadeSendRow(_ fields: [String: Any]) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    if let values = fields["reactions"] as? [String] {
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: values.map { MessageReaction(value: .builtin($0), count: 1, chosenOrder: nil) }, recentPeers: [], topPeers: []))
    }
    if let period = msgfacadeSendOptionalInt(fields["live"]) {
        media.append(TelegramMediaMap(latitude: 1, longitude: 2, heading: nil, accuracyRadius: nil, venue: nil, liveBroadcastingTimeout: Int32(period), liveProximityNotificationRadius: nil))
    }
    let author = msgfacadeSendPeerId(fields["author"] ?? fields["peer"])
    return StoreMessage(id: msgfacadeSendId(fields["peer"], fields["id"]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: msgfacadeSendOptionalInt(fields["thread"]), timestamp: Int32(msgfacadeSendOptionalInt(fields["date"]) ?? 100),
        flags: StoreMessageFlags(rawValue: UInt32(msgfacadeSendOptionalInt(fields["flags"]) ?? 0)),
        tags: MessageTags(rawValue: UInt32(msgfacadeSendOptionalInt(fields["tags"]) ?? 0)),
        globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: "m", attributes: attributes, media: media)
}

private func msgfacadeSendEnd<T, E>(_ signal: Signal<T, E>, timeout: Double = 5, _ describe: @escaping (T) -> Any) -> [String: Any] {
    let values = Atomic<[Any]>(value: [])
    let state = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(next: { value in
        _ = values.modify { $0 + [describe(value)] }
    }, error: { error in
        _ = state.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = state.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: timeout)
    return ["values": values.with { $0 }, "end": state.with { $0 }]
}

private func msgfacadeSendAttributes(_ attributes: [MessageAttribute]) -> [String] {
    attributes.compactMap { attribute -> String? in
        if let value = attribute as? NotificationInfoMessageAttribute {
            return value.flags.contains(.muted) ? "muted" : "notification"
        }
        if let value = attribute as? OutgoingScheduleInfoMessageAttribute {
            return "schedule \(value.scheduleTime)"
        }
        if let value = attribute as? PaidStarsMessageAttribute {
            return "stars \(value.stars.value) \(value.postponeSending)"
        }
        if let value = attribute as? TextEntitiesMessageAttribute {
            return "entities " + value.entities.map { "\($0.range.lowerBound)-\($0.range.upperBound)" }.joined(separator: ",")
        }
        if let value = attribute as? OutgoingChatContextResultMessageAttribute {
            return "result \(value.queryId) \(value.id) \(value.hideVia)"
        }
        if let value = attribute as? InlineBotMessageAttribute {
            return "via \(value.peerId?.toInt64() ?? 0)"
        }
        if let value = attribute as? ReplyMessageAttribute {
            return "reply \(value.messageId.id)"
        }
        return nil
    }.sorted()
}

private func msgfacadeSendResult(_ queryId: Int64, _ text: String?) -> ChatContextResult {
    let message: ChatContextResultMessage
    if let text {
        message = .text(text: text, entities: nil, richText: nil, disableUrlPreview: false, previewParameters: nil, replyMarkup: nil)
    } else {
        message = .auto(caption: "", entities: nil, replyMarkup: nil)
    }
    return .internalReference(ChatContextResult.InternalReference(queryId: queryId, id: "r\(queryId)", type: "article", title: nil, description: nil, image: nil, file: nil, message: message))
}

private func msgfacadeSendMessage(_ message: EnqueueMessage?) -> Any {
    guard let message, case let .message(text, attributes, _, mediaReference, threadId, replyTo, _, _, _, _) = message else {
        return NSNull()
    }
    return [text, msgfacadeSendAttributes(attributes), mediaReference == nil, msgfacadeSendNull(threadId), msgfacadeSendNull(replyTo?.messageId.id)] as [Any]
}

private func msgfacadeSendPrivacy(_ privacy: TelegramPaidReactionPrivacy) -> String {
    switch privacy {
    case .default:
        return "default"
    case .anonymous:
        return "anonymous"
    case let .peer(peerId):
        return "peer \(peerId.toInt64())"
    }
}

private func msgfacadeSendPrivacyValue(_ value: Any?) -> TelegramPaidReactionPrivacy? {
    if let peer = value as? NSNumber {
        return .peer(PeerId(peer.int64Value))
    }
    switch value as? String {
    case "anonymous":
        return .anonymous
    case "default":
        return .default
    default:
        return nil
    }
}

func observeLinkedMsgfacadeSend(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var payloads: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let messages = TelegramEngine(account: account).messages
        for (method, values) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, values.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func settle(_ body: @escaping (Transaction) -> Bool) throws {
            for _ in 0 ..< 200 {
                if try transaction(body) {
                    return
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        func requested(_ method: String) {
            for _ in 0 ..< 200 {
                if !engine.payloads(method).isEmpty {
                    return
                }
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let peers = (step[1] as! [[String: Any]]).map(msgfacadeSendPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated }) }
            case "rows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeSendRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .UpperHistoryBlock) }
            case "enqueue":
                let fields = step[1] as! [String: Any]
                let peerId = msgfacadeSendPeerId(fields["peer"])
                let content: EngineOutgoingMessageContent
                switch fields["content"] as! String {
                case "text":
                    let entities = (fields["entities"] as? [[Int]] ?? []).map { MessageTextEntity(range: $0[0] ..< $0[1], type: .Bold) }
                    content = .text(fields["text"] as! String, entities)
                case "file":
                    content = .file(.standalone(media: TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 5), partialReference: nil, resource: CloudDocumentMediaResource(datacenterId: 2, fileId: 5, accessHash: 6, size: 10, fileReference: Data([1]), fileName: nil), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "a/b", size: 10, attributes: [], alternativeRepresentations: [])))
                case "context":
                    let botId = msgfacadeSendPeerId(fields["bot"])
                    let result = msgfacadeSendResult(msgfacadeSendInt(fields["query"]), fields["text"] as? String)
                    content = .contextResult(ChatContextResultCollection(botId: botId, peerId: peerId, query: "q", geoPoint: nil, queryId: 1, nextOffset: nil, presentation: .list, switchPeer: nil, webView: nil, results: [result], cacheTimeout: 0), result)
                default:
                    let result = msgfacadeSendResult(msgfacadeSendInt(fields["query"]), fields["text"] as? String)
                    content = .preparedInlineMessage(PreparedInlineMessage(botId: msgfacadeSendPeerId(fields["bot"]), queryId: 1, result: result, peerTypes: []))
                }
                let signal = messages.enqueueOutgoingMessage(to: peerId, replyTo: msgfacadeSendOptionalInt(fields["reply"]).map { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: 0, id: Int32($0)), quote: nil, innerSubject: nil) }, threadId: msgfacadeSendOptionalInt(fields["thread"]), content: content, silentPosting: fields["silent"] != nil, scheduleTime: msgfacadeSendOptionalInt(fields["schedule"]).map { Int32($0) }, sendPaidMessageStars: msgfacadeSendOptionalInt(fields["stars"]).map { StarsAmount(value: $0, nanos: 0) })
                trace.append(msgfacadeSendEnd(signal, { $0.map { $0 != nil } }))
            case "contextEnqueue":
                let peerId = msgfacadeSendPeerId(step[1])
                trace.append(messages.enqueueOutgoingMessageWithChatContextResult(to: peerId, threadId: msgfacadeSendOptionalInt(step[4]), botId: msgfacadeSendPeerId(step[2]), result: msgfacadeSendResult(msgfacadeSendInt(step[3]), step[5] as? String), hideVia: false, silentPosting: false, sendPaidMessageStars: nil))
            case "outgoing":
                trace.append(msgfacadeSendMessage(messages.outgoingMessageWithChatContextResult(to: msgfacadeSendPeerId(step[1]), threadId: msgfacadeSendOptionalInt(step[4]), botId: msgfacadeSendPeerId(step[2]), result: msgfacadeSendResult(msgfacadeSendInt(step[3]), step[5] as? String), replyToMessageId: nil, replyToStoryId: nil, hideVia: false, silentPosting: true, scheduleTime: nil, sendPaidMessageStars: StarsAmount(value: 3, nanos: 0), postpone: true, correlationId: nil)))
            case "sent":
                let peerId = msgfacadeSendPeerId(step[1])
                let count = Int(msgfacadeSendInt(step[2]))
                let namespace = step.count > 3 ? Int32(msgfacadeSendInt(step[3])) : Namespaces.Message.Local
                func stored(_ tx: Transaction) -> [Message] {
                    var result: [Message] = []
                    if let top = tx.getTopPeerMessageId(peerId: peerId, namespace: namespace) {
                        for id in 1 ... top.id {
                            if let message = tx.getMessage(MessageId(peerId: peerId, namespace: namespace, id: id)) {
                                result.append(message)
                            }
                        }
                    }
                    return result
                }
                try settle { stored($0).count >= count }
                trace.append(try transaction { tx -> Any in
                    stored(tx).map { message -> [Any] in
                        [message.text, msgfacadeSendAttributes(message.attributes), message.media.map { $0 is TelegramMediaFile ? "file" : "other" }, msgfacadeSendNull(message.threadId)]
                    }.sorted { ($0[0] as! String) < ($1[0] as! String) }
                })
            case "react":
                let id = msgfacadeSendId(step[2], step[3])
                let values = (step[4] as! [String]).map { UpdateMessageReaction.builtin($0) }
                if step[1] as! String == "set" {
                    messages.setMessageReactions(ids: [id], reactions: values)
                } else {
                    messages.addMessageReactions(ids: [id], reactions: values)
                }
                let expected = step[5] as! [String]
                func pending(_ tx: Transaction) -> [String]? {
                    tx.getMessage(id)?.attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.first?.reactions.compactMap { reaction -> String? in
                        if case let .builtin(value) = reaction.value { return value }
                        return nil
                    }
                }
                try settle { pending($0) == expected }
                trace.append(try transaction { tx -> Any in msgfacadeSendNull(pending(tx)) })
            case "stars":
                let id = msgfacadeSendId(step[1], step[2])
                trace.append(msgfacadeSendEnd(messages.sendStarsReaction(id: id, count: Int(msgfacadeSendInt(step[3])), privacy: msgfacadeSendPrivacyValue(step[4])), { msgfacadeSendPrivacy($0) }))
            case "cancelStars":
                let id = msgfacadeSendId(step[1], step[2])
                messages.cancelPendingSendStarsReaction(id: id)
                try settle { tx in tx.getMessage(id)!.attributes.allSatisfy { !($0 is PendingStarsReactionsMessageAttribute) } }
            case "forceStars":
                messages.forceSendPendingSendStarsReaction(id: msgfacadeSendId(step[1], step[2]))
            case "forcePaid":
                messages.forceSendPostponedPaidMessage(peerId: msgfacadeSendPeerId(step[1]))
            case "pendingStars":
                let id = msgfacadeSendId(step[1], step[2])
                trace.append(try transaction { tx -> Any in
                    let attribute = tx.getMessage(id)!.attributes.compactMap { $0 as? PendingStarsReactionsMessageAttribute }.first
                    let queued = tx.getPendingMessageAction(type: .sendStarsReaction, id: id) is SendStarsReactionsAction
                    return [msgfacadeSendNull(attribute.map { [$0.count, msgfacadeSendPrivacy($0.privacy)] as [Any] }), queued] as [Any]
                })
            case "refresh":
                trace.append(msgfacadeSendEnd(messages.refreshMessageReactions(id: msgfacadeSendId(step[1], step[2], Int32(msgfacadeSendInt(step[3])))), { _ in "value" }))
            case "privacy":
                trace.append(msgfacadeSendEnd(messages.updateStarsReactionPrivacy(id: msgfacadeSendId(step[1], step[2]), privacy: msgfacadeSendPrivacyValue(step[3])!), { _ in "value" }))
                trace.append(try transaction { tx -> Any in msgfacadeSendPrivacy(_internal_getStarsReactionDefaultPrivacy(transaction: tx)) })
            case "seedHashtags":
                _ = try transaction { tx in
                    for value in step[1] as! [String] {
                        addRecentlyUsedHashtag(transaction: tx, string: value)
                    }
                }
            case "removeHashtag":
                trace.append(msgfacadeSendEnd(messages.removeRecentlyUsedHashtag(string: step[1] as! String), { _ in "value" }))
            case "hashtags":
                trace.append(try host.first(messages.recentlyUsedHashtags()))
            case "liveLocations":
                let shown = messages.topPeerActiveLiveLocationMessages(peerId: msgfacadeSendPeerId(step[1])) |> filter { !$0.1.isEmpty } |> take(1)
                trace.append(msgfacadeSendEnd(shown, { peer, messages in
                    [msgfacadeSendNull(peer?.id.toInt64()), messages.map { $0.id.id }] as [Any]
                }))
            case "readStats":
                trace.append(msgfacadeSendEnd(messages.messageReadStats(id: msgfacadeSendId(step[1], step[2])), { stats in
                    msgfacadeSendNull(stats.map { [$0.reactionCount, $0.peers.map { $0.id.toInt64() }, $0.readTimestamps.map { [$0.key.toInt64(), Int64($0.value)] }] as [Any] })
                }))
            case "prepared":
                trace.append(msgfacadeSendEnd(messages.getPreparedInlineMessage(botId: msgfacadeSendPeerId(step[1]), id: step[2] as! String), { msgfacadeSendNull($0.map { $0.queryId }) }))
            case "download":
                trace.append(msgfacadeSendEnd(messages.checkBotDownload(botId: msgfacadeSendPeerId(step[1]), fileName: step[2] as! String, url: step[3] as! String), { $0 }))
            case "ads":
                let context = messages.adMessages(peerId: msgfacadeSendPeerId(step[1]), activateManually: true)
                trace.append(try host.first(context.state |> map { state -> Any in
                    [msgfacadeSendNull(state.interPostInterval), state.messages.count, msgfacadeSendNull(state.startDelay), msgfacadeSendNull(state.betweenDelay)] as [Any]
                }))
            case "reactionList":
                let id = msgfacadeSendId(step[1], step[2])
                let message = try transaction { tx in tx.getMessage(id)! }
                let context = messages.messageReactionList(message: EngineMessage(message), readStats: nil, reaction: nil)
                requested("messages.getMessageReactionsList")
                trace.append(try host.first(context.state |> map { state -> Any in
                    [state.totalCount, state.items.count, state.hasOutgoingReaction] as [Any]
                }))
            case "unreadSeed":
                let peerId = msgfacadeSendPeerId(step[1])
                let count = Int32(msgfacadeSendInt(step[2]))
                _ = try transaction { tx in
                    tx.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 0, maxKnownId: 1 + count, count: count, markedUnread: false)]])
                    tx.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                }
            case "readState":
                let peerId = msgfacadeSendPeerId(step[1])
                trace.append(try transaction { tx -> Any in
                    msgfacadeSendNull(tx.getCombinedPeerReadState(peerId).map { [$0.count, $0.markedUnread] as [Any] })
                })
            case "markAllRead":
                trace.append(msgfacadeSendEnd(messages.markAllChatsAsReadInteractively(items: [(groupId: .root, filterPredicate: nil)]), { _ in "value" }))
            case "toggleUnread":
                trace.append(msgfacadeSendEnd(messages.togglePeersUnreadMarkInteractively(peerIds: (step[1] as! [NSNumber]).map { PeerId($0.int64Value) }, setToValue: (step[2] as? NSNumber).map { $0.int64Value != 0 }), { _ in "value" }))
            case "forumTopics":
                trace.append(msgfacadeSendEnd(messages.requestForumTopics(peerId: msgfacadeSendPeerId(step[1]), query: step[2] as? String, iconEmojiId: msgfacadeSendOptionalInt(step[3]), isClosed: msgfacadeSendOptionalInt(step[4]).map { $0 != 0 }, offset: nil, limit: 9), { _ in "page" }))
            case "searchTopics":
                trace.append(msgfacadeSendEnd(messages.searchForumTopics(peerId: msgfacadeSendPeerId(step[1]), query: step[2] as? String), { $0.count }))
            case "factEdit":
                trace.append(msgfacadeSendEnd(messages.editMessageFactCheck(messageId: msgfacadeSendId(step[1], step[2]), text: step[3] as! String, entities: []), { _ in "value" }))
            case "factDelete":
                trace.append(msgfacadeSendEnd(messages.deleteMessageFactCheck(messageId: msgfacadeSendId(step[1], step[2])), { _ in "value" }))
            case "factGet":
                trace.append(msgfacadeSendEnd(messages.getMessagesFactCheck(messageIds: [msgfacadeSendId(step[1], step[2])]), timeout: 0.5, { _ in "value" }))
            case "widgetAnswer":
                let id = msgfacadeSendId(step[1], step[2])
                let data = Data((step[3] as! String).utf8)
                let signal = msgfacadeSendInt(step[4]) == 0 ? messages.requestBotWidgetQueryAnswer(messageId: id, data: data) : messages.requestBotWidgetQueryAnswer(messageId: id, queryType: .data(withWallet: true), data: data)
                trace.append(msgfacadeSendEnd(signal, { msgfacadeSendNull($0.map { String(data: $0, encoding: .utf8)! }) }))
            case "widgetPoll":
                trace.append(msgfacadeSendEnd(messages.pollWidgetPublicData(messageId: msgfacadeSendId(step[1], step[2]), widgetId: 7), timeout: 0.3, { _ in "value" }))
            case "localWidgets":
                let peerId = msgfacadeSendPeerId(step[1])
                let posts = (step[2] as! [String]).map { EngineLocalWidgetPost(html: "<p>x</p>", width: 10, height: 20, caption: $0, photos: []) }
                trace.append(msgfacadeSendEnd(messages.debugInsertLocalWidgetMessages(peerId: peerId, posts: posts), { $0 }))
            case "counters":
                let threadId = msgfacadeSendOptionalInt(step[2])
                let peerId = msgfacadeSendPeerId(step[1])
                let signal = threadId.map { messages.keepMessageCountersSyncrhonized(peerId: peerId, threadId: $0) } ?? messages.keepMessageCountersSyncrhonized(peerId: peerId)
                trace.append(msgfacadeSendEnd(signal, timeout: 0.3, { _ in "value" }))
            case "metric":
                let metric = TelegramMessageReadMetric(id: 4, messageId: msgfacadeSendId(step[1], step[2]), timeInViewMs: 1000, activeTimeInViewMs: 500, heightToViewportRatio: 0.5, seenRangeRatio: 0.25, eventTime: msgfacadeSendOptionalInt(step[3]).map { Int32($0) })
                trace.append(metric.logDescription)
            case "postSearch":
                let states = (step[1] as! [[Any]]).map { fields in
                    TelegramGlobalPostSearchState(totalFreeSearches: Int32(msgfacadeSendInt(fields[0])), remainingFreeSearches: Int32(msgfacadeSendInt(fields[1])), price: StarsAmount(value: msgfacadeSendInt(fields[2]), nanos: 0), unlockTimestamp: msgfacadeSendOptionalInt(fields[3]).map { Int32($0) })
                }
                trace.append(states.map { states[0] == $0 })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            payloads[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "payloads": payloads]
}
#endif

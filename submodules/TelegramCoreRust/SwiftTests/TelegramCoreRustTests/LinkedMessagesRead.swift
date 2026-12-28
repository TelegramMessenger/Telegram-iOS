#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func readNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func readInt(_ value: Any?) -> Int32 {
    Int32(truncatingIfNeeded: readNumber(value))
}

private func readPeerId(_ value: Any?) -> PeerId {
    PeerId(readNumber(value))
}

private func readMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func readOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func readPeer(_ fields: Fields) -> Peer {
    let id = readPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: .personal(raw + 100), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        var flags: TelegramChannelFlags = []
        if fields["forum"] as? Bool == true { flags.insert(.isForum) }
        if fields["monoforum"] as? Bool == true { flags.insert(.isMonoforum) }
        if fields["tabs"] as? Bool == true { flags.insert(.displayForumAsTabs) }
        let status: TelegramChannelParticipationStatus = fields["left"] as? Bool == true ? .left : .member
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: status, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: readPeerId(fields["user"]), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
}

private func readFile(_ id: Int64, _ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
    TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: nil, attributes: attributes, alternativeRepresentations: [])
}

private func readMedia(_ fields: [Any], id: Int64) -> Media {
    let duration = fields.count > 1 ? (fields[1] as! NSNumber).doubleValue : 0
    switch fields[0] as! String {
    case "image":
        return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    case "voice":
        return readFile(id, [.Audio(isVoice: true, duration: Int(duration), title: nil, performer: nil, waveform: nil)])
    case "music":
        return readFile(id, [.Audio(isVoice: false, duration: Int(duration), title: nil, performer: nil, waveform: nil)])
    case "round":
        return readFile(id, [.Video(duration: duration, size: PixelDimensions(width: 10, height: 10), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)])
    case "video":
        return readFile(id, [.Video(duration: duration, size: PixelDimensions(width: 10, height: 10), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)])
    default:
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: 5), publicity: .public, kind: .poll(multipleAnswers: false), text: "?", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: [], totalVoters: 1, recentVoters: [], solution: nil, hasUnseenVotes: true, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    }
}

private func readAttributes(_ values: [[Any]]) -> [MessageAttribute] {
    values.map { a -> MessageAttribute in
        switch a[0] as! String {
        case "content": return ConsumableContentMessageAttribute(consumed: a[1] as! Bool)
        case "mention": return ConsumablePersonalMentionMessageAttribute(consumed: a[1] as! Bool, pending: a[2] as! Bool)
        case "remove": return AutoremoveTimeoutMessageAttribute(timeout: readInt(a[1]), countdownBeginTime: (a[2] as? NSNumber)?.int32Value)
        case "clear": return AutoclearTimeoutMessageAttribute(timeout: readInt(a[1]), countdownBeginTime: (a[2] as? NSNumber)?.int32Value)
        default:
            let recent = ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: PeerId(10), timestamp: nil)
            return ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)], recentPeers: [recent], topPeers: [])
        }
    }
}

private func readThread(_ fields: Fields) -> MessageHistoryThreadData {
    MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(10), info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: readInt(fields["unread"]), isMarkedUnread: fields["marked"] as? Bool ?? false, maxIncomingReadId: readInt(fields["read"]), maxKnownMessageId: readInt(fields["known"]), maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
}

private func readSetup(_ input: Fields, account: Account, host: OfflineAccountCase) throws {
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Fields] ?? []).map(readPeer), update: { _, updated in updated })
        for fields in input["secrets"] as? [Fields] ?? [] {
            let embedded: SecretChatEmbeddedState
            switch fields["state"] as! String {
            case "basic": embedded = .basicLayer
            case "terminated": embedded = .terminated
            default: embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: 144)!, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
            }
            transaction.setPeerChatState(readPeerId(fields["peer"]), state: SecretChatState(role: .creator, embeddedState: embedded, keychain: SecretChatKeychain(keys: [
                SecretChatKey(fingerprint: 1, key: MemoryBuffer(data: Data(count: 256)), validity: .indefinite, useCount: 0),
                SecretChatKey(fingerprint: 2, key: MemoryBuffer(data: Data(count: 256)), validity: .sequenceBasedIndexRange(fromCanonicalIndex: 0), useCount: 0)
            ]), keyFingerprint: nil, messageAutoremoveTimeout: nil))
        }
        for message in input["messages"] as? [Fields] ?? [] {
            let id = readMessageId(message["id"])
            var flags: StoreMessageFlags = []
            if message["outgoing"] as? Bool != true { flags.insert(.Incoming) }
            let media = (message["media"] as? [Any]).map { [readMedia($0, id: Int64(id.peerId.toInt64() &* 1000 &+ Int64(id.id)))] } ?? []
            let forward = (message["forward"] as? NSNumber).map { StoreMessageForwardInfo(authorId: PeerId($0.int64Value), sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: []) }
            let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: (message["random"] as? NSNumber)?.int64Value, groupingKey: nil, threadId: (message["thread"] as? NSNumber)?.int64Value, timestamp: readInt(message["ts"]), flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: forward, authorId: id.peerId, text: "", attributes: readAttributes(message["attributes"] as? [[Any]] ?? []), media: media)], location: .UpperHistoryBlock)
        }
        for fields in input["threads"] as? [Fields] ?? [] {
            let info = StoredMessageHistoryThreadInfo(data: CodableEntry(readThread(fields))!, summary: .init(totalUnreadCount: readInt(fields["unread"]), isMarkedUnread: fields["marked"] as? Bool ?? false, mutedUntil: nil, maxOutgoingReadId: 0))
            transaction.setMessageHistoryThreadInfo(peerId: readPeerId(fields["peer"]), threadId: readNumber(fields["id"]), info: info)
        }
        for fields in input["states"] as? [Fields] ?? [] {
            let peerId = readPeerId(fields["peer"])
            if fields["secret"] as? Bool == true {
                let lower = MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.SecretIncoming)
                var states: [MessageId.Namespace: PeerReadState] = [Namespaces.Message.SecretIncoming: .indexBased(maxIncomingReadIndex: lower, maxOutgoingReadIndex: lower, count: readInt(fields["count"]), markedUnread: false)]
                if fields["local"] as? Bool == true {
                    let local = MessageIndex.lowerBound(peerId: peerId, namespace: Namespaces.Message.Local)
                    states[Namespaces.Message.Local] = .indexBased(maxIncomingReadIndex: local, maxOutgoingReadIndex: local, count: 0, markedUnread: false)
                }
                transaction.resetIncomingReadStates([peerId: states])
            } else {
                transaction.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: readInt(fields["in"]), maxOutgoingReadId: 0, maxKnownId: readInt(fields["known"]), count: readInt(fields["count"]), markedUnread: fields["marked"] as? Bool ?? false)]])
            }
        }
        for value in input["asMessages"] as? [Any] ?? [] {
            transaction.updatePeerCachedData(peerIds: [readPeerId(value)]) { _, _ in
                CachedChannelData().withUpdatedViewForumAsMessages(.known(true))
            }
        }
        for fields in input["counters"] as? [Fields] ?? [] {
            let kind: MessageCounterKind = fields["kind"] as! String == "mention" ? .mention : .reaction
            transaction.resetMessageCounter(MessageCounterKey(peerId: readPeerId(fields["peer"]), threadId: nil, kind: kind), holeUpperBound: 1, count: readInt(fields["count"]), confirmed: true, answerMessageIds: [])
        }
        for value in input["include"] as? [Any] ?? [] {
            transaction.updatePeerChatListInclusion(readPeerId(value), inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        }
    })
}

private func readBegin(_ value: Int32?, _ start: Int32) -> Any {
    guard let value else {
        return NSNull()
    }
    if value >= start && value <= start + 120 {
        return "now"
    }
    return Int(value)
}

private func readMessageValue(_ transaction: Transaction, _ id: MessageId, _ start: Int32) -> Any {
    guard let message = transaction.getMessage(id) else {
        return NSNull()
    }
    var attributes: [Any] = []
    for attribute in message.attributes {
        if let attribute = attribute as? ConsumableContentMessageAttribute {
            attributes.append(["content", attribute.consumed] as [Any])
        } else if let attribute = attribute as? ConsumablePersonalMentionMessageAttribute {
            attributes.append(["mention", attribute.consumed, attribute.pending] as [Any])
        } else if let attribute = attribute as? AutoremoveTimeoutMessageAttribute {
            attributes.append(["remove", Int(attribute.timeout), readBegin(attribute.countdownBeginTime, start)] as [Any])
        } else if let attribute = attribute as? AutoclearTimeoutMessageAttribute {
            attributes.append(["clear", Int(attribute.timeout), readBegin(attribute.countdownBeginTime, start)] as [Any])
        } else if let attribute = attribute as? ReactionsMessageAttribute {
            attributes.append(["reactions", attribute.hasUnseen] as [Any])
        }
    }
    var media: [Any] = []
    for item in message.media {
        if let expired = item as? TelegramMediaExpiredContent {
            media.append("expired \(expired.data)")
        } else if let poll = item as? TelegramMediaPoll {
            media.append(["poll", readOptional(poll.results.hasUnseenVotes)] as [Any])
        } else if item is TelegramMediaImage {
            media.append("image")
        } else {
            media.append("file")
        }
    }
    var pending: [String] = []
    if transaction.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id) != nil { pending.append("mention") }
    if transaction.getPendingMessageAction(type: .readReactionOrPollVote, id: id) != nil { pending.append("reaction") }
    var value: [Any] = [attributes, media, pending]
    if let forwardInfo = message.forwardInfo {
        value.append(readOptional(forwardInfo.author?.id.toInt64()))
    }
    return value
}

private func readOperation(_ contents: PostboxCoding, tag: PeerOperationLogTag) -> Any {
    if let operation = contents as? SynchronizeConsumeMessageContentsOperation {
        return ["consume", operation.messageIds.map { Int($0.id) }] as [Any]
    } else if let operation = contents as? SecretChatOutgoingOperation {
        if case let .readMessagesContent(layer, _, ids) = operation.contents {
            return ["secretRead", "\(layer)", ids] as [Any]
        }
        return ["secretOther"]
    } else if let operation = contents as? SynchronizeMarkAllUnseenPersonalMessagesOperation {
        return ["mentions", Int(operation.maxId), readOptional(operation.threadId)] as [Any]
    } else if let operation = contents as? SynchronizeMarkAllUnseenReactionsOperation {
        return [tag == OperationLogTags.SynchronizeMarkAllUnseenPollVotes ? "pollVotes" : "reactions", Int(operation.maxId), readOptional(operation.threadId)] as [Any]
    }
    return ["unknown"]
}

private func readReport(_ input: Fields, account: Account, host: OfflineAccountCase, start: Int32) throws -> Fields {
    try host.first(account.postbox.transaction { transaction -> Fields in
        var result: Fields = [:]
        result["messages"] = (input["reportMessages"] as? [Any] ?? []).map { readMessageValue(transaction, readMessageId($0), start) }
        result["states"] = (input["reportStates"] as? [Any] ?? []).map { value -> Any in
            (transaction.getPeerReadStates(readPeerId(value)) ?? []).map { namespace, state -> Any in
                switch state {
                case let .idBased(maxIncomingReadId, _, _, count, markedUnread):
                    return [Int(namespace), Int(maxIncomingReadId), Int(count), markedUnread] as [Any]
                case let .indexBased(maxIncomingReadIndex, _, count, markedUnread):
                    return [Int(namespace), Int(maxIncomingReadIndex.id.id), Int(count), markedUnread] as [Any]
                }
            }
        }
        result["threads"] = (input["reportThreads"] as? [[Any]] ?? []).map { value -> Any in
            guard let data = transaction.getMessageHistoryThreadInfo(peerId: readPeerId(value[0]), threadId: readNumber(value[1]))?.data.get(MessageHistoryThreadData.self) else {
                return NSNull()
            }
            return [Int(data.incomingUnreadCount), data.isMarkedUnread, Int(data.maxIncomingReadId), Int(data.maxKnownMessageId)] as [Any]
        }
        var operations: [Any] = []
        for value in input["reportOperations"] as? [Any] ?? [] {
            var entries: [Any] = []
            for tag in [OperationLogTags.SynchronizeConsumeMessageContents, OperationLogTags.SecretOutgoing, OperationLogTags.SynchronizeMarkAllUnseenPersonalMessages, OperationLogTags.SynchronizeMarkAllUnseenReactions, OperationLogTags.SynchronizeMarkAllUnseenPollVotes] {
                transaction.operationLogEnumerateEntries(peerId: readPeerId(value), tag: tag) { entry in
                    entries.append(readOperation(entry.contents, tag: tag))
                    return true
                }
            }
            operations.append(entries)
        }
        result["operations"] = operations
        result["pending"] = (transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []).map { [$0.peerId, $0.threadId, Int($0.maxId)] as [Any] }
        return result
    })
}

func observeLinkedMessagesRead(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        try readSetup(input, account: account, host: host)
        let messages = TelegramEngine(account: account).messages
        let start = Int32(Date().timeIntervalSince1970)
        var trace: [Any] = []
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "consume":
                trace.append(try host.terminal(messages.markMessageContentAsConsumedInteractively(messageId: readMessageId(action["message"]))))
            case "remote":
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    markMessageContentAsConsumedRemotely(transaction: transaction, messageId: readMessageId(action["message"]), consumeDate: (action["date"] as? NSNumber)?.int32Value)
                    return readMessageValue(transaction, readMessageId(action["message"]), start)
                }))
            case "maxIndex":
                let id = readMessageId(action["message"])
                trace.append(try host.terminal(messages.applyMaxReadIndexInteractively(index: MessageIndex(id: id, timestamp: readInt(action["ts"])))))
            case "maxMessage":
                trace.append(try host.first(messages.applyMaxReadMessageIdInteractively(messageId: readMessageId(action["message"]))))
            case "toggle":
                trace.append(try host.terminal(messages.togglePeersUnreadMarkInteractively(peerIds: (action["peers"] as! [Any]).map(readPeerId), setToValue: action["value"] as? Bool)))
            case "toggleThread":
                trace.append(try host.terminal(messages.togglePeerUnreadMarkInteractively(peerId: readPeerId(action["peer"]), threadId: readNumber(action["thread"]), setToValue: action["value"] as? Bool)))
            case "markThread":
                trace.append(try host.terminal(messages.markForumThreadAsRead(peerId: readPeerId(action["peer"]), threadId: readNumber(action["thread"]))))
            case "clearMentions":
                trace.append(try host.terminal(clearPeerUnseenPersonalMessagesInteractively(account: account, peerId: readPeerId(action["peer"]), threadId: (action["thread"] as? NSNumber)?.int64Value)))
            case "clearReactions":
                trace.append(try host.terminal(clearPeerUnseenReactionsAndPollVotesInteractively(account: account, peerId: readPeerId(action["peer"]), threadId: (action["thread"] as? NSNumber)?.int64Value)))
            case "markAll":
                trace.append(try host.terminal(messages.markAllChatsAsReadInteractively(items: [(groupId: .root, filterPredicate: nil)])))
            case "markAllRemote":
                trace.append(try host.terminal(messages.markAllChatsAsRead()))
            case "outgoingRead":
                trace.append(try host.first(account.postbox.transaction { transaction -> Bool in
                    applyOutgoingReadMaxIndex(transaction: transaction, index: MessageIndex.upperBound(peerId: readPeerId(action["peer"]), timestamp: readInt(action["ts"]), namespace: Namespaces.Message.Local), beginCountdownAt: readInt(action["date"]))
                    return true
                }))
            case "settle":
                usleep(300000)
            default:
                trace.append("unknown")
            }
        }
        var output = try readReport(input, account: account, host: host, start: start)
        var requests: Fields = [:]
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        output["requests"] = requests
        output["trace"] = trace
        result = output
    }
    return result
}
#endif

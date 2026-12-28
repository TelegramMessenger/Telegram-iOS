#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func delNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func delInt(_ value: Any?) -> Int32 {
    Int32(truncatingIfNeeded: delNumber(value))
}

private func delPeerId(_ value: Any?) -> PeerId {
    PeerId(delNumber(value))
}

private func delMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func delIds(_ value: Any?) -> [MessageId] {
    (value as? [Any] ?? []).map(delMessageId)
}

private func delIdValue(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)]
}

private func delOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func delReaction(_ value: String) -> MessageReaction.Reaction {
    if value == "*" {
        return .stars
    } else if value.hasPrefix("c:") {
        return .custom(Int64(value.dropFirst(2))!)
    } else {
        return .builtin(value)
    }
}

private func delReactionValue(_ value: MessageReaction.Reaction) -> String {
    switch value {
    case .stars:
        return "*"
    case let .custom(fileId):
        return "c:\(fileId)"
    case let .builtin(string):
        return string
    }
}

private func delPeer(_ fields: Fields) -> Peer {
    let id = delPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        return TelegramUser(id: id, accessHash: .personal(raw + 100), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        var flags: TelegramChannelFlags = []
        if fields["monoforum"] as? Bool == true { flags.insert(.isMonoforum) }
        let info: TelegramChannelInfo = fields["broadcast"] as? Bool == true ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        return TelegramChannel(id: id, accessHash: .personal(raw + 200), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: delPeerId(fields["user"]), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
}

private func delResource(_ id: Int64) -> LocalFileMediaResource {
    LocalFileMediaResource(fileId: id)
}

private func delMedia(_ fields: Fields) -> [Media] {
    var result: [Media] = []
    if let ids = fields["image"] as? [NSNumber] {
        let representations = ids.map { TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 10, height: 10), resource: delResource($0.int64Value), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false) }
        result.append(TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: ids[0].int64Value), representations: representations, immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
    }
    if let ids = fields["file"] as? [NSNumber] {
        let previews = ids.dropFirst().map { TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 5, height: 5), resource: delResource($0.int64Value), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false) }
        result.append(TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: ids[0].int64Value), partialReference: nil, resource: delResource(ids[0].int64Value), previewRepresentations: Array(previews), videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: nil, attributes: [], alternativeRepresentations: []))
    }
    return result
}

private func delAttributes(_ message: Fields) -> [MessageAttribute] {
    var attributes: [MessageAttribute] = []
    if let fields = message["reactions"] as? Fields {
        let reactions = (fields["list"] as! [[Any]]).map { MessageReaction(value: delReaction($0[0] as! String), count: delInt($0[1]), chosenOrder: ($0[2] as? NSNumber)?.intValue) }
        let recent = (fields["recent"] as? [[Any]] ?? []).map { ReactionsMessageAttribute.RecentPeer(value: delReaction($0[0] as! String), isLarge: false, isUnseen: false, isMy: ($0[2] as! NSNumber).boolValue, peerId: delPeerId($0[1]), timestamp: 5) }
        let top = (fields["top"] as? [[Any]] ?? []).map { ReactionsMessageAttribute.TopPeer(peerId: delPeerId($0[0]), count: delInt($0[1]), isTop: true, isMy: false, isAnonymous: false) }
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false, reactions: reactions, recentPeers: recent, topPeers: top))
    }
    if let fields = message["ephemeral"] as? [NSNumber] {
        attributes.append(EphemeralMessageAttribute(receiverId: fields[0].int64Value, isWelcomeTemplate: fields[1].boolValue))
    }
    if let id = message["replacement"] {
        attributes.append(EphemeralReplacementMessageAttribute(state: .active, replacementMessageId: delMessageId(id), receiverId: 0))
    }
    if let value = message["unique"] as? NSNumber {
        attributes.append(OutgoingMessageInfoAttribute(uniqueId: value.int64Value, flags: [], acknowledged: false, correlationId: nil, bubbleUpEmojiOrStickersets: [], partialReference: nil))
    }
    if let value = message["deferred"] as? NSNumber {
        attributes.append(DeferredCloudIdMessageAttribute(id: value.int32Value, pts: nil))
    }
    if let fields = message["replyThread"] as? Fields {
        attributes.append(ReplyThreadMessageAttribute(count: delInt(fields["count"]), latestUsers: (fields["users"] as! [Any]).map(delPeerId), commentsPeerId: nil, maxMessageId: nil, maxReadMessageId: nil))
    }
    if let id = message["sourceRef"] {
        attributes.append(SourceReferenceMessageAttribute(messageId: delMessageId(id)))
    }
    return attributes
}

private func delKeychain() -> SecretChatKeychain {
    SecretChatKeychain(keys: [
        SecretChatKey(fingerprint: 1, key: MemoryBuffer(data: Data(count: 256)), validity: .indefinite, useCount: 0),
        SecretChatKey(fingerprint: 2, key: MemoryBuffer(data: Data(count: 256)), validity: .sequenceBasedIndexRange(fromCanonicalIndex: 0), useCount: 0)
    ])
}

private func delSetup(_ input: Fields, account: Account, host: OfflineAccountCase) throws {
    for value in input["resources"] as? [NSNumber] ?? [] {
        account.postbox.mediaBox.storeResourceData(delResource(value.int64Value).id, data: Data([1, 2, 3]), synchronous: true)
    }
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: (input["peers"] as? [Fields] ?? []).map(delPeer), update: { _, updated in updated })
        for fields in input["secrets"] as? [Fields] ?? [] {
            let embedded: SecretChatEmbeddedState
            switch fields["state"] as! String {
            case "basic": embedded = .basicLayer
            case "terminated": embedded = .terminated
            default: embedded = .sequenceBasedLayer(SecretChatSequenceBasedLayerState(layerNegotiationState: SecretChatLayerNegotiationState(activeLayer: SecretChatSequenceBasedLayer(rawValue: delInt(fields["layer"]))!, locallyRequestedLayer: nil, remotelyRequestedLayer: nil), rekeyState: nil, baseIncomingOperationIndex: 0, baseOutgoingOperationIndex: 0, topProcessedCanonicalIncomingOperationIndex: nil))
            }
            transaction.setPeerChatState(delPeerId(fields["peer"]), state: SecretChatState(role: .creator, embeddedState: embedded, keychain: delKeychain(), keyFingerprint: nil, messageAutoremoveTimeout: nil))
        }
        for value in input["channelStates"] as? [Any] ?? [] {
            transaction.setPeerChatState(delPeerId(value), state: ChannelState(pts: 1, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        }
        for fields in input["migrated"] as? [Fields] ?? [] {
            let reference = ChannelMigrationReference(maxMessageId: delMessageId(fields["from"]))
            transaction.updatePeerCachedData(peerIds: [delPeerId(fields["peer"])]) { _, _ in CachedChannelData().withUpdatedMigrationReference(reference) }
        }
        if input["callsLoaded"] as? Bool == true {
            transaction.replaceGlobalMessageTagsHole(globalTags: .Calls, index: MessageIndex.absoluteUpperBound(), with: nil, messages: [])
        }
        for message in input["messages"] as? [Fields] ?? [] {
            let id = delMessageId(message["id"])
            var flags: StoreMessageFlags = []
            if message["incoming"] as? Bool == true { flags.insert(.Incoming) }
            var globalTags: GlobalMessageTags = []
            if message["call"] as? Bool == true { globalTags.insert(.Calls) }
            let forward = (message["forwardAuthor"] as? NSNumber).map { StoreMessageForwardInfo(authorId: PeerId($0.int64Value), sourceId: nil, sourceMessageId: nil, date: 1, authorSignature: nil, psaType: nil, flags: []) }
            let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: (message["random"] as? NSNumber)?.int64Value, groupingKey: (message["group"] as? NSNumber)?.int64Value, threadId: (message["thread"] as? NSNumber)?.int64Value, timestamp: delInt(message["ts"]), flags: flags, tags: [], globalTags: globalTags, localTags: [], forwardInfo: forward, authorId: (message["author"] as? NSNumber).map { PeerId($0.int64Value) }, text: message["text"] as? String ?? "", attributes: delAttributes(message), media: delMedia(message))], location: .UpperHistoryBlock)
        }
        for value in input["loaded"] as? [Any] ?? [] {
            transaction.closeHistoryRange(peerId: delPeerId(value), threadId: nil, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        }
    })
}

private func delMessageValue(_ message: Message) -> Any {
    var fields: Fields = ["id": [Int(message.id.namespace), Int(message.id.id)]]
    for attribute in message.attributes {
        if let attribute = attribute as? ReactionsMessageAttribute {
            fields["reactions"] = attribute.reactions.map { [delReactionValue($0.value), Int($0.count), delOptional($0.chosenOrder)] as [Any] }
            fields["recent"] = attribute.recentPeers.map { $0.peerId.toInt64() }
            fields["top"] = attribute.topPeers.map { [delOptional($0.peerId?.toInt64()), Int($0.count)] as [Any] }
        } else if let attribute = attribute as? ReplyThreadMessageAttribute {
            fields["replies"] = [Int(attribute.count), attribute.latestUsers.map { $0.toInt64() }] as [Any]
        }
    }
    if message.media.contains(where: { ($0 as? TelegramMediaAction)?.action == .historyCleared }) {
        fields["cleared"] = [Int(message.timestamp), delOptional(message.threadId), message.text] as [Any]
    }
    if let forwardInfo = message.forwardInfo {
        fields["forward"] = delOptional(forwardInfo.author?.id.toInt64())
    }
    return fields
}

private func delOperation(_ contents: PostboxCoding) -> Any {
    if let operation = contents as? CloudChatRemoveMessagesOperation {
        return ["remove", operation.messageIds.map(delIdValue), delOptional(operation.threadId), Int(operation.type.rawValue)] as [Any]
    } else if let operation = contents as? CloudChatClearHistoryOperation {
        return ["clear", operation.peerId.toInt64(), delIdValue(operation.topMessageId), delOptional(operation.threadId), delOptional(operation.minTimestamp), delOptional(operation.maxTimestamp), Int(operation.type.rawValue)] as [Any]
    } else if let operation = contents as? SecretChatOutgoingOperation {
        switch operation.contents {
        case let .deleteMessages(layer, _, globallyUniqueIds):
            return ["delete", "\(layer)", globallyUniqueIds] as [Any]
        case let .clearHistory(layer, _):
            return ["clearHistory", "\(layer)"] as [Any]
        default:
            return ["other"]
        }
    }
    return ["unknown"]
}

private func delReport(_ input: Fields, account: Account, host: OfflineAccountCase) throws -> Fields {
    account.postbox.mediaBox.dataQueue.sync {}
    var report = try host.first(account.postbox.transaction { transaction -> Fields in
        var result: Fields = [:]
        var peers: [Any] = []
        for value in input["report"] as? [Any] ?? [] {
            let peerId = delPeerId(value)
            var fields: Fields = [:]
            var messages: [Any] = []
            transaction.withAllMessages(peerId: peerId) { message in
                messages.append(delMessageValue(message))
                return true
            }
            fields["messages"] = messages
            var operations: [Any] = []
            for tag in [OperationLogTags.CloudChatRemoveMessages, OperationLogTags.SecretOutgoing] {
                transaction.operationLogEnumerateEntries(peerId: peerId, tag: tag) { entry in
                    operations.append(delOperation(entry.contents))
                    return true
                }
            }
            fields["operations"] = operations
            switch transaction.getPeerChatListInclusion(peerId) {
            case .notIncluded:
                fields["inclusion"] = NSNull()
            case let .ifHasMessagesOrOneOf(_, _, minTimestamp):
                fields["inclusion"] = delOptional(minTimestamp)
            }
            if let state = transaction.getPeerChatState(peerId) as? ChannelState {
                fields["anchor"] = delOptional(state.synchronizedUntilMessageId)
            }
            let cached = transaction.getPeerCachedData(peerId: peerId)
            var timeout: CachedPeerAutoremoveTimeout?
            var kind: String?
            if let cached = cached as? CachedUserData {
                timeout = cached.autoremoveTimeout
                kind = "user"
            } else if let cached = cached as? CachedChannelData {
                timeout = cached.autoremoveTimeout
                kind = "channel"
            } else if let cached = cached as? CachedGroupData {
                timeout = cached.autoremoveTimeout
                kind = "group"
            }
            if let kind, let timeout, case let .known(known) = timeout {
                fields["timeout"] = [kind, delOptional(known?.peerValue)] as [Any]
            }
            peers.append(fields)
        }
        result["peers"] = peers
        return result
    })
    report["resources"] = (input["resources"] as? [NSNumber] ?? []).map { account.postbox.mediaBox.completedResourcePath(id: delResource($0.int64Value).id) != nil }
    return report
}

func observeLinkedMessagesDelete(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: Any = NSNull()
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        try delSetup(input, account: account, host: host)
        let telegram = TelegramEngine(account: account)
        let messages = telegram.messages
        let deletedLock = NSLock()
        var deleted: [Any] = []
        let subscription = account.stateManager.deletedMessages.start(next: { ids in
            deletedLock.lock()
            deleted.append(ids.map { id -> Any in
                switch id {
                case let .global(value): return Int(value)
                case let .messageId(value): return delIdValue(value)
                }
            })
            deletedLock.unlock()
        })
        defer { subscription.dispose() }
        var trace: [Any] = []
        for action in input["actions"] as? [Fields] ?? [] {
            switch action["do"] as! String {
            case "reaction":
                trace.append(try host.terminal(messages.deleteReaction(messageId: delMessageId(action["message"]), authorId: delPeerId(action["author"]))))
            case "allReactions":
                trace.append(try host.terminal(messages.deleteAllReactionsWithAuthor(peerId: delPeerId(action["peer"]), authorId: delPeerId(action["author"]), aroundMessageId: action["around"].map(delMessageId))))
            case "delete":
                let ids = delIds(action["ids"])
                let type: InteractiveMessagesDeletionType = action["everyone"] as? Bool == true ? .forEveryone : .forLocalPeer
                trace.append(try host.terminal(messages.deleteMessagesInteractively(messageIds: ids, type: type, deleteAllInGroup: action["group"] as? Bool ?? false)))
                trace.append(account.stateManager.messagesRemovedContext.synchronouslyIsMessageDeletedInteractively(ids: ids).map(delIdValue))
            case "deleteStored":
                _ = try host.first(account.postbox.transaction { transaction in
                    messages.deleteMessages(transaction: transaction, ids: delIds(action["ids"]))
                })
            case "deleteCounted":
                var counted: [Any] = []
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_deleteMessages(transaction: transaction, mediaBox: account.postbox.mediaBox, ids: delIds(action["ids"]), deleteMedia: action["media"] as! Bool, manualAddMessageThreadStatsDifference: { key, added, removed in
                        counted.append([key.peerId.toInt64(), key.threadId, added, removed] as [Any])
                    })
                })
                trace.append(counted)
            case "deleteReplacements":
                _ = try host.first(account.postbox.transaction { transaction in
                    _internal_deleteEphemeralReplacements(transaction: transaction, anchorIds: delIds(action["ids"]))
                })
            case "byAuthor":
                trace.append(try host.terminal(messages.deleteAllMessagesWithAuthor(peerId: delPeerId(action["peer"]), authorId: delPeerId(action["author"]), namespace: Namespaces.Message.Cloud)))
            case "byForwardAuthor":
                trace.append(try host.terminal(messages.deleteAllMessagesWithForwardAuthor(peerId: delPeerId(action["peer"]), forwardAuthorId: delPeerId(action["author"]), namespace: Namespaces.Message.Cloud)))
            case "clear":
                trace.append(try host.terminal(messages.clearHistoryInteractively(peerId: delPeerId(action["peer"]), threadId: (action["thread"] as? NSNumber)?.int64Value, type: InteractiveHistoryClearingType(rawValue: delInt(action["type"]))!)))
            case "clearRange":
                trace.append(try host.terminal(_internal_clearHistoryInRangeInteractively(postbox: account.postbox, peerId: delPeerId(action["peer"]), threadId: (action["thread"] as? NSNumber)?.int64Value, minTimestamp: delInt(action["min"]), maxTimestamp: delInt(action["max"]), type: InteractiveHistoryClearingType(rawValue: delInt(action["type"]))!)))
            case "clearAuthor":
                trace.append(try host.terminal(messages.clearAuthorHistory(peerId: delPeerId(action["peer"]), memberId: delPeerId(action["member"]))))
            case "callHistory":
                trace.append(try host.terminal(messages.clearCallHistory(forEveryone: action["everyone"] as! Bool)))
            case "autoremove":
                trace.append(try host.terminal(telegram.peers.setChatMessageAutoremoveTimeoutInteractively(peerId: delPeerId(action["peer"]), timeout: (action["timeout"] as? NSNumber)?.int32Value)))
            default:
                trace.append("unknown")
            }
        }
        var output = try delReport(input, account: account, host: host)
        var requests: Fields = [:]
        for method in input["methods"] as? [String] ?? [] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
        output["requests"] = requests
        output["trace"] = trace
        _ = try host.first(account.stateManager.isUpdating |> take(1))
        deletedLock.lock()
        output["deleted"] = deleted
        deletedLock.unlock()
        result = output
    }
    return result
}
#endif

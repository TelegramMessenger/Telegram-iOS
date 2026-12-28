#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func msgfacadeLocalNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func msgfacadeLocalInt(_ value: Any?) -> Int64 {
    (value as! NSNumber).int64Value
}

private func msgfacadeLocalPeerId(_ value: Any?) -> PeerId {
    PeerId(msgfacadeLocalInt(value))
}

private func msgfacadeLocalId(_ id: MessageId) -> [Any] {
    [id.peerId.toInt64(), id.namespace, id.id]
}

private func msgfacadeLocalPeer(_ fields: [String: Any]) -> Peer {
    let id = msgfacadeLocalPeerId(fields["id"])
    let title = fields["title"] as! String
    switch fields["kind"] as! String {
    case "user":
        return TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: title, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        return TelegramGroup(id: id, title: title, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        let info: TelegramChannelInfo = fields["kind"] as! String == "broadcast" ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: title, username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
}

private func msgfacadeLocalRow(_ fields: [String: Any]) -> StoreMessage {
    let peerId = msgfacadeLocalPeerId(fields["peer"])
    var media: [Media] = []
    if let callId = fields["call"] {
        media.append(TelegramMediaAction(action: .phoneCall(callId: msgfacadeLocalInt(callId), discardReason: fields["missed"] as? Bool == true ? .missed : .hangup, duration: 5, isVideo: fields["video"] as? Bool == true)))
    }
    return StoreMessage(id: MessageId(peerId: peerId, namespace: (fields["namespace"] as? NSNumber)?.int32Value ?? Namespaces.Message.Cloud, id: Int32(msgfacadeLocalInt(fields["id"]))),
        customStableId: nil, globallyUniqueId: nil, groupingKey: (fields["group"] as? NSNumber)?.int64Value, threadId: (fields["thread"] as? NSNumber)?.int64Value,
        timestamp: Int32(msgfacadeLocalInt(fields["date"])), flags: StoreMessageFlags(rawValue: UInt32(truncatingIfNeeded: (fields["flags"] as? NSNumber)?.int64Value ?? 0)),
        tags: MessageTags(rawValue: UInt32(truncatingIfNeeded: (fields["tags"] as? NSNumber)?.int64Value ?? 0)),
        globalTags: GlobalMessageTags(rawValue: UInt32(truncatingIfNeeded: (fields["global"] as? NSNumber)?.int64Value ?? 0)), localTags: [], forwardInfo: nil,
        authorId: (fields["author"] as? NSNumber).map { PeerId($0.int64Value) }, text: fields["text"] as? String ?? "",
        attributes: (fields["customTag"] as? String).map { [ReactionsMessageAttribute(canViewList: false, isTags: true, reactions: [MessageReaction(value: .builtin($0), count: 1, chosenOrder: 0)], recentPeers: [], topPeers: [])] } ?? [],
        media: media)
}

private func msgfacadeLocalTake<T>(_ host: OfflineAccountCase, _ signal: Signal<T, NoError>) throws -> T {
    try host.first(signal)
}

func observeLinkedMsgfacadeLocal(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, _ in
        let messages = TelegramEngine(account: account).messages
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let peers = (step[1] as! [[String: Any]]).map(msgfacadeLocalPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated }) }
            case "rows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeLocalRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .Random) }
            case "chat":
                let peerId = msgfacadeLocalPeerId(step[1])
                let group = PeerGroupId(rawValue: Int32(msgfacadeLocalInt(step[2])))
                let unread = Int32(msgfacadeLocalInt(step[3]))
                let marked = step[4] as! Bool
                _ = try transaction { tx in
                    tx.updatePeerChatListInclusion(peerId, inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: nil, minTimestamp: nil))
                    tx.resetIncomingReadStates([peerId: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 100, count: unread, markedUnread: marked)]])
                }
            case "thread":
                let peerId = msgfacadeLocalPeerId(step[1])
                let threadId = msgfacadeLocalInt(step[2])
                let unread = Int32(msgfacadeLocalInt(step[3]))
                let corrupt = step[4] as! Bool
                _ = try transaction { tx in
                    let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peerId, info: .init(title: "T\(threadId)", icon: nil, iconColor: 0), incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                    let info = corrupt ? StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1, 2, 3])), summary: .init(totalUnreadCount: unread, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)) : StoredMessageHistoryThreadInfo(data)!
                    tx.setMessageHistoryThreadInfo(peerId: peerId, threadId: threadId, info: info)
                }
            case "boundary":
                let peerId = msgfacadeLocalPeerId(step[1])
                let id = (step[2] as? NSNumber)?.int32Value
                _ = try transaction { tx in
                    tx.setPeerThreadCombinedState(peerId: peerId, state: id.map { StoredPeerThreadCombinedState(data: CodableEntry(data: Data()), validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 1, threadId: 1, messageId: $0)) })
                }
            case "head":
                trace.append(msgfacadeLocalNull(try msgfacadeLocalTake(host, messages.savedMessagesPeerListHead()).map { $0.toInt64() }))
            case "others":
                trace.append(try msgfacadeLocalTake(host, messages.savedMessagesHasPeersOtherThanSaved()))
            case "stats":
                trace.append(msgfacadeLocalNull(try msgfacadeLocalTake(host, messages.savedMessagesPeersStats())))
            case "threads":
                let value = try msgfacadeLocalTake(host, messages.peerThreads(peerId: msgfacadeLocalPeerId(step[1]), isMonoforum: step[2] as! Bool))
                trace.append([value.0.map { [$0.id, msgfacadeLocalNull($0.peer?.id.toInt64()), msgfacadeLocalNull($0.data.map { [$0.info.title, $0.incomingUnreadCount] as [Any] })] as [Any] }, value.1] as [Any])
            case "localSaved":
                var mapping: [EnginePeer.Id: [PeerIndexNameRepresentation]] = [:]
                for (key, value) in step[3] as! [String: String] {
                    mapping[PeerId(Int64(key)!)] = [.title(title: value, addressNames: [])]
                }
                let value = try msgfacadeLocalTake(host, messages.searchLocalSavedMessagesPeers(peerId: msgfacadeLocalPeerId(step[1]), query: step[2] as! String, indexNameMapping: mapping))
                trace.append(value.map { $0.id.toInt64() })
            case "callList":
                let scope: EngineCallList.Scope = step[1] as! String == "all" ? .all : .missed
                let count = Int(msgfacadeLocalInt(step[2]))
                let index = MessageIndex.absoluteUpperBound()
                let value = try msgfacadeLocalTake(host, messages.callList(scope: scope, index: index, itemCount: count))
                trace.append([value.items.map { item -> Any in
                    switch item {
                    case let .message(message, group):
                        return [msgfacadeLocalId(message.id), group.map { msgfacadeLocalId($0.id) }] as [Any]
                    case let .hole(index):
                        return ["hole", msgfacadeLocalId(index.id)] as [Any]
                    }
                }, value.hasEarlier, value.hasLater] as [Any])
            case "channels":
                trace.append(try msgfacadeLocalTake(host, messages.getAllLocalChannels(count: Int(msgfacadeLocalInt(step[1])))).map { $0.toInt64() })
            case "random":
                let peerId = msgfacadeLocalPeerId(step[1])
                let tag = MessageTags(rawValue: UInt32(truncatingIfNeeded: msgfacadeLocalInt(step[2])))
                let ignored = (step[3] as! [NSNumber]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
                let set = Set((step[4] as! [NSNumber]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0.int32Value) })
                let value = try msgfacadeLocalTake(host, messages.findRandomMessage(peerId: peerId, namespace: Namespaces.Message.Cloud, tag: tag, ignoreIds: (ignored, set)))
                trace.append(msgfacadeLocalNull(value.map { [msgfacadeLocalId($0.id), $0.timestamp] as [Any] }))
            case "failedGroup":
                let peerId = msgfacadeLocalPeerId(step[1])
                let namespace = Int32(msgfacadeLocalInt(step[2]))
                let value = try msgfacadeLocalTake(host, messages.failedMessageGroup(id: MessageId(peerId: peerId, namespace: namespace, id: Int32(msgfacadeLocalInt(step[3])))))
                trace.append(value.map { [msgfacadeLocalId($0.id), $0.text] as [Any] })
            case "unreadIds":
                let group: EngineChatList.Group = msgfacadeLocalInt(step[1]) == 0 ? .root : .archive
                trace.append(try msgfacadeLocalTake(host, messages.unreadChatListPeerIds(groupId: group, filterPredicate: nil)).map { $0.toInt64() })
            case "chatPeers":
                let group: EngineChatList.Group = msgfacadeLocalInt(step[1]) == 0 ? .root : .archive
                let value = try msgfacadeLocalTake(host, messages.chatListPeers(group: group, filterPredicate: nil, count: Int(msgfacadeLocalInt(step[2]))))
                trace.append([value.0.map { $0.id.toInt64() }, value.1] as [Any])
            case "relative":
                let filtered = step[1] as! Bool
                let direction = step[2] as! String
                let fields = step[3] as? [NSNumber]
                let bound: EngineChatList.Item.Index
                if let fields {
                    bound = .chatList(ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: PeerId(fields[0].int64Value), namespace: Namespaces.Message.Cloud, id: fields[1].int32Value), timestamp: fields[2].int32Value)))
                } else {
                    bound = .forum(pinnedIndex: .none, timestamp: 1, threadId: 1, namespace: Namespaces.Message.Cloud, id: 1)
                }
                let position: EngineChatList.RelativePosition = direction == "earlier" ? .earlier(than: bound) : .later(than: bound)
                let value = try msgfacadeLocalTake(host, messages.getRelativeUnreadChatListIndex(filtered: filtered, position: position, groupId: .root))
                trace.append(msgfacadeLocalNull(value.map { index -> Any in
                    guard case let .chatList(chat) = index else { return "other" }
                    return [chat.messageIndex.id.peerId.toInt64(), chat.messageIndex.id.id, chat.messageIndex.timestamp] as [Any]
                }))
            case "unsent":
                trace.append(try msgfacadeLocalTake(host, messages.unsentAndFailedMessageResources()).map { $0.id.stringRepresentation })
            case "correlation":
                trace.append(msgfacadeLocalNull(messages.synchronouslyLookupCorrelationId(correlationId: msgfacadeLocalInt(step[1])).map(msgfacadeLocalId)))
            case "reindex":
                let tag = ReactionsMessageAttribute.messageTag(reaction: .builtin(step[2] as! String))
                let threadId = (step[1] as? NSNumber)?.int64Value
                messages.internalReindexSavedMessagesCustomTagsIfNeeded(threadId: threadId, tag: tag)
                _ = try transaction { _ in true }
            case "tagSummary":
                let tag = ReactionsMessageAttribute.messageTag(reaction: .builtin(step[1] as! String))
                let regular = MessageTags(rawValue: UInt32(truncatingIfNeeded: msgfacadeLocalInt(step[2])))
                trace.append(try transaction { tx -> Any in
                    msgfacadeLocalNull(tx.getMessageTagSummary(peerId: account.peerId, threadId: nil, tagMask: regular, namespace: Namespaces.Message.Cloud, customTag: tag).map { [$0.count, $0.range.maxId] as [Any] })
                })
            case "listHole":
                let peerId = msgfacadeLocalPeerId(step[1])
                let id = Int32(msgfacadeLocalInt(step[2]))
                let timestamp = Int32(msgfacadeLocalInt(step[3]))
                _ = try transaction { tx in
                    tx.addChatListHole(groupId: .root, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), timestamp: timestamp)))
                }
            case "clearListHoles":
                _ = try transaction { tx in
                    for group in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
                        for hole in tx.allChatListHoles(groupId: group) {
                            tx.replaceChatListHole(groupId: group, index: hole.index, hole: nil)
                        }
                    }
                }
            case "clearCallHoles":
                _ = try transaction { tx in
                    for tag in [GlobalMessageTags.Calls, GlobalMessageTags.MissedCalls] {
                        tx.replaceGlobalMessageTagsHole(globalTags: tag, index: MessageIndex.absoluteUpperBound(), with: nil, messages: [])
                    }
                }
            case "upperRows":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeLocalRow)
                _ = try transaction { tx in tx.addMessages(rows, location: .UpperHistoryBlock) }
            case "seedSummary":
                let tag = ReactionsMessageAttribute.messageTag(reaction: .builtin(step[1] as! String))
                let regular = MessageTags(rawValue: UInt32(truncatingIfNeeded: msgfacadeLocalInt(step[2])))
                _ = try transaction { tx in
                    tx.replaceMessageTagSummary(peerId: account.peerId, threadId: nil, tagMask: regular, namespace: Namespaces.Message.Cloud, customTag: tag, count: 0, maxId: 0)
                }
            case "holesEverywhere":
                trace.append(try msgfacadeLocalTake(host, messages.debugAddHoles() |> map { _ -> Bool in true } |> then(.single(true))))
            case "holes":
                let peerId = msgfacadeLocalPeerId(step[1])
                trace.append(try transaction { tx -> Any in
                    tx.getHoles(peerId: peerId, namespace: Namespaces.Message.Cloud).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
                })
            case "resetTagHoles":
                trace.append(try msgfacadeLocalTake(host, messages.debugResetTagHoles() |> map { _ -> Bool in true } |> then(.single(true))))
            case "reindexCounters":
                trace.append(try msgfacadeLocalTake(host, messages.debugReindexUnreadCounters() |> map { _ -> Bool in true } |> then(.single(true))))
            case "totals":
                trace.append(try transaction { tx -> Any in
                    let state = tx.getTotalUnreadState(groupId: .root)
                    return [state.absoluteCounters.map { [Int($0.key.rawValue), Int($0.value.chatCount), Int($0.value.messageCount)] }.sorted { $0.lexicographicallyPrecedes($1) }]
                })
            case "corruptTotals":
                _ = try transaction { tx in
                    tx.setNeedsPeerGroupMessageStatsSynchronization(groupId: .root, namespace: Namespaces.Message.Cloud)
                }
            case "autosave":
                let indices = (step[1] as! [NSNumber]).map(\.int32Value)
                messages.removeSyncrhonizeAutosaveItemOperations(indices: indices)
                _ = try transaction { _ in true }
            case "autosaveAdd":
                let peerId = msgfacadeLocalPeerId(step[1])
                _ = try transaction { tx in
                    addSynchronizeAutosaveItemOperation(transaction: tx, messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32(msgfacadeLocalInt(step[2]))), mediaId: MediaId(namespace: 1, id: msgfacadeLocalInt(step[3])))
                }
            case "autosaveList":
                trace.append(try transaction { tx -> Any in
                    var result: [[Any]] = []
                    tx.operationLogEnumerateEntries(peerId: PeerId(0), tag: OperationLogTags.SynchronizeAutosaveItems) { entry in
                        if let operation = entry.contents as? SynchronizeAutosaveItemOperation {
                            result.append([Int64(entry.tagLocalIndex), operation.mediaId.id])
                        }
                        return true
                    }
                    return result
                })
            case "ensure":
                let rows = (step[1] as! [[String: Any]]).map(msgfacadeLocalRow)
                let peerId = msgfacadeLocalPeerId(step[2])
                let source = try transaction { tx -> [Message] in
                    let added = tx.addMessages(rows, location: .Random)
                    let ids = rows.compactMap { row -> MessageId? in
                        if case let .Id(id) = row.id { return id }
                        return nil
                    }
                    _ = added
                    let found = ids.compactMap { tx.getMessage($0) }
                    tx.deleteMessages(ids, forEachMedia: nil)
                    return found
                }
                messages.ensureMessagesAreLocallyAvailable(messages: source.map(EngineMessage.init))
                trace.append(try transaction { tx -> Any in
                    source.compactMap { tx.getMessage($0.id) }.map { [msgfacadeLocalId($0.id), $0.text] as [Any] }
                })
                _ = peerId
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return ["trace": trace]
}
#endif

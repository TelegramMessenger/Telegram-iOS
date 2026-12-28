#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Items = TelegramEngine.EngineData.Item.Messages

private func opt(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func int(_ value: Any) -> Int64 {
    (value as! NSNumber).int64Value
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    return PeerId(namespace: ._internalFromInt32Value(Int32(int(fields[0]))), id: ._internalFromInt64Value(int(fields[1])))
}

private func key(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func messageId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: peerId(fields[0]), namespace: Namespaces.Message.Cloud, id: Int32(int(fields[1])))
}

private func describe(_ message: EngineMessage) -> Any {
    [key(message.id.peerId), message.id.id, message.text] as [Any]
}

private func describe(_ value: EnginePeerReadCounters, probe: MessageId) -> Any {
    let index = MessageIndex(id: probe, timestamp: 1000 + probe.id)
    return [value.count, value.markedUnread, value.isUnread, value.hasEverRead, value.isOutgoingMessageIndexRead(index),
        value.isIncomingMessageIndexRead(index), value.isMuted] as [Any]
}

private func reaction(_ value: String) -> MessageReaction.Reaction {
    .builtin(value)
}

private func totals(_ value: EngineTotalReadCounters) -> Any {
    [ChatListTotalUnreadStateStats.messages, .chats].map { stats -> Any in
        [ChatListTotalUnreadStateCategory.raw, .filtered].map { category -> Any in
            [value.count(for: category, in: stats, with: [.contact]), value.count(for: category, in: stats, with: [.nonContact]),
                value.count(for: category, in: stats, with: [.group]), value.count(for: category, in: stats, with: [.contact, .nonContact, .group, .channel, .bot])] as [Any]
        }
    }
}

private func store(_ a: [Any], transaction: Transaction) {
    switch a[0] as! String {
    case "user":
        let user = TelegramUser(id: peerId(a[1]), accessHash: .personal(1), firstName: "u", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil,
            restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
            profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        updatePeersCustom(transaction: transaction, peers: [user], update: { _, updated in updated })
    case "message":
        let id = messageId(a[1])
        let fields = a[2] as! [String: Any]
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: fields["group"].map(int), threadId: fields["thread"].map(int),
            timestamp: 1000 + id.id, flags: (fields["incoming"] as? Bool ?? true) ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: fields["text"] as! String, attributes: [], media: [])
        _ = transaction.addMessages([message], location: .Random)
    case "readState":
        let id = peerId(a[1])
        let values = a[2] as! [Any]
        transaction.resetIncomingReadStates([id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: Int32(int(values[0])), maxOutgoingReadId: Int32(int(values[1])),
            maxKnownId: Int32(int(values[2])), count: Int32(int(values[3])), markedUnread: values[4] as! Bool)]])
    case "chatList":
        let group = PeerGroupId(rawValue: Int32(int(a[2])))
        transaction.updatePeerChatListInclusion(peerId(a[1]), inclusion: .ifHasMessagesOrOneOf(groupId: group, pinningIndex: (a[3] as? NSNumber)?.uint16Value, minTimestamp: nil))
    case "summary":
        transaction.replaceMessageTagSummary(peerId: peerId(a[1]), threadId: (a[2] as? NSNumber)?.int64Value, tagMask: MessageTags(rawValue: UInt32(int(a[3]))),
            namespace: Namespaces.Message.Cloud, customTag: (a[4] as? String).map { ReactionsMessageAttribute.messageTag(reaction: reaction($0)) }, count: Int32(int(a[5])), maxId: 100)
    case "thread":
        let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: PeerId(1000), info: EngineMessageHistoryThread.Info(title: a[3] as! String, icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 8, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: false)
        transaction.setMessageHistoryThreadInfo(peerId: peerId(a[1]), threadId: int(a[2]), info: StoredMessageHistoryThreadInfo(data))
    default:
        preconditionFailure()
    }
}

private func query(_ a: [Any], engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let data = engine.data
    switch a[0] as! String {
    case "messages":
        let ids = (a[1] as! [Any]).map(messageId)
        let single = try ids.map { opt(try host.first(data.get(Items.Message(id: $0))).map(describe)) }
        let map = try host.first(data.get(EngineDataMap(ids.map { Items.Message(id: $0) })))
        let set = try host.first(data.get(Items.Messages(ids: Set(ids))))
        return [single, map.keys.sorted().map { [key($0.peerId), $0.id] as [Any] }, set.keys.sorted().map { describe(set[$0]!) }] as [Any]
    case "group":
        return try host.first(data.get(Items.MessageGroup(id: messageId(a[1])))).map(describe)
    case "top":
        return try (a[1] as! [Any]).map { opt(try host.first(data.get(Items.TopMessage(id: peerId($0)))).map(describe)) }
    case "read":
        let probe = messageId(a[2])
        let ids = (a[1] as! [Any]).map(peerId)
        let map = try host.first(data.get(EngineDataMap(ids.map { Items.PeerReadCounters(id: $0) })))
        let counts = try host.first(data.get(EngineDataMap(ids.map { Items.PeerUnreadCount(id: $0) })))
        let states = try host.first(data.get(EngineDataMap(ids.map { Items.PeerUnreadState(id: $0) })))
        return ids.map { id in [describe(map[id]!, probe: probe), counts[id]!, states[id]!.count, states[id]!.isMarkedUnread] as [Any] }
    case "total":
        return totals(try host.first(data.get(Items.TotalReadCounters())))
    case "chatList":
        return try (a[1] as! [Any]).map { value -> Any in
            let id = peerId(value)
            let index = try host.first(data.get(Items.ChatListIndex(id: id)))
            let group = try host.first(data.get(Items.ChatListGroup(id: id)))
            var described: Any = NSNull()
            if case let .chatList(value)? = index {
                described = [opt(value.pinningIndex), value.messageIndex.timestamp, value.messageIndex.id.id] as [Any]
            }
            return [described, opt(group.map { String(describing: $0) })] as [Any]
        }
    case "counts":
        let id = peerId(a[1])
        let thread = (a[2] as? NSNumber)?.int64Value
        let tag = MessageTags(rawValue: UInt32(int(a[3])))
        let count = Items.MessageCount(peerId: id, threadId: thread, tag: tag)
        let single = try host.first(data.get(count))
        let map = try host.first(data.get(EngineDataMap([count])))
        let reactions = (a[4] as! [String]).map { Items.ReactionTagMessageCount(peerId: id, threadId: thread, reaction: reaction($0)) }
        let tagged = try host.first(data.get(EngineDataList(reactions)))
        let taggedMap = try host.first(data.get(EngineDataMap(reactions)))
        let stats = try host.first(data.get(Items.SavedMessageTagStats(peerId: id, threadId: thread)))
        return [opt(single), map.count, tagged.map { opt($0) }, taggedMap.count,
            stats.map { [String(describing: $0.key), $0.value] as [Any] }.sorted { ($0[0] as! String) < ($1[0] as! String) }] as [Any]
    case "threadInfo":
        let value = try host.first(data.get(Items.ThreadInfo(peerId: peerId(a[1]), threadId: int(a[2]))))
        return opt(value.map { [$0.info.title, $0.maxKnownMessageId] as [Any] })
    case "counters":
        let probe = messageId(a[1])
        let built = EnginePeerReadCounters(incomingReadId: 4, outgoingReadId: 6, count: 2, markedUnread: true)
        let empty = EnginePeerReadCounters()
        let missing = EnginePeerReadCounters(state: CombinedPeerReadState?.none, isMuted: true)
        let fresh = EnginePeerReadCounters(incomingReadId: 0, outgoingReadId: 0, count: 0, markedUnread: false)
        let total = EngineTotalReadCounters(state: ChatListTotalUnreadState(absoluteCounters: [.contact: ChatListTotalUnreadCounters(messageCount: 5, chatCount: 2)], filteredCounters: [.group: ChatListTotalUnreadCounters(messageCount: 3, chatCount: 1)]))
        return [[built, empty, missing, fresh].map { describe($0, probe: probe) },
            [built._asReadCounters()?.states.count ?? -1, missing._asReadCounters()?.states.count ?? -1],
            built == EnginePeerReadCounters(state: built._asReadCounters(), isMuted: false), built == empty,
            totals(total), totals(EngineTotalReadCounters(state: total._asCounters()))] as [Any]
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEngineDataMessages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let api = TelegramEngine(account: account)
        for a in input["setup"] as! [[Any]] {
            _ = try host.terminal(account.postbox.transaction { store(a, transaction: $0) })
        }
        for a in input["queries"] as! [[Any]] {
            trace.append(try query(a, engine: api, host: host))
        }
    }
    return trace
}
#endif

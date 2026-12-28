#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias Fields = [String: Any]

private func chatListNumber(_ value: Any?) -> Int64 {
    (value as? NSNumber)?.int64Value ?? 0
}

private func chatListInt(_ value: Any?) -> Int32 {
    Int32(truncatingIfNeeded: chatListNumber(value))
}

private func chatListPeerId(_ value: Any?) -> PeerId {
    PeerId(chatListNumber(value))
}

private func chatListOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func chatListPeer(_ fields: Fields) -> Peer {
    let id = chatListPeerId(fields["id"])
    let name = fields["name"] as? String ?? "Peer"
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        var flags: UserInfoFlags = []
        if fields["requirePremium"] as? Bool == true { flags.insert(.requirePremium) }
        if fields["premium"] as? Bool == true { flags.insert(.isPremium) }
        return TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 100), firstName: name, lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.CloudChannel:
        var flags: TelegramChannelFlags = []
        if fields["forum"] as? Bool == true { flags.insert(.isForum) }
        if fields["monoforum"] as? Bool == true { flags.insert(.isMonoforum) }
        return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 200), title: name, username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: chatListPeerId(fields["user"]), accessHash: 1, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    }
}

private func chatListThreadData(_ fields: Fields) -> MessageHistoryThreadData {
    MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: chatListPeerId(fields["author"]),
        info: .init(title: fields["title"] as! String, icon: (fields["icon"] as? NSNumber)?.int64Value, iconColor: chatListInt(fields["color"])),
        incomingUnreadCount: chatListInt(fields["unread"]), isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: chatListInt(fields["top"]),
        maxOutgoingReadId: chatListInt(fields["outRead"]), isClosed: false, isHidden: false,
        notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
}

private func chatListSetup(_ input: Fields, account: Account, host: OfflineAccountCase) throws {
    let peers = (input["peers"] as? [Fields] ?? []).map(chatListPeer)
    let messages = input["messages"] as? [Fields] ?? []
    let settings = TelegramPeerNotificationSettings(muteState: .muted(until: Int32.max), messageSound: .default, displayPreviews: .default, storySettings: .default)
    _ = try host.first(account.postbox.transaction { transaction in
        updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        for message in messages {
            let peerId = chatListPeerId(message["peer"])
            var flags: StoreMessageFlags = []
            if message["incoming"] as? Bool == true { flags.insert(.Incoming) }
            if message["failed"] as? Bool == true { flags.insert(.Failed) }
            let author = message["author"] != nil ? chatListPeerId(message["author"]) : peerId
            let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: peerId, namespace: chatListInt(message["ns"]), id: chatListInt(message["id"])), customStableId: nil, globallyUniqueId: nil, groupingKey: (message["group"] as? NSNumber)?.int64Value, threadId: (message["thread"] as? NSNumber)?.int64Value, timestamp: chatListInt(message["ts"]), flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: message["text"] as? String ?? "", attributes: [], media: [])], location: .UpperHistoryBlock)
        }
        for fields in input["counters"] as? [Fields] ?? [] {
            let kind: MessageCounterKind = ["mention": .mention, "reaction": .reaction, "pollVote": .pollVote][fields["kind"] as! String]!
            transaction.resetMessageCounter(MessageCounterKey(peerId: chatListPeerId(fields["peer"]), threadId: nil, kind: kind), holeUpperBound: 1, count: chatListInt(fields["count"]), confirmed: true, answerMessageIds: [])
        }
        for fields in input["threads"] as? [Fields] ?? [] {
            let info = StoredMessageHistoryThreadInfo(data: CodableEntry(chatListThreadData(fields))!, summary: .init(totalUnreadCount: chatListInt(fields["unread"]), isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: chatListInt(fields["outRead"])))
            transaction.setMessageHistoryThreadInfo(peerId: chatListPeerId(fields["peer"]), threadId: chatListNumber(fields["id"]), info: info)
        }
        for fields in input["include"] as? [Fields] ?? [] {
            let group: PeerGroupId = chatListInt(fields["group"]) == 0 ? .root : .group(chatListInt(fields["group"]))
            let inclusion: PeerChatListInclusion = fields["hidden"] as? Bool == true ? .notIncluded : .ifHasMessagesOrOneOf(groupId: group, pinningIndex: (fields["pin"] as? NSNumber).map { $0.uint16Value }, minTimestamp: (fields["min"] as? NSNumber)?.int32Value)
            transaction.updatePeerChatListInclusion(chatListPeerId(fields["peer"]), inclusion: inclusion)
        }
        for fields in input["read"] as? [Fields] ?? [] {
            transaction.resetIncomingReadStates([chatListPeerId(fields["peer"]): [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: chatListInt(fields["in"]), maxOutgoingReadId: chatListInt(fields["out"]), maxKnownId: chatListInt(fields["known"]), count: chatListInt(fields["count"]), markedUnread: fields["marked"] as? Bool ?? false)]])
        }
        for value in input["muted"] as? [Any] ?? [] {
            transaction.updateCurrentPeerNotificationSettings([chatListPeerId(value): settings])
        }
        for fields in input["cached"] as? [Fields] ?? [] {
            var flags = CachedUserFlags()
            if fields["premiumRequired"] as? Bool == true { flags.insert(.premiumRequired) }
            var status: PeerStatusSettings?
            if fields["spam"] as? Bool == true { status = PeerStatusSettings(flags: .spam) }
            var cached = CachedUserData().withUpdatedFlags(flags)
            if let status { cached = cached.withUpdatedPeerStatusSettings(status) }
            if let autoremove = fields["autoremove"] as? NSNumber {
                cached = cached.withUpdatedAutoremoveTimeout(.known(.init(peerValue: autoremove.int32Value)))
            }
            transaction.updatePeerCachedData(peerIds: [chatListPeerId(fields["peer"])]) { _, _ in cached }
        }
        if let contacts = input["contacts"] as? [Any] {
            transaction.replaceContactPeerIds(Set(contacts.map(chatListPeerId)))
        }
        for fields in input["presences"] as? [Fields] ?? [] {
            let presence = TelegramUserPresence(status: .present(until: chatListInt(fields["until"])), lastActivity: 0)
            transaction.updatePeerPresencesInternal(presences: [chatListPeerId(fields["peer"]): presence], merge: { _, updated in updated })
        }
        if let promo = input["promo"] as? [Fields] {
            transaction.replaceAdditionalChatListItems(promo.map { fields in
                let kind: PromoChatListItem.Kind = fields["psa"] is String ? .psa(type: fields["psa"] as! String, message: fields["message"] as? String) : .proxy
                return PromoChatListItem(peerId: chatListPeerId(fields["peer"]), kind: kind)
            })
        }
        if let topics = input["savedAsTopics"] as? Bool {
            transaction.updatePreferencesEntry(key: PreferencesKeys.displaySavedChatsAsTopics(), { _ in
                PreferencesEntry(EngineDisplaySavedChatsAsTopics(value: topics))
            })
        }
    })
    _ = try host.first(account.postbox.transaction { transaction in
        for group in [PeerGroupId.root, Namespaces.PeerGroup.archive] {
            transaction.replaceChatListHole(groupId: group, index: MessageIndex.absoluteUpperBound(), hole: nil)
            for hole in transaction.allChatListHoles(groupId: group) {
                transaction.replaceChatListHole(groupId: group, index: hole.index, hole: nil)
            }
        }
        for fields in input["holes"] as? [Fields] ?? [] {
            let group: PeerGroupId = chatListInt(fields["group"]) == 0 ? .root : .group(chatListInt(fields["group"]))
            transaction.addChatListHole(groupId: group, hole: ChatListHole(index: MessageIndex(id: MessageId(peerId: chatListPeerId(fields["peer"]), namespace: Namespaces.Message.Cloud, id: chatListInt(fields["id"])), timestamp: chatListInt(fields["ts"]))))
        }
    })
    for fields in input["drafts"] as? [Fields] ?? [] {
        var draft: SynchronizeableChatInputState?
        if let text = fields["text"] as? String {
            let entities = (fields["bold"] as? [NSNumber]).map { [MessageTextEntity(range: $0[0].intValue ..< $0[1].intValue, type: .Bold)] } ?? []
            draft = SynchronizeableChatInputState(replySubject: nil, text: text, entities: entities, timestamp: chatListInt(fields["ts"]), textSelection: nil, messageEffectId: nil, suggestedPost: nil)
        }
        let media = (fields["media"] as? [NSNumber]).map { MediaDraftState(contentType: $0[0].int32Value == 1 ? .video : .audio, timestamp: $0[1].int32Value) }
        let state = OpaqueChatInterfaceState(opaqueData: nil, historyScrollMessageIndex: nil, mediaDraftState: media, synchronizeableInputState: draft)
        _ = try host.terminal(TelegramEngine(account: account).peers.setOpaqueChatInterfaceState(peerId: chatListPeerId(fields["peer"]), threadId: nil, state: state))
    }
}

private func chatListTopic(_ topic: EngineChatList.ForumTopicData) -> Any {
    [topic.id, topic.title, chatListOptional(topic.iconFileId), topic.iconColor, [topic.maxOutgoingReadMessageId.peerId.toInt64(), Int64(topic.maxOutgoingReadMessageId.id)], topic.isUnread, chatListOptional(topic.threadPeer?.id.toInt64())] as [Any]
}

private func chatListIndex(_ index: EngineChatList.Item.Index) -> Any {
    switch index {
    case let .chatList(value):
        return [value.messageIndex.timestamp, value.messageIndex.id.peerId.toInt64(), value.messageIndex.id.id, chatListOptional(value.pinningIndex)] as [Any]
    case let .forum(pinnedIndex, timestamp, threadId, namespace, id):
        var pinned: Any = NSNull()
        if case let .index(value) = pinnedIndex { pinned = value }
        return [pinned, timestamp, threadId, namespace, id] as [Any]
    }
}

private func chatListItem(_ item: EngineChatList.Item) -> Any {
    var id: Any = NSNull()
    switch item.id {
    case let .chatList(peerId): id = peerId.toInt64()
    case let .forum(threadId): id = ["forum", threadId] as [Any]
    }
    var result: Fields = [:]
    result["id"] = id
    result["index"] = chatListIndex(item.index)
    result["messages"] = item.messages.map { [Int64($0.id.id), $0.text] as [Any] }
    if let counters = item.readCounters {
        result["read"] = [counters.count, counters.isMuted, counters.markedUnread, counters.isUnread] as [Any]
    }
    var flags: [String] = []
    if item.isMuted { flags.append("muted") }
    if item.hasUnseenMentions { flags.append("mentions") }
    if item.hasUnseenReactions { flags.append("reactions") }
    if item.hasUnseenPollVotes { flags.append("pollVotes") }
    if item.hasFailed { flags.append("failed") }
    if item.isContact { flags.append("contact") }
    if item.displayAsTopicList { flags.append("topicList") }
    if item.isPremiumRequiredToMessage { flags.append("premiumRequired") }
    if item.isSpam { flags.append("spam") }
    result["flags"] = flags
    if let draft = item.draft {
        result["draft"] = [draft.text, draft.entities.map { [$0.range.lowerBound, $0.range.upperBound] }] as [Any]
    }
    if let media = item.mediaDraftContentType { result["mediaDraft"] = media.rawValue }
    if item.threadData != nil { result["threadData"] = true }
    result["peer"] = item.renderedPeer.peerId.toInt64()
    result["peers"] = item.renderedPeer.peers.keys.map { $0.toInt64() }.sorted()
    if let presence = item.presence {
        if case let .present(until) = presence.status { result["presence"] = until }
    }
    if let topic = item.forumTopicData { result["topic"] = chatListTopic(topic) }
    if !item.topForumTopicItems.isEmpty { result["topTopics"] = item.topForumTopicItems.map(chatListTopic) }
    if let timeout = item.autoremoveTimeout { result["autoremove"] = timeout }
    if item.storyStats != nil { result["stories"] = true }
    return result
}

private func chatListValue(_ list: EngineChatList) -> Fields {
    var result: Fields = [:]
    result["items"] = list.items.map(chatListItem)
    result["groups"] = list.groupItems.map { group -> Any in
        [group.id == .root ? 0 : 1, chatListOptional(group.topMessage.map { [$0.id.peerId.toInt64(), Int64($0.id.id)] }), group.items.map { [$0.peer.peerId.toInt64(), $0.isUnread] as [Any] }, group.unreadCount] as [Any]
    }
    result["additional"] = list.additionalItems.map { additional -> Any in
        var content: Any = "proxy"
        if case let .psa(type, message) = additional.promoInfo.content { content = [type, chatListOptional(message)] as [Any] }
        return [chatListItem(additional.item), content] as [Any]
    }
    result["state"] = [list.hasEarlier, list.hasLater, list.isLoading]
    return result
}

private func chatListBase() -> EngineChatList.Item {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))
    let user = chatListPeer(["id": peerId.toInt64(), "name": "Base"])
    return EngineChatList.Item(id: .chatList(peerId), index: .chatList(ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: peerId, namespace: 0, id: 1), timestamp: 10))), messages: [], readCounters: nil, isMuted: false, draft: nil, threadData: nil, renderedPeer: EngineRenderedPeer(RenderedPeer(peer: user)), presence: nil, hasUnseenMentions: false, hasUnseenReactions: false, hasUnseenPollVotes: false, forumTopicData: nil, topForumTopicItems: [], hasFailed: false, isContact: false, autoremoveTimeout: nil, storyStats: nil, displayAsTopicList: false, isPremiumRequiredToMessage: false, mediaDraftContentType: nil)
}

private func chatListVariant(_ name: String) -> EngineChatList.Item {
    let base = chatListBase()
    let other = chatListPeer(["id": PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(6)).toInt64(), "name": "Other"])
    let topic = EngineChatList.ForumTopicData(id: 1, title: "T", iconFileId: nil, iconColor: 0, maxOutgoingReadMessageId: MessageId(peerId: other.id, namespace: 0, id: 1), isUnread: false, threadPeer: nil)
    let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: other.id, namespace: 0, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "m", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    return EngineChatList.Item(
        id: name == "id" ? .forum(5) : base.id,
        index: name == "index" ? .forum(pinnedIndex: .none, timestamp: 1, threadId: 1, namespace: 0, id: 1) : base.index,
        messages: name == "messages" ? [EngineMessage(message)] : base.messages,
        readCounters: name == "readCounters" ? EnginePeerReadCounters(state: CombinedPeerReadState(states: []), isMuted: false) : base.readCounters,
        isMuted: name == "isMuted",
        draft: name == "draft" ? EngineChatList.Draft(text: "d", entities: []) : nil,
        threadData: name == "threadData" ? chatListThreadData(["author": other.id.toInt64(), "title": "T"]) : nil,
        renderedPeer: name == "renderedPeer" ? EngineRenderedPeer(RenderedPeer(peer: other)) : base.renderedPeer,
        presence: name == "presence" ? EnginePeer.Presence(status: .longTimeAgo, lastActivity: 0) : nil,
        hasUnseenMentions: name == "hasUnseenMentions",
        hasUnseenReactions: name == "hasUnseenReactions",
        hasUnseenPollVotes: name == "hasUnseenPollVotes",
        forumTopicData: name == "forumTopicData" ? topic : nil,
        topForumTopicItems: name == "topForumTopicItems" ? [topic] : [],
        hasFailed: name == "hasFailed",
        isContact: name == "isContact",
        autoremoveTimeout: name == "autoremoveTimeout" ? 5 : nil,
        storyStats: name == "storyStats" ? PeerStoryStats(totalCount: 1, unseenCount: 0, hasUnseenCloseFriends: false, hasLiveItems: false) : nil,
        displayAsTopicList: name == "displayAsTopicList",
        isPremiumRequiredToMessage: name == "isPremiumRequiredToMessage",
        mediaDraftContentType: name == "mediaDraftContentType" ? .video : nil,
        isSpam: name == "isSpam")
}

private func chatListIndexSpec(_ fields: Fields) -> EngineChatList.Item.Index {
    if let chat = fields["chat"] as? [NSNumber] {
        return .chatList(ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: PeerId(chat[1].int64Value), namespace: 0, id: chat[2].int32Value), timestamp: chat[0].int32Value)))
    }
    let pinned = (fields["pinned"] as? NSNumber).map { EngineChatList.Item.PinnedIndex.index($0.intValue) } ?? .none
    return .forum(pinnedIndex: pinned, timestamp: chatListInt(fields["ts"]), threadId: chatListNumber(fields["thread"]), namespace: chatListInt(fields["ns"]), id: chatListInt(fields["id"]))
}

private func chatListForumTopicVariant(_ name: String) -> EngineChatList.ForumTopicData {
    let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(5))
    let user = EnginePeer(chatListPeer(["id": peerId.toInt64()]))
    return EngineChatList.ForumTopicData(id: name == "id" ? 2 : 1, title: name == "title" ? "U" : "T", iconFileId: name == "iconFileId" ? 9 : nil,
        iconColor: name == "iconColor" ? 1 : 0, maxOutgoingReadMessageId: MessageId(peerId: peerId, namespace: 0, id: name == "maxOutgoingReadMessageId" ? 2 : 1),
        isUnread: name == "isUnread", threadPeer: name == "threadPeer" ? user : nil)
}

private func chatListEquality(_ action: Fields) -> Any {
    let base = chatListBase()
    let items = (action["items"] as! [String]).map { name -> Any in
        [name, chatListVariant(name) == base, chatListVariant(name) == chatListVariant(name)] as [Any]
    }
    let topics = (action["topics"] as! [String]).map { name -> Any in
        [name, chatListForumTopicVariant(name) == chatListForumTopicVariant(""), chatListForumTopicVariant(name) == chatListForumTopicVariant(name)] as [Any]
    }
    let message = chatListVariant("messages").messages[0]
    var updatedMessage = message._asMessage()
    updatedMessage = updatedMessage.withUpdatedFlags(updatedMessage.flags)
    let changedVersion = Message(stableId: 1, stableVersion: 1, id: updatedMessage.id, globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 10, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "m", attributes: [], media: [], peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    let groupPeer = EngineChatList.GroupItem.Item(peer: base.renderedPeer, isUnread: false)
    let unreadPeer = EngineChatList.GroupItem.Item(peer: base.renderedPeer, isUnread: true)
    let otherPeer = EngineChatList.GroupItem.Item(peer: chatListVariant("renderedPeer").renderedPeer, isUnread: false)
    let group = EngineChatList.GroupItem(id: .archive, topMessage: message, items: [groupPeer], unreadCount: 1)
    let groups = [
        EngineChatList.GroupItem(id: .archive, topMessage: message, items: [groupPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .root, topMessage: message, items: [groupPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .archive, topMessage: nil, items: [groupPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .archive, topMessage: EngineMessage(changedVersion), items: [groupPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .archive, topMessage: message, items: [unreadPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .archive, topMessage: message, items: [otherPeer], unreadCount: 1),
        EngineChatList.GroupItem(id: .archive, topMessage: message, items: [groupPeer], unreadCount: 2)
    ].map { $0 == group }
    let proxy = EngineChatList.AdditionalItem.PromoInfo(content: .proxy)
    let psa = EngineChatList.AdditionalItem.PromoInfo(content: .psa(type: "a", message: nil))
    let additional = EngineChatList.AdditionalItem(item: base, promoInfo: proxy)
    let additionals = [
        EngineChatList.AdditionalItem(item: chatListBase(), promoInfo: EngineChatList.AdditionalItem.PromoInfo(content: .proxy)),
        EngineChatList.AdditionalItem(item: chatListVariant("isMuted"), promoInfo: proxy),
        EngineChatList.AdditionalItem(item: base, promoInfo: psa)
    ].map { $0 == additional }
    let list = EngineChatList(items: [base], groupItems: [group], additionalItems: [additional], hasEarlier: false, hasLater: false, isLoading: false)
    let lists = [
        EngineChatList(items: [base], groupItems: [group], additionalItems: [additional], hasEarlier: false, hasLater: false, isLoading: false),
        EngineChatList(items: [], groupItems: [group], additionalItems: [additional], hasEarlier: false, hasLater: false, isLoading: false),
        EngineChatList(items: [base], groupItems: [], additionalItems: [additional], hasEarlier: false, hasLater: false, isLoading: false),
        EngineChatList(items: [base], groupItems: [group], additionalItems: [], hasEarlier: false, hasLater: false, isLoading: false),
        EngineChatList(items: [base], groupItems: [group], additionalItems: [additional], hasEarlier: true, hasLater: false, isLoading: false),
        EngineChatList(items: [base], groupItems: [group], additionalItems: [additional], hasEarlier: false, hasLater: true, isLoading: false),
        EngineChatList(items: [base], groupItems: [group], additionalItems: [additional], hasEarlier: false, hasLater: false, isLoading: true)
    ].map { $0 == list }
    let summary = chatListVariant("isMuted").withUpdatedCommunitySummary(messages: [message], readCounters: EnginePeerReadCounters(state: CombinedPeerReadState(states: [(0, .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 4, count: 3, markedUnread: false))]), isMuted: false))
    let bare = chatListVariant("isSpam").withUpdatedCommunitySummary(messages: [], readCounters: nil)
    return ["items": items, "topics": topics, "groups": groups, "additional": additionals, "lists": lists, "summary": [chatListItem(summary), chatListItem(bare)]] as Fields
}

private func chatListOrdering(_ action: Fields) -> Any {
    let indices = (action["indices"] as! [Fields]).map(chatListIndexSpec)
    let less = indices.map { lhs in indices.map { rhs in lhs < rhs ? "1" : "0" }.joined() }
    let pinned: [EngineChatList.Item.PinnedIndex] = [.none, .index(1), .index(2)]
    let pinnedLess = pinned.map { lhs in pinned.map { rhs in lhs < rhs ? "1" : "0" }.joined() }
    let positions = indices.prefix(2).flatMap { index -> [Any] in
        [EngineChatList.RelativePosition.earlier(than: index), EngineChatList.RelativePosition.later(than: index), .earlier(than: nil), .later(than: nil)].map { position -> Any in
            guard let value = position._asPosition() else { return NSNull() }
            let back = EngineChatList.RelativePosition(value)
            switch back {
            case let .earlier(than): return ["earlier", chatListOptional(than.map(chatListIndex))] as [Any]
            case let .later(than): return ["later", chatListOptional(than.map(chatListIndex))] as [Any]
            }
        }
    }
    let groups = [PeerGroupId.root, Namespaces.PeerGroup.archive].map { EngineChatList.Group($0)._asGroup().rawValue }
    return ["less": less, "pinnedLess": pinnedLess, "positions": positions, "groups": groups] as Fields
}

private func chatListAction(_ action: Fields, account: Account, host: OfflineAccountCase) throws -> Any {
    let engine = TelegramEngine(account: account)
    let group: EngineChatList.Group = chatListInt(action["group"]) == 0 ? .root : .archive
    let count = Int(chatListInt(action["count"]))
    switch action["op"] as! String {
    case "tail":
        let view = try host.first(account.viewTracker.tailChatListView(groupId: group._asGroup(), count: count, shouldLoadCanMessagePeer: action["premium"] as? Bool ?? false))
        return chatListValue(EngineChatList(view.0, accountPeerId: account.peerId))
    case "engine":
        return chatListValue(try host.first(engine.messages.chatList(group: group, count: count)))
    case "around":
        let at = action["index"] as! [NSNumber]
        let index = ChatListIndex(pinningIndex: nil, messageIndex: MessageIndex(id: MessageId(peerId: PeerId(at[1].int64Value), namespace: Namespaces.Message.Cloud, id: at[2].int32Value), timestamp: at[0].int32Value))
        let view = try host.first(account.viewTracker.aroundChatListView(groupId: group._asGroup(), index: index, count: count))
        return chatListValue(EngineChatList(view.0, accountPeerId: account.peerId))
    case "peers":
        let result = try host.first(engine.messages.chatListPeers(group: group, filterPredicate: nil, count: count))
        return [result.0.map { $0.id.toInt64() }, result.1] as [Any]
    case "equality":
        return chatListEquality(action)
    case "ordering":
        return chatListOrdering(action)
    default:
        throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedMessagesChatList(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [Any] = []
    try host.withAccount { account, _ in
        try chatListSetup(input, account: account, host: host)
        result = try (input["actions"] as! [Fields]).map { try chatListAction($0, account: account, host: host) }
    }
    return result
}
#endif

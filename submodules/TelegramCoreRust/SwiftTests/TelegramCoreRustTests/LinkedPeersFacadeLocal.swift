#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func linkedLocalNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedLocalId(_ value: Any?) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func linkedLocalRef(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func linkedLocalPeer(_ fields: [String: Any]) throws -> Peer {
    let id = linkedLocalId(fields["id"])
    let flag = fields["flag"] as? Bool ?? false
    switch fields["kind"] as! String {
    case "user", "bot":
        var flags = UserInfoFlags()
        if fields["premium"] as? Bool == true { flags.insert(.isPremium) }
        if fields["requirePremium"] as? Bool == true { flags.insert(.requirePremium) }
        return TelegramUser(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: fields["kind"] as! String == "bot" ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: flags,
            emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil)
    case "group":
        let rights = flag ? TelegramChatBannedRights(flags: .banChangeInfo, untilDate: Int32.max) : nil
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member,
            flags: [], defaultBannedRights: rights, migrationReference: nil, creationDate: 1, version: 1)
    case "channel", "broadcast":
        let info: TelegramChannelInfo = fields["kind"] as! String == "broadcast" ? .broadcast(.init(flags: [])) : .group(.init(flags: []))
        return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: info, flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: linkedLocalId(fields["user"]), accessHash: 77,
            role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedLocalInfo(_ fields: [String: Any]) -> TelegramCollectibleItemInfo {
    let subject = fields["subject"] as! [String]
    let backdrop = (fields["backdrop"] as? [Any]).map { value in
        TelegramShareThemeBackdrop(id: (value[0] as! NSNumber).int32Value, name: value[1] as! String, centerColor: (value[2] as! NSNumber).int32Value,
            edgeColor: (value[3] as! NSNumber).int32Value, patternColor: (value[4] as! NSNumber).int32Value, textColor: (value[5] as! NSNumber).int32Value)
    }
    return TelegramCollectibleItemInfo(subject: subject[0] == "username" ? .username(subject[1]) : .phoneNumber(subject[1]),
        purchaseDate: (fields["date"] as! NSNumber).int32Value, currency: fields["currency"] as! String, currencyAmount: fields["amount"] as! Int64,
        cryptoCurrency: fields["crypto"] as! String, cryptoCurrencyAmount: fields["cryptoAmount"] as! Int64, url: fields["url"] as! String,
        isBotAllowed: fields["bot"] as! Bool, backdrop: backdrop, assignedToPeerId: (fields["assigned"] as? [Int64]).map { linkedLocalId($0) },
        ownerAddress: fields["owner"] as? String, isAssignedToMyWallet: fields["wallet"] as! Bool)
}

private func linkedLocalInfoValue(_ info: TelegramCollectibleItemInfo) -> [String: Any] {
    let subject: [String]
    switch info.subject {
    case let .username(value): subject = ["username", value]
    case let .phoneNumber(value): subject = ["phone", value]
    }
    return ["subject": subject, "date": info.purchaseDate, "currency": info.currency, "amount": info.currencyAmount, "crypto": info.cryptoCurrency,
        "cryptoAmount": info.cryptoCurrencyAmount, "url": info.url, "bot": info.isBotAllowed,
        "backdrop": linkedLocalNull(info.backdrop.map { [$0.id, $0.name, $0.centerColor, $0.edgeColor, $0.patternColor, $0.textColor] as [Any] }),
        "assigned": linkedLocalNull(info.assignedToPeerId.map { linkedLocalRef($0) }), "owner": linkedLocalNull(info.ownerAddress), "wallet": info.isAssignedToMyWallet]
}

private func linkedLocalEnd<T, E>(_ signal: Signal<T, E>) -> Any {
    let result = Atomic<String>(value: "pending")
    let ended = XCTestExpectation(description: "ended")
    let disposable = signal.start(error: { error in
        _ = result.swap(String(describing: error))
        ended.fulfill()
    }, completed: {
        _ = result.swap("done")
        ended.fulfill()
    })
    defer { disposable.dispose() }
    _ = XCTWaiter.wait(for: [ended], timeout: 25)
    return result.with { $0 }
}

private func linkedLocalScroll(_ index: MessageIndex?) -> Any {
    linkedLocalNull(index.map { [linkedLocalRef($0.id.peerId), $0.id.id, $0.timestamp] as [Any] })
}

private func linkedLocalState(_ state: OpaqueChatInterfaceState?) -> Any {
    linkedLocalNull(state.map { value in
        [linkedLocalNull(value.opaqueData.map { Array($0).map(Int.init) }), linkedLocalScroll(value.historyScrollMessageIndex),
            linkedLocalNull(value.mediaDraftState.map { [$0.contentType.rawValue, $0.timestamp] as [Any] }),
            linkedLocalNull(value.synchronizeableInputState.map { [$0.text, $0.timestamp, linkedLocalNull($0.replySubject?.messageId.id)] as [Any] })] as [Any]
    })
}

private func linkedLocalBuildState(_ fields: [String: Any], peerId: PeerId) -> OpaqueChatInterfaceState {
    let opaque = (fields["opaque"] as? [Int]).map { Data($0.map(UInt8.init)) }
    let scroll = (fields["scroll"] as? [Int32]).map { MessageIndex(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0[0]), timestamp: $0[1]) }
    let media = (fields["media"] as? [Int32]).map { MediaDraftState(contentType: EngineChatList.MediaDraftContentType(rawValue: $0[0])!, timestamp: $0[1]) }
    let input = (fields["input"] as? [String: Any]).map { value in
        SynchronizeableChatInputState(replySubject: (value["reply"] as? Int32).map { EngineMessageReplySubject(messageId: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0), quote: nil, innerSubject: nil) },
            text: value["text"] as! String, entities: [], timestamp: (value["time"] as! NSNumber).int32Value, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
    }
    return OpaqueChatInterfaceState(opaqueData: opaque, historyScrollMessageIndex: scroll, mediaDraftState: media, synchronizeableInputState: input)
}

private func linkedLocalMute(_ settings: TelegramPeerNotificationSettings?) -> Any {
    guard let settings else { return NSNull() }
    switch settings.muteState {
    case .default: return "default"
    case .unmuted: return "unmuted"
    case let .muted(until): return ["muted", until] as [Any]
    }
}

private struct LinkedLocalUntypedDraft: Encodable {
    struct Draft: Encodable { let s: Int32 }
    let mediaDraftState = Draft(s: 1)
}

private func linkedLocalMessage(_ peerId: PeerId, id: Int32, thread: Int64?, timestamp: Int32, incoming: Bool, namespace: MessageId.Namespace = Namespaces.Message.Cloud) -> StoreMessage {
    StoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: thread, timestamp: timestamp, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
        authorId: peerId, text: "m", attributes: [], media: [])
}

func observeLinkedPeersFacadeLocal(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        var observations: [Disposable] = []
        var cleared: [String: Int32] = [:]
        let live = Atomic<[Bool]>(value: [])
        defer { observations.forEach { $0.dispose() } }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func waitRequests(_ method: String, _ count: Int) {
            let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
            _ = XCTWaiter.wait(for: [issued], timeout: 25)
        }
        func thread(_ value: Any) -> Int64? {
            (value as? NSNumber)?.int64Value
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let records = try (step[1] as! [[String: Any]]).map(linkedLocalPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated }) }
            case "cached":
                let id = linkedLocalId(step[1])
                let kind = step[2] as! String
                let timeout: CachedPeerAutoremoveTimeout = (step[3] as? NSNumber).map { .known(.init(peerValue: $0.int32Value)) } ?? .unknown
                _ = try transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in
                        switch kind {
                        case "user": return CachedUserData().withUpdatedAutoremoveTimeout(timeout)
                        case "group": return CachedGroupData().withUpdatedAutoremoveTimeout(timeout)
                        default: return CachedChannelData().withUpdatedAutoremoveTimeout(timeout)
                        }
                    }
                }
            case "secretState":
                let id = linkedLocalId(step[1])
                _ = try transaction { tx in
                    tx.setPeerChatState(id, state: SecretChatState(role: .creator, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
                }
            case "secretInfo":
                let id = linkedLocalId(step[1])
                trace.append(try transaction { tx -> [Any] in
                    let peer = tx.getPeer(id) as? TelegramSecretChat
                    let state = tx.getPeerChatState(id) as? SecretChatState
                    var operations = 0
                    tx.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.SecretOutgoing) { _ in
                        operations += 1
                        return true
                    }
                    var terminated = false
                    if let state, case .terminated = state.embeddedState { terminated = true }
                    return [linkedLocalNull(peer?.messageAutoremoveTimeout), linkedLocalNull(state?.messageAutoremoveTimeout), terminated, operations]
                })
            case "setTimeouts":
                trace.append(linkedLocalEnd(peers.setChatMessageAutoremoveTimeouts(peerIds: (step[1] as! [Any]).map { linkedLocalId($0) }, timeout: (step[2] as? NSNumber)?.int32Value)))
            case "waitRequests":
                waitRequests(step[1] as! String, step[2] as! Int)
                trace.append(engine.payloads(step[1] as! String).count)
            case "chat":
                let id = linkedLocalId(step[1])
                let archived = step[2] as! Bool
                let timestamp = (step[3] as! NSNumber).int32Value
                let unread = (step[4] as! NSNumber).int32Value
                let marked = step[5] as! Bool
                _ = try transaction { tx in
                    tx.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: archived ? Namespaces.PeerGroup.archive : .root, pinningIndex: nil, minTimestamp: timestamp))
                    tx.resetIncomingReadStates([id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 0, maxKnownId: 9, count: unread, markedUnread: marked)]])
                }
            case "nextChannel":
                let value = try host.first(peers.getNextUnreadChannel(peerId: linkedLocalId(step[1]), chatListFilterId: (step[2] as? NSNumber)?.int32Value, getFilterPredicate: { data in
                    ChatListFilterPredicate(includePeerIds: Set(data.includePeers.peers), excludePeerIds: [], pinnedPeerIds: [], messageCounterKind: nil,
                        includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in false })
                }))
                trace.append(linkedLocalNull(value.map { result -> [Any] in
                    let location: Any
                    switch result.location {
                    case .same: location = "same"
                    case .archived: location = "archived"
                    case .unarchived: location = "unarchived"
                    case let .folder(id, title): location = ["folder", id, title.text] as [Any]
                    }
                    return [linkedLocalRef(result.peer.id), result.unreadCount, location]
                }))
            case "filters":
                let filters = (step[1] as! [Any]).map { value -> ChatListFilter in
                    guard let fields = value as? [String: Any] else { return .allChats }
                    return .filter(id: (fields["id"] as! NSNumber).int32Value, title: ChatFolderTitle(text: fields["title"] as! String, entities: [], enableAnimations: true), emoticon: nil,
                        data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false,
                            includePeers: ChatListFilterIncludePeers(peers: (fields["peers"] as! [Any]).map { linkedLocalId($0) }, pinnedPeers: []), excludePeers: [], color: nil))
                }
                trace.append(try host.first(peers.updateChatListFiltersInteractively { _ in filters }).count)
            case "thread":
                let id = linkedLocalId(step[1])
                let threadId = thread(step[2])!
                let unread = (step[3] as! NSNumber).int32Value
                let top = step[4] as? [Int32]
                let corrupt = step[5] as! Bool
                _ = try transaction { tx in
                    let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: id, info: .init(title: "T", icon: nil, iconColor: 0),
                        incomingUnreadCount: unread, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0,
                        isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                    let info = corrupt ? StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1, 2, 3])), summary: .init(totalUnreadCount: unread, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)) : StoredMessageHistoryThreadInfo(data)!
                    tx.setMessageHistoryThreadInfo(peerId: id, threadId: threadId, info: info)
                    if let top {
                        let _ = tx.addMessages([linkedLocalMessage(id, id: top[0], thread: threadId, timestamp: top[1], incoming: true,
                            namespace: top.count > 2 ? Namespaces.Message.Local : Namespaces.Message.Cloud)], location: .Random)
                    }
                }
            case "nextTopic":
                let value = try host.first(peers.getNextUnreadForumTopic(peerId: linkedLocalId(step[1]), topicId: (step[2] as! NSNumber).int32Value))
                trace.append(linkedLocalNull(value.map { [$0.id, $0.data.incomingUnreadCount] as [Any] }))
            case "setState":
                let id = linkedLocalId(step[1])
                trace.append(linkedLocalEnd(peers.setOpaqueChatInterfaceState(peerId: id, threadId: thread(step[2]), state: linkedLocalBuildState(step[3] as! [String: Any], peerId: id))))
            case "state":
                trace.append(linkedLocalState(try host.first(peers.getOpaqueChatInterfaceState(peerId: linkedLocalId(step[1]), threadId: thread(step[2])))))
            case "stored":
                let id = linkedLocalId(step[1])
                let threadId = thread(step[2])
                let key = "\(linkedLocalRef(id)) \(String(describing: threadId))"
                let value = try transaction { tx -> (Any, Int32?) in
                    let stored = threadId.map { tx.getPeerChatThreadInterfaceState(id, threadId: $0) } ?? tx.getPeerChatInterfaceState(id)
                    var operations: [[Any]] = []
                    tx.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.SynchronizeChatInputStates) { entry in
                        let operation = entry.contents as? SynchronizeChatInputStateOperation
                        operations.append([entry.tagLocalIndex, linkedLocalNull(operation?.threadId)])
                        return true
                    }
                    guard let stored else { return (["none", operations] as [Any], nil) }
                    let internalState = stored.data.flatMap { try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: $0) }
                    return ([linkedLocalNull(stored.overrideChatTimestamp), stored.associatedMessageIds.map(\.id), linkedLocalState(_internal_decodeStoredChatInterfaceState(state: stored)),
                        internalState?.clearedAt != nil, operations] as [Any], internalState?.clearedAt)
                }
                trace.append([value.0, value.1 != nil && cleared[key] == value.1] as [Any])
                cleared[key] = value.1
            case "corruptState":
                let id = linkedLocalId(step[1])
                let data = (step[2] as? [Int]).map { Data($0.map(UInt8.init)) }
                _ = try transaction { tx in
                    tx.setPeerChatInterfaceState(id, state: StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil, associatedMessageIds: [], data: data))
                }
            case "untypedDraftState":
                let id = linkedLocalId(step[1])
                let data = try AdaptedPostboxEncoder().encode(LinkedLocalUntypedDraft())
                _ = try transaction { tx in
                    tx.setPeerChatInterfaceState(id, state: StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil, associatedMessageIds: [], data: data))
                }
            case "setPersistent":
                peers.setPerstistentChatInterfaceState(peerId: linkedLocalId(step[1]), state: (step[2] as? [Int]).map { CodableEntry(data: Data($0.map(UInt8.init))) })
            case "persistent":
                trace.append(linkedLocalNull(try host.first(peers.getPerstistentChatInterfaceState(peerId: linkedLocalId(step[1])))?.data.map(Int.init)))
            case "appConfig":
                let values = step[1] as! [String: Any]
                _ = try transaction { tx in
                    updateAppConfiguration(transaction: tx, { configuration in
                        var configuration = configuration
                        configuration.data = JSON(dictionary: values.mapValues { ($0 as! NSNumber).doubleValue })
                        return configuration
                    })
                }
            case "pins":
                let id = linkedLocalId(step[1])
                let ids = (step[2] as! [NSNumber]).map(\.int64Value)
                _ = try transaction { $0.setPeerPinnedThreads(peerId: id, threadIds: ids) }
            case "togglePin":
                trace.append(linkedLocalEnd(peers.toggleForumChannelTopicPinned(id: linkedLocalId(step[1]), threadId: thread(step[2])!)))
            case "pinned":
                trace.append(try host.first(peers.getForumChannelPinnedTopics(id: linkedLocalId(step[1]))))
            case "removeThread":
                trace.append(linkedLocalEnd(peers.removeForumChannelThread(id: linkedLocalId(step[1]), threadId: thread(step[2])!)))
            case "removeThreads":
                trace.append(linkedLocalEnd(peers.removeForumChannelThreads(id: linkedLocalId(step[1]), threadIds: (step[2] as! [NSNumber]).map(\.int64Value))))
            case "threadData":
                let id = linkedLocalId(step[1])
                let threadId = thread(step[2])!
                trace.append(try transaction { tx -> [Any] in
                    let info = tx.getMessageHistoryThreadInfo(peerId: id, threadId: threadId)
                    let data = storedMessageHistoryThreadData(transaction: tx, peerId: id, threadId: threadId)
                    var messages = 0
                    tx.scanMessageAttributes(peerId: id, namespace: Namespaces.Message.Cloud, limit: 100) { messageId, _ in
                        if tx.getMessage(messageId)?.threadId == threadId { messages += 1 }
                        return true
                    }
                    var clears = 0
                    tx.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.CloudChatRemoveMessages) { entry in
                        if let operation = entry.contents as? CloudChatClearHistoryOperation, operation.threadId == threadId, case .forEveryone = operation.type { clears += 1 }
                        return true
                    }
                    return [info != nil, messages, clears, linkedLocalMute(data?.notificationSettings)]
                })
            case "threadMute":
                trace.append(linkedLocalEnd(peers.updatePeerMuteSetting(peerId: linkedLocalId(step[1]), threadId: thread(step[2])!, muteInterval: (step[3] as! NSNumber).int32Value)))
            case "removeThreadSettings":
                trace.append(linkedLocalEnd(peers.removeCustomThreadNotificationSettings(peerId: linkedLocalId(step[1]), threadIds: (step[2] as! [NSNumber]).map(\.int64Value))))
            case "removeChats":
                trace.append(linkedLocalEnd(peers.removePeerChats(peerIds: (step[1] as! [Any]).map { linkedLocalId($0) }, deleteGloballyIfPossible: step[2] as! Bool)))
            case "terminate":
                trace.append(linkedLocalEnd(peers.terminateSecretChat(peerId: linkedLocalId(step[1]), requestRemoteHistoryRemoval: true)))
            case "index":
                let id = linkedLocalId(step[1])
                trace.append(try transaction { tx in linkedLocalNull(tx.getPeerChatListIndex(id).map { $0.0.rawValue }) })
            case "move":
                trace.append(linkedLocalEnd(peers.updatePeersGroupIdInteractively(peerIds: (step[1] as! [Any]).map { linkedLocalId($0) }, groupId: step[2] as! Bool ? .archive : .root)))
            case "mute":
                trace.append(linkedLocalEnd(peers.updatePeerMuteSetting(peerId: linkedLocalId(step[1]), threadId: nil, muteInterval: (step[2] as! NSNumber).int32Value)))
            case "settings":
                let id = linkedLocalId(step[1])
                trace.append(try transaction { tx in
                    [linkedLocalMute(tx.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings),
                        linkedLocalMute(tx.getPendingPeerNotificationSettings(id) as? TelegramPeerNotificationSettings)]
                })
            case "resetSettings":
                trace.append(linkedLocalEnd(peers.resetAllPeerNotificationSettings()))
            case "join":
                let result = Atomic<[Any]>(value: ["pending"])
                let ended = XCTestExpectation(description: "joined")
                let disposable = peers.joinChatInteractively(with: step[1] as! String).start(next: { value in
                    switch value {
                    case let .joined(peer): _ = result.swap(["joined", linkedLocalNull(peer.map { linkedLocalRef($0.id) })])
                    case let .webView(webView): _ = result.swap(["webView", linkedLocalRef(webView.botPeer.id), webView.queryId])
                    }
                    ended.fulfill()
                }, error: { error in
                    _ = result.swap(["error", String(describing: error)])
                    ended.fulfill()
                })
                _ = XCTWaiter.wait(for: [ended], timeout: 25)
                disposable.dispose()
                trace.append(result.with { $0 })
            case "premium":
                trace.append(try host.first(peers.subscribeIsPremiumRequiredForMessaging(id: linkedLocalId(step[1]))))
            case "cachedPremium":
                let id = linkedLocalId(step[1])
                let required = step[2] as! Bool
                _ = try transaction { tx in
                    tx.updatePeerCachedData(peerIds: [id]) { _, _ in CachedUserData().withUpdatedFlags(required ? .premiumRequired : []) }
                }
            case "observePremium":
                observations.append(peers.subscribeIsPremiumRequiredForMessaging(id: linkedLocalId(step[1])).start(next: { value in
                    _ = live.modify { $0 + [value] }
                }))
            case "liveValues":
                let count = step[1] as! Int
                let arrived = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in live.with { $0.count } >= count }, object: nil)
                _ = XCTWaiter.wait(for: [arrived], timeout: 25)
                trace.append(live.with { $0 })
            case "message":
                let id = linkedLocalId(step[1])
                let messageId = (step[2] as! NSNumber).int32Value
                let incoming = step[3] as! Bool
                _ = try transaction { tx in
                    let _ = tx.addMessages([linkedLocalMessage(id, id: messageId, thread: nil, timestamp: messageId, incoming: incoming)], location: .UpperHistoryBlock)
                }
            case "viewAsTopics":
                peers.updateSavedMessagesViewAsTopics(value: step[1] as! Bool)
                trace.append(linkedLocalNull(try transaction { $0.getPreferencesEntry(key: PreferencesKeys.displaySavedChatsAsTopics())?.get(EngineDisplaySavedChatsAsTopics.self)?.value }))
            case "discussionGroups":
                trace.append(try host.first(peers.availableGroupsForChannelDiscussion() |> map { $0.map { linkedLocalRef($0.id) } } |> `catch` { _ -> Signal<[[Int64]], NoError> in .single([]) }))
            case "groupPhoto":
                let id = linkedLocalId(step[1])
                let resource = LocalFileMediaResource(fileId: 9)
                account.postbox.mediaBox.storeResourceData(resource.id, data: Data([1, 2, 3]), synchronous: true)
                let mapped = Atomic<[[Int]]>(value: [])
                let statuses = Atomic<[Any]>(value: [])
                let ended = XCTestExpectation(description: "uploaded")
                let disposable = peers.updatePeerPhoto(peerId: id, photo: .single(UploadedPeerPhotoData.withResource(resource)), mapResourceToAvatarSizes: { raw, representations in
                    _ = mapped.modify { $0 + [[raw.id == EngineMediaResource.Id(resource.id) ? 1 : 0, representations.count]] }
                    return .single([:])
                }).start(next: { status in
                    if case let .complete(representations) = status {
                        _ = statuses.modify { $0 + [representations.map { [$0.dimensions.width, $0.dimensions.height] }] }
                    }
                }, error: { _ in
                    _ = statuses.modify { $0 + ["error"] }
                    ended.fulfill()
                }, completed: {
                    ended.fulfill()
                })
                _ = XCTWaiter.wait(for: [ended], timeout: 25)
                disposable.dispose()
                trace.append([mapped.with { $0 }, statuses.with { $0 }] as [Any])
            case "collectible":
                let subject = step[1] as! [String]
                let signal = subject[0] == "username" ? peers.getCollectibleUsernameInfo(username: subject[1]) : peers.getCollectiblePhoneNumberInfo(phoneNumber: subject[1])
                trace.append(linkedLocalNull(try host.first(signal).map { linkedLocalInfoValue($0) }))
            case "compare":
                let base = linkedLocalInfo(step[1] as! [String: Any])
                let others = (step[2] as! [[String: Any]]).map(linkedLocalInfo)
                trace.append([base == base] + others.map { base == $0 })
            case "peerNames":
                let ids = (step[1] as! [Any]).map { linkedLocalId($0) }
                trace.append(try transaction { tx in ids.map { id in linkedLocalNull(tx.getPeer(id).map { _ in linkedLocalRef(id) }) } })
            default: throw CocoaError(.featureUnsupported)
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map(Array.init)
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

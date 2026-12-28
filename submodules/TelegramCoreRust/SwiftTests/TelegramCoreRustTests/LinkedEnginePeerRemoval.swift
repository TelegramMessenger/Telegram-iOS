#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private typealias Fields = [String: Any]

private func outcome<T, E>(_ signal: Signal<T, E>, _ value: @escaping (T) -> Any) -> [Any] {
    let ended = XCTestExpectation(description: "ended")
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { next in
        _ = events.modify { $0 + [value(next)] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error).replacingOccurrences(of: "TelegramCore.", with: "")] as [Any]] }
        ended.fulfill()
    }, completed: {
        _ = events.modify { $0 + ["done"] }
        ended.fulfill()
    })
    if XCTWaiter.wait(for: [ended], timeout: 5) != .completed {
        _ = events.modify { $0 + ["pending"] }
    }
    disposable.dispose()
    return events.with { $0 }
}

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

private func makePeer(_ fields: Fields) throws -> Peer {
    let id = peerId(fields["id"]!)
    let name = fields["name"] as? String ?? ""
    let hash = fields["hash"].map { TelegramPeerAccessHash.personal(int($0)) }
    switch id.namespace {
    case Namespaces.Peer.CloudUser:
        var flags: UserInfoFlags = []
        if fields["premium"] as? Bool ?? false {
            flags.insert(.isPremium)
        }
        let bot = fields["bot"] as? Bool ?? false
        return TelegramUser(id: id, accessHash: hash, firstName: name, lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: flags, emojiStatus: nil,
            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: name, photo: [], participantCount: 3, role: .member, membership: .Member,
            flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 4)
    case Namespaces.Peer.CloudChannel:
        if fields["community"] as? Bool ?? false {
            return TelegramCommunity(id: id, accessHash: hash, title: name, photo: [], creationDate: 1, participationStatus: .member,
                flags: [], collapsedInDialogs: fields["collapsed"] as? Bool, adminRights: nil, defaultBannedRights: nil)
        }
        let news = fields["news"] as? Bool ?? false
        return TelegramChannel(id: id, accessHash: hash, title: name, username: nil, photo: [], creationDate: 1, version: 1,
            participationStatus: .member, info: .broadcast(.init(flags: [])), flags: news ? [.isInNews] : [], restrictionInfo: nil,
            adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
            subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: peerId(fields["user"]!), accessHash: 77,
            role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func location(_ value: Any) -> TogglePeerChatPinnedLocation {
    let fields = value as! [Any]
    if fields[0] as! String == "group" {
        return .group(PeerGroupId(rawValue: Int32(int(fields[1]))))
    }
    return .filter(Int32(int(fields[1])))
}

private func pinnedKey(_ item: PinnedItemId) -> Any {
    switch item {
    case let .peer(id):
        return key(id)
    }
}

private func roster(_ data: CachedPeerData?) -> Any {
    guard let data = data as? CachedGroupData else {
        return NSNull()
    }
    let participants: Any = opt(data.participants.map { [$0.version, $0.participants.map { key($0.peerId) }] as [Any] })
    return [participants, data.botInfos.map { key($0.peerId) }] as [Any]
}

private func filters(_ transaction: Transaction) -> Any {
    _internal_currentChatListFilters(transaction: transaction).map { filter -> Any in
        guard case let .filter(id, _, _, data) = filter else {
            return "all"
        }
        return [id, data.includePeers.peers.map(key), data.includePeers.pinnedPeers.map(key), data.excludePeers.map(key)] as [Any]
    }
}

private func inclusion(_ value: PeerChatListInclusion) -> Any {
    switch value {
    case .notIncluded:
        return "notIncluded"
    case let .ifHasMessagesOrOneOf(groupId, _, _):
        return ["group", groupId.rawValue] as [Any]
    }
}

private func state(_ transaction: Transaction, _ id: PeerId) -> Any {
    var messages: [Int32] = []
    transaction.withAllMessages(peerId: id, namespace: Namespaces.Message.Cloud) { message in
        messages.append(message.id.id)
        return true
    }
    var removals: [Any] = []
    transaction.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.CloudChatRemoveMessages) { entry in
        if let operation = entry.contents as? CloudChatRemoveChatOperation {
            removals.append([key(operation.peerId), operation.reportChatSpam, operation.deleteGloballyIfPossible, opt(operation.topMessageId?.id)] as [Any])
        }
        return true
    }
    var secret: [Any] = []
    transaction.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.SecretOutgoing) { entry in
        if let operation = entry.contents as? SecretChatOutgoingOperation, case let .terminate(reportSpam, history) = operation.contents {
            secret.append([reportSpam, history] as [Any])
        }
        return true
    }
    var fields: Fields = [
        "inclusion": inclusion(transaction.getPeerChatListInclusion(id)),
        "interface": transaction.getPeerChatInterfaceState(id) != nil,
        "messages": messages,
        "removals": removals,
        "recent": transaction.getOrderedListItems(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds)
            .contains { $0.id == RecentPeerItemId(id).rawValue },
        "cached": transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: ValueBoxKey("k"))) != nil,
    ]
    if let channel = transaction.getPeer(id) as? TelegramChannel {
        fields["news"] = channel.flags.contains(.isInNews)
    }
    if let chat = transaction.getPeerChatState(id) as? SecretChatState {
        fields["secretState"] = String(describing: chat.embeddedState)
        fields["secretOps"] = secret
    }
    if let peer = transaction.getPeer(id) as? TelegramSecretChat {
        fields["secretPeer"] = String(describing: peer.embeddedState)
    }
    return fields
}

private func apply(_ a: [Any], account: Account, engine: TelegramEngine, host: OfflineAccountCase) throws -> Any {
    let peers = engine.peers
    func write(_ body: @escaping (Transaction) -> Void) throws -> Any {
        try host.terminal(account.postbox.transaction(body))
    }
    func read(_ body: @escaping (Transaction) -> Any) throws -> Any {
        try host.first(account.postbox.transaction(body))
    }
    switch a[0] as! String {
    case "seed":
        let records = try (a[1] as! [Fields]).map(makePeer)
        return try write { updatePeersCustom(transaction: $0, peers: records, update: { _, updated in updated }) }
    case "cache":
        let id = peerId(a[1])
        let members = (a[2] as? [Any])?.map { GroupParticipant.creator(id: peerId($0), rank: nil) }
        let bots = (a[3] as! [Any]).map {
            CachedPeerBotInfo(peerId: peerId($0), botInfo: BotInfo(description: "", photo: nil, video: nil, commands: [],
                menuButton: .commands, privacyPolicyUrl: nil, appSettings: nil, verifierSettings: nil))
        }
        let data = CachedGroupData().withUpdatedBotInfos(bots).withUpdatedParticipants(members.map { CachedGroupParticipants(participants: $0, version: 7) })
        return try write { $0.updatePeerCachedData(peerIds: Set([id]), update: { _, _ in data }) }
    case "readCache":
        let id = peerId(a[1])
        return try read { roster($0.getPeerCachedData(peerId: id)) }
    case "removeMember":
        return outcome(peers.removePeerMember(peerId: peerId(a[1]), memberId: peerId(a[2]))) { "value" }
    case "setup":
        let id = peerId(a[1])
        let count = Int32(int(a[2]))
        let secret = id.namespace == Namespaces.Peer.SecretChat
        return try write { transaction in
            transaction.updatePeerChatListInclusion(id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 100))
            transaction.setPeerChatInterfaceState(id, state: StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil, associatedMessageIds: [], data: Data([1])))
            if count > 0 {
                let _ = transaction.addMessages((1 ... count).map { index in
                    StoreMessage(id: MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: index), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: nil, threadId: nil, timestamp: 200 + index, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                        forwardInfo: nil, authorId: nil, text: "m", attributes: [], media: [])
                }, location: .Random)
            }
            transaction.addOrMoveToFirstPositionOrderedItemListItem(collectionId: Namespaces.OrderedItemList.RecentlySearchedPeerIds,
                item: OrderedItemListEntry(id: RecentPeerItemId(id).rawValue, contents: CodableEntry(data: Data())), removeTailIfCountExceeds: 10)
            transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedGroupCallDisplayAsPeers, key: ValueBoxKey("k")),
                entry: CodableEntry(data: Data()))
            if secret {
                transaction.setPeerChatState(id, state: SecretChatState(role: .creator, embeddedState: .basicLayer, keychain: SecretChatKeychain(keys: []), keyFingerprint: nil, messageAutoremoveTimeout: nil))
            }
        }
    case "filters":
        let records = (a[1] as! [[Any]]).map { item -> ChatListFilter in
            var include = ChatListFilterIncludePeers()
            include.setPeers((item[1] as! [Any]).map(peerId))
            for pinned in (item[2] as! [Any]).reversed() {
                let _ = include.addPinnedPeer(peerId(pinned))
            }
            return .filter(id: Int32(int(item[0])), title: ChatFolderTitle(text: "f", entities: [], enableAnimations: true), emoticon: nil,
                data: ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false,
                    excludeArchived: false, includePeers: include, excludePeers: (item[3] as! [Any]).map(peerId), color: nil))
        }
        return try write { _internal_updateChatListFiltersInteractively(transaction: $0, { _ in records }) }
    case "readFilters":
        return try read { filters($0) }
    case "remove":
        return outcome(peers.removePeerChat(peerId: peerId(a[1]), reportChatSpam: a[2] as! Bool, deleteGloballyIfPossible: a[3] as! Bool)) { "value" }
    case "state":
        let id = peerId(a[1])
        return try read { state($0, id) }
    case "futureCreator":
        return outcome(peers.getFutureCreatorAfterLeave(peerId: peerId(a[1]))) { opt($0.map { [key($0.id), $0.debugDisplayTitle] as [Any] }) }
    case "config":
        let values = (a[1] as! Fields).mapValues { JSON.number(($0 as! NSNumber).doubleValue) }
        return try write { $0.updatePreferencesEntry(key: PreferencesKeys.appConfiguration, { _ in PreferencesEntry(AppConfiguration(data: .dictionary(values), hash: 0)) }) }
    case "pin":
        return outcome(peers.toggleItemPinned(location: location(a[1]), itemId: .peer(peerId(a[2])))) { result -> Any in
            switch result {
            case .done:
                return "done"
            case let .limitExceeded(count, limit):
                return ["limit", count, limit] as [Any]
            }
        }
    case "pinned":
        return outcome(peers.getPinnedItemIds(location: location(a[1]))) { $0.map(pinnedKey) }
    case "reorder":
        return outcome(peers.reorderPinnedItemIds(location: location(a[1]), itemIds: (a[2] as! [Any]).map { .peer(peerId($0)) })) { $0 }
    case "pinOps":
        let id = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(int(a[1])))
        return try read { transaction in
            var operations: [Any] = []
            transaction.operationLogEnumerateEntries(peerId: id, tag: OperationLogTags.SynchronizePinnedChats) { entry in
                if let operation = entry.contents as? SynchronizePinnedChatsOperation {
                    operations.append(operation.previousItemIds.map(pinnedKey))
                }
                return true
            }
            return operations
        }
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedEnginePeerRemoval(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var output: Any = NSNull()
    try host.withAccount { account, scripted in
        for (method, replies) in input["replies"] as! [String: [Fields]] {
            for reply in replies {
                if let error = reply["error"] as? String {
                    scripted.enqueue(method, [.error(error)])
                } else {
                    scripted.enqueue(method, [.value(Data((reply["bytes"] as! [NSNumber]).map { $0.uint8Value }))])
                }
            }
        }
        let engine = TelegramEngine(account: account)
        let trace = try (input["actions"] as! [[Any]]).map { try apply($0, account: account, engine: engine, host: host) }
        var requests: Fields = [:]
        for method in input["methods"] as! [String] {
            requests[method] = scripted.payloads(method).map { $0.map { Int($0) } }
        }
        output = ["trace": trace, "requests": requests]
    }
    return output
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
import XCTest
@testable import TelegramCore

private func linkedSyncNull(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func linkedSyncId(_ value: Any) -> PeerId {
    let fields = value as! [NSNumber]
    return PeerId(namespace: ._internalFromInt32Value(fields[0].int32Value), id: ._internalFromInt64Value(fields[1].int64Value))
}

private func linkedSyncRef(_ id: PeerId) -> [Int64] {
    [Int64(id.namespace._internalGetInt32Value()), id.id._internalGetInt64Value()]
}

private func linkedSyncPeer(_ fields: [String: Any]) throws -> Peer {
    let id = linkedSyncId(fields["id"]!)
    let number = id.id._internalGetInt64Value()
    switch fields["kind"] as! String {
    case "user":
        return TelegramUser(id: id, accessHash: .personal(number + 1000), firstName: "User", lastName: nil, username: nil, phone: nil, photo: [],
            botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
            backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    case "broadcast":
        return TelegramChannel(id: id, accessHash: .personal(number + 2000), title: "Channel", username: nil, photo: [],
            creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
            restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
            approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
            linkedMonoforumId: nil, linkedCommunityId: nil)
    case "community":
        return TelegramCommunity(id: id, accessHash: .personal(number + 2000), title: "Community", photo: [], creationDate: 1,
            participationStatus: .member, flags: [], collapsedInDialogs: fields["collapsed"] as? Bool, adminRights: nil, defaultBannedRights: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(31)),
            accessHash: 77, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedSyncFilter(_ filter: ChatListFilter) -> Any {
    switch filter {
    case .allChats:
        return "all"
    case let .filter(id, title, emoticon, data):
        return [
            "id": id, "title": title.text, "entities": title.entities.count, "animations": title.enableAnimations,
            "emoticon": linkedSyncNull(emoticon), "color": linkedSyncNull(data.color?.rawValue), "shared": data.isShared,
            "links": data.hasSharedLinks, "categories": data.categories.rawValue, "muted": data.excludeMuted, "read": data.excludeRead,
            "archived": data.excludeArchived, "include": data.includePeers.peers.map(linkedSyncRef),
            "pinned": data.includePeers.pinnedPeers.map(linkedSyncRef), "exclude": data.excludePeers.map(linkedSyncRef)
        ] as [String: Any]
    }
}

private func linkedSyncEdit(_ filter: ChatListFilter, _ fields: [String: Any]) -> ChatListFilter {
    guard case let .filter(id, title, emoticon, data) = filter else { return filter }
    var updated = data
    var updatedTitle = title
    var updatedEmoticon = emoticon
    if let text = fields["title"] as? String {
        updatedTitle = ChatFolderTitle(text: text, entities: title.entities, enableAnimations: title.enableAnimations)
    }
    if let animations = fields["animations"] as? Bool { updatedTitle.enableAnimations = animations }
    if let value = fields["emoticon"] { updatedEmoticon = value as? String }
    if let value = fields["color"] { updated.color = (value as? NSNumber).flatMap { PeerNameColor(rawValue: $0.int32Value) } }
    if let value = fields["categories"] as? NSNumber { updated.categories = ChatListFilterPeerCategories(rawValue: value.int32Value) }
    if let value = fields["muted"] as? Bool { updated.excludeMuted = value }
    if let value = fields["archived"] as? Bool { updated.excludeArchived = value }
    if let include = fields["include"] as? [Any], let pinned = fields["pinned"] as? [Any] {
        updated.includePeers = ChatListFilterIncludePeers(peers: include.map(linkedSyncId), pinnedPeers: pinned.map(linkedSyncId))
    }
    if let value = fields["exclude"] as? [Any] { updated.excludePeers = value.map(linkedSyncId) }
    return .filter(id: id, title: updatedTitle, emoticon: updatedEmoticon, data: updated)
}

private func linkedSyncPeerState(_ id: PeerId, _ tx: Transaction) -> [String: Any] {
    var kind: String?
    if let peer = tx.getPeer(id) {
        switch peer {
        case is TelegramUser: kind = "user"
        case is TelegramGroup: kind = "group"
        case is TelegramChannel: kind = "channel"
        case is TelegramCommunity: kind = "community"
        default: kind = "other"
        }
    }
    var inclusion: [Any]?
    if case let .ifHasMessagesOrOneOf(groupId, pinningIndex, _) = tx.getPeerChatListInclusion(id) {
        inclusion = [groupId.rawValue, linkedSyncNull(pinningIndex)]
    }
    var mute: Any = NSNull()
    if let settings = tx.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings {
        switch settings.muteState {
        case .default: mute = "default"
        case .unmuted: mute = "unmuted"
        case let .muted(until): mute = ["muted", until] as [Any]
        }
    }
    let cached = tx.getPeerCachedData(peerId: id)
    let timeout: CachedPeerAutoremoveTimeout?
    switch cached {
    case let data as CachedUserData: timeout = data.autoremoveTimeout
    case let data as CachedGroupData: timeout = data.autoremoveTimeout
    case let data as CachedChannelData: timeout = data.autoremoveTimeout
    default: timeout = nil
    }
    var ttl: Any = NSNull()
    if let timeout {
        switch timeout {
        case .unknown: ttl = "unknown"
        case let .known(value): ttl = ["known", linkedSyncNull(value?.peerValue)] as [Any]
        }
    }
    var read: [Any]?
    if let states = tx.getCombinedPeerReadState(id)?.states {
        for (namespace, state) in states where namespace == Namespaces.Message.Cloud {
            if case let .idBased(incoming, outgoing, _, count, _) = state {
                read = [incoming, outgoing, count]
            }
        }
    }
    let messages: [[Any]] = [Int32(10), Int32(20)].compactMap { number in
        tx.getMessage(MessageId(peerId: id, namespace: Namespaces.Message.Cloud, id: number)).map { message in
            let pts = message.attributes.compactMap { ($0 as? ChannelMessageStateVersionAttribute)?.pts }.first
            return [message.id.id, message.text, linkedSyncNull(pts)]
        }
    }
    let mentions = tx.getMessageCounterStats(MessageCounterKey(peerId: id, threadId: nil, kind: .mention))?.count
    return [
        "kind": linkedSyncNull(kind), "inclusion": linkedSyncNull(inclusion), "group": linkedSyncNull(tx.getPeerChatListIndex(id)?.0.rawValue),
        "mute": mute, "ttl": ttl, "read": linkedSyncNull(read), "pts": linkedSyncNull((tx.getPeerChatState(id) as? ChannelState)?.pts),
        "messages": messages, "mentions": linkedSyncNull(mentions)
    ]
}

func observeLinkedPeersFilterSync(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let peers = TelegramEngine(account: account).peers
        var loop: Disposable?
        defer { loop?.dispose() }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func operations() throws -> Int {
            try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.SynchronizeChatListFilters, limit: 10)).entries.count
        }
        func state() throws -> ChatListFiltersState {
            try transaction { _internal_currentChatListFiltersState(transaction: $0) }
        }
        func summary() throws -> [String: Any] {
            let value = try state()
            return ["filters": value.filters.map(linkedSyncFilter), "base": value.remoteFilters == value.filters,
                "tags": value.displayTags, "remoteTags": linkedSyncNull(value.remoteDisplayTags)]
        }
        for step in input["actions"] as! [[Any]] {
            switch step[0] as! String {
            case "peers":
                let records = try (step[1] as! [[String: Any]]).map(linkedSyncPeer)
                _ = try transaction { tx in updatePeersCustom(transaction: tx, peers: records, update: { _, updated in updated }) }
            case "start":
                loop = managedChatListFilters(postbox: account.postbox, network: account.network, accountPeerId: account.peerId).start()
            case "stop":
                loop?.dispose()
                loop = nil
            case "waitRequests":
                let method = step[1] as! String
                let count = (step[2] as! NSNumber).intValue
                let issued = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in engine.payloads(method).count >= count }, object: nil)
                _ = XCTWaiter.wait(for: [issued], timeout: 25)
                trace.append(engine.payloads(method).count)
            case "waitSynced":
                let synced = XCTestExpectation(description: "synced")
                synced.assertForOverFulfill = false
                let disposable = peers.chatListFiltersAreSynced().start(next: { value in
                    if value { synced.fulfill() }
                })
                let result = XCTWaiter.wait(for: [synced], timeout: 25)
                disposable.dispose()
                trace.append(result == .completed)
            case "operations":
                trace.append(try operations())
            case "state":
                trace.append(try summary())
            case "peer":
                let id = linkedSyncId(step[1])
                trace.append(try transaction { linkedSyncPeerState(id, $0) })
            case "edit":
                let edits = step[1] as! [String: [String: Any]]
                let updated = try host.first(peers.updateChatListFiltersInteractively { filters in
                    filters.map { filter in edits["\(filter.id)"].map { linkedSyncEdit(filter, $0) } ?? filter }
                })
                trace.append(updated.map { $0.id })
            case "requestSync":
                _ = try transaction { requestChatListFiltersSync(transaction: $0, isPull: true) }
            case "info":
                let info = try host.first(peers.updatedChatListFiltersInfo())
                let current = try host.first(peers.currentChatListFilters())
                trace.append([info.filters.map { $0.id }, info.synchronized, current.map { $0.id }] as [Any])
            case "generateId":
                let filters = try state().filters
                let id = peers.generateNewChatListFilterId(filters: filters)
                trace.append([id >= 2 && id <= 254, filters.contains { $0.id == id }])
            case "firstLaunch":
                let apiFilters = (step[2] as! [NSNumber]).map { number in
                    Api.DialogFilter.dialogFilter(.init(flags: 0, id: number.int32Value, title: .textWithEntities(.init(text: "First", entities: [])),
                        emoticon: nil, color: nil, pinnedPeers: [], includePeers: [], excludePeers: []))
                }
                let answer = Api.messages.DialogFilters.dialogFilters(.init(flags: (step[1] as! NSNumber).int32Value, filters: apiFilters))
                _ = try transaction { storeFirstLaunchFolders(transaction: $0, FirstLaunchFolders(answer)) }
                trace.append(try summary())
            case "exclude":
                let id = linkedSyncId(step[2])
                var data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false,
                    excludeArchived: false, includePeers: ChatListFilterIncludePeers(peers: (step[1] as! [Any]).map(linkedSyncId), pinnedPeers: []),
                    excludePeers: [], color: nil)
                let first = data.addExcludePeer(peerId: id)
                let second = data.addExcludePeer(peerId: id)
                trace.append([first, second, data.includePeers.peers.map(linkedSyncRef), data.excludePeers.map(linkedSyncRef)] as [Any])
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

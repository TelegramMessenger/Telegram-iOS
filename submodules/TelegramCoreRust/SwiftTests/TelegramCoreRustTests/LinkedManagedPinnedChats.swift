#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func pinnedLong(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func pinnedPeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(pinnedLong(fields[1])))
}

private func pinnedPeerValue(_ id: PeerId) -> Any {
    let kind: String
    switch id.namespace {
    case Namespaces.Peer.CloudGroup: kind = "group"
    case Namespaces.Peer.CloudChannel: kind = "channel"
    case Namespaces.Peer.SecretChat: kind = "secret"
    default: kind = "user"
    }
    return [kind, id.id._internalGetInt64Value()] as [Any]
}

private func pinnedSeededPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = pinnedPeer(fields)
    switch fields[0] as! String {
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(pinnedLong(fields[1]) + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(2001), accessHash: pinnedLong(fields[1]) + 3000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(pinnedLong(fields[1]) + 1000), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func pinnedItems(_ value: Any) -> [PinnedItemId] {
    return (value as! [Any]).map { .peer(pinnedPeer($0)) }
}

private func pinnedItemsValue(_ items: [PinnedItemId]) -> Any {
    return items.map { item -> Any in
        switch item {
        case let .peer(peerId): return pinnedPeerValue(peerId)
        }
    }
}

private func pinnedAutoremove(_ data: CachedPeerData?) -> Any {
    let timeout: CachedPeerAutoremoveTimeout
    if let data = data as? CachedUserData {
        timeout = data.autoremoveTimeout
    } else if let data = data as? CachedGroupData {
        timeout = data.autoremoveTimeout
    } else if let data = data as? CachedChannelData {
        timeout = data.autoremoveTimeout
    } else {
        return NSNull()
    }
    switch timeout {
    case .unknown: return "unknown"
    case let .known(value): return value.map { $0.peerValue as Any } ?? "off"
    }
}

private func pinnedChatRecord(_ transaction: Transaction, _ id: PeerId) -> Any {
    let mute: Any
    switch (transaction.getPeerNotificationSettings(id: id) as? TelegramPeerNotificationSettings)?.muteState {
    case nil: mute = NSNull()
    case .default: mute = "default"
    case .unmuted: mute = "unmuted"
    case let .muted(until): mute = until
    }
    var read: [Any] = []
    for (namespace, state) in transaction.getPeerReadStates(id) ?? [] where namespace == Namespaces.Message.Cloud {
        if case let .idBased(incoming, outgoing, known, count, marked) = state {
            read = [incoming, outgoing, known, count, marked]
        }
    }
    let pts: Any = (transaction.getPeerChatState(id) as? ChannelState).map { $0.pts as Any } ?? NSNull()
    let peer: Any = transaction.getPeer(id).map { $0.debugDisplayTitle as Any } ?? NSNull()
    return [
        "peer": peer,
        "mute": mute,
        "read": read,
        "pts": pts,
        "ttl": pinnedAutoremove(transaction.getPeerCachedData(peerId: id))
    ] as [String: Any]
}

func observeLinkedManagedPinnedChats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    let previousWrites = ProvedHistoryWrites.current
    defer { ProvedHistoryWrites.set(previousWrites) }
    ProvedHistoryWrites.set((input["lean"] as? Bool ?? false) ? .lean : .swift)
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                if let failure = value as? [String: Any] {
                    let fields = failure["rpc"] as! [Any]
                    return .rpcError(Int32(pinnedLong(fields[0])), fields[1] as! String)
                }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-pinned-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var syncManager: AccountStateManager?
        var running: [Disposable] = []
        defer {
            for disposable in running {
                disposable.dispose()
            }
            syncManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        let accountPeerId = account.peerId
        _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
        syncManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: (input["core"] as! Bool) ? .core : .old)
        syncManager?.reset()
        let peers = (input["peers"] as! [Any]).map(pinnedSeededPeer)
        _ = try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        }
        func wait(_ seconds: TimeInterval, until condition: () throws -> Bool) rethrows {
            let deadline = Date().addingTimeInterval(seconds)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        func tag(_ saved: Any) -> PeerOperationLogTag {
            return (saved as! Bool) ? OperationLogTags.SynchronizePinnedSavedChats : OperationLogTags.SynchronizePinnedChats
        }
        func queued(_ tag: PeerOperationLogTag) throws -> Int {
            return try host.first(account.postbox.mergedOperationLogView(tag: tag, limit: 100) |> take(1)).entries.count
        }
        var marks: [String: Int64] = [:]
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "pins":
                let group = PeerGroupId(rawValue: Int32(pinnedLong(action[1])))
                let items = pinnedItems(action[2])
                _ = try transaction { $0.setPinnedItemIds(groupId: group, itemIds: items) }
            case "queue":
                let group = PeerGroupId(rawValue: Int32(pinnedLong(action[1])))
                _ = try transaction { addSynchronizePinnedChatsOperation(transaction: $0, groupId: group) }
            case "savedPins":
                let ids = (action[1] as! [Any]).map { pinnedPeer($0).toInt64() }
                _ = try transaction { $0.setPeerPinnedThreads(peerId: accountPeerId, threadIds: ids) }
            case "queueSaved":
                _ = try transaction { addSynchronizePinnedSavedChatsOperation(transaction: $0, accountPeerId: accountPeerId) }
            case "channelState":
                let id = pinnedPeer(action[1])
                let pts = Int32(pinnedLong(action[2]))
                _ = try transaction { $0.setPeerChatState(id, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil)) }
            case "mark":
                marks[action[1] as! String] = try transaction { $0.pinnedItemsServerWriteMark() }
            case "serverPins":
                let group = PeerGroupId(rawValue: Int32(pinnedLong(action[1])))
                let server = pinnedItems(action[2])
                let local = action[3] is NSNull ? nil : pinnedItems(action[3])
                let mark = (action[4] as? String).map { marks[$0]! }
                _ = try transaction { setServerPinnedItemIds(transaction: $0, groupId: group, server: server, local: local, since: mark) }
            case "serverSaved":
                let ids = (action[1] as! [Any]).map { pinnedPeer($0).toInt64() }
                _ = try transaction { setServerSavedChatsPinnedThreads(transaction: $0, accountPeerId: accountPeerId, server: ids) }
            case "start":
                running.append(managedSynchronizePinnedChatsOperations(postbox: account.postbox, network: account.network, accountPeerId: accountPeerId, stateManager: syncManager!, tag: tag(action[1])).start())
            case "stop":
                for disposable in running {
                    disposable.dispose()
                }
                running = []
            case "done":
                try wait(12, until: { try queued(tag(action[1])) == 0 })
            case "queued":
                trace.append(try queued(tag(action[1])))
            case "read":
                let group = PeerGroupId(rawValue: Int32(pinnedLong(action[1])))
                trace.append(try transaction { pinnedItemsValue($0.getPinnedItemIds(groupId: group)) })
            case "readSaved":
                trace.append(try transaction { transaction -> Any in
                    return transaction.getPeerPinnedThreads(peerId: accountPeerId).map { pinnedPeerValue(PeerId($0)) }
                })
            case "chat":
                let id = pinnedPeer(action[1])
                trace.append(try transaction { pinnedChatRecord($0, id) })
            case "message":
                let id = MessageId(peerId: pinnedPeer(action[1]), namespace: Namespaces.Message.Cloud, id: Int32(pinnedLong(action[2])))
                trace.append(try transaction { $0.getMessage(id).map { [$0.text, $0.threadId.map { $0 as Any } ?? NSNull()] as [Any] } ?? NSNull() })
            case "requests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait(8, until: { engine.payloads(method).count >= count })
            case "count":
                trace.append(engine.payloads(action[1] as! String).count)
            case "sleep":
                Thread.sleep(forTimeInterval: Double(action[1] as! Int) / 1000.0)
            default:
                preconditionFailure()
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { [UInt8]($0) }
        }
    }
    return ["trace": trace, "requests": requests] as [String: Any]
}
#endif

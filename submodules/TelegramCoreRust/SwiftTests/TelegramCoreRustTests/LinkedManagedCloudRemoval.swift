#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func removalLong(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func removalPeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel", "bare", "mono": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(removalLong(fields[1])))
}

private func removalSeededPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = removalPeer(fields)
    let raw = removalLong(fields[1])
    func channel(_ accessHash: TelegramPeerAccessHash?, _ flags: TelegramChannelFlags) -> Peer {
        return TelegramChannel(id: id, accessHash: accessHash, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    switch fields[0] as! String {
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return channel(.personal(raw + 2000), [])
    case "bare":
        return channel(nil, [])
    case "mono":
        return channel(.personal(raw + 2000), [.isMonoforum])
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(2001), accessHash: raw + 3000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: fields[0] as! String == "hashless" ? nil : .personal(raw + 1000), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func removalNamespace(_ value: Any) -> MessageId.Namespace {
    switch value as! String {
    case "scheduled": return Namespaces.Message.ScheduledCloud
    case "quick": return Namespaces.Message.QuickReplyCloud
    default: return Namespaces.Message.Cloud
    }
}

private func removalOptional(_ value: Any) -> Int64? {
    return value is NSNull ? nil : removalLong(value)
}

func observeLinkedManagedCloudRemoval(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    try host.withAccount { account, engine in
        let held = DispatchGroup()
        held.enter()
        var released = false
        defer {
            if !released {
                held.leave()
            }
        }
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                if let later = value as? [String: Any] { return .after(held, delay: .milliseconds(1), Data(later["held"] as! [UInt8])) }
                return .value(Data(value as! [UInt8]))
            })
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-removal-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var syncManager: AccountStateManager?
        var running: Disposable?
        defer {
            running?.dispose()
            syncManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        let accountPeerId = account.peerId
        _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
        if input["core"] as! Bool {
            syncManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
        } else {
            syncManager = account.stateManager
        }
        syncManager?.reset()
        let peers = (input["peers"] as! [Any]).map(removalSeededPeer)
        _ = try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        }
        func wait(_ seconds: TimeInterval, until condition: () throws -> Bool) rethrows {
            let deadline = Date().addingTimeInterval(seconds)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "message":
                let id = MessageId(peerId: removalPeer(action[1]), namespace: removalNamespace(action[2]), id: Int32(removalLong(action[3])))
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "stored", attributes: [], media: [])
                _ = try transaction { transaction -> Void in
                    _ = transaction.addMessages([message], location: .Random)
                }
            case "has":
                let id = MessageId(peerId: removalPeer(action[1]), namespace: removalNamespace(action[2]), id: Int32(removalLong(action[3])))
                trace.append(try transaction { $0.getMessage(id) != nil })
            case "channelState":
                let id = removalPeer(action[1])
                let pts = Int32(removalLong(action[2]))
                _ = try transaction { $0.setPeerChatState(id, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil)) }
            case "remove":
                let peerId = removalPeer(action[1])
                let namespace = removalNamespace(action[2])
                let ids = (action[3] as! [Any]).map { MessageId(peerId: peerId, namespace: namespace, id: Int32(removalLong($0))) }
                let threadId = removalOptional(action[4])
                let type: CloudChatRemoveMessagesType = (action[5] as! Bool) ? .forEveryone : .forLocalPeer
                _ = try transaction { cloudChatAddRemoveMessagesOperation(transaction: $0, peerId: peerId, threadId: threadId, messageIds: ids, type: type) }
            case "removeChat":
                let peerId = removalPeer(action[1])
                let spam = action[2] as! Bool
                let everyone = action[3] as! Bool
                _ = try transaction { cloudChatAddRemoveChatOperation(transaction: $0, peerId: peerId, reportChatSpam: spam, deleteGloballyIfPossible: everyone) }
            case "clear":
                let peerId = removalPeer(action[1])
                let threadId = action[2] is NSNull ? nil : ((action[2] as? [Any]).map { removalPeer($0).toInt64() } ?? removalLong(action[2]))
                let top = removalOptional(action[3]).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: Int32($0)) }
                let minimum = removalOptional(action[4]).map { Int32($0) }
                let maximum = removalOptional(action[5]).map { Int32($0) }
                let type: CloudChatClearHistoryType
                switch action[6] as! String {
                case "everyone": type = .forEveryone
                case "quick": type = .quickReplyMessages
                case "scheduled": type = .scheduledMessages
                default: type = .forLocalPeer
                }
                _ = try transaction { cloudChatAddClearHistoryOperation(transaction: $0, peerId: peerId, threadId: threadId, explicitTopMessageId: top, minTimestamp: minimum, maxTimestamp: maximum, type: type) }
            case "start":
                running = managedCloudChatRemoveMessagesOperations(postbox: account.postbox, network: account.network, stateManager: syncManager!, mainApp: true).start()
            case "stop":
                running?.dispose()
                running = nil
            case "done":
                try wait(8, until: { try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.CloudChatRemoveMessages, limit: 100) |> take(1)).entries.isEmpty })
            case "queued":
                trace.append(try host.first(account.postbox.mergedOperationLogView(tag: OperationLogTags.CloudChatRemoveMessages, limit: 100) |> take(1)).entries.count)
            case "pts":
                let expected = Int32(removalLong(action[1]))
                var current: Int32 = 0
                try wait(3, until: {
                    current = try transaction { ($0.getState() as! AuthorizedAccountState).state!.pts }
                    return current == expected
                })
                trace.append(current)
            case "channelPts":
                let id = removalPeer(action[1])
                let expected = Int32(removalLong(action[2]))
                var current: Int32 = 0
                try wait(3, until: {
                    current = try transaction { ($0.getPeerChatState(id) as? ChannelState)?.pts ?? 0 }
                    return current == expected
                })
                trace.append(current)
            case "requests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait(8, until: { engine.payloads(method).count >= count })
            case "count":
                trace.append(engine.payloads(action[1] as! String).count)
            case "release":
                released = true
                held.leave()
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

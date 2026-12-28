#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func readLong(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func readInt(_ value: Any) -> Int32 {
    return (value as! NSNumber).int32Value
}

private func readPeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(readLong(fields[1])))
}

private func readSeededPeer(_ value: Any) -> Peer {
    let fields = value as! [Any]
    let id = readPeer(fields)
    let kind = fields.count > 2 ? fields[2] as! String : ""
    switch fields[0] as! String {
    case "group":
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case "channel":
        return TelegramChannel(id: id, accessHash: .personal(readLong(fields[1]) + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: kind == "left" ? .left : .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case "secret":
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(2001), accessHash: readLong(fields[1]) + 3000, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    default:
        return TelegramUser(id: id, accessHash: kind == "nohash" ? nil : .personal(readLong(fields[1]) + 1000), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func readState(_ fields: [Any]) -> (MessageId.Namespace, PeerReadState) {
    if fields[0] as! String == "secret" {
        let timestamp = readInt(fields[1])
        let index = MessageIndex(id: MessageId(peerId: PeerId(namespace: Namespaces.Peer.SecretChat, id: PeerId.Id._internalFromInt64Value(1)), namespace: Namespaces.Message.SecretIncoming, id: 1), timestamp: timestamp)
        let namespace = fields.count > 4 ? Namespaces.Message.Cloud : Namespaces.Message.SecretIncoming
        return (namespace, .indexBased(maxIncomingReadIndex: index, maxOutgoingReadIndex: index, count: readInt(fields[2]), markedUnread: fields[3] as! Bool))
    }
    return (Namespaces.Message.Cloud, .idBased(maxIncomingReadId: readInt(fields[1]), maxOutgoingReadId: readInt(fields[2]), maxKnownId: readInt(fields[3]), count: readInt(fields[4]), markedUnread: fields[5] as! Bool))
}

private func readStateValue(_ state: PeerReadState) -> [Any] {
    switch state {
    case let .idBased(maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread):
        return ["cloud", maxIncomingReadId, maxOutgoingReadId, maxKnownId, count, markedUnread]
    case let .indexBased(maxIncomingReadIndex, _, count, markedUnread):
        return ["secret", maxIncomingReadIndex.timestamp, count, markedUnread]
    }
}

private func readRecord(_ transaction: Transaction, _ peerId: PeerId) -> Any {
    let states = (transaction.getPeerReadStates(peerId) ?? []).map { readStateValue($0.1) }
    let operation: Any
    switch transaction.getIncomingReadStateSynchronizationOperation(peerId) {
    case let .Push(_, thenSync)?: operation = ["push", thenSync] as [Any]
    case .Validate?: operation = "validate"
    case nil: operation = NSNull()
    }
    return [states, operation] as [Any]
}

func observeLinkedManagedReadStates(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-read-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var syncManager: AccountStateManager?
        var running: Disposable?
        var direct: [String: (Disposable, Atomic<Bool?>)] = [:]
        defer {
            running?.dispose()
            for (disposable, _) in direct.values {
                disposable.dispose()
            }
            syncManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        let peerId = account.peerId
        _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
        syncManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: (input["core"] as! Bool) ? .core : .old)
        syncManager?.reset()
        let peers = (input["peers"] as! [Any]).map(readSeededPeer)
        _ = try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
        }
        func wait(_ seconds: TimeInterval, until condition: () throws -> Bool) rethrows {
            let deadline = Date().addingTimeInterval(seconds)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        func synchronize(_ action: [Any]) -> Signal<Never, PeerReadStateValidationError> {
            return synchronizePeerReadState(network: account.network, postbox: account.postbox, stateManager: syncManager!, peerId: readPeer(action[1]), push: action[2] as! Bool, validate: action[3] as! Bool)
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "state":
                let id = readPeer(action[1])
                let (namespace, state) = readState(action[2] as! [Any])
                _ = try transaction { transaction -> Void in
                    transaction.resetIncomingReadStates([id: [namespace: state]])
                }
            case "push":
                let id = readPeer(action[1])
                let thenSync = action[2] as! Bool
                _ = try transaction { transaction -> Void in
                    transaction.setNeedsIncomingReadStatePush(id, thenSync: thenSync)
                }
            case "validate":
                let id = readPeer(action[1])
                _ = try transaction { transaction -> Void in
                    transaction.setNeedsIncomingReadStateSynchronization(id)
                }
            case "start":
                running = managedSynchronizePeerReadStates(network: account.network, postbox: account.postbox, stateManager: syncManager!).start()
            case "stop":
                running?.dispose()
                running = nil
            case "settle":
                let id = readPeer(action[1])
                try wait(8, until: { try transaction { $0.getIncomingReadStateSynchronizationOperation(id) == nil } })
            case "read":
                let id = readPeer(action[1])
                trace.append(try transaction { readRecord($0, id) })
            case "direct":
                trace.append(try host.terminal(synchronize(action)))
            case "begin":
                let result = Atomic<Bool?>(value: nil)
                let disposable = synchronize(action).start(error: { _ in
                    let _ = result.swap(false)
                }, completed: {
                    let _ = result.swap(true)
                })
                direct[action[4] as! String] = (disposable, result)
            case "finish":
                let (_, result) = direct[action[1] as! String]!
                wait(5, until: { result.with { $0 } != nil })
                trace.append(result.with { $0 }.map { $0 as Any } ?? NSNull())
            case "release":
                released = true
                held.leave()
            case "requests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait(5, until: { engine.payloads(method).count >= count })
            case "count":
                trace.append(engine.payloads(action[1] as! String).count)
            case "sleep":
                Thread.sleep(forTimeInterval: Double(action[1] as! Int) / 1000.0)
            case "pts":
                let expected = readInt(action[1])
                var current: Int32 = 0
                try wait(3, until: {
                    current = try transaction { ($0.getState() as! AuthorizedAccountState).state!.pts }
                    return current == expected
                })
                trace.append(current)
            case "draft":
                let id = readPeer(action[1])
                trace.append(try transaction { transaction -> Any in
                    guard let data = transaction.getPeerChatInterfaceState(id)?.data, let state = try? AdaptedPostboxDecoder().decode(InternalChatInterfaceState.self, from: data), let draft = state.synchronizeableInputState else {
                        return NSNull()
                    }
                    return [draft.text, draft.timestamp] as [Any]
                })
            case "covers":
                trace.append(pushedReadStateCoversLocalMark(local: readState(action[1] as! [Any]).1, pushed: readState(action[2] as! [Any]).1))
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

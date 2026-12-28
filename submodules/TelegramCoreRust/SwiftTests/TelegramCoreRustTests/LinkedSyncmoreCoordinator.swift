#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func syncmoreCoordinatorData(_ value: Any) -> Data {
    let hex = Array(value as! String)
    var data = Data()
    for index in stride(from: 0, to: hex.count, by: 2) {
        data.append(UInt8(String(hex[index ... index + 1]), radix: 16)!)
    }
    return data
}

private func syncmoreCoordinatorField(_ value: Any, _ name: String) -> Any? {
    Mirror(reflecting: value).children.first(where: { $0.label == name })?.value
}

private func syncmoreCoordinatorAnswered(_ coordinator: ChannelResetCoordinator) -> Bool {
    guard let optional = syncmoreCoordinatorField(coordinator, "currentChannelOperationsContext"),
        let context = Mirror(reflecting: optional).children.first?.value,
        let pending = syncmoreCoordinatorField(context, "pendingChannels") as? [PeerId: AnyObject] else {
        return false
    }
    return !pending.isEmpty && pending.values.allSatisfy { syncmoreCoordinatorField($0, "isCompleted") as? Bool == true }
}

private func syncmoreCoordinatorPeerId(_ value: Any) -> PeerId {
    let parts = (value as! String).split(separator: ":")
    let namespaces = ["u": Namespaces.Peer.CloudUser, "g": Namespaces.Peer.CloudGroup, "c": Namespaces.Peer.CloudChannel]
    return PeerId(namespace: namespaces[String(parts[0])]!, id: PeerId.Id._internalFromInt64Value(Int64(parts[1])!))
}

private func syncmoreCoordinatorHex(_ data: Data) -> String {
    data.map { String(format: "%02x", $0) }.joined()
}

private func syncmoreCoordinatorSteps(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var results: [Any] = []
    try host.withAccount { account, engine in
        let tempBase = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempBase.appendingPathComponent("syncmore-steps-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("accounts").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        for (method, replies) in input["replies"] as? [String: [Any]] ?? [:] {
            engine.enqueue(method, replies.map { value in
                if let text = value as? String, text.first?.isUppercase == true {
                    return .error(text)
                }
                return .value(syncmoreCoordinatorData(value))
            })
        }
        let accountPeerId = account.peerId
        for step in input["steps"] as! [[String: Any]] {
            switch step["op"] as! String {
            case "state":
                let numbers = (step["value"] as! [NSNumber]).map { Int32($0.intValue) }
                let value = AuthorizedAccountState.State(pts: numbers[0], qts: numbers[1], date: numbers[2], seq: numbers[3])
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: value, invalidatedChannels: []))
                })
                results.append(NSNull())
            case "peers":
                let chats: [Api.Chat] = try (step["chats"] as? [String] ?? []).map { try Api.parse(Buffer(data: syncmoreCoordinatorData($0))) as! Api.Chat }
                let users: [Api.User] = try (step["users"] as? [String] ?? []).map { try Api.parse(Buffer(data: syncmoreCoordinatorData($0))) as! Api.User }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: chats, users: users))
                })
                results.append(NSNull())
            case "exclude":
                let peerIds = (step["peers"] as! [String]).map(syncmoreCoordinatorPeerId)
                _ = try host.first(account.postbox.transaction { transaction in
                    for peerId in peerIds {
                        transaction.updatePeerChatListInclusion(peerId, inclusion: .notIncluded)
                    }
                })
                results.append(NSNull())
            case "notifySettings":
                let peerIds = (step["peers"] as! [String]).map(syncmoreCoordinatorPeerId)
                _ = try host.first(account.postbox.transaction { transaction in
                    for peerId in peerIds {
                        transaction.updateCurrentPeerNotificationSettings([peerId: TelegramPeerNotificationSettings.defaultSettings])
                    }
                })
                results.append(NSNull())
            case "push":
                var groups: [UpdateGroup] = []
                let service = UpdateMessageService(peerId: accountPeerId, ignoresShortSentMessages: false)
                let disposable = service.pipe.signal().start(next: { groups.append(contentsOf: $0) })
                defer { disposable.dispose() }
                for wire in step["wire"] as? [String] ?? [] {
                    service.addUpdates(try Api.parse(Buffer(data: syncmoreCoordinatorData(wire))) as! Api.Updates)
                }
                guard let state = try host.first(initialStateWithUpdateGroups(postbox: account.postbox, groups: groups)) else {
                    results.append(["noState": true])
                    continue
                }
                let finalState = try host.first(finalStateWithUpdateGroups(accountPeerId: accountPeerId, postbox: account.postbox, network: account.network, state: state, groups: groups, asyncResetChannels: nil))
                if !finalState.discard {
                    _ = try host.first(account.postbox.transaction { transaction in
                        _ = replayFinalState(accountManager: manager, postbox: account.postbox, accountPeerId: accountPeerId, mediaBox: account.postbox.mediaBox, encryptionProvider: account.network.encryptionProvider, transaction: transaction, auxiliaryMethods: account.auxiliaryMethods, finalState: finalState, removePossiblyDeliveredMessagesUniqueIds: [:], policy: .verified)
                    })
                }
                results.append([:])
            case "observe":
                var values: [Any] = []
                for query in step["queries"] as! [[String: Any]] {
                    if (query["kind"] as! String) == "payloads" {
                        values.append(engine.payloads(query["method"] as! String).map(syncmoreCoordinatorHex))
                    } else {
                        throw CocoaError(.featureUnsupported)
                    }
                }
                results.append(values)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return results
}

func observeLinkedSyncmoreCoordinator(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    if input["steps"] != nil {
        return try syncmoreCoordinatorSteps(input, host: host)
    }
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        engine.enqueue("messages.getPeerDialogs", [.value(syncmoreCoordinatorData(input["dialogs"]!))])
        let channelId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(400))
        let chat = try Api.parse(Buffer(data: syncmoreCoordinatorData(input["chat"]!))) as! Api.Chat
        let accountPeerId = account.peerId
        let peer = try host.first(account.postbox.transaction { transaction -> Peer in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId, state: AuthorizedAccountState.State(pts: 1, qts: 2, date: 3, seq: 4), invalidatedChannels: []))
            updatePeers(transaction: transaction, accountPeerId: accountPeerId, peers: AccumulatedPeers(transaction: transaction, chats: [chat], users: []))
            transaction.setPeerChatState(channelId, state: ChannelState(pts: 100, invalidatedPts: nil, synchronizedUntilMessageId: nil))
            return transaction.getPeer(channelId)!
        })
        let tempBase = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory
        let directory = tempBase.appendingPathComponent("syncmore-reset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        defer { host.drainManager(manager) }
        let queue = Queue(name: "linked-syncmore-reset")
        let calls = Atomic<Int>(value: 0)
        let replayer = FinalStateReplayer(accountManager: manager, postbox: account.postbox, accountPeerId: account.peerId, encryptionProvider: account.network.encryptionProvider, auxiliaryMethods: account.auxiliaryMethods, messagesRemovedContext: MessagesRemovedContext())
        var coordinator: ChannelResetCoordinator?
        weak var weakCoordinator: ChannelResetCoordinator?
        queue.sync {
            coordinator = ChannelResetCoordinator(queue: queue, accountPeerId: account.peerId, postbox: account.postbox, network: account.network, currentValidityMarker: 7, replayer: replayer, cycleEnded: { _, _ in
                _ = calls.modify { $0 + 1 }
            })
            weakCoordinator = coordinator
            coordinator!.addAsyncResetChannels(peers: [(peer: peer, pts: nil)])
        }
        let deadline = Date().addingTimeInterval(25.0)
        var answered = false
        while !answered && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.002))
            queue.sync {
                answered = syncmoreCoordinatorAnswered(coordinator!)
            }
        }
        result["answered"] = answered
        let gate = DispatchSemaphore(value: 0)
        Postbox.sharedQueue.async {
            gate.wait()
        }
        let release = input["release"] as! Bool
        queue.sync {
            result["ended"] = coordinator!.endDifferenceChain(events: AccountFinalStateEvents())
            if release {
                coordinator = nil
            }
        }
        result["released"] = weakCoordinator == nil
        gate.signal()
        let stored = try host.first(account.postbox.transaction { transaction -> [Any] in
            let records = (transaction.getState() as? AuthorizedAccountState)?.invalidatedChannels ?? []
            let state = transaction.getPeerChatState(channelId) as? ChannelState
            return [records.count, state?.pts ?? 0]
        })
        queue.sync {}
        result["stored"] = stored
        result["cycleEnded"] = calls.with { $0 }
        queue.sync {
            coordinator = nil
        }
    }
    return result
}
#endif

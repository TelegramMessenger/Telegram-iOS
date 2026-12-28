#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func resetChannelId(_ value: Any) -> PeerId {
    return PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func resetWait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(30.0)
    while !condition() && Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.002))
    }
}

private func resetField(_ value: Any, _ name: String) -> Any? {
    return Mirror(reflecting: value).children.first(where: { $0.label == name })?.value
}

private func resetAnswered(_ coordinator: ChannelResetCoordinator, _ count: Int) -> Bool {
    guard let optional = resetField(coordinator, "currentChannelOperationsContext"),
        let context = Mirror(reflecting: optional).children.first?.value,
        let pending = resetField(context, "pendingChannels") as? [PeerId: AnyObject] else {
        return false
    }
    return pending.count == count && pending.values.allSatisfy { resetField($0, "isCompleted") as? Bool == true }
}

private func resetOptional(_ value: Int32?) -> Any {
    if let value = value {
        return value
    }
    return NSNull()
}

func observeLinkedStateChannelReset(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        let routes = (input["routes"] as! [[Any]]).map { route -> (Data, Any) in
            return (Data((route[0] as! [NSNumber]).map { $0.uint8Value }), route[1])
        }
        engine.route("messages.getPeerDialogs") { payload in
            for (needle, reply) in routes where payload.range(of: needle) != nil {
                if let error = reply as? String {
                    return .error(error)
                }
                return .value(Data((reply as! [NSNumber]).map { $0.uint8Value }))
            }
            return .error("UNROUTED")
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("channel-reset-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let queue = Queue(name: "linked-state-channel-reset")
        let calls = Atomic<[Any]>(value: [])
        var coordinator: ChannelResetCoordinator?
        let replayer = FinalStateReplayer(accountManager: manager, postbox: account.postbox, accountPeerId: account.peerId, encryptionProvider: account.network.encryptionProvider, auxiliaryMethods: account.auxiliaryMethods, messagesRemovedContext: MessagesRemovedContext())
        queue.sync {
            coordinator = ChannelResetCoordinator(queue: queue, accountPeerId: account.peerId, postbox: account.postbox, network: account.network, currentValidityMarker: (input["marker"] as! NSNumber).int64Value, replayer: replayer, cycleEnded: { events, startQueue in
                let row: Any
                if let events = events {
                    row = events.addedIncomingMessageIds.map { $0.id }
                } else {
                    row = NSNull()
                }
                _ = calls.modify { $0 + [[row, startQueue] as [Any]] }
            })
        }
        defer {
            queue.sync {
                coordinator = nil
            }
            host.drainManager(manager)
        }
        var trace: [Any] = []
        var peers: [PeerId: Peer] = [:]
        for step in input["steps"] as! [[Any]] {
            switch step[0] as! String {
            case "state":
                let peerId = account.peerId
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 2, date: 3, seq: 4), invalidatedChannels: []))
                })
            case "channel":
                let id = resetChannelId(step[1])
                let channel = TelegramChannel(id: id, accessHash: .personal((step[2] as! NSNumber).int64Value), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                peers[id] = channel
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: [channel], update: { _, updated in updated })
                    if let pts = step[3] as? NSNumber {
                        transaction.setPeerChatState(id, state: ChannelState(pts: pts.int32Value, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    }
                })
            case "queue":
                let held = (step[1] as! NSNumber).boolValue
                let gate = DispatchSemaphore(value: 0)
                if held {
                    Postbox.sharedQueue.async {
                        gate.wait()
                    }
                }
                var returns: [Any] = []
                queue.sync {
                    for operation in step[2] as! [[Any]] {
                        switch operation[0] as! String {
                        case "add":
                            let list = (operation[1] as! [[Any]]).map { item -> (peer: Peer, pts: Int32?) in
                                return (peer: peers[resetChannelId(item[0])]!, pts: (item[1] as? NSNumber)?.int32Value)
                            }
                            coordinator!.addAsyncResetChannels(peers: list)
                        case "end":
                            let ids = (operation[1] as! [NSNumber]).map { MessageId(peerId: account.peerId, namespace: Namespaces.Message.Cloud, id: $0.int32Value) }
                            returns.append(coordinator!.endDifferenceChain(events: AccountFinalStateEvents(addedIncomingMessageIds: ids)))
                        default:
                            preconditionFailure()
                        }
                    }
                }
                if held {
                    gate.signal()
                }
                trace.append(["returns", returns])
            case "answered":
                let count = (step[1] as! NSNumber).intValue
                resetWait {
                    var answered = false
                    queue.sync {
                        answered = resetAnswered(coordinator!, count)
                    }
                    return answered
                }
            case "calls":
                let count = (step[1] as! NSNumber).intValue
                resetWait { calls.with { $0.count } >= count }
                if count == 0 {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.3))
                }
                queue.sync {}
                trace.append(["calls", calls.swap([])])
            case "snapshot":
                let ids = (step[1] as! [Any]).map(resetChannelId)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let records = (transaction.getState() as? AuthorizedAccountState)?.invalidatedChannels ?? []
                    let channels = ids.map { id -> Any in
                        guard let state = transaction.getPeerChatState(id) as? ChannelState else {
                            return NSNull()
                        }
                        return [state.pts, resetOptional(state.invalidatedPts)]
                    }
                    return ["snapshot", records.map { [$0.peerId.id._internalGetInt64Value(), resetOptional($0.pts), $0.validityMarker] as [Any] }, channels]
                }))
            default:
                preconditionFailure()
            }
        }
        result["trace"] = trace
        result["requests"] = engine.payloads("messages.getPeerDialogs").map { [UInt8]($0).map(Int.init) }
    }
    return result
}
#endif

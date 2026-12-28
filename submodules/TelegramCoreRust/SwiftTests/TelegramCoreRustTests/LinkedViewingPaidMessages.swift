#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias PaidFields = [String: Any]

private func paidRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func paidField<T>(_ input: PaidFields, _ key: String) throws -> T {
    try paidRequire(input[key] as? T)
}

private func paidNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func paidPeerId(_ input: PaidFields, _ key: String = "peer") throws -> PeerId {
    PeerId(try paidField(input, key) as Int64)
}

private func paidChannel(_ input: PaidFields) throws -> TelegramChannel {
    let broadcast: Bool = try paidField(input, "broadcast")
    let flags: Int32 = input["infoFlags"] as? Int32 ?? 0
    return TelegramChannel(id: try paidPeerId(input, "id"), accessHash: .personal(try paidField(input, "hash")), title: "Channel",
        username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member,
        info: broadcast ? .broadcast(.init(flags: .init(rawValue: flags))) : .group(.init(flags: [])),
        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
        storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
        sendPaidMessageStars: (input["stars"] as? Int64).map { StarsAmount(value: $0, nanos: 0) },
        linkedMonoforumId: (input["linked"] as? Int64).map { PeerId($0) })
}

private func paidPeer(_ input: PaidFields, host: OfflineAccountCase) throws -> Peer {
    let kind: String = try paidField(input, "kind")
    switch kind {
    case "user": return host.fixtureUser(try paidField(input, "id"))
    case "group":
        return TelegramGroup(id: try paidPeerId(input, "id"), title: "Group", photo: [], participantCount: 2, role: .member,
            membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    case "channel": return try paidChannel(input)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func paidActionId(_ input: PaidFields) throws -> MessageId {
    MessageId(peerId: try paidPeerId(input), namespace: Namespaces.Message.Local, id: try paidField(input, "id"))
}

private func paidMessage(_ id: MessageId, threadId: Int64?) -> StoreMessage {
    StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: threadId, timestamp: 100,
        flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "Paid", attributes: [], media: [])
}

private func paidActionValue(_ entry: PendingMessageActionsEntry) -> [Any] {
    [entry.id.peerId.toInt64(), entry.id.id, paidNull((entry.action as? PostponeSendPaidMessageAction)?.randomId)]
}

private func paidOutcome(_ signal: Signal<Never, NoError>, silent: Bool, host: OfflineAccountCase) throws -> String {
    if !silent {
        return try host.terminal(signal) ? "done" : "error"
    }
    let ended = Atomic<Bool>(value: false)
    let subscription = signal.start(completed: { _ = ended.swap(true) })
    defer { subscription.dispose() }
    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
    return ended.with { $0 } ? "done" : "silent"
}

private func paidWait<T>(_ read: () throws -> T, until ready: (T) -> Bool) throws -> T {
    let deadline = Date().addingTimeInterval(25)
    var value = try read()
    while !ready(value), Date() < deadline {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
        value = try read()
    }
    return value
}

func observeLinkedViewingPaidMessages(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [PaidFields] = try paidField(input, "steps")
    let replies: [String: [Any]] = try paidField(input, "replies")
    let methods: [String] = try paidField(input, "methods")
    var result: PaidFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try paidRequire(value as? [UInt8])))
            })
        }
        let commits = Atomic<[[Any]]>(value: [])
        let commitsSubscription = account.stateManager.commitSendPendingPaidMessage.start(next: { id in
            _ = commits.modify { $0 + [[id.peerId.toInt64(), id.id]] }
        })
        defer { commitsSubscription.dispose() }
        var worker: Disposable?
        defer { worker?.dispose() }
        let transaction: (@escaping (Transaction) -> Any) throws -> Any = { body in
            try host.first(account.postbox.transaction(body))
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try paidField(step, "op")
            switch operation {
            case "peers":
                let descriptions: [PaidFields] = try paidField(step, "peers")
                let peers = try descriptions.map { try paidPeer($0, host: host) }
                return try transaction { updatePeersCustom(transaction: $0, peers: peers, update: { _, updated in updated }); return NSNull() }
            case "revenue":
                let signal = _internal_getPaidMessagesRevenue(account: account, scopePeerId: try paidPeerId(step, "scope"), peerId: try paidPeerId(step))
                if try paidField(step, "silent") {
                    let seen = Atomic<Int>(value: 0)
                    let subscription = signal.start(next: { _ in _ = seen.modify { $0 + 1 } }, completed: { _ = seen.modify { $0 + 100 } })
                    defer { subscription.dispose() }
                    RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                    return seen.with { $0 }
                }
                let amount = try host.first(signal)
                return paidNull(amount.map { [$0.value, $0.nanos] as [Any] })
            case "add":
                return try paidOutcome(_internal_addNoPaidMessagesException(account: account, scopePeerId: paidPeerId(step, "scope"), peerId: paidPeerId(step), refundCharged: paidField(step, "refund")), silent: paidField(step, "silent"), host: host)
            case "reinstate":
                return try paidOutcome(_internal_reinstateNoPaidMessagesException(account: account, scopePeerId: paidPeerId(step, "scope"), peerId: paidPeerId(step)), silent: paidField(step, "silent"), host: host)
            case "price":
                let stars = (step["stars"] as? Int64).map { StarsAmount(value: $0, nanos: 0) }
                return try paidOutcome(_internal_updateChannelPaidMessagesStars(account: account, peerId: paidPeerId(step), stars: stars, broadcastMessagesAllowed: paidField(step, "allowed")), silent: false, host: host)
            case "channel":
                let peer = try paidPeerId(step)
                return try transaction { transaction in
                    guard let channel = transaction.getPeer(peer) as? TelegramChannel else { return NSNull() }
                    var flags: Any = NSNull()
                    if case let .broadcast(info) = channel.info {
                        flags = info.flags.rawValue
                    }
                    return ["flags": flags, "stars": paidNull(channel.sendPaidMessageStars?.value)] as PaidFields
                }
            case "seedThread":
                let scope = try paidPeerId(step, "scope")
                let peer = try paidPeerId(step)
                let removed: Bool = try paidField(step, "removed")
                let data = MessageHistoryThreadData(creationDate: 1, isOwnedByMe: false, author: peer, info: .init(title: "Thread", icon: nil, iconColor: 0),
                    incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false,
                    notificationSettings: TelegramPeerNotificationSettings.defaultSettings, isMessageFeeRemoved: removed)
                let entry = try paidRequire(StoredMessageHistoryThreadInfo(data))
                let message = paidMessage(MessageId(peerId: scope, namespace: Namespaces.Message.Cloud, id: Int32(truncatingIfNeeded: peer.toInt64())), threadId: peer.toInt64())
                return try transaction { transaction in
                    _ = transaction.addMessages([message], location: .UpperHistoryBlock)
                    transaction.setMessageHistoryThreadInfo(peerId: scope, threadId: peer.toInt64(), info: entry)
                    return NSNull()
                }
            case "thread":
                let scope = try paidPeerId(step, "scope")
                let peer = try paidPeerId(step)
                return try transaction { transaction in
                    paidNull(transaction.getMessageHistoryThreadInfo(peerId: scope, threadId: peer.toInt64())?.data.get(MessageHistoryThreadData.self)?.isMessageFeeRemoved)
                }
            case "seedCached":
                let peer = try paidPeerId(step)
                let stars = (step["stars"] as? Int64).map { StarsAmount(value: $0, nanos: 0) }
                let hasSettings: Bool = try paidField(step, "settings")
                return try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peer]) { _, _ in
                        var data = CachedUserData()
                        if hasSettings {
                            var settings = PeerStatusSettings()
                            settings.paidMessageStars = stars
                            data = data.withUpdatedPeerStatusSettings(settings)
                        }
                        return data
                    }
                    return NSNull()
                }
            case "cached":
                let peer = try paidPeerId(step)
                return try transaction { transaction in
                    guard let data = transaction.getPeerCachedData(peerId: peer) as? CachedUserData else { return NSNull() }
                    return ["settings": data.peerStatusSettings != nil, "stars": paidNull(data.peerStatusSettings?.paidMessageStars?.value)] as PaidFields
                }
            case "awaitRequest":
                let method: String = try paidField(step, "method")
                return try paidWait({ engine.payloads(method).count }, until: { $0 > 0 }) > 0
            case "pend":
                let id = try paidActionId(step)
                let random = step["random"] as? Int64
                return try transaction { transaction in
                    if transaction.getMessage(id) == nil {
                        _ = transaction.addMessages([paidMessage(id, threadId: nil)], location: .UpperHistoryBlock)
                    }
                    let action: PendingMessageActionData = random.map { PostponeSendPaidMessageAction(randomId: $0) } ?? ConsumePersonalMessageAction()
                    transaction.setPendingMessageAction(type: .sendPostponedPaidMessage, id: id, action: action)
                    return NSNull()
                }
            case "startWorker":
                worker = managedApplyPendingPaidMessageActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start()
                return try transaction { _ in NSNull() }
            case "stopWorker":
                worker?.dispose()
                worker = nil
                return try transaction { _ in NSNull() }
            case "actions":
                let key = PostboxViewKey.pendingMessageActions(type: .sendPostponedPaidMessage)
                let count: Int = try paidField(step, "count")
                let entries: [PendingMessageActionsEntry] = try paidWait({
                    let view = try host.first(account.postbox.combinedView(keys: [key]))
                    return (view.views[key] as? PendingMessageActionsView)?.entries ?? []
                }, until: { $0.count == count })
                return entries.sorted { ($0.id.peerId.toInt64(), $0.id.id) < ($1.id.peerId.toInt64(), $1.id.id) }.map(paidActionValue)
            case "force":
                return try paidOutcome(_internal_forceSendPostponedPaidMessage(account: account, peerId: paidPeerId(step)), silent: false, host: host)
            case "commits":
                let count: Int = try paidField(step, "count")
                _ = try paidWait({ commits.with { $0.count } }, until: { $0 >= count })
                RunLoop.current.run(until: Date().addingTimeInterval(0.4))
                return commits.swap([]).sorted { (($0[0] as! Int64), ($0[1] as! Int32)) < (($1[0] as! Int64), ($1[1] as! Int32)) }
            case "compare":
                let first: Int64 = try paidField(step, "first")
                let action = PostponeSendPaidMessageAction(randomId: first)
                let other: PendingMessageActionData = (step["second"] as? Int64).map { PostponeSendPaidMessageAction(randomId: $0) } ?? ConsumePersonalMessageAction()
                return action.isEqual(to: other)
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in (method, engine.payloads(method).map { Array($0) }) })
    }
    return result
}
#endif

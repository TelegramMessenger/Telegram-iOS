#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func hubUser(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
}

private func hubIds(_ value: Any?) -> [Int32] {
    (value as? [NSNumber] ?? []).map(\.int32Value)
}

private func hubMessageId(_ id: Int32) -> MessageId {
    MessageId(peerId: hubUser(7), namespace: Namespaces.Message.Cloud, id: id)
}

private func hubPage(_ id: Int64, _ url: String) -> TelegramMediaWebpage {
    TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: id), content: .Pending(9, url))
}

private func hubStore(_ spec: [String: Any], transaction: Transaction) {
    let id = (spec["id"] as! NSNumber).int32Value
    var attributes: [MessageAttribute] = []
    if let reply = (spec["replyThread"] as? NSNumber)?.int32Value {
        attributes.append(ReplyMessageAttribute(messageId: hubMessageId(reply), threadMessageId: hubMessageId(reply), quote: nil, isQuote: false, innerSubject: nil))
    }
    let _ = transaction.addMessages([StoreMessage(id: hubMessageId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: (spec["replyThread"] as? NSNumber)?.int64Value, timestamp: 100 + id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: hubUser(7),
        text: "m\(id)", attributes: attributes, media: [])], location: .Random)
}

private func hubEvents(_ spec: [String: Any], reactions: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)]) -> AccountFinalStateEvents {
    var webpages: [MediaId: TelegramMediaWebpage?] = [:]
    for pair in spec["webpages"] as? [[Any]] ?? [] {
        let id = (pair[0] as! NSNumber).int64Value
        let page: TelegramMediaWebpage? = (pair[1] as? String).map { hubPage(id, $0) }
        webpages.updateValue(page, forKey: MediaId(namespace: Namespaces.Media.CloudWebpage, id: id))
    }
    var deleted: [DeletedMessageId] = []
    for value in hubIds(spec["deletedGlobal"]) {
        deleted.append(.global(value))
    }
    for value in hubIds(spec["deleted"]) {
        deleted.append(.messageId(hubMessageId(value)))
    }
    return AccountFinalStateEvents(addedIncomingMessageIds: [], addedReactionEvents: reactions,
        wasScheduledMessageIds: hubIds(spec["wasScheduled"]).map(hubMessageId), deletedMessageIds: deleted,
        updatedTypingActivities: [:], updatedWebpages: webpages, updatedCalls: [], addedCallSignalingData: [],
        updatedGroupCallParticipants: [], groupCallMessageUpdates: [], storyUpdates: [],
        displayAlerts: (spec["alerts"] as? [String] ?? []).map { (text: $0, isDropAuth: $0.hasPrefix("!")) },
        dismissBotWebViews: (spec["dismiss"] as? [NSNumber] ?? []).map(\.int64Value),
        joinChatWebViewDecisions: (spec["decisions"] as? [NSNumber] ?? []).map { JoinChatWebViewDecision(peerId: hubUser(7), queryId: $0.int64Value, result: .declined) },
        delayNotificatonsUntil: nil, updatedMaxMessageId: nil, updatedQts: nil,
        externallyUpdatedPeerId: Set((spec["external"] as? [NSNumber] ?? []).map { hubUser($0.int64Value) }),
        authorizationListUpdated: spec["authList"] as? Bool ?? false, updatedIncomingThreadReadStates: [:],
        updatedOutgoingThreadReadStates: [:], updateConfig: spec["config"] as? Bool ?? false,
        isPremiumUpdated: spec["premium"] as? Bool ?? false, updatedStarsBalance: [:], updatedTonBalance: [:],
        walletTransferUpdates: [], walletTonConnectEvents: [], updatedWalletState: nil, updatedAgentSettings: nil,
        updatedStarsRevenueStatus: [:], sentScheduledMessageIds: [], reportMessageDelivery: Set(hubIds(spec["report"]).map(hubMessageId)),
        addedConferenceInvitationMessagesIds: [], updatedStarGiftAuctionState: [:], updatedStarGiftAuctionMyState: [:],
        updatedEmojiGameInfo: nil)
}

func observeLinkedStatemoreHub(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: [String: Any] = [:]
    try host.withAccount { account, engine in
        for reply in input["replies"] as? [[Any]] ?? [] {
            engine.enqueue(reply[0] as! String, [.value(Data((reply[1] as! [NSNumber]).map(\.uint8Value)))])
        }
        try host.first(account.postbox.transaction { transaction -> Void in
            updatePeersCustom(transaction: transaction, peers: [TelegramUser(id: hubUser(7), accessHash: .personal(77), firstName: "Ann",
                lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)], update: { _, updated in updated })
            for spec in input["messages"] as? [[String: Any]] ?? [] {
                hubStore(spec, transaction: transaction)
            }
            if let thread = (input["threadInfo"] as? NSNumber)?.int64Value {
                let data = MessageHistoryThreadData(creationDate: 5, isOwnedByMe: false, author: hubUser(7),
                    info: EngineMessageHistoryThread.Info(title: "topic \(thread)", icon: nil, iconColor: 3), incomingUnreadCount: 0, isMarkedUnread: false,
                    maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false,
                    notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                if let entry = StoredMessageHistoryThreadInfo(data) {
                    transaction.setMessageHistoryThreadInfo(peerId: hubUser(7), threadId: thread, info: entry)
                }
            }
        })
        let stored: (Peer, Message)? = try host.first(account.postbox.transaction { transaction -> (Peer, Message)? in
            guard let peer = transaction.getPeer(hubUser(7)), let message = transaction.getMessage(hubMessageId(1)) else {
                return nil
            }
            return (peer, message)
        })
        let queue = Queue()
        let log = Atomic<[Any]>(value: [])
        func note(_ entry: Any) {
            let _ = log.modify { $0 + [entry] }
        }
        var subscriptions: [String: Disposable] = [:]
        var callbacks: [String] = []
        let hub = AccountStateEventHub(queue: queue, postbox: account.postbox, network: account.network, callSessionManager: nil,
            peerInputActivityManager: nil, updateConfigRequested: { note(["configRequested"]) }, isPremiumUpdated: { note(["premiumUpdated"]) })
        queue.sync {
            let _ = hub.notificationMessages.start(next: { list in
                note(["notifications", list.map { entry in
                    [entry.0.map(\.id.id), entry.2, entry.3?.info.title as Any? ?? NSNull()] as [Any]
                }] as [Any])
            })
            let _ = hub.reactionNotifications.start(next: { list in
                note(["reactions", list.map { [$0.message.id.id, $0.reaction == .builtin("a")] as [Any] }] as [Any])
            })
            let _ = hub.displayAlerts.start(next: { note(["alerts", $0.map { [$0.text, $0.isDropAuth] as [Any] }] as [Any]) })
            let _ = hub.dismissBotWebViews.start(next: { note(["dismiss", $0] as [Any]) })
            let _ = hub.joinChatWebViewDecisions.start(next: { note(["decisions", $0.map(\.queryId)] as [Any]) })
            let _ = hub.externallyUpdatedPeerIds.start(next: { note(["external", $0.map { $0.id._internalGetInt64Value() }.sorted()] as [Any]) })
            let _ = hub.authorizationListUpdates.start(next: { note(["authList"]) })
            let _ = hub.deletedMessages.start(next: { list in
                note(["deleted", list.map { id -> [Any] in
                    switch id {
                    case let .global(value): return ["global", value]
                    case let .messageId(value): return ["message", value.id]
                    }
                }] as [Any])
            })
            let _ = hub.starRefBotConnectionEvents.start(next: { event in
                if case let .remove(peerId, url) = event {
                    note(["starRef", peerId.id._internalGetInt64Value(), url] as [Any])
                }
            })
        }
        func drain() {
            queue.sync {}
        }
        for step in input["steps"] as? [[Any]] ?? [] {
            let name = step[0] as! String
            switch name {
            case "dispatch":
                var spec = step[1] as! [String: Any]
                let now = Int32(Date().timeIntervalSince1970)
                var reactions: [(reactionAuthor: Peer, reaction: MessageReaction.Reaction, message: Message, timestamp: Int32)] = []
                for age in hubIds(spec["reactionAges"]) {
                    if let stored {
                        reactions.append((stored.0, .builtin("a"), stored.1, now - age))
                    }
                }
                spec["reactionAges"] = nil
                let events = hubEvents(spec, reactions: reactions)
                let done = DispatchSemaphore(value: 0)
                queue.sync {
                    hub.dispatch(events, completed: {
                        note(["completed"])
                        done.signal()
                    })
                    note(["returned"])
                }
                guard done.wait(timeout: .now() + 20) == .success else {
                    throw CocoaError(.fileReadUnknown)
                }
            case "after":
                let events = hubEvents(step[1] as! [String: Any], reactions: [])
                queue.sync { hub.dispatchAfterNotificationMessages(events) }
            case "subscribe":
                let key = step[1] as! String
                let id = (step[2] as! NSNumber).int64Value
                queue.sync {
                    subscriptions[key] = hub.updatedWebpage(MediaId(namespace: Namespaces.Media.CloudWebpage, id: id)).start(next: { page in
                        var url: Any = NSNull()
                        if case let .Pending(_, value) = page?.content {
                            url = value ?? ""
                        }
                        callbacks.append(key)
                        note(["webpage", key, url] as [Any])
                    })
                }
            case "unsubscribe":
                subscriptions[step[1] as! String]?.dispose()
                drain()
            case "starRef":
                queue.sync { hub.addStarRefBotConnectionEvent(event: .remove(peerId: hubUser(7), url: step[1] as! String)) }
            case "confirmed":
                queue.sync { hub.notifyConfirmedDeletions(hubIds(step[1]).map { .global($0) }) }
            case "deletedNow":
                queue.sync { hub.notifyDeletedMessages(messageIds: hubIds(step[1]).map(hubMessageId)) }
            case "request":
                let method = step[1] as! String
                let deadline = Date().addingTimeInterval(20)
                while engine.payloads(method).isEmpty && Date() < deadline {
                    RunLoop.current.run(until: Date().addingTimeInterval(0.02))
                }
                note(["request", engine.payloads(method).map { [UInt8]($0) }] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        drain()
        result["log"] = log.with { $0 }
        for subscription in subscriptions.values {
            subscription.dispose()
        }
        drain()
        withExtendedLifetime(hub) {}
    }
    return result
}
#endif

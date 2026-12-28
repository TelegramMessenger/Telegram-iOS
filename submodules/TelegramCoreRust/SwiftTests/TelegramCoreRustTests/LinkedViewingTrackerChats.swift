#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias DeskFields = [String: Any]

private func deskRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func deskField<T>(_ input: DeskFields, _ key: String) throws -> T {
    try deskRequire(input[key] as? T)
}

private func deskNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func deskPeer(_ input: DeskFields) throws -> PeerId {
    PeerId(try deskField(input, "peer") as Int64)
}

private func deskId(_ input: DeskFields) throws -> MessageId {
    MessageId(peerId: try deskPeer(input), namespace: Namespaces.Message.Cloud, id: try deskField(input, "id"))
}

private func deskWait(_ seconds: Double, _ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func deskChannel(_ input: DeskFields) throws -> TelegramChannel {
    let member: Bool = try deskField(input, "member")
    return TelegramChannel(id: try deskPeer(input), accessHash: .personal(77), title: "C", username: nil, photo: [], creationDate: 1,
        version: 1, participationStatus: member ? .member : .left, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil,
        subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
}

private func deskMessage(_ input: DeskFields) throws -> StoreMessage {
    let id = try deskId(input)
    var attributes: [MessageAttribute] = []
    let tags = MessageTags()
    if input["mention"] as? Bool == true {
        attributes.append(ConsumablePersonalMentionMessageAttribute(consumed: false, pending: false))
    }
    if input["reaction"] as? Bool == true {
        attributes.append(ReactionsMessageAttribute(canViewList: true, isTags: false,
            reactions: [MessageReaction(value: .builtin("👍"), count: 1, chosenOrder: nil)],
            recentPeers: [.init(value: .builtin("👍"), isLarge: false, isUnseen: true, isMy: false, peerId: id.peerId, timestamp: 1)],
            topPeers: []))
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100 + id.id,
        flags: [.Incoming], tags: tags, globalTags: [], localTags: [], forwardInfo: nil, authorId: id.peerId, text: "m",
        attributes: attributes, media: [])
}

private func deskEntries(_ view: ChatListView) -> [Any] {
    view.entries.compactMap { entry -> Any? in
        guard case let .MessageEntry(data) = entry else { return nil }
        let extracted = data.extractedCachedData?.base as? ExtractedChatListItemCachedData
        return [data.renderedPeer.peerId.toInt64(),
            deskNull(extracted.map { [$0.isPremiumRequiredToMessage, $0.isSpam] as [Any] })] as [Any]
    }
}

func observeLinkedViewingTrackerChats(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [DeskFields] = try deskField(input, "steps")
    let replies: [String: [Any]] = try deskField(input, "replies")
    let methods: [String] = try deskField(input, "methods")
    var result: DeskFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try deskRequire(value as? [UInt8])))
            })
        }
        let tracker = try deskRequire(account.viewTracker)
        var subscriptions: [String: Disposable] = [:]
        defer {
            for subscription in subscriptions.values {
                subscription.dispose()
            }
        }
        let forgotten = Atomic<[Int64]>(value: [])
        tracker.resetPeerHoleManagement = { peerId in
            _ = forgotten.modify { $0 + [peerId.toInt64()] }
        }
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let settle: () -> Void = {
            RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try deskField(step, "op")
            switch operation {
            case "peers":
                let users: [Int64] = try deskField(step, "users")
                let channels: [DeskFields] = step["channels"] as? [DeskFields] ?? []
                let peers = users.map { host.fixtureUser($0) as Peer } + (try channels.map { try deskChannel($0) as Peer })
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    if let groups = step["groups"] as? [Int64] {
                        let added = groups.map { id in
                            TelegramGroup(id: PeerId(id), title: "G", photo: [], participantCount: 2, role: .member, membership: .Member,
                                flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1) as Peer
                        }
                        updatePeersCustom(transaction: transaction, peers: added, update: { _, updated in updated })
                    }
                    return NSNull()
                }
            case "list":
                let peer = try deskPeer(step)
                return try transaction { transaction in
                    for hole in transaction.allChatListHoles(groupId: .root) {
                        transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
                    }
                    transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    return NSNull()
                }
            case "cachedGroup":
                let peer = try deskPeer(step)
                return try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peer]) { _, _ in
                        CachedGroupData().withUpdatedPeerStatusSettings(PeerStatusSettings())
                    }
                    return NSNull()
                }
            case "cachedUser":
                let peer = try deskPeer(step)
                let premium: Bool = try deskField(step, "premium")
                let spam: Bool = try deskField(step, "spam")
                return try transaction { transaction in
                    transaction.updatePeerCachedData(peerIds: [peer]) { _, _ in
                        var settings = PeerStatusSettings()
                        if spam {
                            settings.flags.insert(.spam)
                        }
                        var data = CachedUserData().withUpdatedPeerStatusSettings(settings)
                        if premium {
                            data = data.withUpdatedFlags([.premiumRequired])
                        }
                        return data
                    }
                    return NSNull()
                }
            case "counted":
                let peer = try deskPeer(step)
                return try transaction { transaction in
                    for kind in [MessageCounterKind.mention, .reaction] {
                        transaction.resetMessageCounter(MessageCounterKey(peerId: peer, threadId: nil, kind: kind), holeUpperBound: 0,
                            count: 0, confirmed: true, answerMessageIds: [])
                    }
                    return NSNull()
                }
            case "seed":
                let rows: [DeskFields] = try deskField(step, "messages")
                let messages = try rows.map(deskMessage)
                return try transaction { transaction in
                    _ = transaction.addMessages(messages, location: .InOrder)
                    for message in messages {
                        guard case let .Id(id) = message.id else { continue }
                        transaction.closeHistoryRange(peerId: id.peerId, threadId: nil, namespace: id.namespace, space: .everywhere,
                            range: 1 ... Int32.max - 1)
                    }
                    return NSNull()
                }
            case "seen":
                let id = try deskId(step)
                let expected: DeskFields = try deskField(step, "until")
                let read: () throws -> Any = {
                    try transaction { transaction in
                        guard let message = transaction.getMessage(id) else { return NSNull() }
                        let mention = message.attributes.compactMap { $0 as? ConsumablePersonalMentionMessageAttribute }.first
                        let reaction = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first
                        return ["mention": deskNull(mention.map { [$0.consumed, $0.pending] as [Any] }),
                            "unseen": deskNull(reaction?.hasUnseen),
                            "queued": transaction.getPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id) != nil] as DeskFields
                    }
                }
                var observed = try read()
                var failure: Error?
                _ = deskWait(25) {
                    if (observed as? DeskFields).map({ NSDictionary(dictionary: $0).isEqual(to: expected) }) ?? false { return true }
                    do { observed = try read() } catch { failure = error }
                    return failure != nil
                }
                if let failure { throw failure }
                return observed
            case "allMentions":
                tracker.updateMarkAllMentionsSeen(peerId: try deskPeer(step), threadId: nil)
                settle()
                return NSNull()
            case "mentions":
                let ids: [DeskFields] = try deskField(step, "ids")
                tracker.updateMarkMentionsSeenForMessageIds(messageIds: Set(try ids.map(deskId)))
                settle()
                return NSNull()
            case "allReactions":
                tracker.updateMarkAllReactionsAndPollVotesSeen(peerId: try deskPeer(step), threadId: nil)
                settle()
                return NSNull()
            case "peerView":
                let name: String = try deskField(step, "name")
                let loaded = Atomic<Bool>(value: false)
                let signal = tracker.peerView(try deskPeer(step), updateData: try deskField(step, "update"))
                subscriptions[name] = signal.start(next: { _ in _ = loaded.swap(true) })
                return deskWait(25) { loaded.with { $0 } }
            case "force":
                tracker.forceUpdateCachedPeerData(peerId: try deskPeer(step))
                return NSNull()
            case "reset":
                tracker.reset()
                return NSNull()
            case "dispose":
                subscriptions.removeValue(forKey: try deskField(step, "name"))?.dispose()
                settle()
                return NSNull()
            case "await":
                let method: String = try deskField(step, "method")
                let count: Int = try deskField(step, "count")
                return deskWait(25) { engine.payloads(method).count >= count }
            case "idle":
                let method: String = try deskField(step, "method")
                RunLoop.current.run(until: Date().addingTimeInterval(try deskField(step, "seconds")))
                return engine.payloads(method).count
            case "visible":
                let peers: [Int64] = try deskField(step, "peers")
                tracker.updateVisibleMessageCounters(context: try deskField(step, "context"), threads: peers.map { (PeerId($0), nil) })
                return NSNull()
            case "shown":
                tracker.updateMessageCounterContextShown(context: try deskField(step, "context"), isShown: try deskField(step, "shown"))
                return NSNull()
            case "end":
                tracker.endMessageCounterContext(context: try deskField(step, "context"))
                return NSNull()
            case "packs":
                let name: String = try deskField(step, "name")
                let emoji: Bool = try deskField(step, "emoji")
                let items = Atomic<Int?>(value: nil)
                let signal = emoji ? tracker.featuredEmojiPacks() : tracker.featuredStickerPacks()
                subscriptions[name] = signal.start(next: { packs in _ = items.swap(packs.count) })
                _ = deskWait(25) { items.with { $0 } != nil }
                return deskNull(items.with { $0 })
            case "chats":
                let name: String = try deskField(step, "name")
                let around: Bool = try deskField(step, "around")
                let premium: Bool = try deskField(step, "premium")
                let expected: [Any] = try deskField(step, "until")
                let entries = Atomic<[Any]?>(value: nil)
                let signal = around
                    ? tracker.aroundChatListView(groupId: .root, index: ChatListIndex.absoluteUpperBound, count: 20, shouldLoadCanMessagePeer: premium)
                    : tracker.tailChatListView(groupId: .root, count: 20, shouldLoadCanMessagePeer: premium)
                subscriptions[name] = signal.start(next: { view, _ in _ = entries.swap(deskEntries(view)) })
                _ = deskWait(25) { entries.with { $0.map { NSArray(array: $0).isEqual(to: expected) } ?? false } }
                return deskNull(entries.with { $0 })
            case "extracted":
                let values: [[Bool]] = try deskField(step, "values")
                let items = try values.map { pair -> ExtractedChatListItemCachedData in
                    ExtractedChatListItemCachedData(isPremiumRequiredToMessage: try deskRequire(pair.first), isSpam: try deskRequire(pair.last))
                }
                return items.map { item in [item == items[0], item.hashValue == items[0].hashValue] }
            case "quick":
                tracker.keepQuickRepliesApproximatelyUpdated()
                return NSNull()
            case "links":
                tracker.keepBusinessLinksApproximatelyUpdated()
                return NSNull()
            case "calls":
                let name: String = try deskField(step, "name")
                let loaded = Atomic<Bool>(value: false)
                let signal = tracker.callListView(type: .all, index: MessageIndex.absoluteUpperBound(), count: 20)
                subscriptions[name] = signal.start(next: { _ in _ = loaded.swap(true) })
                return deskWait(25) { loaded.with { $0 } }
            case "history":
                let name: String = try deskField(step, "name")
                let loaded = Atomic<Bool>(value: false)
                let location = ChatLocationInput.peer(peerId: try deskPeer(step), threadId: nil)
                let signal = tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound, count: 40,
                    trackHoles: false, fixedCombinedReadStates: nil)
                subscriptions[name] = signal.start(next: { _ in _ = loaded.swap(true) })
                return deskWait(25) { loaded.with { $0 } }
            case "forgotten":
                settle()
                return forgotten.with { $0 }
            case "readState":
                let peer = try deskPeer(step)
                return try transaction { transaction in
                    deskNull(transaction.getCombinedPeerReadState(peer).map { state -> Any in
                        [state.count, state.markedUnread] as [Any]
                    })
                }
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias FeedFields = [String: Any]

private func feedRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func feedField<T>(_ input: FeedFields, _ key: String) throws -> T {
    try feedRequire(input[key] as? T)
}

private func feedNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func feedId(_ input: FeedFields) throws -> MessageId {
    MessageId(peerId: PeerId(try feedField(input, "peer") as Int64),
        namespace: input["namespace"] as? Int32 ?? Namespaces.Message.Cloud, id: try feedField(input, "id"))
}

private func feedIds(_ step: FeedFields) throws -> Set<MessageId> {
    let rows: [FeedFields] = try feedField(step, "ids")
    return Set(try rows.map(feedId))
}

private func feedWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(25)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func feedUser(_ id: Int64, hidden: Bool, host: OfflineAccountCase) -> Peer {
    if !hidden {
        return host.fixtureUser(id)
    }
    return TelegramUser(id: PeerId(id), accessHash: nil, firstName: "H", lastName: nil, username: nil, phone: nil, photo: [],
        botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
}

private func feedChannel(_ id: Int64, locked: Bool) -> Peer {
    TelegramChannel(id: PeerId(id), accessHash: locked ? nil : .personal(77), title: "C", username: nil, photo: [], creationDate: 1,
        version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil,
        adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil,
        backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil,
        linkedMonoforumId: nil)
}

private func feedMedia(_ input: FeedFields) throws -> Media {
    let kind: String = try feedField(input, "kind")
    switch kind {
    case "pending":
        return TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: try feedField(input, "page")),
            content: .Pending(0, input["url"] as? String))
    case "poll":
        return TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: try feedField(input, "poll")),
            publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Q", textEntities: [], options: [], correctAnswers: nil,
            results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil,
                canViewStats: false),
            isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func feedStored(_ input: FeedFields) throws -> StoreMessage {
    let id = try feedId(input)
    let media = try (input["media"] as? [FeedFields] ?? []).map(feedMedia)
    var attributes: [MessageAttribute] = []
    if let views = input["views"] as? Int {
        attributes.append(ViewCountMessageAttribute(count: views))
    }
    if let thread = input["thread"] as? Int32 {
        attributes.append(ReplyThreadMessageAttribute(count: thread, latestUsers: [], commentsPeerId: nil, maxMessageId: nil,
            maxReadMessageId: nil))
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: input["topic"] as? Int64,
        timestamp: 1_700_000_000, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "m",
        attributes: attributes, media: media)
}

private func feedDescribe(_ message: Message, _ field: String) -> Any {
    switch field {
    case "text": return message.text
    case "media": return message.media.map { media -> String in
        if let page = media as? TelegramMediaWebpage {
            if case .Loaded = page.content { return "page \(page.webpageId.id)" }
            return "pending \(page.webpageId.id)"
        }
        return String(describing: type(of: media))
    }
    case "views": return feedNull(message.attributes.compactMap { ($0 as? ViewCountMessageAttribute)?.count }.first)
    case "thread": return feedNull(message.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first.map { thread in
        ["count": thread.count, "users": thread.latestUsers.map { $0.toInt64() },
            "comments": feedNull(thread.commentsPeerId?.toInt64()), "max": feedNull(thread.maxMessageId),
            "read": feedNull(thread.maxReadMessageId)] as FeedFields
    })
    case "reactions": return feedNull(message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.first.map { attribute in
        attribute.reactions.map { $0.count }
    })
    default: return NSNull()
    }
}

func observeLinkedViewingTrackerFeed(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [FeedFields] = try feedField(input, "steps")
    let replies: [String: [Any]] = try feedField(input, "replies")
    let methods: [String] = try feedField(input, "methods")
    var result: FeedFields = [:]
    try host.withAccount { account, engine in
        for (method, script) in replies {
            engine.enqueue(method, try script.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(try feedRequire(value as? [UInt8])))
            })
        }
        let tracker = try feedRequire(account.viewTracker)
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
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try feedField(step, "op")
            switch operation {
            case "peers":
                let users = (step["users"] as? [Int64] ?? []).map { feedUser($0, hidden: false, host: host) }
                let hidden = (step["hidden"] as? [Int64] ?? []).map { feedUser($0, hidden: true, host: host) }
                let channels: [Int64] = step["channels"] as? [Int64] ?? []
                let locked: [Int64] = step["locked"] as? [Int64] ?? []
                let outside: [Int64] = step["outside"] as? [Int64] ?? []
                let secret = (step["secret"] as? [Int64] ?? []).map { id -> Peer in
                    TelegramSecretChat(id: PeerId(id), creationDate: 1, regularPeerId: PeerId(5), accessHash: 3, role: .creator,
                        embeddedState: .active, messageAutoremoveTimeout: nil)
                }
                let peers = users + hidden + channels.map { feedChannel($0, locked: false) }
                    + locked.map { feedChannel($0, locked: true) } + outside.map { feedChannel($0, locked: false) } + secret
                return try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    for id in channels + locked {
                        transaction.updatePeerChatListInclusion(PeerId(id),
                            inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    }
                    return NSNull()
                }
            case "seed":
                let rows: [FeedFields] = try feedField(step, "messages")
                let messages = try rows.map(feedStored)
                return try transaction { transaction in
                    _ = transaction.addMessages(messages, location: .InOrder)
                    for message in messages {
                        guard case let .Id(id) = message.id, id.namespace == Namespaces.Message.Cloud else { continue }
                        transaction.closeHistoryRange(peerId: id.peerId, threadId: nil, namespace: id.namespace, space: .everywhere,
                            range: 1 ... Int32.max - 1)
                    }
                    return NSNull()
                }
            case "channelState":
                let peer = PeerId(try feedField(step, "peer") as Int64)
                let pts: Int32 = try feedField(step, "pts")
                return try transaction { transaction in
                    transaction.setPeerChatState(peer, state: ChannelState(pts: pts, invalidatedPts: nil, synchronizedUntilMessageId: nil))
                    return NSNull()
                }
            case "row":
                let id = try feedId(step)
                let field: String = try feedField(step, "field")
                let expected: Any = try feedRequire(step["until"])
                let read: () throws -> Any = {
                    try transaction { transaction in
                        feedNull(transaction.getMessage(id).map { feedDescribe($0, field) })
                    }
                }
                var observed = try read()
                var failure: Error?
                _ = feedWait {
                    if NSArray(object: observed).isEqual(to: [expected]) { return true }
                    do { observed = try read() } catch { failure = error }
                    return failure != nil
                }
                if let failure { throw failure }
                return observed
            case "open", "thread":
                let name: String = try feedField(step, "name")
                let peer = PeerId(try feedField(step, "peer") as Int64)
                let location: ChatLocationInput
                if operation == "open" {
                    location = .peer(peerId: peer, threadId: nil)
                } else {
                    let thread: Int64 = try feedField(step, "topic")
                    location = .thread(peerId: peer, threadId: thread, data: .single(MessageHistoryViewExternalInput(
                        content: .thread(peerId: peer, id: thread, holes: [:]), maxReadIncomingMessageId: nil,
                        maxReadOutgoingMessageId: nil)))
                }
                let loaded = Atomic<Bool?>(value: nil)
                let signal = tracker.aroundMessageHistoryViewForLocation(location, index: .upperBound, anchorIndex: .upperBound,
                    count: 40, trackHoles: false, fixedCombinedReadStates: nil)
                subscriptions[name] = signal.start(next: { view in
                    if !view.0.isLoading {
                        _ = loaded.swap(view.0.additionalData.contains { entry in
                            if case .peerChatState = entry { return true }
                            return false
                        })
                    }
                })
                _ = feedWait { loaded.with { $0 } != nil }
                return feedNull(loaded.with { $0 })
            case "close":
                subscriptions.removeValue(forKey: try feedField(step, "name"))?.dispose()
                RunLoop.current.run(until: Date().addingTimeInterval(0.2))
                return NSNull()
            case "live":
                tracker.updateSeenLiveLocationForMessageIds(messageIds: try feedIds(step))
                return NSNull()
            case "extended":
                tracker.updatedExtendedMediaForMessageIds(messageIds: try feedIds(step))
                return NSNull()
            case "unsupported":
                let rows: [FeedFields] = try feedField(step, "ids")
                tracker.updateUnsupportedMediaForMessageIds(messageIds: Set(try rows.map { row in
                    MessageAndThreadId(messageId: try feedId(row), threadId: row["topic"] as? Int64)
                }))
                return NSNull()
            case "views":
                tracker.updateViewCountForMessageIds(messageIds: try feedIds(step), clientId: try feedField(step, "client"))
                return NSNull()
            case "reactions":
                tracker.updateReactionsForMessageIds(messageIds: try feedIds(step))
                return NSNull()
            case "stickers":
                tracker.refreshSecretMediaMediaForMessageIds(messageIds: try feedIds(step))
                return NSNull()
            case "authorize":
                let accountPeerId = account.peerId
                return try transaction { transaction in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: accountPeerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                    return NSNull()
                }
            case "launch":
                account.stateManager.reset()
                return NSNull()
            case "profile":
                let name: String = try feedField(step, "name")
                subscriptions[name] = tracker.peerView(PeerId(try feedField(step, "peer") as Int64), updateData: true).start()
                return NSNull()
            case "callHole":
                let message = MessageIndex(id: MessageId(peerId: PeerId(try feedField(step, "peer") as Int64),
                    namespace: Namespaces.Message.Cloud, id: try feedField(step, "id")), timestamp: try feedField(step, "date"))
                return try transaction { transaction in
                    transaction.replaceGlobalMessageTagsHole(globalTags: [.Calls, .MissedCalls], index: MessageIndex.absoluteUpperBound(),
                        with: message.globalPredecessor(), messages: [])
                    return NSNull()
                }
            case "force":
                tracker.forceUpdateCachedPeerData(peerId: PeerId(try feedField(step, "peer") as Int64))
                return NSNull()
            case "preload":
                let name: String = try feedField(step, "name")
                let count = Atomic<Int?>(value: nil)
                subscriptions[name] = tracker.orderedPreloadMedia.start(next: { items in _ = count.swap(items.count) })
                _ = feedWait { count.with { $0 } != nil }
                return feedNull(count.with { $0 })
            case "poll":
                let name: String = try feedField(step, "name")
                subscriptions[name] = tracker.polledChannel(peerId: PeerId(try feedField(step, "peer") as Int64)).start()
                return NSNull()
            case "calls":
                let name: String = try feedField(step, "name")
                let holes = Atomic<Int?>(value: nil)
                let signal = tracker.callListView(type: .all, index: MessageIndex.absoluteUpperBound(), count: 20)
                subscriptions[name] = signal.start(next: { view in
                    _ = holes.swap(view.entries.filter { if case .hole = $0 { return true } else { return false } }.count)
                })
                let expected: Int = try feedField(step, "holes")
                _ = feedWait { holes.with { $0 } == expected }
                return feedNull(holes.with { $0 })
            case "await":
                let method: String = try feedField(step, "method")
                let count: Int = try feedField(step, "count")
                return feedWait { engine.payloads(method).count >= count }
            case "idle":
                let method: String = try feedField(step, "method")
                RunLoop.current.run(until: Date().addingTimeInterval(try feedField(step, "seconds")))
                return engine.payloads(method).count
            case "forgotten":
                return forgotten.with { $0 }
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

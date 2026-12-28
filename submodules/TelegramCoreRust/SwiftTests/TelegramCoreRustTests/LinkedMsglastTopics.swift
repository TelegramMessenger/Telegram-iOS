#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias Fields = [String: Any]

private func topicsData(_ value: Any?) -> Data {
    Data((value as! [NSNumber]).map { $0.uint8Value })
}

private func topicsPeerId(_ value: Any?) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func topicsNumber(_ value: Any?) -> Int32? {
    (value as? NSNumber)?.int32Value
}

private func topicsMessageId(_ value: Any?) -> MessageId {
    let fields = value as! [NSNumber]
    return MessageId(peerId: PeerId(fields[0].int64Value), namespace: Namespaces.Message.Cloud, id: fields[1].int32Value)
}

private func topicsKey(_ value: Any?) -> MessageCounterKey {
    let fields = value as! [Any]
    let kind: MessageCounterKind
    switch fields[2] as! String {
    case "mention": kind = .mention
    case "reaction": kind = .reaction
    default: kind = .pollVote
    }
    return MessageCounterKey(peerId: topicsPeerId(fields[0]), threadId: (fields[1] as? NSNumber)?.int64Value, kind: kind)
}

private func topicsPeer(_ fields: Fields) -> Peer {
    let id = topicsPeerId(fields["id"])
    let raw = id.id._internalGetInt64Value()
    let kind = fields["kind"] as! String
    switch id.namespace {
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    case Namespaces.Peer.SecretChat:
        return TelegramSecretChat(id: id, creationDate: 1, regularPeerId: PeerId(10), accessHash: 5, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
    case Namespaces.Peer.CloudChannel:
        let flags: TelegramChannelFlags
        switch kind {
        case "forum", "hashless": flags = [.isForum]
        case "monoforum": flags = [.isForum, .isMonoforum]
        default: flags = []
        }
        return TelegramChannel(id: id, accessHash: kind == "hashless" ? nil : .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: kind == "broadcast" ? .broadcast(.init(flags: [])) : .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    default:
        return TelegramUser(id: id, accessHash: .personal(raw + 1000), firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: kind == "forumBot" ? BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil) : nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
}

private func topicsEvents<T, E>(_ signal: Signal<T, E>, _ describe: @escaping (T) -> Any) -> [Any] {
    let done = DispatchSemaphore(value: 0)
    let events = Atomic<[Any]>(value: [])
    let disposable = signal.start(next: { value in
        let described = describe(value)
        _ = events.modify { $0 + [described] }
    }, error: { error in
        _ = events.modify { $0 + [["error", String(describing: error)]] }
        done.signal()
    }, completed: {
        _ = events.modify { $0 + ["completed"] }
        done.signal()
    })
    defer { disposable.dispose() }
    _ = done.wait(timeout: .now() + 20)
    return events.with { $0 }
}

private func topicsTodo(_ message: Message?, since: Int32) -> Any {
    guard let message else {
        return NSNull()
    }
    let now = Int32(Date().timeIntervalSince1970) + 1
    let media = message.media.map { media -> Any in
        guard let todo = media as? TelegramMediaTodo else {
            return String(describing: type(of: media))
        }
        let items = todo.items.map { [$0.id, $0.text, $0.entities.count] as [Any] }
        let completions = todo.completions.map { completion -> [Any] in
            let date: Any = completion.date >= since && completion.date <= now ? "now" : completion.date
            return [completion.id, date, completion.completedBy.toInt64()]
        }
        return [todo.flags.rawValue, todo.text, items, completions] as [Any]
    }
    return [message.text, message.timestamp, media] as [Any]
}

private func topicsPage(_ page: ForumTopicsPage) -> Any {
    let topics = page.topics.map { topic -> [Any] in
        [topic.id, topic.info.title, topic.info.icon ?? NSNull() as Any, topic.info.iconColor, topic.creationDate, topic.topMessageId.peerId.toInt64(), topic.topMessageId.id, topic.isClosed]
    }
    let next: Any = page.nextOffset.map { [$0.date, $0.messageId, $0.topicId] as [Any] } ?? NSNull() as Any
    let same = page.nextOffset == page.nextOffset
    return [topics, page.totalCount, page.topIconEmojiIds ?? NSNull() as Any, page.orderByCreationDate, next, same] as [Any]
}

private func topicsJump(_ value: EarliestUnseenPersonalMentionMessageResult) -> Any {
    switch value {
    case .loading:
        return "loading"
    case let .result(id):
        return id.map { [$0.peerId.toInt64(), $0.id] as [Any] } ?? NSNull() as Any
    }
}

func observeLinkedMsglastTopics(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    let since = Int32(Date().timeIntervalSince1970) - 1
    try host.withAccount { account, engine in
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(topicsData(value))
            })
        }
        _ = try host.first(account.postbox.transaction { transaction -> Bool in
            updatePeersCustom(transaction: transaction, peers: (input["peers"] as! [Fields]).map(topicsPeer), update: { _, updated in updated })
            if let sendAs = input["sendAs"] as? [NSNumber] {
                transaction.updatePeerCachedData(peerIds: [PeerId(sendAs[0].int64Value)], update: { _, _ in
                    CachedChannelData().withUpdatedSendAsPeerId(PeerId(sendAs[1].int64Value))
                })
            }
            for message in input["todos"] as? [Fields] ?? [] {
                let id = topicsMessageId(message["id"])
                let media: [Media]
                if message["dice"] as? Bool == true {
                    media = [TelegramMediaDice(emoji: "x")]
                } else {
                    media = [TelegramMediaTodo(flags: [.othersCanComplete], text: "list", textEntities: [], items: [.init(text: "one", entities: [], id: 1), .init(text: "two", entities: [], id: 2)], completions: [.init(id: 2, date: 50, completedBy: PeerId(10))])]
                }
                let _ = transaction.addMessages([StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 100, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: PeerId(10), text: "t", attributes: [], media: media)], location: .UpperHistoryBlock)
            }
            for counter in input["counters"] as? [Fields] ?? [] {
                let key = topicsKey(counter["key"])
                if let reset = counter["reset"] as? [NSNumber] {
                    transaction.resetMessageCounter(key, holeUpperBound: reset[0].int32Value, count: reset[1].int32Value, confirmed: true, answerMessageIds: [])
                }
                if let fill = counter["fill"] as? [Any] {
                    let range = fill[0] as! [NSNumber]
                    transaction.fillMessageCounterHole(key, range: range[0].int32Value ... range[1].int32Value, memberIds: (fill[1] as! [NSNumber]).map { $0.int32Value }, count: topicsNumber(fill[2]))
                }
            }
            return true
        })
        let messages = TelegramEngine(account: account).messages
        let stored: (MessageId) throws -> Any = { id in
            try host.first(account.postbox.transaction { transaction in topicsTodo(transaction.getMessage(id), since: since) })
        }
        for action in input["actions"] as! [Fields] {
            switch action["do"] as! String {
            case "todo":
                let id = topicsMessageId(action["message"])
                let completed = (action["completed"] as! [NSNumber]).map { $0.int32Value }
                let incompleted = (action["incompleted"] as! [NSNumber]).map { $0.int32Value }
                let events = topicsEvents(messages.requestUpdateTodoMessageItems(messageId: id, completedIds: completed, incompletedIds: incompleted)) { _ in "value" }
                trace.append([events, try stored(id)])
            case "append":
                let id = topicsMessageId(action["message"])
                let items = (action["items"] as! [[Any]]).map { item in
                    TelegramMediaTodo.Item(text: item[1] as! String, entities: (item[2] as! Bool) ? [MessageTextEntity(range: 0 ..< 1, type: .Bold)] : [], id: (item[0] as! NSNumber).int32Value)
                }
                let events = topicsEvents(messages.appendTodoMessageItems(messageId: id, items: items)) { _ in "value" }
                trace.append([events, try stored(id)])
            case "forum":
                let offset = (action["offset"] as? [NSNumber]).map { ForumTopicsPage.Offset(date: $0[0].int32Value, messageId: $0[1].int32Value, topicId: $0[2].int32Value) }
                trace.append(topicsEvents(messages.requestForumTopics(peerId: topicsPeerId(action["peer"]), query: action["query"] as? String, iconEmojiId: (action["icon"] as? NSNumber)?.int64Value, isClosed: action["closed"] as? Bool, offset: offset, limit: topicsNumber(action["limit"])!), topicsPage))
            case "next":
                let key = topicsKey(action["key"])
                let signal: Signal<EarliestUnseenPersonalMentionMessageResult, NoError>
                switch key.kind {
                case .mention:
                    signal = messages.earliestUnseenPersonalMentionMessage(peerId: key.peerId, threadId: key.threadId)
                case .reaction:
                    signal = messages.earliestUnseenPersonalReactionMessage(peerId: key.peerId, threadId: key.threadId)
                default:
                    signal = messages.earliestUnseenPollVoteMessage(peerId: key.peerId, threadId: key.threadId)
                }
                trace.append(topicsEvents(signal, topicsJump))
            case "nextCore":
                let directory = FileManager.default.temporaryDirectory.appendingPathComponent("msglast-core-\(UUID().uuidString)")
                defer { try? FileManager.default.removeItem(at: directory) }
                let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
                defer { host.drainManager(accounts) }
                let manager = AccountStateManager(accountPeerId: account.peerId, accountManager: accounts, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), applicationInForeground: .single(true), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .core)
                _ = try host.first(account.postbox.transaction { transaction -> Bool in
                    transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                        state: AuthorizedAccountState.State(pts: 1, qts: 0, date: 1, seq: 0), invalidatedChannels: []))
                    return true
                })
                manager.reset()
                let key = topicsKey(action["key"])
                trace.append(topicsEvents(_internal_nextUnseenMessage(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, key: key, stateManager: manager)) { value -> Any in
                    switch value {
                    case let .message(id): return [id.peerId.toInt64(), id.id] as [Any]
                    case .none: return NSNull()
                    case .loading: return "loading"
                    }
                })
                withExtendedLifetime(manager) {}
            case "watch":
                let peerId = topicsPeerId(action["peer"])
                let emissions = Atomic<[[Int32]]>(value: [])
                let watch = _internal_unseenMessageCounterCounts(postbox: account.postbox, peerId: peerId, threadId: nil).start(next: { counts in
                    _ = emissions.modify { $0 + [[counts.mentionCount, counts.reactionCount, counts.pollVoteCount]] }
                })
                defer { watch.dispose() }
                _ = try host.first(account.postbox.transaction { _ in true })
                for reset in action["resets"] as! [[Any]] {
                    _ = try host.first(account.postbox.transaction { transaction -> Bool in
                        transaction.resetMessageCounter(topicsKey(reset[0]), holeUpperBound: (reset[1] as! NSNumber).int32Value, count: (reset[2] as! NSNumber).int32Value, confirmed: true, answerMessageIds: [])
                        return true
                    })
                    _ = try host.first(account.postbox.transaction { _ in true })
                }
                trace.append(emissions.with { $0 })
            case "counts":
                let peerId = topicsPeerId(action["peer"])
                let thread = (action["thread"] as? NSNumber)?.int64Value
                let counts = try host.first(_internal_unseenMessageCounterCounts(postbox: account.postbox, peerId: peerId, threadId: thread))
                trace.append([counts.mentionCount, counts.reactionCount, counts.pollVoteCount])
            default:
                trace.append("unknown")
            }
        }
        for method in input["methods"] as! [String] {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

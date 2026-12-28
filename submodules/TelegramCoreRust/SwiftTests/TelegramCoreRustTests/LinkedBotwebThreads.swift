#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias BotwebFields = [String: Any]

private func botwebPeer(_ value: Any?) -> PeerId {
    PeerId((value as! NSNumber).int64Value)
}

private func botwebInt(_ value: Any?) -> Int32? {
    (value as? NSNumber)?.int32Value
}

private func botwebOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func botwebMessageId(_ peerId: PeerId, _ value: Any?) -> MessageId? {
    botwebInt(value).map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }
}

private func botwebChannel(_ fields: BotwebFields) -> TelegramChannel {
    let id = botwebPeer(fields["peer"])
    return TelegramChannel(id: id, accessHash: fields["noHash"] != nil ? nil : .personal(id.id._internalGetInt64Value() + 2000), title: "Thread",
        username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member,
        info: fields["broadcast"] as? Bool == true ? .broadcast(.init(flags: [])) : .group(.init(flags: [])),
        flags: TelegramChannelFlags(rawValue: botwebInt(fields["flags"]) ?? 0), restrictionInfo: nil, adminRights: nil, bannedRights: nil,
        defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil,
        verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func botwebMessage(_ fields: BotwebFields) -> StoreMessage {
    var attributes: [MessageAttribute] = []
    if let source = fields["source"] as? [Any] {
        attributes.append(SourceReferenceMessageAttribute(messageId: botwebMessageId(botwebPeer(source[0]), source[1])!))
    }
    if let replies = fields["replies"] as? BotwebFields {
        attributes.append(ReplyThreadMessageAttribute(count: 3, latestUsers: [],
            commentsPeerId: (replies["peer"] as? NSNumber).map { PeerId($0.int64Value) },
            maxMessageId: botwebInt(replies["max"]), maxReadMessageId: botwebInt(replies["read"])))
    }
    let peerId = botwebPeer(fields["peer"])
    let id = botwebInt(fields["id"])!
    return StoreMessage(id: MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil,
        globallyUniqueId: nil, groupingKey: nil, threadId: (fields["thread"] as? NSNumber)?.int64Value,
        timestamp: botwebInt(fields["date"]) ?? (100 + id), flags: [.Incoming], tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: nil, text: "stored", attributes: attributes, media: [])
}

private func botwebRow(_ id: MessageId?) -> Any {
    botwebOptional(id.map { [$0.peerId.toInt64(), $0.id] as [Any] })
}

private func botwebRanges(_ indices: IndexSet) -> [[Int]] {
    indices.rangeView.map { [$0.lowerBound, $0.upperBound] }
}

private func botwebThreadRow(_ data: ChatReplyThreadMessage) -> [Any] {
    let anchor: Any
    switch data.initialAnchor {
    case .automatic: anchor = "automatic"
    case let .lowerBoundMessage(index): anchor = [index.id.id, index.timestamp] as [Any]
    }
    return [data.peerId.toInt64(), data.threadId, botwebRow(data.channelMessageId), data.isChannelPost, data.isForumPost,
        data.isMonoforumPost, botwebOptional(data.maxMessage?.id), botwebOptional(data.maxReadIncomingMessageId?.id),
        botwebOptional(data.maxReadOutgoingMessageId?.id), data.unreadCount, botwebRanges(data.initialFilledHoles), anchor, data.isNotAvailable,
        botwebOptional(data.effectiveMessageId?.id)]
}

private func botwebWait(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(25)
    while !condition() && Date() < deadline {
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return condition()
}

private func botwebDrain(_ context: ReplyThreadHistoryContext?) {
    guard let context else {
        return
    }
    let reached = DispatchSemaphore(value: 0)
    let subscription = (context.unreadCount |> take(1)).start(next: { _ in reached.signal() })
    _ = reached.wait(timeout: .now() + 25)
    subscription.dispose()
}

private func botwebSettle(_ context: ReplyThreadHistoryContext?, _ account: Account, _ host: OfflineAccountCase) throws {
    botwebDrain(context)
    _ = try host.first(account.postbox.transaction { _ in true })
    var delivered = false
    DispatchQueue.main.async { delivered = true }
    _ = botwebWait { delivered }
}

private func botwebState(_ state: MessageHistoryViewExternalInput) -> [Any] {
    guard case let .thread(peerId, threadId, holes) = state.content else {
        return ["messages"]
    }
    return [peerId.toInt64(), threadId, holes.keys.sorted().map { [$0, botwebRanges(holes[$0]!)] as [Any] },
        botwebOptional(state.maxReadIncomingMessageId?.id), botwebOptional(state.maxReadOutgoingMessageId?.id)]
}

func observeLinkedBotwebThreads(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    var requests: [String: [[UInt8]]] = [:]
    let previousWrites = ProvedHistoryWrites.current
    ProvedHistoryWrites.set(input["writes"] as? String == "lean" ? .lean : .swift)
    defer {
        ProvedHistoryWrites.set(previousWrites)
    }
    try host.withAccount { account, engine in
        let channels = (input["channels"] as? [BotwebFields] ?? []).map(botwebChannel)
        _ = try host.first(account.postbox.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: account.peerId,
                state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 0), invalidatedChannels: []))
            updatePeersCustom(transaction: transaction, peers: channels, update: { _, updated in updated })
        })
        try host.seedUsers((input["users"] as? [NSNumber] ?? []).map { $0.int64Value }, in: account)
        if let bots = input["forumBots"] as? [NSNumber] {
            _ = try host.first(account.postbox.transaction { transaction in
                let users = bots.map { id in
                    TelegramUser(id: PeerId(id.int64Value), accessHash: .personal(id.int64Value + 1000), firstName: "Bot", lastName: nil,
                        username: nil, phone: nil, photo: [], botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil), restrictionInfo: nil,
                        flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
                }
                updatePeersCustom(transaction: transaction, peers: users, update: { _, updated in updated })
            })
        }
        let replies = input["replies"] as? [String: [Any]] ?? [:]
        for (method, values) in replies {
            engine.enqueue(method, values.map { value in
                if let error = value as? String {
                    return .error(error)
                }
                if let coded = value as? BotwebFields {
                    return .rpcError(botwebInt(coded["code"])!, coded["text"] as! String)
                }
                return .value(Data((value as! [NSNumber]).map { $0.uint8Value }))
            })
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("botweb-\(UUID().uuidString)")
        let accounts = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var coreAccount: Account?
        var context: ReplyThreadHistoryContext?
        var state: MessageHistoryViewExternalInput?
        var unread: Int?
        var outgoing: MessageId??
        let watched = DisposableSet()
        let view = MetaDisposable()
        let worker = MetaDisposable()
        defer {
            watched.dispose()
            view.dispose()
            worker.dispose()
            context = nil
            coreAccount = nil
            host.drainManager(accounts)
            try? FileManager.default.removeItem(at: directory)
        }
        let core: () -> Account = {
            if let coreAccount {
                return coreAccount
            }
            let created = Account(accountManager: accounts, id: AccountRecordId(rawValue: 2), basePath: account.basePath, testingEnvironment: true,
                postbox: account.postbox, network: account.network, networkArguments: account.networkArguments, peerId: account.peerId,
                auxiliaryMethods: account.auxiliaryMethods, supplementary: true, isSupportUser: false, syncCoreVariant: .core)
            created.stateManager.reset()
            coreAccount = created
            return created
        }
        for action in input["actions"] as! [BotwebFields] {
            func peer() -> PeerId { botwebPeer(action["peer"]) }
            func thread() -> Int64 { (action["thread"] as! NSNumber).int64Value }
            func message() -> MessageId { botwebMessageId(peer(), action["id"])! }
            switch action["op"] as! String {
            case "store":
                let rows = (action["rows"] as! [BotwebFields]).map(botwebMessage)
                _ = try host.first(account.postbox.transaction { $0.addMessages(rows, location: .Random) })
            case "topic":
                let data = MessageHistoryThreadData(creationDate: 100, isOwnedByMe: false, author: account.peerId,
                    info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: botwebInt(action["unread"])!, isMarkedUnread: false,
                    maxIncomingReadId: botwebInt(action["inbox"])!, maxKnownMessageId: botwebInt(action["max"])!,
                    maxOutgoingReadId: botwebInt(action["outbox"]) ?? 0, isClosed: false, isHidden: false,
                    notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                let info = StoredMessageHistoryThreadInfo(data)!
                _ = try host.first(account.postbox.transaction { $0.setMessageHistoryThreadInfo(peerId: peer(), threadId: thread(), info: info) })
            case "junkTopic":
                let info = StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([1])), summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
                _ = try host.first(account.postbox.transaction { $0.setMessageHistoryThreadInfo(peerId: peer(), threadId: thread(), info: info) })
            case "resetReadState":
                let states: [MessageId.Namespace: PeerReadState] = [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: botwebInt(action["inbox"])!,
                    maxOutgoingReadId: 0, maxKnownId: botwebInt(action["max"])!, count: botwebInt(action["count"])!, markedUnread: false)]
                _ = try host.first(account.postbox.transaction { $0.resetIncomingReadStates([peer(): states]) })
            case "readState":
                let value = try host.first(account.postbox.transaction { transaction in
                    transaction.getPeerReadStates(peer())?.first(where: { $0.0 == Namespaces.Message.Cloud })?.1
                })
                if case let .idBased(maxIncomingReadId, _, _, count, _)? = value {
                    trace.append([maxIncomingReadId, count])
                } else {
                    trace.append(NSNull())
                }
            case "topicData":
                let data = try host.first(account.postbox.transaction { transaction in
                    transaction.getMessageHistoryThreadInfo(peerId: peer(), threadId: thread())?.data.get(MessageHistoryThreadData.self)
                })
                trace.append(botwebOptional(data.map { [$0.incomingUnreadCount, $0.maxIncomingReadId, $0.maxKnownMessageId] }))
            case "closeThread":
                let low = botwebInt(action["lo"])!
                let high = botwebInt(action["hi"])!
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.closeHistoryRange(peerId: peer(), threadId: thread(), namespace: Namespaces.Message.Cloud, space: .everywhere, range: low ... high)
                })
            case "threadHoles":
                let holes = try host.first(account.postbox.transaction { transaction in
                    transaction.getThreadIndexHoles(peerId: peer(), threadId: thread(), namespace: Namespaces.Message.Cloud)
                })
                trace.append((action["ids"] as! [NSNumber]).map { holes.contains($0.intValue) })
            case "attribute":
                let attribute = try host.first(account.postbox.transaction { transaction in
                    transaction.getMessage(message())?.attributes.compactMap { $0 as? ReplyThreadMessageAttribute }.first
                })
                trace.append(botwebOptional(attribute.map { [$0.count, botwebOptional($0.maxMessageId), botwebOptional($0.maxReadMessageId)] as [Any] }))
            case "context":
                let data = ChatReplyThreadMessage(peerId: peer(), threadId: thread(), channelMessageId: nil, isChannelPost: false,
                    isForumPost: false, isMonoforumPost: false, maxMessage: botwebMessageId(peer(), action["max"]),
                    maxReadIncomingMessageId: botwebMessageId(peer(), action["in"]), maxReadOutgoingMessageId: botwebMessageId(peer(), action["out"]),
                    unreadCount: Int(botwebInt(action["unread"]) ?? 0), initialFilledHoles: IndexSet(), initialAnchor: .automatic, isNotAvailable: false)
                let created = ReplyThreadHistoryContext(account: action["core"] as? Bool == true ? core() : account, peerId: peer(), data: data)
                context = created
                state = nil
                unread = nil
                outgoing = nil
                watched.add(created.state.start(next: { value in
                    Queue.mainQueue().async { state = value }
                }))
                watched.add(created.unreadCount.start(next: { value in
                    Queue.mainQueue().async { unread = value }
                }))
                watched.add(created.maxReadOutgoingMessageId.start(next: { value in
                    Queue.mainQueue().async { outgoing = .some(value) }
                }))
            case "release":
                botwebDrain(context)
                watched.dispose()
                view.dispose()
                context = nil
                Thread.sleep(forTimeInterval: 0.3)
                try botwebSettle(nil, account, host)
            case "view":
                let threadId = thread()
                view.set(account.postbox.aroundMessageHistoryViewForLocation(.thread(peerId: peer(), threadId: threadId, data: context!.state),
                    anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 40, fixedCombinedReadStates: nil,
                    topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all,
                    orderStatistics: []).start())
            case "awaitState":
                let expected = action["ranges"] as! [[NSNumber]]
                let matched = botwebWait {
                    guard let state, case let .thread(_, _, holes) = state.content else {
                        return false
                    }
                    return botwebRanges(holes[Namespaces.Message.Cloud] ?? IndexSet()) == expected.map { $0.map { $0.intValue } }
                }
                trace.append([matched, botwebOptional(state.map(botwebState))] as [Any])
            case "awaitUnread":
                let expected = Int(botwebInt(action["value"])!)
                _ = botwebWait { unread == expected }
                trace.append(botwebOptional(unread))
            case "awaitOutgoing":
                let expected = botwebInt(action["value"])
                _ = botwebWait { (outgoing ?? nil)?.id == expected && outgoing != nil }
                trace.append(botwebOptional((outgoing ?? nil)?.id))
            case "read":
                let namespace = botwebInt(action["namespace"]) ?? Namespaces.Message.Cloud
                context!.applyMaxReadIndex(messageIndex: MessageIndex(id: MessageId(peerId: peer(), namespace: namespace,
                    id: botwebInt(action["id"])!), timestamp: 100 + botwebInt(action["id"])!))
                if action["wait"] as? Bool != false {
                    try botwebSettle(context, account, host)
                }
            case "push":
                let rows = action["updates"] as! [[NSNumber]]
                let updates = rows.map { row in
                    Api.parse(Buffer(data: Data(row.map { $0.uint8Value }))) as! Api.Update
                }
                account.stateManager.addUpdateGroups(groupUpdates(updates, users: [], chats: [], date: 100, seqRange: nil))
            case "requests":
                let method = action["method"] as! String
                let count = Int(botwebInt(action["count"])!)
                _ = botwebWait { engine.payloads(method).count >= count }
                trace.append(engine.payloads(method).count)
            case "pending":
                let items = try host.first(account.postbox.transaction { transaction in
                    transaction.getPreferencesEntry(key: PreferencesKeys.pendingThreadReads)?.get(PendingThreadReads.self)?.items ?? []
                })
                trace.append(items.map { [$0.peerId, $0.threadId, Int64($0.maxId)] })
            case "worker":
                worker.set(managedThreadReadPushes(postbox: account.postbox, network: account.network).start())
            case "settle":
                try botwebSettle(context, account, host)
            case "open":
                let target = action["core"] as? Bool == true ? core() : account
                let value = Atomic<ChatReplyThreadMessage?>(value: nil)
                let completed = try host.terminal(_internal_fetchChannelReplyThreadMessage(account: target, messageId: message(),
                    atMessageId: botwebInt(action["at"])) |> map { item -> Void in _ = value.swap(item) })
                trace.append([completed, botwebOptional(value.with { $0 }.map(botwebThreadRow))] as [Any])
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        for method in replies.keys {
            requests[method] = engine.payloads(method).map { Array($0) }
        }
    }
    return ["trace": trace, "requests": requests]
}
#endif

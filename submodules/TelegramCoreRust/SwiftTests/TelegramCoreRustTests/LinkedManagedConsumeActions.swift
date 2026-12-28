#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private func consumeLong(_ value: Any) -> Int64 {
    return (value as! NSNumber).int64Value
}

private func consumeInt(_ value: Any) -> Int32 {
    return (value as! NSNumber).int32Value
}

private func consumePeer(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace: PeerId.Namespace
    switch fields[0] as! String {
    case "group": namespace = Namespaces.Peer.CloudGroup
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "secret": namespace = Namespaces.Peer.SecretChat
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(consumeLong(fields[1])))
}

private func consumeMessageId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: consumePeer(fields[0]), namespace: Namespaces.Message.Cloud, id: consumeInt(fields[1]))
}

private func consumeReaction(_ value: Any) -> MessageReaction.Reaction {
    if let text = value as? String {
        return text == "stars" ? .stars : .builtin(text)
    }
    return .custom(consumeLong(value))
}

private func consumeTag(_ value: Any) -> MemoryBuffer {
    if let bytes = value as? [String: Any] {
        return MemoryBuffer(data: Data(bytes["raw"] as! [UInt8]))
    }
    return ReactionsMessageAttribute.messageTag(reaction: consumeReaction(value))
}

private func consumeReactionValue(_ reaction: MessageReaction.Reaction) -> Any {
    switch reaction {
    case let .builtin(value): return value
    case let .custom(id): return id
    case .stars: return "stars"
    }
}

private func consumeChannel(_ id: PeerId, _ accessHash: Int64?, _ kind: String) -> TelegramChannel {
    var flags = TelegramChannelFlags()
    if kind == "forum" {
        flags.insert(.isForum)
    }
    if kind == "monoforum" {
        flags.insert(.isForum)
        flags.insert(.isMonoforum)
    }
    return TelegramChannel(id: id, accessHash: accessHash.map { .personal($0) }, title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .group(.init(flags: [])), flags: flags, restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
}

private func consumeStoreMessage(_ value: Any) -> StoreMessage {
    let fields = value as! [String: Any]
    let id = consumeMessageId(fields["id"]!)
    var attributes: [MessageAttribute] = []
    var media: [Media] = []
    if let mentions = fields["mentions"] as? [[Bool]] {
        attributes.append(contentsOf: mentions.map { ConsumablePersonalMentionMessageAttribute(consumed: $0[0], pending: $0[1]) })
    }
    if let reactions = fields["reactions"] as? [[Bool]] {
        attributes.append(contentsOf: reactions.map { unseen in
            let peers = unseen.map { ReactionsMessageAttribute.RecentPeer(value: .builtin("👍"), isLarge: false, isUnseen: $0, isMy: false, peerId: id.peerId, timestamp: nil) }
            return ReactionsMessageAttribute(canViewList: false, isTags: false, reactions: [], recentPeers: peers, topPeers: [])
        })
    }
    for (index, unseen) in ((fields["polls"] as? [Bool]) ?? []).enumerated() {
        let results = TelegramMediaPollResults(voters: nil, totalVoters: 3, recentVoters: [], solution: nil, hasUnseenVotes: unseen, canViewStats: false)
        media.append(TelegramMediaPoll(pollId: MediaId(namespace: Namespaces.Media.CloudPoll, id: Int64(id.id) * 10 + Int64(index)), publicity: .public, kind: .poll(multipleAnswers: false), text: "Vote", textEntities: [], options: [], correctAnswers: nil, results: results, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0))
    }
    var forwardInfo: StoreMessageForwardInfo?
    if let author = fields["forward"] {
        forwardInfo = StoreMessageForwardInfo(authorId: consumePeer(author), sourceId: nil, sourceMessageId: nil, date: 33, authorSignature: "sig", psaType: "psa", flags: [.isImported])
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: fields["thread"].map(consumeLong), timestamp: 100 + id.id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forwardInfo, authorId: id.peerId, text: "m\(id.id)", attributes: attributes, media: media)
}

private func consumeMessageState(_ transaction: Transaction, _ id: MessageId) -> Any {
    guard let message = transaction.getMessage(id) else {
        return NSNull()
    }
    let mentions = message.attributes.compactMap { $0 as? ConsumablePersonalMentionMessageAttribute }.map { [$0.consumed, $0.pending] }
    let reactions = message.attributes.compactMap { $0 as? ReactionsMessageAttribute }.map { $0.recentPeers.map { $0.isUnseen } }
    let polls = message.media.compactMap { $0 as? TelegramMediaPoll }.map { $0.results.hasUnseenVotes.map { $0 as Any } ?? NSNull() }
    let forward: Any
    if let info = message.forwardInfo {
        forward = [info.author.map { $0.id.id._internalGetInt64Value() as Any } ?? NSNull(), info.date, info.authorSignature ?? "", info.psaType ?? "", info.flags.rawValue] as [Any]
    } else {
        forward = NSNull()
    }
    let pending = [PendingMessageActionType.consumeUnseenPersonalMessage, .readReactionOrPollVote].map { transaction.getPendingMessageAction(type: $0, id: id) != nil }
    return ["mentions": mentions, "reactions": reactions, "polls": polls, "forward": forward, "pending": pending, "text": message.text] as [String: Any]
}

private func consumeSummaries(_ transaction: Transaction, _ peerId: PeerId, _ threadId: Int64?) -> Any {
    func record(_ customTag: MemoryBuffer?) -> Any {
        guard let summary = transaction.getMessageTagSummary(peerId: peerId, threadId: threadId, tagMask: [], namespace: Namespaces.Message.Cloud, customTag: customTag) else {
            return NSNull()
        }
        return [summary.count, summary.range.maxId]
    }
    let custom = transaction.getMessageTagSummaryCustomTags(peerId: peerId, threadId: threadId, tagMask: [], namespace: Namespaces.Message.Cloud).map { tag -> [Any] in
        let name = ReactionsMessageAttribute.reactionFromMessageTag(tag: tag).map(consumeReactionValue) ?? "raw"
        return [name, record(tag)]
    }.sorted { "\($0[0])" < "\($1[0])" }
    let saved: Any
    if let tags = _internal_savedMessageTags(transaction: transaction) {
        saved = tags.tags.map { [consumeReactionValue($0.reaction), $0.title.map { $0 as Any } ?? NSNull(), $0.count] as [Any] }
    } else {
        saved = NSNull()
    }
    let cached = transaction.getPreferencesEntry(key: PreferencesKeys.didCacheSavedMessageTags(threadId: threadId)) != nil
    return ["plain": record(nil), "custom": custom, "saved": saved, "cached": cached] as [String: Any]
}

func observeLinkedManagedConsumeActions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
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
        for (method, spec) in input["routes"] as! [String: [String: Any]] {
            let offset = spec["offset"] as! Int
            let table = spec["table"] as! [String: Any]
            engine.route(method) { payload in
                let key = payload.subdata(in: offset ..< offset + 4).withUnsafeBytes { $0.load(as: Int32.self) }
                let value = table[String(key)]!
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            }
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            return try host.first(account.postbox.transaction(body))
        }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("managed-consume-\(UUID().uuidString)")
        let accountManager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        var syncManager: AccountStateManager?
        var running: [String: Disposable] = [:]
        defer {
            for disposable in running.values {
                disposable.dispose()
            }
            syncManager = nil
            host.drainManager(accountManager)
            try? FileManager.default.removeItem(at: directory)
        }
        let peerId = account.peerId
        _ = try transaction { $0.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 2, peerId: peerId, state: AuthorizedAccountState.State(pts: 1, qts: 1, date: 1, seq: 1), invalidatedChannels: [])) }
        syncManager = AccountStateManager(accountPeerId: account.peerId, accountManager: accountManager, postbox: account.postbox, network: account.network, callSessionManager: nil, shouldKeepOnlinePresence: .single(false), peerInputActivityManager: nil, auxiliaryMethods: account.auxiliaryMethods, ignoresShortSentMessages: false, syncCoreVariant: .old)
        syncManager?.reset()
        try host.seedUsers((input["users"] as! [Any]).map(consumeLong), in: account)
        let groups = (input["groups"] as! [Any]).map { value -> Peer in
            let id = consumePeer(["group", value] as [Any])
            return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
        }
        let channels = (input["channels"] as! [[Any]]).map { fields -> Peer in
            let id = consumePeer(["channel", fields[0]] as [Any])
            return consumeChannel(id, fields[1] is NSNull ? nil : consumeLong(fields[1]), fields[2] as! String)
        }
        _ = try transaction { transaction in
            updatePeersCustom(transaction: transaction, peers: groups + channels, update: { _, updated in updated })
        }
        let messages = (input["messages"] as! [Any]).map(consumeStoreMessage)
        _ = try transaction { transaction in
            let _ = transaction.addMessages(messages, location: .UpperHistoryBlock)
        }
        func setPending(_ kind: String, _ ids: [MessageId], _ present: Bool) throws {
            _ = try transaction { transaction -> Void in
                for id in ids {
                    switch kind {
                    case "consume":
                        transaction.setPendingMessageAction(type: .consumeUnseenPersonalMessage, id: id, action: present ? ConsumePersonalMessageAction() : nil)
                    case "read":
                        transaction.setPendingMessageAction(type: .readReactionOrPollVote, id: id, action: present ? ReadReactionAction() : nil)
                    default:
                        transaction.setPendingMessageAction(type: .updateReaction, id: id, action: present ? UpdateMessageReactionsAction() : nil)
                    }
                }
            }
        }
        func manager(_ kind: String, _ argument: [Any]) -> Signal<Void, NoError> {
            switch kind {
            case "consume":
                return managedConsumePersonalMessagesActions(postbox: account.postbox, network: account.network, stateManager: syncManager!)
            case "read":
                return managedReadReactionOrPollVoteActions(postbox: account.postbox, network: account.network, stateManager: syncManager!)
            default:
                return managedSynchronizeMessageHistoryTagSummaries(postbox: account.postbox, network: account.network, stateManager: syncManager!, peerId: consumePeer(argument[0]), threadId: argument.count > 1 && !(argument[1] is NSNull) ? consumeLong(argument[1]) : nil)
            }
        }
        func wait(_ seconds: TimeInterval, until condition: () throws -> Bool) rethrows {
            let deadline = Date().addingTimeInterval(seconds)
            while try !condition() && Date() < deadline {
                Thread.sleep(forTimeInterval: 0.005)
            }
        }
        func invalidated(_ peer: PeerId, _ threadId: Int64?) throws -> [[Any]] {
            let key = PostboxViewKey.invalidatedMessageHistoryTagSummaries(peerId: peer, threadId: threadId, tagMask: MessageTags(rawValue: 0), namespace: Namespaces.Message.Cloud)
            let view = try host.first(account.postbox.combinedView(keys: [key]))
            let entries = (view.views[key] as! InvalidatedMessageHistoryTagSummariesView).entries
            return entries.map { entry -> [Any] in
                return [entry.key.customTag != nil, entry.version > 0]
            }.sorted { "\($0)" < "\($1)" }
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "pending":
                try setPending(action[1] as! String, (action[2] as! [Any]).map(consumeMessageId), true)
            case "clear":
                try setPending(action[1] as! String, (action[2] as! [Any]).map(consumeMessageId), false)
            case "start":
                running[action[1] as! String] = manager(action[1] as! String, action.count > 2 ? action[2] as! [Any] : []).start()
            case "release":
                released = true
                held.leave()
            case "stop":
                running.removeValue(forKey: action[1] as! String)?.dispose()
            case "requests":
                let method = action[1] as! String
                let count = action[2] as! Int
                wait(5, until: { engine.payloads(method).count >= count })
            case "sleep":
                Thread.sleep(forTimeInterval: Double(action[1] as! Int) / 1000.0)
            case "count":
                trace.append(engine.payloads(action[1] as! String).count)
            case "settle":
                let type: PendingMessageActionType = action[1] as! String == "consume" ? .consumeUnseenPersonalMessage : .readReactionOrPollVote
                let key = PostboxViewKey.pendingMessageActions(type: type)
                try wait(8, until: {
                    let view = try host.first(account.postbox.combinedView(keys: [key]))
                    return (view.views[key] as! PendingMessageActionsView).entries.isEmpty
                })
            case "pts":
                let expected = consumeInt(action[1])
                var current: Int32 = 0
                try wait(3, until: {
                    current = try transaction { ($0.getState() as! AuthorizedAccountState).state!.pts }
                    return current == expected
                })
                trace.append(current)
            case "message":
                let id = consumeMessageId(action[1])
                trace.append(try transaction { consumeMessageState($0, id) })
            case "invalidate":
                let peer = consumePeer(action[1])
                let threadId = action[2] is NSNull ? nil : consumeLong(action[2])
                let tag = action[3] is NSNull ? nil : consumeTag(action[3])
                _ = try transaction { transaction -> Void in
                    transaction.invalidateMessageHistoryTagsSummary(peerId: peer, threadId: threadId, namespace: Namespaces.Message.Cloud, tagMask: [], customTag: tag)
                }
            case "validated":
                let peer = consumePeer(action[1])
                let threadId = action[2] is NSNull ? nil : consumeLong(action[2])
                try wait(8, until: { try invalidated(peer, threadId).isEmpty })
                trace.append(try invalidated(peer, threadId))
            case "invalidated":
                trace.append(try invalidated(consumePeer(action[1]), action[2] is NSNull ? nil : consumeLong(action[2])))
            case "summary":
                let peer = consumePeer(action[1])
                let threadId = action[2] is NSNull ? nil : consumeLong(action[2])
                let tag = action[3] is NSNull ? nil : consumeTag(action[3])
                let count = consumeInt(action[4])
                _ = try transaction { transaction -> Void in
                    transaction.replaceMessageTagSummary(peerId: peer, threadId: threadId, tagMask: [], namespace: Namespaces.Message.Cloud, customTag: tag, count: count, maxId: 4)
                }
            case "savedTags":
                let tags = (action[1] as! [[Any]]).map { SavedMessageTags.Tag(reaction: consumeReaction($0[0]), title: $0[1] as? String, count: Int(consumeInt($0[2]))) }
                _ = try transaction { transaction -> Void in
                    _internal_setSavedMessageTags(transaction: transaction, savedMessageTags: SavedMessageTags(hash: 0, tags: tags))
                }
            case "summaries":
                let peer = consumePeer(action[1])
                let threadId = action[2] is NSNull ? nil : consumeLong(action[2])
                trace.append(try transaction { consumeSummaries($0, peer, threadId) })
            case "sync":
                let peer = consumePeer(action[1])
                let threadId = action[2] is NSNull ? nil : consumeLong(action[2])
                trace.append(try host.terminal(synchronizeSavedMessageTags(postbox: account.postbox, network: account.network, peerId: peer, threadId: threadId, force: action[3] as! Bool)))
            case "startSync":
                let peer = consumePeer(action[1])
                let completed = Atomic<Bool>(value: false)
                let disposable = synchronizeSavedMessageTags(postbox: account.postbox, network: account.network, peerId: peer, threadId: nil, force: false).start(completed: {
                    let _ = completed.swap(true)
                })
                running["sync"] = disposable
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

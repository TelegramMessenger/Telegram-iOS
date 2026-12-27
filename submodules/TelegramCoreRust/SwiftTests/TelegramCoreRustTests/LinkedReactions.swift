#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias ReactionFields = [String: Any]

private func reactionObject<T: Encodable>(_ value: T) throws -> Any {
    try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
}

private func reactionDecode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
    try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
}

private func reactionId(_ row: ReactionFields) -> MessageId {
    MessageId(peerId: PeerId(row["peer"] as! Int64), namespace: row["local"] as! Bool ? Namespaces.Message.Local : Namespaces.Message.Cloud, id: row["id"] as! Int32)
}

private func reactionAttributes(_ row: ReactionFields) throws -> [MessageAttribute] {
    guard let values = row["reactions"] else { return [] }
    let top = (row["top"] as! [[Any]]).map { fields in
        ReactionsMessageAttribute.TopPeer(peerId: (fields[0] as? Int64).map { PeerId($0) }, count: fields[1] as! Int32,
            isTop: fields[2] as! Bool, isMy: fields[3] as! Bool, isAnonymous: fields[4] as! Bool)
    }
    return [ReactionsMessageAttribute(canViewList: row["view"] as! Bool, isTags: row["tags"] as! Bool,
        reactions: try reactionDecode([MessageReaction].self, values), recentPeers: [], topPeers: top)]
}

private func reactionPeer(_ fields: ReactionFields, host: OfflineAccountCase) throws -> Peer {
    let number = fields["id"] as! Int64
    switch fields["kind"] as? String {
    case "user": return host.fixtureUser(number)
    case "group":
        return TelegramGroup(id: PeerId(number), title: fields["title"] as! String, photo: [], participantCount: fields["count"] as! Int,
            role: .member, membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
    case "channel":
        return TelegramChannel(id: PeerId(number), accessHash: .personal(fields["hash"] as! Int64), title: fields["title"] as! String,
            username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])),
            flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [],
            storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
            sendPaidMessageStars: nil, linkedMonoforumId: nil)
    default: throw CocoaError(.featureUnsupported)
    }
}

private func reactionPage(_ state: EngineMessageReactionListContext.State) throws -> [Any] {
    let items = try state.items.map { item -> [Any] in
        [item.peer.id.toInt64(), try item.reaction.map(reactionObject) as Any, item.timestamp as Any, item.timestampIsReaction]
    }
    return [state.hasOutgoingReaction, state.totalCount, items, state.canLoadMore]
}

private func paidPrivacy(_ value: Any) throws -> TelegramPaidReactionPrivacy {
    if let peer = value as? Int64 { return .peer(PeerId(peer)) }
    switch value as? String {
    case "default": return .default
    case "anonymous": return .anonymous
    default: throw CocoaError(.featureUnsupported)
    }
}

private func storedReactionRow(_ message: Message?, update: Bool, paid: Bool) throws -> Any {
    guard let message else { return NSNull() }
    let attribute = message.reactionsAttribute
    let top = attribute?.topPeers.map { [$0.peerId?.toInt64() as Any, $0.count, $0.isTop, $0.isMy, $0.isAnonymous] as [Any] }
    let values = try attribute?.reactions.map { [try reactionObject($0.value), $0.count, $0.isSelected] as [Any] }
    let pending = try message.attributes.compactMap { $0 as? PendingReactionsMessageAttribute }.map { pending -> [Any] in
        let items = try pending.reactions.map { [try reactionObject($0.value), $0.sendAsPeerId?.toInt64() as Any] as [Any] }
        return [pending.accountPeerId?.toInt64() as Any, items, pending.isLarge, pending.storeAsRecentlyUsed, pending.isTags]
    }
    let stars = try message.attributes.compactMap { $0 as? PendingStarsReactionsMessageAttribute }.map {
        [$0.accountPeerId?.toInt64() as Any, $0.count, try reactionObject($0.privacy)] as [Any]
    }
    return [message.forwardInfo?.authorSignature as Any, values as Any, top as Any, pending, update, stars, paid] as [Any]
}

func observeLinkedReactions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var result: ReactionFields = [:]
    try host.withAccount { account, engine in
        let fields = input["peers"] as! [ReactionFields]
        let peers = try fields.map { try reactionPeer($0, host: host) }
        let messages = try (input["rows"] as! [ReactionFields]).map { row -> StoreMessage in
            let id = reactionId(row)
            let forward = (row["signature"] as? String).map {
                StoreMessageForwardInfo(authorId: id.peerId, sourceId: id.peerId, sourceMessageId: nil, date: row["date"] as! Int32,
                    authorSignature: $0, psaType: nil, flags: [])
            }
            return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: row["album"] as? Int64, threadId: nil,
                timestamp: row["date"] as! Int32, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: forward,
                authorId: id.peerId, text: row["text"] as! String, attributes: try reactionAttributes(row), media: [])
        }
        _ = try host.first(account.postbox.transaction { tx in
            updatePeersCustom(transaction: tx, peers: peers, update: { _, updated in updated })
            for (peer, spec) in zip(peers, fields) where spec["cache"] != nil {
                tx.updatePeerCachedData(peerIds: [peer.id]) { _, _ in
                    if peer is TelegramChannel { return CachedChannelData().withUpdatedSendAsPeerId((spec["sendAs"] as? Int64).map { PeerId($0) }) }
                    if peer is TelegramGroup { return CachedGroupData() }
                    return CachedUserData().withUpdatedIsBlocked(spec["blocked"] as! Bool)
                }
            }
            _ = tx.addMessages(messages, location: .UpperHistoryBlock)
        })
        for (method, replies) in input["replies"] as! [String: [Any]] {
            engine.enqueue(method, replies.map { value in
                if let error = value as? String { return .error(error) }
                return .value(Data(value as! [UInt8]))
            })
        }
        var trace: [Any] = []
        var context: EngineMessageReactionListContext?
        let worker = MetaDisposable()
        defer { worker.dispose() }
        for action in input["actions"] as! [ReactionFields] {
            switch action["op"] as? String {
            case "default":
                let value = try reactionDecode(MessageReaction.Reaction.self, action["value"]!)
                trace.append(try host.terminal(_internal_updateDefaultReaction(account: account, reaction: value)))
            case "settings":
                let id = PeerId(action["peer"] as! Int64)
                let settings = try reactionDecode(PeerReactionSettings.self, action["value"]!)
                let failure = Atomic<String?>(value: nil)
                let completed = try host.terminal(_internal_updatePeerReactionSettings(account: account, peerId: id, reactionSettings: settings)
                    |> mapError { error in
                        _ = failure.swap(String(describing: error))
                        return error
                    })
                let cache = try host.first(account.postbox.transaction { $0.getPeerCachedData(peerId: id) })
                let stored = (cache as? CachedChannelData)?.reactionSettings.knownValue ?? (cache as? CachedGroupData)?.reactionSettings.knownValue
                trace.append([completed, failure.with { $0 } as Any, try stored.map(reactionObject) as Any, (cache as? CachedUserData)?.isBlocked as Any] as [Any])
            case "list":
                let id = reactionId(action)
                let message = EngineMessage(stableId: UInt32(id.id), stableVersion: 1, id: id, globallyUniqueId: nil,
                    groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: action["date"] as! Int32, flags: [], tags: [],
                    globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: action["text"] as! String,
                    attributes: try reactionAttributes(action), media: [], peers: [:], associatedMessages: [:], associatedMessageIds: [],
                    associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
                let filter = try action["filter"].map { try reactionDecode(MessageReaction.Reaction.self, $0) }
                context = EngineMessageReactionListContext(account: account, message: message, readStats: nil, reaction: filter)
                trace.append(try reactionPage(host.first(context!.state)))
            case "finishList":
                context!.loadMore()
                trace.append(try reactionPage(host.first(context!.state |> filter { !$0.canLoadMore })))
            case "worker":
                worker.set(managedApplyPendingMessageReactionsActions(postbox: account.postbox, network: account.network, stateManager: account.stateManager).start())
            case "react":
                let values = try reactionDecode([MessageReaction.Reaction].self, action["values"]!).map { value -> UpdateMessageReaction in
                    switch value {
                    case let .builtin(text): return .builtin(text)
                    case let .custom(id): return .custom(fileId: id, file: nil)
                    case .stars: return .stars
                    }
                }
                trace.append(try host.terminal(updateMessageReactionsInteractively(account: account,
                    messageIds: (action["ids"] as! [ReactionFields]).map(reactionId), reactions: values,
                    isLarge: action["large"] as! Bool, storeAsRecentlyUsed: action["recent"] as! Bool, add: action["add"] as! Bool)))
            case "wait":
                let key = PostboxViewKey.pendingMessageActions(type: .updateReaction)
                let id = reactionId(action)
                _ = try host.first(account.postbox.combinedView(keys: [key]) |> filter { view in
                    guard let actions = view.views[key] as? PendingMessageActionsView else { return false }
                    return !actions.entries.contains { $0.id == id }
                })
            case "privacy":
                trace.append(try host.terminal(_internal_updateStarsReactionPrivacy(account: account, messageId: reactionId(action), privacy: paidPrivacy(action["value"]!))))
            case "queue":
                let privacy = try action["value"].map(paidPrivacy)
                trace.append(try reactionObject(host.first(_internal_sendStarsReactionsInteractively(account: account,
                    messageId: reactionId(action), count: action["count"] as! Int, privacy: privacy))))
            case "cancel":
                trace.append(try host.terminal(cancelPendingSendStarsReactionInteractively(account: account, messageId: reactionId(action))))
            case "preference":
                trace.append(try reactionObject(host.first(account.postbox.transaction { _internal_getStarsReactionDefaultPrivacy(transaction: $0) })))
            case "row":
                let id = reactionId(action)
                let row = try host.first(account.postbox.transaction { tx in
                    (tx.getMessage(id), tx.getPendingMessageAction(type: .updateReaction, id: id) is UpdateMessageReactionsAction,
                     tx.getPendingMessageAction(type: .sendStarsReaction, id: id) is SendStarsReactionsAction)
                })
                trace.append(try storedReactionRow(row.0, update: row.1, paid: row.2))
            default: throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["rpc"] = Dictionary(uniqueKeysWithValues: (input["methods"] as! [String]).map { ($0, engine.payloads($0).map { Array($0) }) })
    }
    return result
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryExpiringFields = [String: Any]

private func linkedStoryExpiringRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryExpiringOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryExpiringPeerId(_ value: Any?) throws -> PeerId {
    let parts = try linkedStoryExpiringRequired(value as? [Any])
    let kind = try linkedStoryExpiringRequired(parts[0] as? String)
    let id = try linkedStoryExpiringRequired(parts[1] as? Int64)
    let namespace: PeerId.Namespace
    switch kind {
    case "channel": namespace = Namespaces.Peer.CloudChannel
    case "group": namespace = Namespaces.Peer.CloudGroup
    default: namespace = Namespaces.Peer.CloudUser
    }
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryExpiringPeerKey(_ id: PeerId) -> [Any] {
    let kind: String
    switch id.namespace {
    case Namespaces.Peer.CloudChannel: kind = "channel"
    case Namespaces.Peer.CloudGroup: kind = "group"
    default: kind = "user"
    }
    return [kind, id.id._internalGetInt64Value()]
}

private func linkedStoryExpiringPeer(_ row: LinkedStoryExpiringFields, host: OfflineAccountCase) throws -> Peer {
    let id = try linkedStoryExpiringPeerId(row["id"])
    let raw = id.id._internalGetInt64Value()
    let hidden = row["storiesHidden"] as? Bool
    let member = row["member"] as? Bool ?? false
    switch id.namespace {
    case Namespaces.Peer.CloudChannel:
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: member ? .member : .left, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: hidden, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    case Namespaces.Peer.CloudGroup:
        return TelegramGroup(id: id, title: "Group", photo: [], participantCount: 2, role: .member, membership: member ? .Member : .Left, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 1, version: 1)
    default:
        let user = host.fixtureUser(raw)
        return hidden.map { user.withUpdatedStoriesHidden($0) } ?? user
    }
}

private func linkedStoryExpiringReaction(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(emoji): return emoji
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryExpiringViews(seen: Int, reacted: Int, forwarded: Int, peers: [PeerId], hasList: Bool) -> [Any] {
    [seen, reacted, forwarded, peers.map { $0.id._internalGetInt64Value() }, hasList]
}

private func linkedStoryExpiringStored(_ transaction: Transaction, peerId: PeerId) -> [Any] {
    transaction.getStoryItems(peerId: peerId).map { row -> Any in
        var result: LinkedStoryExpiringFields = [
            "id": row.id,
            "expires": linkedStoryExpiringOptional(row.expirationTimestamp),
            "closeFriends": row.isCloseFriends,
            "live": row.isLiveStream
        ]
        switch row.value.get(Stories.StoredItem.self) {
        case let .item(item):
            result["text"] = item.text
            result["date"] = item.timestamp
            result["reaction"] = linkedStoryExpiringReaction(item.myReaction)
            result["views"] = linkedStoryExpiringOptional(item.views.map { linkedStoryExpiringViews(seen: $0.seenCount, reacted: $0.reactedCount, forwarded: $0.forwardCount, peers: $0.seenPeerIds, hasList: $0.hasList) })
        case let .placeholder(placeholder):
            result["placeholder"] = [placeholder.timestamp, placeholder.expirationTimestamp]
        case nil:
            result["undecodable"] = true
        }
        return result
    }
}

private func linkedStoryExpiringItem(_ item: PeerExpiringStoryListContext.Item) -> Any {
    var result: LinkedStoryExpiringFields = ["id": item.id, "date": item.timestamp, "closeFriends": item.isCloseFriends]
    switch item {
    case let .item(story):
        result["text"] = story.text
        result["expires"] = story.expirationTimestamp
        result["reaction"] = linkedStoryExpiringReaction(story.myReaction)
        result["views"] = linkedStoryExpiringOptional(story.views.map { linkedStoryExpiringViews(seen: $0.seenCount, reacted: $0.reactedCount, forwarded: $0.forwardCount, peers: $0.seenPeers.map { $0.id }, hasList: $0.hasList) })
        switch story.forwardInfo {
        case let .known(peer, id, edited): result["forward"] = ["known", peer.id.id._internalGetInt64Value(), id, edited]
        case let .unknown(name, edited): result["forward"] = ["unknown", name, edited]
        case nil: result["forward"] = NSNull()
        }
        result["author"] = linkedStoryExpiringOptional(story.author?.id.id._internalGetInt64Value())
        result["music"] = linkedStoryExpiringOptional(story.music?.id?.id)
        result["folders"] = linkedStoryExpiringOptional(story.folderIds)
        if case .liveStream = story.media { result["liveMedia"] = true }
    case let .placeholder(_, _, expirationTimestamp):
        result["placeholder"] = true
        result["expires"] = expirationTimestamp
    }
    return result
}

private func linkedStoryExpiringState(_ state: PeerExpiringStoryListContext.State) -> LinkedStoryExpiringFields {
    [
        "items": state.items.map(linkedStoryExpiringItem),
        "maxReadId": state.maxReadId,
        "loading": state.isLoading,
        "cached": state.isCached,
        "unseen": [state.hasUnseen, state.unseenCount, state.hasUnseenCloseFriends] as [Any],
        "live": state.hasLiveItems
    ]
}

private func linkedStoryExpiringEqualityState(_ row: LinkedStoryExpiringFields) throws -> PeerExpiringStoryListContext.State {
    let ids = try linkedStoryExpiringRequired(row["ids"] as? [Int32])
    return PeerExpiringStoryListContext.State(
        items: ids.map { .placeholder(id: $0, timestamp: 1, expirationTimestamp: 2) },
        isCached: try linkedStoryExpiringRequired(row["cached"] as? Bool),
        maxReadId: try linkedStoryExpiringRequired(row["maxReadId"] as? Int32),
        isLoading: try linkedStoryExpiringRequired(row["loading"] as? Bool)
    )
}

private func linkedStoryExpiringReply(_ value: Any, group: DispatchGroup?) throws -> ScriptedEngine.Reply {
    if let error = value as? String { return .error(error) }
    if let failure = value as? LinkedStoryExpiringFields {
        return .rpcError(try linkedStoryExpiringRequired(failure["code"] as? Int32), try linkedStoryExpiringRequired(failure["text"] as? String))
    }
    let data = Data(try linkedStoryExpiringRequired(value as? [UInt8]))
    if let group { return .after(group, delay: .milliseconds(0), data) }
    return .value(data)
}

private func linkedStoryExpiringPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedStoryExpiring(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryExpiringRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        var contexts: [String: PeerExpiringStoryListContext] = [:]
        var groups: [String: DispatchGroup] = [:]
        var polls: [String: Disposable] = [:]
        let finished = Atomic<Set<String>>(value: [])
        let updates = Atomic<[Any]>(value: [])
        var disposables: [Disposable] = []
        disposables.append(account.stateManager.storyUpdates.start(next: { values in
            let rows = values.map { value -> Any in
                switch value {
                case let .added(peerId, item): return ["added", peerId.id._internalGetInt64Value(), item.id] as [Any]
                case let .deleted(peerId, id): return ["deleted", peerId.id._internalGetInt64Value(), id] as [Any]
                case let .updateMyReaction(peerId, id, reaction): return ["reaction", peerId.id._internalGetInt64Value(), id, linkedStoryExpiringReaction(reaction)] as [Any]
                default: return ["other"] as [Any]
                }
            }
            _ = updates.modify { $0 + rows }
        }))
        defer {
            for disposable in disposables { disposable.dispose() }
            for disposable in polls.values { disposable.dispose() }
        }
        for action in actions {
            let operation = try linkedStoryExpiringRequired(action[0] as? String)
            switch operation {
            case "peers":
                let rows = try linkedStoryExpiringRequired(action[1] as? [LinkedStoryExpiringFields])
                let peers = try rows.map { try linkedStoryExpiringPeer($0, host: host) }
                let contacts = Set(try rows.filter { $0["contact"] as? Bool == true }.map { try linkedStoryExpiringPeerId($0["id"]) })
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                    transaction.replaceContactPeerIds(contacts)
                })
            case "enqueue":
                let method = try linkedStoryExpiringRequired(action[1] as? String)
                let replies = try linkedStoryExpiringRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { try linkedStoryExpiringReply($0, group: nil) })
            case "hold":
                let method = try linkedStoryExpiringRequired(action[1] as? String)
                let name = try linkedStoryExpiringRequired(action[2] as? String)
                let group = DispatchGroup()
                group.enter()
                groups[name] = group
                network.enqueue(method, [try linkedStoryExpiringReply(action[3], group: group)])
            case "release":
                try linkedStoryExpiringRequired(groups.removeValue(forKey: try linkedStoryExpiringRequired(action[1] as? String))).leave()
            case "expiring":
                let name = try linkedStoryExpiringRequired(action[1] as? String)
                contexts[name] = PeerExpiringStoryListContext(account: account, peerId: try linkedStoryExpiringPeerId(action[2]))
            case "state":
                let context = try linkedStoryExpiringRequired(contexts[try linkedStoryExpiringRequired(action[1] as? String)])
                let wanted = try linkedStoryExpiringRequired(action[2] as? LinkedStoryExpiringFields)
                let state = try host.first(context.state |> filter { state in
                    if let count = wanted["count"] as? Int, count != state.items.count { return false }
                    if let loading = wanted["loading"] as? Bool, loading != state.isLoading { return false }
                    if let maxReadId = wanted["maxReadId"] as? Int32, maxReadId != state.maxReadId { return false }
                    return true
                })
                trace.append(linkedStoryExpiringState(state))
            case "drop":
                contexts.removeValue(forKey: try linkedStoryExpiringRequired(action[1] as? String))
            case "read":
                let peerId = try linkedStoryExpiringPeerId(action[1])
                let id = try linkedStoryExpiringRequired(action[2] as? Int32)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setPeerStoryState(peerId: peerId, state: Stories.PeerState(maxReadId: id).postboxRepresentation)
                })
            case "poll":
                let name = try linkedStoryExpiringRequired(action[1] as? String)
                let peerId = try linkedStoryExpiringPeerId(action[2])
                let options = try linkedStoryExpiringRequired(action[3] as? LinkedStoryExpiringFields)
                let reference = (options["referenceHash"] as? Int64).map { PeerReference.user(id: peerId.id._internalGetInt64Value(), accessHash: $0) }
                polls[name] = _internal_pollPeerStories(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId, peerReference: reference, stateManager: account.stateManager, retryingTransientErrors: options["retry"] as? Bool ?? false).start(completed: {
                    _ = finished.modify { $0.union([name]) }
                })
            case "finish":
                let name = try linkedStoryExpiringRequired(action[1] as? String)
                let deadline = Date().addingTimeInterval(20.0)
                while !finished.with({ $0.contains(name) }) && Date() < deadline {
                    linkedStoryExpiringPause(0.01)
                }
                trace.append(["finished", name, finished.with { $0.contains(name) }] as [Any])
            case "cancel":
                let name = try linkedStoryExpiringRequired(action[1] as? String)
                try linkedStoryExpiringRequired(polls.removeValue(forKey: name)).dispose()
                trace.append(["cancelled", name, finished.with { $0.contains(name) }] as [Any])
            case "sent":
                let method = try linkedStoryExpiringRequired(action[1] as? String)
                let count = try linkedStoryExpiringRequired(action[2] as? Int)
                let deadline = Date().addingTimeInterval(20.0)
                while network.payloads(method).count < count && Date() < deadline {
                    linkedStoryExpiringPause(0.01)
                }
                trace.append(["sent", network.payloads(method).count] as [Any])
            case "settle":
                linkedStoryExpiringPause(0.2)
            case "react":
                let peerId = try linkedStoryExpiringPeerId(action[1])
                let id = try linkedStoryExpiringRequired(action[2] as? Int32)
                let reaction = try linkedStoryExpiringRequired(action[3] as? String)
                disposables.append(_internal_setStoryReaction(account: account, peerId: peerId, id: id, reaction: .builtin(reaction)).start())
            case "stored":
                let peerId = try linkedStoryExpiringPeerId(action[1])
                trace.append(try host.first(account.postbox.transaction { transaction -> LinkedStoryExpiringFields in
                    [
                        "items": linkedStoryExpiringStored(transaction, peerId: peerId),
                        "maxReadId": linkedStoryExpiringOptional(transaction.getPeerStoryState(peerId: peerId)?.entry.get(Stories.PeerState.self)?.maxReadId)
                    ]
                }))
            case "feeds":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    [PostboxStorySubscriptionsKey.filtered, .hidden].map { key in
                        transaction.getAllStorySubscriptions(key: key).peerIds.map(linkedStoryExpiringPeerKey)
                    }
                }))
            case "clearFeeds":
                _ = try host.first(account.postbox.transaction { transaction in
                    for key in [PostboxStorySubscriptionsKey.filtered, .hidden] {
                        let (state, _) = transaction.getAllStorySubscriptions(key: key)
                        transaction.replaceAllStorySubscriptions(key: key, state: state, peerIds: [])
                    }
                })
            case "updates":
                if action.count > 1 {
                    let count = try linkedStoryExpiringRequired(action[1] as? Int)
                    let deadline = Date().addingTimeInterval(20.0)
                    while updates.with({ $0.count }) < count && Date() < deadline {
                        linkedStoryExpiringPause(0.01)
                    }
                } else {
                    linkedStoryExpiringPause(0.1)
                }
                trace.append(updates.swap([]))
            case "equality":
                let rows = try linkedStoryExpiringRequired(action[1] as? [LinkedStoryExpiringFields])
                let states = try rows.map(linkedStoryExpiringEqualityState)
                var results = states.map { states[0] == $0 }
                results.append(states[0] == states[0])
                trace.append(results)
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        var requests: LinkedStoryExpiringFields = [:]
        for method in try linkedStoryExpiringRequired(input["observe"] as? [String]) {
            requests[method] = network.payloads(method).map { Array($0) }
        }
        trace.append(requests)
    }
    return trace
}
#endif

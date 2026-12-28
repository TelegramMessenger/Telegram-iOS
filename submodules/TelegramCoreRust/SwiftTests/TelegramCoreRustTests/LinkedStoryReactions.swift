#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
import TelegramApi
@testable import TelegramCore

private typealias LinkedStoryReactionsFields = [String: Any]

private func linkedStoryReactionsRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryReactionsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryReactionsPeerId(_ value: Any?) throws -> PeerId {
    let parts = try linkedStoryReactionsRequired(value as? [Any])
    let kind = try linkedStoryReactionsRequired(parts[0] as? String)
    let id = try linkedStoryReactionsRequired(parts[1] as? Int64)
    let namespace = kind == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
    return PeerId(namespace: namespace, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStoryReactionsPeer(_ row: LinkedStoryReactionsFields, host: OfflineAccountCase) throws -> Peer {
    let id = try linkedStoryReactionsPeerId(row["id"])
    let raw = id.id._internalGetInt64Value()
    if id.namespace == Namespaces.Peer.CloudChannel {
        return TelegramChannel(id: id, accessHash: .personal(raw + 2000), title: "Channel", username: nil, photo: [], creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
    }
    if row["hashless"] as? Bool == true {
        return TelegramUser(id: id, accessHash: nil, firstName: "Fixture", lastName: nil, username: nil, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }
    return host.fixtureUser(raw)
}

private func linkedStoryReactionsReaction(_ value: Any?) throws -> MessageReaction.Reaction? {
    if value == nil || value is NSNull { return nil }
    if let id = value as? Int64 { return .custom(id) }
    let name = try linkedStoryReactionsRequired(value as? String)
    return name == "stars" ? .stars : .builtin(name)
}

private func linkedStoryReactionsName(_ value: MessageReaction.Reaction?) -> Any {
    switch value {
    case let .builtin(emoji): return emoji
    case let .custom(id): return id
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryReactionsViews(_ views: Stories.Item.Views?) -> Any {
    linkedStoryReactionsOptional(views.map { [$0.seenCount, $0.reactedCount, $0.reactions.map { [linkedStoryReactionsName($0.value), $0.count] as [Any] }] as [Any] })
}

private func linkedStoryReactionsViewsValue(_ value: Any?) throws -> Stories.Item.Views? {
    if value == nil || value is NSNull { return nil }
    let row = try linkedStoryReactionsRequired(value as? [Any])
    let reactions = try linkedStoryReactionsRequired(row[2] as? [[Any]]).map { entry in
        MessageReaction(value: try linkedStoryReactionsRequired(try linkedStoryReactionsReaction(entry[0])), count: try linkedStoryReactionsRequired(entry[1] as? Int32), chosenOrder: nil)
    }
    return Stories.Item.Views(seenCount: try linkedStoryReactionsRequired(row[0] as? Int), reactedCount: try linkedStoryReactionsRequired(row[1] as? Int), forwardCount: 0, seenPeerIds: [], reactions: reactions, hasList: false)
}

private func linkedStoryReactionsDescribe(_ value: Stories.StoredItem?) -> Any {
    switch value {
    case let .item(item): return [item.id, linkedStoryReactionsName(item.myReaction), linkedStoryReactionsViews(item.views)] as [Any]
    case let .placeholder(placeholder): return [placeholder.id, "placeholder"] as [Any]
    case nil: return NSNull()
    }
}

private func linkedStoryReactionsItem(_ row: LinkedStoryReactionsFields) throws -> Stories.StoredItem {
    let id = try linkedStoryReactionsRequired(row["id"] as? Int32)
    if row["placeholder"] as? Bool == true {
        return .placeholder(Stories.Placeholder(id: id, timestamp: 100, expirationTimestamp: 2_100_000_000, isCloseFriends: false, isLiveItem: false))
    }
    return .item(Stories.Item(
        id: id, timestamp: 100, expirationTimestamp: 2_100_000_000, media: nil, alternativeMediaList: [], mediaAreas: [], text: "seed", entities: [],
        views: try linkedStoryReactionsViewsValue(row["views"]), privacy: nil, isPinned: false, isExpired: false, isPublic: false, isCloseFriends: false,
        isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false,
        myReaction: try linkedStoryReactionsReaction(row["reaction"]), forwardInfo: nil, music: nil, authorId: nil, folderIds: nil
    ))
}

private func linkedStoryReactionsUpdates(_ updates: [InternalStoryUpdate]) -> [Any] {
    updates.map { value -> Any in
        switch value {
        case let .added(_, item): return ["added", linkedStoryReactionsDescribe(item)] as [Any]
        case let .deleted(_, id): return ["deleted", id] as [Any]
        case let .updateMyReaction(_, id, reaction): return ["reaction", id, linkedStoryReactionsName(reaction)] as [Any]
        default: return ["other"] as [Any]
        }
    }
}

private func linkedStoryReactionsStored(_ transaction: Transaction, peerId: PeerId, id: Int32) -> LinkedStoryReactionsFields {
    let entry = transaction.getStory(id: StoryId(peerId: peerId, id: id))
    let stored: Any
    if let entry, entry == CodableEntry(data: Data()) {
        stored = "missing"
    } else {
        stored = linkedStoryReactionsDescribe(entry?.get(Stories.StoredItem.self))
    }
    return [
        "listed": transaction.getStoryItems(peerId: peerId).map { linkedStoryReactionsDescribe($0.value.get(Stories.StoredItem.self)) },
        "stored": stored,
        "maxReadId": linkedStoryReactionsOptional(transaction.getPeerStoryState(peerId: peerId)?.entry.get(Stories.PeerState.self)?.maxReadId)
    ]
}

private func linkedStoryReactionsPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedStoryReactionsWait(_ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(20.0)
    while !condition() && Date() < deadline {
        linkedStoryReactionsPause(0.01)
    }
}

func observeLinkedStoryReactions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryReactionsRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        var groups: [String: DispatchGroup] = [:]
        var running: [String: Disposable] = [:]
        var lists: [String: PeerStoryListContext] = [:]
        let finished = Atomic<Set<String>>(value: [])
        let updates = Atomic<[Any]>(value: [])
        let subscription = account.stateManager.storyUpdates.start(next: { values in
            let rows = linkedStoryReactionsUpdates(values)
            _ = updates.modify { $0 + rows }
        })
        defer {
            subscription.dispose()
            for disposable in running.values { disposable.dispose() }
        }
        for action in actions {
            let operation = try linkedStoryReactionsRequired(action[0] as? String)
            switch operation {
            case "peers":
                let peers = try linkedStoryReactionsRequired(action[1] as? [LinkedStoryReactionsFields]).map { try linkedStoryReactionsPeer($0, host: host) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "seed":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let item = try linkedStoryReactionsItem(try linkedStoryReactionsRequired(action[2] as? LinkedStoryReactionsFields))
                let listed = try linkedStoryReactionsRequired(action[3] as? Bool)
                _ = try host.first(account.postbox.transaction { transaction in
                    guard let entry = CodableEntry(item) else { return }
                    if listed {
                        var entries = transaction.getStoryItems(peerId: peerId)
                        entries.append(StoryItemsTableEntry(value: entry, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: item.isCloseFriends, isLiveStream: item.isLiveStream))
                        transaction.setStoryItems(peerId: peerId, items: entries)
                    } else {
                        transaction.setStory(id: StoryId(peerId: peerId, id: item.id), value: entry)
                    }
                })
            case "apply":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let data = Data(try linkedStoryReactionsRequired(action[2] as? [UInt8]))
                let options = try linkedStoryReactionsRequired(action[3] as? LinkedStoryReactionsFields)
                let story = try linkedStoryReactionsRequired(Api.parse(TelegramApi.Buffer(data: data)) as? Api.StoryItem)
                var viewsOverride: Stories.Item.Views??
                if let value = options["views"] {
                    viewsOverride = .some(try linkedStoryReactionsViewsValue(value))
                }
                var reactionContext: StoryReactionContext?
                var request: StoryReactionContext.Request?
                if let pending = options["pending"] {
                    let context = StoryReactionContext()
                    let value = StoryReactionContext.Request(storyId: StoryId(peerId: peerId, id: story.id), reaction: try linkedStoryReactionsReaction(pending))
                    context.begin(value, previousReaction: nil)
                    reactionContext = context
                    request = value
                }
                let addToActive = options["addToActive"] as? Bool ?? true
                var result = try host.first(account.postbox.transaction { transaction -> LinkedStoryReactionsFields in
                    let applied = _internal_applyStoryUpdate(transaction: transaction, peerId: peerId, story: story, storyReactionContext: reactionContext, addToActive: addToActive, viewsOverride: viewsOverride)
                    var value = linkedStoryReactionsStored(transaction, peerId: peerId, id: story.id)
                    value["updates"] = linkedStoryReactionsUpdates(applied)
                    value["updatesViews"] = _internal_storyUpdatesViews(story)
                    return value
                })
                if let reactionContext, let request {
                    result["needsRefresh"] = linkedStoryReactionsOptional(reactionContext.finish(request, success: true)?.needsRefresh)
                }
                trace.append(result)
            case "local":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let id = try linkedStoryReactionsRequired(action[2] as? Int32)
                let reaction = try linkedStoryReactionsReaction(action[3])
                trace.append(try host.first(account.postbox.transaction { transaction -> Any in
                    linkedStoryReactionsDescribe(_internal_applyStoryReaction(transaction: transaction, peerId: peerId, id: id, reaction: reaction))
                }))
            case "list":
                let name = try linkedStoryReactionsRequired(action[1] as? String)
                lists[name] = PeerStoryListContext(account: account, peerId: try linkedStoryReactionsPeerId(action[2]), isArchived: false, folderId: nil)
            case "listState":
                let context = try linkedStoryReactionsRequired(lists.removeValue(forKey: try linkedStoryReactionsRequired(action[1] as? String)))
                let count = try linkedStoryReactionsRequired(action[2] as? Int)
                let state = try host.first(context.state |> filter { $0.items.count == count })
                trace.append(state.items.map { [$0.storyItem.id, linkedStoryReactionsName($0.storyItem.myReaction)] as [Any] })
            case "cachedListState":
                let context = PeerStoryListContext(account: account, peerId: try linkedStoryReactionsPeerId(action[1]), isArchived: false, folderId: nil)
                let state = try host.first(context.state |> filter { !$0.items.isEmpty })
                trace.append(state.items.map { [$0.storyItem.id, linkedStoryReactionsName($0.storyItem.myReaction)] as [Any] })
            case "enqueue":
                let method = try linkedStoryReactionsRequired(action[1] as? String)
                let replies = try linkedStoryReactionsRequired(action[2] as? [Any])
                network.enqueue(method, try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStoryReactionsRequired(reply as? [UInt8])))
                })
            case "hold":
                let method = try linkedStoryReactionsRequired(action[1] as? String)
                let name = try linkedStoryReactionsRequired(action[2] as? String)
                let group = DispatchGroup()
                group.enter()
                groups[name] = group
                network.enqueue(method, [.after(group, delay: .milliseconds(0), Data(try linkedStoryReactionsRequired(action[3] as? [UInt8])))])
            case "release":
                try linkedStoryReactionsRequired(groups.removeValue(forKey: try linkedStoryReactionsRequired(action[1] as? String))).leave()
            case "react":
                let name = try linkedStoryReactionsRequired(action[1] as? String)
                let peerId = try linkedStoryReactionsPeerId(action[2])
                let id = try linkedStoryReactionsRequired(action[3] as? Int32)
                let reaction = try linkedStoryReactionsReaction(action[4])
                var known: MessageReaction.Reaction??
                if action.count > 5 {
                    known = .some(try linkedStoryReactionsReaction(action[5]))
                }
                running[name] = _internal_setStoryReaction(account: account, peerId: peerId, id: id, reaction: reaction, knownPreviousReaction: known).start(completed: {
                    _ = finished.modify { $0.union([name]) }
                })
            case "finish":
                let name = try linkedStoryReactionsRequired(action[1] as? String)
                linkedStoryReactionsWait { finished.with { $0.contains(name) } }
                trace.append(finished.with { $0.contains(name) })
            case "finished":
                let name = try linkedStoryReactionsRequired(action[1] as? String)
                for _ in 0 ..< 3 {
                    network.enqueue("help.getNearestDc", [.error("FIXTURE_BARRIER")])
                    _ = try host.terminal(account.network.request(Api.functions.help.getNearestDc()))
                }
                trace.append(finished.with { $0.contains(name) })
            case "cancel":
                try linkedStoryReactionsRequired(running.removeValue(forKey: try linkedStoryReactionsRequired(action[1] as? String))).dispose()
            case "pending":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let id = try linkedStoryReactionsRequired(action[2] as? Int32)
                let storyId = StoryId(peerId: peerId, id: id)
                trace.append([account.storyReactionContext.isPending(storyId), account.storyReactionReconciliationContext.isPending(storyId)])
            case "stars":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let id = try linkedStoryReactionsRequired(action[2] as? Int32)
                let count = try linkedStoryReactionsRequired(action[3] as? Int)
                _ = try host.terminal(_internal_sendStoryStars(account: account, peerId: peerId, id: id, count: count))
            case "stored":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let id = try linkedStoryReactionsRequired(action[2] as? Int32)
                trace.append(try host.first(account.postbox.transaction { transaction in
                    linkedStoryReactionsStored(transaction, peerId: peerId, id: id)
                }))
            case "sent":
                let method = try linkedStoryReactionsRequired(action[1] as? String)
                let count = try linkedStoryReactionsRequired(action[2] as? Int)
                linkedStoryReactionsWait { network.payloads(method).count >= count }
                linkedStoryReactionsPause(0.2)
                trace.append(network.payloads(method).map { Array($0) })
            case "updates":
                if action.count > 1 {
                    let count = try linkedStoryReactionsRequired(action[1] as? Int)
                    linkedStoryReactionsWait { updates.with { $0.count } >= count }
                } else {
                    linkedStoryReactionsPause(0.1)
                }
                trace.append(updates.swap([]))
            case "reconciled":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let storyId = StoryId(peerId: peerId, id: try linkedStoryReactionsRequired(action[2] as? Int32))
                linkedStoryReactionsWait { !account.storyReactionReconciliationContext.isPending(storyId) }
            case "ordering":
                let peerId = try linkedStoryReactionsPeerId(action[1])
                let tag = StoryReactionRequestDependencyTag(storyId: StoryId(peerId: peerId, id: 1))
                trace.append([1, 2].map { tag.shouldDependOn(other: StoryReactionRequestDependencyTag(storyId: StoryId(peerId: peerId, id: $0))) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStorySubscriptionsFields = [String: Any]

private func linkedStorySubscriptionsRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStorySubscriptionsOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStorySubscriptionsPeerId(_ id: Int64) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id))
}

private func linkedStorySubscriptionsKey(_ value: Any?) throws -> PostboxStorySubscriptionsKey {
    try linkedStorySubscriptionsRequired(value as? Bool) ? .hidden : .filtered
}

private func linkedStorySubscriptionsFeed(_ transaction: Transaction, key: PostboxStorySubscriptionsKey) -> LinkedStorySubscriptionsFields {
    let (entry, peerIds) = transaction.getAllStorySubscriptions(key: key)
    let state = entry?.get(Stories.SubscriptionsState.self)
    return [
        "peers": peerIds.map { $0.id._internalGetInt64Value() },
        "state": linkedStorySubscriptionsOptional(state.map { [$0.opaqueState, $0.refreshId == 77, $0.hasMore] as [Any] })
    ]
}

private func linkedStorySubscriptionsViews(_ row: LinkedStorySubscriptionsFields, host: OfflineAccountCase) -> EngineStoryItem.Views {
    EngineStoryItem.Views(
        seenCount: row["seen"] as? Int ?? 1,
        reactedCount: row["reacted"] as? Int ?? 2,
        forwardCount: row["forwarded"] as? Int ?? 3,
        seenPeers: (row["peers"] as? [Int64] ?? [41]).map { EnginePeer(host.fixtureUser($0)) },
        reactions: (row["reaction"] as? String).map { [MessageReaction(value: .builtin($0), count: 1, chosenOrder: nil)] } ?? [],
        hasList: row["hasList"] as? Bool ?? false
    )
}

private func linkedStorySubscriptionsMedia(_ id: Int64) -> EngineMedia {
    EngineMedia(TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.CloudImage, id: id), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []))
}

private func linkedStorySubscriptionsItem(_ row: LinkedStorySubscriptionsFields, host: OfflineAccountCase) -> EngineStoryItem {
    let flag = { (name: String) -> Bool in row[name] as? Bool ?? false }
    let areas = (row["areas"] as? [String] ?? []).map { url in
        MediaArea.link(coordinates: MediaArea.Coordinates(x: 1.0, y: 2.0, width: 3.0, height: 4.0, rotation: 5.0, cornerRadius: nil), url: url)
    }
    let privacy = (row["privacy"] as? [Int64]).map { EngineStoryPrivacy(base: .contacts, additionallyIncludePeers: $0.map(linkedStorySubscriptionsPeerId)) }
    let forward = (row["forward"] as? String).map { EngineStoryItem.ForwardInfo.unknown(name: $0, isModified: false) }
    return EngineStoryItem(
        id: row["id"] as? Int32 ?? 1,
        timestamp: row["timestamp"] as? Int32 ?? 2,
        expirationTimestamp: row["expires"] as? Int32 ?? 3,
        media: linkedStorySubscriptionsMedia(row["media"] as? Int64 ?? 4),
        alternativeMediaList: (row["alternatives"] as? [Int64] ?? []).map(linkedStorySubscriptionsMedia),
        mediaAreas: areas,
        text: row["text"] as? String ?? "",
        entities: flag("bold") ? [MessageTextEntity(range: 0 ..< 1, type: .Bold)] : [],
        views: (row["views"] as? LinkedStorySubscriptionsFields).map { linkedStorySubscriptionsViews($0, host: host) },
        privacy: privacy,
        isPinned: flag("pinned"),
        isExpired: flag("expired"),
        isPublic: flag("public"),
        isPending: flag("pending"),
        isCloseFriends: flag("closeFriends"),
        isContacts: flag("contacts"),
        isSelectedContacts: flag("selected"),
        isForwardingDisabled: flag("protected"),
        isEdited: flag("edited"),
        isMy: flag("mine"),
        myReaction: (row["reaction"] as? String).map { .builtin($0) },
        forwardInfo: forward,
        music: (row["music"] as? Int64).map(linkedStorySubscriptionsMedia),
        author: (row["author"] as? Int64).map { EnginePeer(host.fixtureUser($0)) },
        folderIds: row["folders"] as? [Int64]
    )
}

private func linkedStorySubscriptionsPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

func observeLinkedStorySubscriptions(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStorySubscriptionsRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        var contexts: [String: StorySubscriptionsContext] = [:]
        for action in actions {
            let operation = try linkedStorySubscriptionsRequired(action[0] as? String)
            switch operation {
            case "users":
                try host.seedUsers(try linkedStorySubscriptionsRequired(action[1] as? [Int64]), in: account)
            case "saved":
                let key = try linkedStorySubscriptionsKey(action[1])
                let state = try (action[2] as? [Any]).map { parts in
                    CodableEntry(Stories.SubscriptionsState(opaqueState: try linkedStorySubscriptionsRequired(parts[0] as? String), refreshId: 77, hasMore: try linkedStorySubscriptionsRequired(parts[1] as? Bool)))
                } ?? nil
                let peers = try linkedStorySubscriptionsRequired(action[3] as? [Int64]).map(linkedStorySubscriptionsPeerId)
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.replaceAllStorySubscriptions(key: key, state: state, peerIds: peers)
                })
            case "seedStory":
                let peerId = linkedStorySubscriptionsPeerId(try linkedStorySubscriptionsRequired(action[1] as? Int64))
                let id = try linkedStorySubscriptionsRequired(action[2] as? Int32)
                let entry = try linkedStorySubscriptionsRequired(CodableEntry(Stories.StoredItem.placeholder(Stories.Placeholder(id: id, timestamp: 1, expirationTimestamp: 2000000000, isCloseFriends: false, isLiveItem: false))))
                _ = try host.first(account.postbox.transaction { transaction in
                    transaction.setStoryItems(peerId: peerId, items: [StoryItemsTableEntry(value: entry, id: id, expirationTimestamp: 2000000000, isCloseFriends: false, isLiveStream: false)])
                })
            case "context":
                let name = try linkedStorySubscriptionsRequired(action[1] as? String)
                contexts[name] = StorySubscriptionsContext(accountPeerId: account.peerId, postbox: account.postbox, network: account.network, isHidden: try linkedStorySubscriptionsRequired(action[2] as? Bool))
            case "loadMore":
                try linkedStorySubscriptionsRequired(contexts[try linkedStorySubscriptionsRequired(action[1] as? String)]).loadMore()
            case "enqueue":
                let replies = try linkedStorySubscriptionsRequired(action[1] as? [Any])
                network.enqueue("stories.getAllStories", try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStorySubscriptionsRequired(reply as? [UInt8])))
                })
            case "wait", "reached":
                let key = try linkedStorySubscriptionsKey(action[1])
                let cursor = try linkedStorySubscriptionsRequired(action[2] as? String)
                let view = PostboxViewKey.storiesState(key: .subscriptions(key))
                let found = try host.first(account.postbox.combinedView(keys: [view]) |> mapToSignal { views -> Signal<String, NoError> in
                    guard let state = (views.views[view] as? StoryStatesView)?.value?.get(Stories.SubscriptionsState.self), state.opaqueState == cursor else {
                        return .complete()
                    }
                    return .single(state.opaqueState)
                })
                _ = try host.first(account.postbox.transaction { _ in true })
                if operation == "wait" {
                    trace.append(found)
                }
            case "sent":
                let count = try linkedStorySubscriptionsRequired(action[1] as? Int)
                let deadline = Date().addingTimeInterval(20.0)
                while network.payloads("stories.getAllStories").count < count && Date() < deadline {
                    linkedStorySubscriptionsPause(0.01)
                }
                linkedStorySubscriptionsPause(0.2)
                trace.append(["sent", network.payloads("stories.getAllStories").count] as [Any])
            case "feeds":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    [linkedStorySubscriptionsFeed(transaction, key: .filtered), linkedStorySubscriptionsFeed(transaction, key: .hidden)]
                }))
            case "stories":
                let peerId = linkedStorySubscriptionsPeerId(try linkedStorySubscriptionsRequired(action[1] as? Int64))
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let items = transaction.getStoryItems(peerId: peerId).map { row -> Any in
                        switch row.value.get(Stories.StoredItem.self) {
                        case let .item(item): return [item.id, item.text] as [Any]
                        case let .placeholder(placeholder): return [placeholder.id] as [Any]
                        case nil: return "undecodable"
                        }
                    }
                    return [items, linkedStorySubscriptionsOptional(transaction.getPeerStoryState(peerId: peerId)?.entry.get(Stories.PeerState.self)?.maxReadId)]
                }))
            case "stealth":
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    let state = _internal_getStoryConfigurationState(transaction: transaction).stealthModeState
                    return [linkedStorySubscriptionsOptional(state.activeUntilTimestamp), linkedStorySubscriptionsOptional(state.cooldownUntilTimestamp)]
                }))
            case "equality":
                let rows = try linkedStorySubscriptionsRequired(action[1] as? [LinkedStorySubscriptionsFields])
                let items = rows.map { linkedStorySubscriptionsItem($0, host: host) }
                trace.append(items.map { items[0] == $0 })
            case "viewEquality":
                let rows = try linkedStorySubscriptionsRequired(action[1] as? [LinkedStorySubscriptionsFields])
                let views = rows.map { linkedStorySubscriptionsViews($0, host: host) }
                trace.append(views.map { views[0] == $0 })
            case "payloads":
                trace.append(network.payloads("stories.getAllStories").map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

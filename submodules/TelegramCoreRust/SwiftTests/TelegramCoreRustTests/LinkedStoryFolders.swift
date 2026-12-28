#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryFoldersFields = [String: Any]

private func linkedStoryFoldersRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryFoldersOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private let linkedStoryFoldersOwner = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(7))

private func linkedStoryFoldersCacheId(_ value: Any?) throws -> ItemCacheEntryId {
    let parts = try linkedStoryFoldersRequired(value as? [Any])
    let album = parts[1] as? Int64
    let key = ValueBoxKey(length: album == nil ? 9 : 17)
    key.setInt64(0, value: linkedStoryFoldersOwner.toInt64())
    key.setInt8(8, value: try linkedStoryFoldersRequired(parts[0] as? Int8))
    if let album { key.setInt64(9, value: album) }
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerStoryListHeads, key: key)
}

private func linkedStoryFoldersViews(_ seen: Int, peers: [PeerId] = []) -> Stories.Item.Views {
    Stories.Item.Views(seenCount: seen, reactedCount: 0, forwardCount: 0, seenPeerIds: peers, reactions: [], hasList: false)
}

private func linkedStoryFoldersItem(_ row: LinkedStoryFoldersFields) throws -> Stories.Item {
    let id = try linkedStoryFoldersRequired(row["id"] as? Int32)
    let seenPeers = (row["seenPeers"] as? [Int64] ?? []).map { PeerId($0) }
    return Stories.Item(
        id: id, timestamp: 100 + id, expirationTimestamp: 2_100_000_000, media: TelegramMediaUnsupported(), alternativeMediaList: [], mediaAreas: [], text: "t", entities: [],
        views: (row["seen"] as? Int).map { linkedStoryFoldersViews($0, peers: seenPeers) },
        privacy: nil, isPinned: row["pinned"] as? Bool ?? false, isExpired: false, isPublic: false, isCloseFriends: false, isContacts: false,
        isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil,
        forwardInfo: (row["forward"] as? Int64).map { .known(peerId: PeerId($0), storyId: 1, isModified: false) },
        music: nil, authorId: (row["author"] as? Int64).map { PeerId($0) }, folderIds: row["folders"] as? [Int64]
    )
}

private func linkedStoryFoldersSummary(_ value: Stories.StoredItem?) -> Any {
    switch value {
    case let .item(item): return [item.id, linkedStoryFoldersOptional(item.views?.seenCount)] as [Any]
    case let .placeholder(placeholder): return [placeholder.id, "placeholder"] as [Any]
    case nil: return NSNull()
    }
}

private func linkedStoryFoldersState(_ state: PeerStoryListContext.State) -> LinkedStoryFoldersFields {
    [
        "items": state.items.map { item -> Any in
            let story = item.storyItem
            let forward: Any
            if case let .known(peer, _, _) = story.forwardInfo { forward = peer.id.toInt64() } else { forward = NSNull() }
            return [
                story.id,
                linkedStoryFoldersOptional(story.folderIds),
                linkedStoryFoldersOptional(story.views.map { $0.seenPeers.map { $0.id.toInt64() } }),
                forward,
                linkedStoryFoldersOptional(story.author?.id.toInt64())
            ] as [Any]
        },
        "total": state.totalCount,
        "pinned": state.pinnedIds,
        "folders": state.availableFolders.map { [$0.id, $0.title] as [Any] },
        "cached": state.isCached,
        "hasCache": state.hasCache
    ]
}

private func linkedStoryFoldersPreview(_ item: EngineStoryItem) -> Any {
    let forward: Any
    if case let .known(peer, _, _) = item.forwardInfo { forward = peer.id.toInt64() } else { forward = NSNull() }
    var unsupported = false
    if case .unsupported = item.media { unsupported = true }
    return [
        "id": item.id,
        "unsupported": unsupported,
        "seen": linkedStoryFoldersOptional(item.views.map { [$0.seenCount, $0.seenPeers.map { $0.id.toInt64() }] as [Any] }),
        "privacy": linkedStoryFoldersOptional(item.privacy.map { [Int($0.base.rawValue), $0.additionallyIncludePeers.map { $0.toInt64() }] as [Any] }),
        "forward": forward,
        "author": linkedStoryFoldersOptional(item.author?.id.toInt64()),
        "folders": linkedStoryFoldersOptional(item.folderIds),
        "pinned": item.isPinned,
        "pending": item.isPending
    ] as LinkedStoryFoldersFields
}

private func linkedStoryFoldersUpdate(_ row: LinkedStoryFoldersFields) throws -> InternalStoryUpdate {
    let owner = linkedStoryFoldersOwner
    switch try linkedStoryFoldersRequired(row["op"] as? String) {
    case "added":
        return .added(peerId: owner, item: .item(try linkedStoryFoldersItem(try linkedStoryFoldersRequired(row["item"] as? LinkedStoryFoldersFields))))
    case "deleted":
        return .deleted(peerId: owner, id: try linkedStoryFoldersRequired(row["id"] as? Int32))
    case "pins":
        return .updatePinnedToTopList(peerId: owner, ids: try linkedStoryFoldersRequired(row["ids"] as? [Int32]))
    case "albumOrder":
        return .updateAlbumOrder(peerId: owner, albumId: try linkedStoryFoldersRequired(row["album"] as? Int64))
    case "membership":
        return .updateAlbumMembership(peerId: owner, albumId: try linkedStoryFoldersRequired(row["album"] as? Int64), added: try linkedStoryFoldersRequired(row["added"] as? [Int32]), removed: try linkedStoryFoldersRequired(row["removed"] as? [Int32]))
    default:
        throw CocoaError(.featureUnsupported)
    }
}

private func linkedStoryFoldersPause(_ seconds: Double) {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end {
        RunLoop.current.run(until: Date().addingTimeInterval(0.01))
    }
}

private func linkedStoryFoldersRenameWithGatedReply(
    id: Int64, title: String, reply: Data, release: Bool, cacheId: ItemCacheEntryId,
    account: Account, network: ScriptedEngine, host: OfflineAccountCase
) throws -> LinkedStoryFoldersFields {
    let method = "stories.updateAlbum"
    let before = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId)?.data })
    let gate = DispatchGroup()
    gate.enter()
    var replyHeld = true
    defer { if replyHeld { gate.leave() } }
    let requested = ValuePromise(false)
    network.route(method) { _ in
        Queue.mainQueue().justDispatch { requested.set(true) }
        return .after(gate, delay: .nanoseconds(0), reply)
    }

    var context: PeerStoryListContext? = PeerStoryListContext(account: account, peerId: linkedStoryFoldersOwner, isArchived: false, folderId: nil)
    weak var owner = context
    let callbacks = Atomic<[Bool]>(value: [])
    let request = context!.renameFolder(id: id, title: title) { success in
        _ = callbacks.modify { $0 + [success] }
    }
    defer { request.dispose() }
    _ = try host.first(requested.get() |> filter { $0 })
    if release { context = nil }
    let ownerWhileGated = owner != nil
    let callbacksWhileGated = callbacks.with { $0 }
    replyHeld = false
    gate.leave()

    let key = PostboxViewKey.cachedItem(cacheId)
    _ = try host.first(account.postbox.combinedView(keys: [key]) |> filter { views in
        (views.views[key] as? CachedItemView)?.value?.data != before
    })
    let after = try host.first(account.postbox.transaction { $0.retrieveItemCacheEntry(id: cacheId)?.data } |> deliverOnMainQueue)
    let result: LinkedStoryFoldersFields = [
        "ownerWhileGated": ownerWhileGated,
        "callbacksWhileGated": callbacksWhileGated,
        "callbacks": callbacks.with { $0 },
        "before": linkedStoryFoldersOptional(before.map { Array($0) }),
        "after": linkedStoryFoldersOptional(after.map { Array($0) }),
        "requests": network.payloads(method).map { Array($0) }
    ]
    withExtendedLifetime(context) {}
    return result
}

func observeLinkedStoryFolders(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let actions = try linkedStoryFoldersRequired(input["actions"] as? [[Any]])
    var trace: [Any] = []
    try host.withAccount { account, network in
        var contexts: [String: PeerStoryListContext] = [:]
        var disposables: [Disposable] = []
        defer { for disposable in disposables { disposable.dispose() } }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for action in actions {
            let operation = try linkedStoryFoldersRequired(action[0] as? String)
            switch operation {
            case "users":
                let users = try linkedStoryFoldersRequired(action[1] as? [Int64])
                try host.seedUsers(users, in: account)
            case "head":
                let cacheId = try linkedStoryFoldersCacheId(action[1])
                let data = Data(try linkedStoryFoldersRequired(action[2] as? [UInt8]))
                _ = try transaction { $0.putItemCacheEntry(id: cacheId, entry: CodableEntry(data: data)) }
            case "read":
                let ids = try linkedStoryFoldersRequired(action[1] as? [Any]).map(linkedStoryFoldersCacheId)
                trace.append(try transaction { value in
                    ids.map { linkedStoryFoldersOptional(value.retrieveItemCacheEntry(id: $0).map { Array($0.data) }) }
                })
            case "update":
                let item = try linkedStoryFoldersItem(try linkedStoryFoldersRequired(action[1] as? LinkedStoryFoldersFields))
                _ = try transaction { _internal_updateStoryListCacheItem(transaction: $0, peerId: linkedStoryFoldersOwner, item: item) }
            case "remove":
                let ids = try linkedStoryFoldersRequired(action[1] as? [Int32])
                _ = try transaction { value in
                    if ids.count == 1 {
                        _internal_removeStoryFromListCaches(transaction: value, peerId: linkedStoryFoldersOwner, id: ids[0])
                    } else {
                        _internal_removeStoriesFromListCaches(transaction: value, peerId: linkedStoryFoldersOwner, ids: Set(ids))
                    }
                }
            case "cached":
                let id = try linkedStoryFoldersRequired(action[1] as? Int32)
                trace.append(try transaction { value -> Any in
                    linkedStoryFoldersSummary(_internal_cachedStoryItemValue(transaction: value, peerId: linkedStoryFoldersOwner, id: id).map { .item($0) })
                })
            case "snapshot":
                let id = try linkedStoryFoldersRequired(action[1] as? Int32)
                let keys = try linkedStoryFoldersRequired(action[2] as? [Any]).map(linkedStoryFoldersCacheId)
                trace.append(try transaction { value -> Any in
                    let snapshot = _internal_storyListCacheSnapshot(transaction: value, peerId: linkedStoryFoldersOwner, id: id)
                    return [snapshot.count, keys.map { linkedStoryFoldersOptional(snapshot[$0]?.map { linkedStoryFoldersSummary($0) }) }] as [Any]
                })
            case "views":
                let rows = try linkedStoryFoldersRequired(action[1] as? [[Any]])
                var views: [Int32: Stories.Item.Views] = [:]
                for row in rows {
                    views[try linkedStoryFoldersRequired(row[0] as? Int32)] = linkedStoryFoldersViews(try linkedStoryFoldersRequired(row[1] as? Int))
                }
                _ = try transaction { _internal_applyStoryViews(transaction: $0, peerId: linkedStoryFoldersOwner, views: views) }
            case "list":
                let rows = try linkedStoryFoldersRequired(action[1] as? [LinkedStoryFoldersFields])
                let items = try rows.map { row -> Stories.StoredItem in
                    if row["placeholder"] as? Bool == true {
                        return .placeholder(Stories.Placeholder(id: try linkedStoryFoldersRequired(row["id"] as? Int32), timestamp: 1, expirationTimestamp: 2_100_000_000, isCloseFriends: false, isLiveItem: false))
                    }
                    return .item(try linkedStoryFoldersItem(row))
                }
                _ = try transaction { value in
                    value.setStoryItems(peerId: linkedStoryFoldersOwner, items: items.compactMap { item in
                        CodableEntry(item).map { StoryItemsTableEntry(value: $0, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: item.isCloseFriends, isLiveStream: item.isLiveStream) }
                    })
                }
            case "store":
                let item = try linkedStoryFoldersItem(try linkedStoryFoldersRequired(action[1] as? LinkedStoryFoldersFields))
                _ = try transaction { value in
                    if let entry = CodableEntry(Stories.StoredItem.item(item)) {
                        value.setStory(id: StoryId(peerId: linkedStoryFoldersOwner, id: item.id), value: entry)
                    }
                }
            case "stories":
                let ids = try linkedStoryFoldersRequired(action[1] as? [Int32])
                trace.append(try transaction { value -> Any in
                    [
                        value.getStoryItems(peerId: linkedStoryFoldersOwner).map { linkedStoryFoldersSummary($0.value.get(Stories.StoredItem.self)) },
                        ids.map { linkedStoryFoldersSummary(value.getStory(id: StoryId(peerId: linkedStoryFoldersOwner, id: $0))?.get(Stories.StoredItem.self)) }
                    ] as [Any]
                })
            case "previews":
                let peerId = PeerId(try linkedStoryFoldersRequired(action[1] as? Int64))
                let result = try host.first(PeerStoryListContext.folderPreviews(peerId: peerId, account: account))
                var reference: Any = NSNull()
                if case let .user(id, accessHash) = result.peer { reference = [id, accessHash] }
                trace.append([reference, result.1.map { row -> Any in
                    [row.folder.id, row.folder.title, linkedStoryFoldersOptional(row.item.map(linkedStoryFoldersPreview))] as [Any]
                }] as [Any])
            case "folderState":
                let id = try linkedStoryFoldersRequired(action[1] as? Int64)
                let result = try host.first(PeerStoryListContext.cachedFolderState(peerId: linkedStoryFoldersOwner, account: account, folderId: id))
                trace.append(linkedStoryFoldersOptional(result.map { [$0.count, $0.ids] as [Any] }))
            case "createFolder":
                let peerId = PeerId(try linkedStoryFoldersRequired(action[1] as? Int64))
                let title = try linkedStoryFoldersRequired(action[2] as? String)
                trace.append(try host.first(Signal<Any, NoError> { subscriber in
                    PeerStoryListContext.addFolderExternal(account: account, peerId: peerId, title: title, completion: { id in
                        subscriber.putNext(linkedStoryFoldersOptional(id))
                        subscriber.putCompletion()
                    })
                }))
            case "renameWithGatedReply":
                trace.append(try linkedStoryFoldersRenameWithGatedReply(
                    id: linkedStoryFoldersRequired(action[1] as? Int64),
                    title: linkedStoryFoldersRequired(action[2] as? String),
                    reply: Data(linkedStoryFoldersRequired(action[3] as? [UInt8])),
                    release: linkedStoryFoldersRequired(action[4] as? Bool),
                    cacheId: linkedStoryFoldersCacheId(action[5]),
                    account: account, network: network, host: host
                ))
            case "orderItems":
                let context = try linkedStoryFoldersRequired(contexts[try linkedStoryFoldersRequired(action[1] as? String)])
                let ids = try linkedStoryFoldersRequired(action[2] as? [Int32])
                trace.append(try host.first(Signal<Bool, NoError> { subscriber in
                    context.reorderItemsInFolder(itemIds: ids) { success in
                        subscriber.putNext(success)
                        subscriber.putCompletion()
                    }
                }))
            case "payloads":
                trace.append(network.payloads(try linkedStoryFoldersRequired(action[1] as? String)).map { Array($0) })
            case "enqueue":
                let replies = try linkedStoryFoldersRequired(action[2] as? [Any])
                network.enqueue(try linkedStoryFoldersRequired(action[1] as? String), try replies.map { reply in
                    if let error = reply as? String { return .error(error) }
                    return .value(Data(try linkedStoryFoldersRequired(reply as? [UInt8])))
                })
            case "open":
                let name = try linkedStoryFoldersRequired(action[1] as? String)
                contexts[name] = PeerStoryListContext(account: account, peerId: linkedStoryFoldersOwner, isArchived: try linkedStoryFoldersRequired(action[2] as? Bool), folderId: action[3] as? Int64)
            case "state":
                let context = try linkedStoryFoldersRequired(contexts[try linkedStoryFoldersRequired(action[1] as? String)])
                linkedStoryFoldersPause(0.1)
                trace.append(linkedStoryFoldersState(try host.first(context.state)))
            case "close":
                contexts.removeValue(forKey: try linkedStoryFoldersRequired(action[1] as? String))
                linkedStoryFoldersPause(0.1)
            case "inject":
                account.stateManager.injectStoryUpdates(updates: try linkedStoryFoldersRequired(action[1] as? [LinkedStoryFoldersFields]).map(linkedStoryFoldersUpdate))
            case "sent":
                let method = try linkedStoryFoldersRequired(action[1] as? String)
                let count = try linkedStoryFoldersRequired(action[2] as? Int)
                let deadline = Date().addingTimeInterval(20.0)
                while network.payloads(method).count < count && Date() < deadline {
                    linkedStoryFoldersPause(0.01)
                }
                linkedStoryFoldersPause(0.1)
                trace.append(network.payloads(method).map { Array($0) })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

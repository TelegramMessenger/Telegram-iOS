#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any { value ?? NSNull() }

private func peerId(_ value: Any) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func integer(_ value: Any) -> Int32 { (value as! NSNumber).int32Value }

private func emoji(_ value: MessageReaction.Reaction?) -> Any {
    guard let value = value, case let .builtin(string) = value else { return NSNull() }
    return string
}

private func engineItem(_ id: Int32, pending: Bool) -> EngineStoryItem {
    EngineStoryItem(id: id, timestamp: 100, expirationTimestamp: 2_100_000_000, media: EngineMedia(TelegramMediaUnsupported()), alternativeMediaList: [], mediaAreas: [], text: "", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: false, isPending: pending, isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false, isMy: false, myReaction: nil, forwardInfo: nil, music: nil, author: nil, folderIds: nil)
}

private func summary(_ state: StoryListContextState) -> [String: Any] {
    [
        "items": state.items.map { item in
            [item.storyItem.id, optional(item.peer?.id.id._internalGetInt64Value()), optional(item.storyItem.folderIds), emoji(item.storyItem.myReaction), optional(item.storyItem.views?.seenCount), item.storyItem.timestamp] as [Any]
        },
        "total": state.totalCount,
        "pinned": state.pinnedIds,
        "folders": state.availableFolders.map { [$0.id, $0.title] as [Any] },
        "more": state.loadMoreToken != nil,
        "loading": state.isLoading,
        "cached": state.isCached,
        "files": state.allEntityFiles.keys.map { $0.id }.sorted()
    ]
}

private func spin(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20.0)
    while !condition() {
        guard Date() < deadline else { return false }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return true
}

private func cacheId(_ peer: PeerId, _ folder: Any) -> ItemCacheEntryId {
    let folderId = (folder as? NSNumber)?.int64Value
    let key = ValueBoxKey(length: folderId == nil ? 9 : 17)
    key.setInt64(0, value: peer.toInt64())
    key.setInt8(8, value: 0)
    if let folderId { key.setInt64(9, value: folderId) }
    return ItemCacheEntryId(collectionId: Namespaces.CachedItemCollection.cachedPeerStoryListHeads, key: key)
}

private func observeDelivery(_ early: Bool, _ id: Int) -> [[Any]] {
    let list = Queue(name: "story.list")
    let source = Queue(name: "story.read")
    var events: [[Any]] = []
    var pending: (() -> Void)?
    var subscription: Disposable?
    list.sync {
        subscription = storyListReadAfterInitialization(ValuePromise(true), queue: list) {
            Signal<Int, NoError> { subscriber in
                let send = {
                    events.append(["read", source.isCurrent(), list.isCurrent()])
                    subscriber.putNext(id)
                    subscriber.putCompletion()
                }
                if early { source.sync(send) } else { pending = send }
                return EmptyDisposable
            }
        }.start(next: { events.append([$0, list.isCurrent()]) }, completed: { events.append(["done", list.isCurrent()]) })
        events.append(["subscribed"])
    }
    if let pending { source.sync(pending) }
    list.sync { subscription?.dispose() }
    return events
}

func observeLinkedStoryMoreLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        var lists: [String: StoryListContext] = [:]
        var states: [String: StoryListContextState] = [:]
        var disposables: [Disposable] = []
        var groups: [String: DispatchGroup] = [:]
        defer {
            for disposable in disposables { disposable.dispose() }
            for group in groups.values { group.leave() }
            lists.removeAll()
        }
        func observe(_ name: String, _ list: StoryListContext) {
            lists[name] = list
            disposables.append((list.state |> deliverOnMainQueue).start(next: { states[name] = $0 }))
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        func flag(_ signal: (@escaping (Bool) -> Void) -> Disposable) -> Any {
            let result = Atomic<Bool?>(value: nil)
            disposables.append(signal { value in _ = result.swap(value) })
            _ = spin { result.with { $0 } != nil }
            return optional(result.with { $0 })
        }
        for action in input["actions"] as! [[Any]] {
            let name = action.count > 1 ? action[1] as? String ?? "" : ""
            switch action[0] as! String {
            case "readDelivery":
                trace.append(observeDelivery(action[1] as! Bool, action[2] as! Int))
            case "users":
                try host.seedUsers((action[1] as! [NSNumber]).map { $0.int64Value }, in: account)
            case "route":
                let reply = Data(action[2] as! [UInt8])
                network.route(name, { _ in .value(reply) })
            case "enqueue":
                network.enqueue(name, (action[2] as! [Any]).map { value in
                    if let error = value as? [Any], error.count == 2, error[1] is String { return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String) }
                    return .value(Data(value as! [UInt8]))
                })
            case "gate":
                let group = DispatchGroup()
                group.enter()
                let gateName = action.count > 3 ? action[3] as! String : name
                groups[gateName] = group
                network.enqueue(name, [.after(group, delay: .milliseconds(0), Data(action[2] as! [UInt8]))])
            case "open":
                groups.removeValue(forKey: name)!.leave()
            case "sent":
                guard spin({ network.payloads(name).count >= action[2] as! Int }) else {
                    throw NSError(domain: "story_more_lists", code: 2, userInfo: [NSLocalizedDescriptionKey: "Timed out at \(action), sent \(network.payloads(name).count)"])
                }
                trace.append(network.payloads(name).map { Array($0) })
            case "list":
                observe(name, PeerStoryListContext(account: account, peerId: peerId(action[2]), isArchived: false, folderId: (action[3] as? NSNumber)?.int64Value))
            case "search":
                let source: SearchStoryListContext.Source
                switch action[2] as! String {
                case "hashtag":
                    source = .hashtag((action[3] as? NSNumber).map { peerId($0) }, "#tag")
                default:
                    source = .mediaArea(.reaction(coordinates: MediaArea.Coordinates(x: 1.0, y: 2.0, width: 3.0, height: 4.0, rotation: 5.0, cornerRadius: nil), reaction: .custom(77), flags: []))
                }
                observe(name, SearchStoryListContext(account: account, source: source))
            case "loadMore":
                if action.count > 2 {
                    let done = Atomic<Bool>(value: false)
                    lists[name]!.loadMore(completion: { _ = done.swap(true) })
                    trace.append(spin { done.with { $0 } })
                } else {
                    lists[name]!.loadMore(completion: nil)
                }
            case "wait":
                let key = action[2] as! String
                let expected = action[3] as AnyObject
                guard spin({ states[name].map { (summary($0)[key] as AnyObject).isEqual(expected) } ?? false }) else {
                    throw NSError(domain: "story_more_lists", code: 3, userInfo: [NSLocalizedDescriptionKey: "Timed out at \(action), observed \(optional(states[name].map(summary)))"])
                }
                trace.append(optional(states[name].map(summary)))
            case "addFolder":
                let items = (action[3] as! [[Any]]).map { engineItem(integer($0[0]), pending: $0[1] as! Bool) }
                let result = Atomic<Any?>(value: nil)
                disposables.append((lists[name] as! PeerStoryListContext).addFolder(title: action[2] as! String, items: items, completion: { id in
                    _ = result.swap(optional(id))
                }))
                _ = spin { result.with { $0 } != nil }
                trace.append(optional(result.with { $0 }))
            case "rename":
                trace.append(flag { (lists[name] as! PeerStoryListContext).renameFolder(id: (action[2] as! NSNumber).int64Value, title: action[3] as! String, completion: $0) })
            case "removeFolder":
                trace.append(flag { (lists[name] as! PeerStoryListContext).removeFolder(id: (action[2] as! NSNumber).int64Value, completion: $0) })
            case "reorder":
                trace.append(flag { (lists[name] as! PeerStoryListContext).reorderFolders(ids: (action[2] as! [NSNumber]).map { $0.int64Value }, completion: $0) })
            case "updateStories":
                let added = (action[3] as! [NSNumber]).map { engineItem($0.int32Value, pending: false) }
                let removed = (action[4] as! [NSNumber]).map { $0.int32Value }
                trace.append(flag { (lists[name] as! PeerStoryListContext).updateFolderStories(id: (action[2] as! NSNumber).int64Value, added: added, removed: removed, completion: $0) })
            case "poll":
                let finished = Atomic<Bool>(value: false)
                disposables.append(_internal_pollPeerStories(postbox: account.postbox, network: account.network, accountPeerId: account.peerId, peerId: peerId(action[1])).start(completed: { _ = finished.swap(true) }))
                trace.append(spin { finished.with { $0 } })
            case "stored":
                let peer = peerId(action[1])
                trace.append(try transaction { value in
                    value.getStoryItems(peerId: peer).map { entry -> [Any] in
                        var listed: Any = NSNull()
                        if case let .item(item)? = entry.value.get(Stories.StoredItem.self) { listed = optional(item.folderIds) }
                        var individual: Any = NSNull()
                        if case let .item(item)? = value.getStory(id: StoryId(peerId: peer, id: entry.id))?.get(Stories.StoredItem.self) { individual = optional(item.folderIds) }
                        return [entry.id, listed, individual]
                    }
                })
            case "media":
                let id = (action[1] as! NSNumber).int64Value
                let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/webm", size: nil, attributes: [], alternativeRepresentations: [])
                _ = try transaction { $0.storeMediaIfNotPresent(media: file) }
            case "inject":
                account.stateManager.injectStoryUpdates(updates: (action[1] as! [[Any]]).map { update -> InternalStoryUpdate in
                    switch update[0] as! String {
                    case "read":
                        return .read(peerId: peerId(update[1]), maxId: integer(update[2]))
                    case "reaction":
                        return .updateMyReaction(peerId: peerId(update[1]), id: integer(update[2]), reaction: .builtin(update[3] as! String))
                    case "views":
                        return .updateViews(peerId: peerId(update[1]), views: [integer(update[2]): Stories.Item.Views(seenCount: update[3] as! Int, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], hasList: false)])
                    default:
                        return .deleted(peerId: peerId(update[1]), id: integer(update[2]))
                    }
                })
            case "keep":
                states[action[2] as! String] = states[name]
            case "compare":
                let first = states[name]!.items
                let second = states[action[2] as! String]!.items
                trace.append(zip(first, second).map { $0 == $1 })
                let item = first[0]
                let user = EnginePeer(host.fixtureUser(41))
                let withPeer = StoryListContextState.Item(id: item.id, storyItem: item.storyItem, peer: user)
                let other = StoryListContextState.Item(id: item.id, storyItem: item.storyItem, peer: EnginePeer(host.fixtureUser(42)))
                trace.append([item == withPeer, withPeer == other, withPeer == StoryListContextState.Item(id: item.id, storyItem: item.storyItem, peer: user)])
            case "cache":
                let id = cacheId(peerId(action[1]), action[2])
                trace.append(try transaction { value in optional(value.retrieveItemCacheEntry(id: id).map { Array($0.data) }) })
            case "putCache":
                let id = cacheId(peerId(action[1]), action[2])
                let data = Data(action[3] as! [UInt8])
                _ = try transaction { $0.putItemCacheEntry(id: id, entry: CodableEntry(data: data)) }
            default:
                throw NSError(domain: "story_more_lists", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown action \(action[0])"])
            }
        }
    }
    return trace
}
#endif

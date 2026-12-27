#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias LinkedStoryListFields = [String: Any]

private func linkedStoryListRequired<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func linkedStoryListOptional<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func linkedStoryListReaction(_ reaction: MessageReaction.Reaction?) -> Any {
    switch reaction {
    case let .builtin(value): return ["builtin": value]
    case let .custom(id): return ["custom": id]
    case .stars: return "stars"
    case nil: return NSNull()
    }
}

private func linkedStoryListItem(_ item: StoryListContextState.Item) -> LinkedStoryListFields {
    let story = item.storyItem
    let views = story.views.map { value -> LinkedStoryListFields in
        ["seen": value.seenCount, "reacted": value.reactedCount, "forwarded": value.forwardCount,
         "peers": value.seenPeers.map { $0.id.toInt64() }, "hasList": value.hasList]
    }
    return ["id": item.id.id, "peer": item.id.peerId.toInt64(), "text": story.text, "date": story.timestamp,
            "folders": linkedStoryListOptional(story.folderIds), "reaction": linkedStoryListReaction(story.myReaction),
            "views": linkedStoryListOptional(views)]
}

private func linkedStoryListState(_ state: StoryListContextState) -> LinkedStoryListFields {
    ["items": state.items.map(linkedStoryListItem), "pinned": state.pinnedIds, "total": state.totalCount,
     "folders": state.availableFolders.map { ["id": $0.id, "title": $0.title] as LinkedStoryListFields },
     "cursor": linkedStoryListOptional(state.loadMoreToken?.base), "cached": state.isCached,
     "hasCache": state.hasCache, "cacheRead": state.isCacheRead, "loading": state.isLoading]
}

private func linkedStoryListAwait(_ context: StoryListContext, conditions: LinkedStoryListFields, host: OfflineAccountCase) throws -> StoryListContextState {
    try host.first(context.state |> filter { state in
        if let loading = conditions["loading"] as? Bool, loading != state.isLoading { return false }
        if let cached = conditions["cached"] as? Bool, cached != state.isCached { return false }
        if let hasCache = conditions["hasCache"] as? Bool, hasCache != state.hasCache { return false }
        if let pinned = conditions["pinned"] as? [Int32], pinned != state.pinnedIds { return false }
        if let total = conditions["total"] as? Int, total != state.totalCount { return false }
        if let firstId = conditions["firstId"] as? Int32, firstId != state.items.first?.id.id { return false }
        if let folders = conditions["firstFolders"] as? [Int64], folders != state.items.first?.storyItem.folderIds { return false }
        return true
    })
}

private func linkedStoryListCallback<T>(_ host: OfflineAccountCase, _ start: @escaping (@escaping (T) -> Void) -> Disposable) throws -> T {
    try host.first(Signal<T, NoError> { subscriber in
        start { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
    })
}

private func linkedStoryListUpdate(_ input: LinkedStoryListFields, saved: [String: EngineStoryItem]) throws -> InternalStoryUpdate {
    let operation = try linkedStoryListRequired(input["op"] as? String)
    let peer = PeerId(try linkedStoryListRequired(input["peer"] as? Int64))
    switch operation {
    case "added":
        let name = try linkedStoryListRequired(input["saved"] as? String)
        let item = try linkedStoryListRequired(saved[name])
        return .added(peerId: peer, item: .item(item.asStoryItem()))
    case "deleted":
        return .deleted(peerId: peer, id: try linkedStoryListRequired(input["id"] as? Int32))
    case "pins":
        return .updatePinnedToTopList(peerId: peer, ids: try linkedStoryListRequired(input["ids"] as? [Int32]))
    case "reaction":
        let reaction = (input["builtin"] as? String).map(MessageReaction.Reaction.builtin)
        return .updateMyReaction(peerId: peer, id: try linkedStoryListRequired(input["id"] as? Int32), reaction: reaction)
    case "views":
        let id = try linkedStoryListRequired(input["id"] as? Int32)
        let data = try JSONSerialization.data(withJSONObject: linkedStoryListRequired(input["value"]))
        let views = try JSONDecoder().decode(Stories.Item.Views.self, from: data)
        return .updateViews(peerId: peer, views: [id: views])
    default: throw CocoaError(.featureUnsupported)
    }
}

private func linkedStoryListFolderAction(_ operation: String, _ input: LinkedStoryListFields, context: PeerStoryListContext, host: OfflineAccountCase) throws -> Any {
    func items() throws -> [EngineStoryItem] {
        let ids = try linkedStoryListRequired(input["items"] as? [Int32])
        let state = try host.first(context.state)
        return try ids.map { id in
            try linkedStoryListRequired(state.items.first { $0.id.id == id }?.storyItem)
        }
    }
    func folder() throws -> Int64 { try linkedStoryListRequired(input["folder"] as? Int64) }
    func title() throws -> String { try linkedStoryListRequired(input["title"] as? String) }
    func itemIds() throws -> [Int32] { try linkedStoryListRequired(input["ids"] as? [Int32]) }
    switch operation {
    case "create":
        let (name, selected) = try (title(), items())
        let id: Int64? = try linkedStoryListCallback(host) { context.addFolder(title: name, items: selected, completion: $0) }
        return linkedStoryListOptional(id)
    case "rename":
        let (id, name) = try (folder(), title())
        return try linkedStoryListCallback(host) { context.renameFolder(id: id, title: name, completion: $0) } as Bool
    case "delete":
        let id = try folder()
        return try linkedStoryListCallback(host) { context.removeFolder(id: id, completion: $0) } as Bool
    case "orderFolders":
        let ids = try linkedStoryListRequired(input["ids"] as? [Int64])
        return try linkedStoryListCallback(host) { context.reorderFolders(ids: ids, completion: $0) } as Bool
    case "orderItems":
        let ids = try itemIds()
        return try linkedStoryListCallback(host) { context.reorderItemsInFolder(itemIds: ids, completion: $0) } as Bool
    case "membership":
        let (id, added, removed) = try (folder(), items(), itemIds())
        return try linkedStoryListCallback(host) { context.updateFolderStories(id: id, added: added, removed: removed, completion: $0) } as Bool
    case "add":
        let (id, selected) = try (folder(), items())
        return try linkedStoryListCallback(host) { context.addToFolder(id: id, items: selected, completion: $0) } as Bool
    case "remove":
        let (id, ids) = try (folder(), itemIds())
        return try linkedStoryListCallback(host) { context.removeFromFolder(id: id, itemIds: ids, completion: $0) } as Bool
    default: throw CocoaError(.featureUnsupported)
    }
}

func observeLinkedStoryLists(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let users = try linkedStoryListRequired(input["users"] as? [Int64])
    let replies = try linkedStoryListRequired(input["replies"] as? [String: [Any]])
    let actions = try linkedStoryListRequired(input["actions"] as? [LinkedStoryListFields])
    let methods = try linkedStoryListRequired(input["methods"] as? [String])
    var output: LinkedStoryListFields = [:]
    try host.withAccount { account, engine in
        try host.seedUsers(users, in: account)
        for (method, script) in replies {
            engine.enqueue(method, try script.map { reply in
                if let error = reply as? String { return .error(error) }
                return .value(Data(try linkedStoryListRequired(reply as? [UInt8])))
            })
        }
        var contexts: [String: StoryListContext] = [:]
        var saved: [String: EngineStoryItem] = [:]
        let trace: [Any] = try actions.map { action in
            let operation = try linkedStoryListRequired(action["op"] as? String)
            func context() throws -> StoryListContext {
                let name = try linkedStoryListRequired(action["list"] as? String)
                return try linkedStoryListRequired(contexts[name])
            }
            switch operation {
            case "open":
                let name = try linkedStoryListRequired(action["list"] as? String)
                let peer = (action["peer"] as? Int64).map { PeerId($0) }
                if let query = action["query"] as? String {
                    contexts[name] = SearchStoryListContext(account: account, source: .hashtag(peer, query))
                } else {
                    contexts[name] = PeerStoryListContext(account: account, peerId: try linkedStoryListRequired(peer),
                        isArchived: try linkedStoryListRequired(action["archived"] as? Bool), folderId: action["folder"] as? Int64)
                }
                return NSNull()
            case "state":
                return try linkedStoryListState(linkedStoryListAwait(context(), conditions: action["when"] as? LinkedStoryListFields ?? [:], host: host))
            case "more":
                let list = try context()
                let done = try host.terminal(Signal<Never, NoError> { subscriber in
                    list.loadMore { subscriber.putCompletion() }
                    return EmptyDisposable
                })
                return ["completed": done, "state": try linkedStoryListState(host.first(list.state))] as LinkedStoryListFields
            case "remember":
                let state = try host.first(context().state)
                let id = try linkedStoryListRequired(action["id"] as? Int32)
                let name = try linkedStoryListRequired(action["saved"] as? String)
                saved[name] = try linkedStoryListRequired(state.items.first { $0.id.id == id }?.storyItem)
                return NSNull()
            case "inject":
                let updates = try linkedStoryListRequired(action["updates"] as? [LinkedStoryListFields])
                account.stateManager.injectStoryUpdates(updates: try updates.map { try linkedStoryListUpdate($0, saved: saved) })
                return NSNull()
            case "cachedFolder":
                let peer = PeerId(try linkedStoryListRequired(action["peer"] as? Int64))
                let id = try linkedStoryListRequired(action["folder"] as? Int64)
                let cached = try host.first(PeerStoryListContext.cachedFolderState(peerId: peer, account: account, folderId: id))
                return linkedStoryListOptional(cached.map { ["count": $0.count, "ids": $0.ids] as LinkedStoryListFields })
            default:
                let list = try linkedStoryListRequired(context() as? PeerStoryListContext)
                return try linkedStoryListFolderAction(operation, action, context: list, host: host)
            }
        }
        output["trace"] = trace
        output["requests"] = Dictionary(uniqueKeysWithValues: methods.map { method in
            (method, engine.payloads(method).map { Array($0) })
        })
    }
    return output
}
#endif

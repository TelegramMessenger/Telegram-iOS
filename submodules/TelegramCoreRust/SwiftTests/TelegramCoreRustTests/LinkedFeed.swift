#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func linkedFeedPeer(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func linkedFeedId(_ peer: PeerId, _ id: Int32) -> MessageId {
    MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)
}

private func linkedFeedSeed(_ value: Any) -> EngineForYouItem {
    guard let row = value as? [Any] else { return .interests }
    let peer = linkedFeedPeer(row[0])
    let position = EngineFeedPosition(date: row[1] as! Int32, peerId: peer, id: row[2] as! Int32)
    let ids = (row[3] as! [Int32]).map { linkedFeedId(peer, $0) }
    return .post(EngineFeedEntry(position: position, messageIds: ids, groupingKey: row[4] as? Int64))
}

private func linkedFeedEntry(_ entry: EngineFeedEntry) -> [Any] {
    let peer = entry.position.peerId
    let recommendations = entry.recommendations?.map { [$0.messageId.id, $0.id as Any, $0.rank] as [Any] }
    return [[peer.namespace._internalGetInt32Value(), peer.id._internalGetInt64Value()] as [Any],
            entry.position.date, entry.position.id, entry.messageIds.map { $0.id }, entry.groupingKey as Any, recommendations as Any]
}

private func linkedFeedItems(_ items: [EngineForYouItem]) -> [Any] {
    items.map { item -> Any in
        switch item {
        case .interests: return NSNull()
        case let .post(entry): return linkedFeedEntry(entry)
        }
    }
}

private func linkedFeedState(_ state: ForYouFeedContext.State) -> [Any] {
    [linkedFeedItems(state.items), state.isLoadingMore, state.isRefreshing, state.isExhausted,
     state.hasError, state.acceptsLoadMoreBesidesRefresh, state.lastShownTime as Any]
}

func observeLinkedFeed(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, transport in
        let feed = TelegramEngine(account: account).feed
        let method = input["method"] as! String
        var context: ForYouFeedContext!
        let outcomes = Atomic<[String]>(value: [])
        let observer = MetaDisposable()
        defer { observer.dispose() }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "users": try host.seedUsers(action[1] as! [Int64], in: account)
            case "seed":
                let items = (action[1] as! [Any]).map(linkedFeedSeed)
                let shown = action[2] as? Double
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: forYouFeedCacheEntryId(), entry: CodableEntry(CachedForYouFeed(items: items))!)
                    if let shown {
                        tx.putItemCacheEntry(id: forYouShownCacheEntryId(), entry: CodableEntry(CachedForYouShown(time: shown))!)
                    }
                })
            case "row":
                let peer = linkedFeedPeer(action[1])
                let translation = TranslationMessageAttribute(text: action[6] as! String, entities: [], toLang: action[7] as! String)
                let row = StoreMessage(id: linkedFeedId(peer, action[2] as! Int32), customStableId: nil, globallyUniqueId: nil,
                    groupingKey: action[3] as? Int64, threadId: nil, timestamp: action[4] as! Int32, flags: [], tags: [],
                    globalTags: [], localTags: [.OutgoingLiveLocation], forwardInfo: nil, authorId: peer, text: action[5] as! String,
                    attributes: [translation], media: [])
                _ = try host.terminal(account.postbox.transaction { $0.addMessages([row], location: .Random) })
            case "enqueue":
                transport.enqueue(method, (action[1] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    return .value(Data(value as! [UInt8]))
                })
            case "open": context = feed.forYouFeedContext(requestsHeld: action[1] as! Bool)
            case "wait":
                let state = try host.first(context.state |> filter { $0.didLoadSnapshot && !$0.isLoadingMore && !$0.isRefreshing })
                trace.append(linkedFeedState(state))
            case "current": trace.append(linkedFeedState(context.currentState))
            case "published": trace.append(linkedFeedState(try host.first(context.state)))
            case "load": context.loadMore()
            case "release": context.releaseRequests()
            case "refresh": context.refresh()
            case "replace":
                let caller = action[1] as! String
                context.refreshReplacing { result in
                    _ = outcomes.modify { $0 + [caller + "/" + String(describing: result)] }
                }
            case "cancel": context.cancelReplacingRefresh()
            case "watch":
                observer.set(context.state.start(next: { state in
                    _ = outcomes.modify { $0 + ["state/\(state.isLoadingMore)/\(state.isRefreshing)"] }
                }))
            case "stop": observer.set(nil)
            case "outcomes": trace.append(outcomes.with { $0 })
            case "shown": context.noteShown(at: action[1] as! Double)
            case "dislike": context.setPostDisliked(messageId: linkedFeedId(linkedFeedPeer(action[1]), action[2] as! Int32), disliked: action[3] as! Bool)
            case "hide": context.setChannelPostsHidden(peerId: linkedFeedPeer(action[1]), hidden: action[2] as! Bool)
            case "drop", "pull":
                let ids = Set((action[2] as! [Int32]).map { linkedFeedId(linkedFeedPeer(action[1]), $0) })
                if action[0] as! String == "pull" {
                    context.replaceWithLastRefresh(shownMessageIds: ids)
                } else {
                    trace.append(context.dropUnseenTail(shownMessageIds: ids, interestsShown: action[3] as! Bool, restartsLoadMore: action[4] as! Bool))
                }
            case "search":
                let entries = try host.first(feed.searchForYouPosts(query: action[1] as! String, limit: action[2] as! Int32))
                trace.append(entries?.map(linkedFeedEntry) as Any)
            case "cache":
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    let cached = tx.retrieveItemCacheEntry(id: forYouFeedCacheEntryId())?.get(CachedForYouFeed.self)
                    let shown = tx.retrieveItemCacheEntry(id: forYouShownCacheEntryId())?.get(CachedForYouShown.self)
                    return [cached.map { linkedFeedItems($0.items) } as Any, shown?.time as Any]
                }))
            case "stored":
                let peer = linkedFeedPeer(action[1])
                let ids = action[2] as! [Int32]
                trace.append(try host.first(account.postbox.transaction { tx -> [Any] in
                    let rows = ids.map { id -> Any in
                        guard let row = tx.getMessage(linkedFeedId(peer, id)) else { return NSNull() }
                        let translations = row.attributes.compactMap { $0 as? TranslationMessageAttribute }.map { [$0.text, $0.toLang] }
                        return [row.text, row.timestamp, row.groupingKey as Any, row.localTags.contains(.OutgoingLiveLocation),
                                row.flags.contains(.Incoming), translations] as [Any]
                    }
                    return [(tx.getPeer(peer) as? TelegramUser)?.firstName as Any, rows]
                }))
            case "requests": trace.append(transport.payloads(method).map { Array($0) })
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

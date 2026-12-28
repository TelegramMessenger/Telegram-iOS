#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Int64]
    return PeerId(namespace: ._internalFromInt32Value(Int32(fields[0])), id: ._internalFromInt64Value(fields[1]))
}

private func seedItem(_ value: Any) -> EngineForYouItem {
    guard let row = value as? [Any] else { return .interests }
    let peer = peerId(row[0])
    let id = row[1] as! Int32
    return .post(EngineFeedEntry(position: EngineFeedPosition(date: row[2] as! Int32, peerId: peer, id: id),
        messageIds: [MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)], groupingKey: nil))
}

private func itemsValue(_ items: [EngineForYouItem]) -> [Any] {
    items.map { item -> Any in
        switch item {
        case .interests: return NSNull()
        case let .post(entry): return entry.messageIds.map { $0.id }
        }
    }
}

private func stateValue(_ state: ForYouFeedContext.State) -> [Any] {
    [itemsValue(state.items), state.isLoadingMore, state.isRefreshing, state.hasError, state.didLoadSnapshot]
}

func observeLinkedFeedMoreForyou(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, engine in
        let feed = TelegramEngine(account: account).feed
        var context: ForYouFeedContext!
        var gates: [String: DispatchGroup] = [:]
        let outcomes = Atomic<[String]>(value: [])
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "environment": setenv(action[1] as! String, action[2] as! String, 1)
            case "users": try host.seedUsers(action[1] as! [Int64], in: account)
            case "seed":
                let items = (action[1] as! [Any]).map(seedItem)
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: forYouFeedCacheEntryId(), entry: CodableEntry(CachedForYouFeed(items: items))!)
                })
            case "seedBytes":
                let data = Data(action[1] as! [UInt8])
                _ = try host.terminal(account.postbox.transaction { tx in
                    tx.putItemCacheEntry(id: forYouFeedCacheEntryId(), entry: CodableEntry(data: data))
                })
            case "bytes":
                trace.append(try host.first(account.postbox.transaction { tx -> [UInt8] in
                    Array(tx.retrieveItemCacheEntry(id: forYouFeedCacheEntryId())?.data ?? Data())
                }))
            case "stored":
                trace.append(try host.first(account.postbox.transaction { tx -> Any in
                    tx.retrieveItemCacheEntry(id: forYouFeedCacheEntryId())?.get(CachedForYouFeed.self).map { itemsValue($0.items) } as Any
                }))
            case "enqueue":
                engine.enqueue("feed.getForYou", (action[1] as! [Any]).map { value in
                    if let error = value as? String { return .error(error) }
                    if let held = value as? [String: Any] {
                        let gate = DispatchGroup()
                        gate.enter()
                        gates[held["gate"] as! String] = gate
                        return .after(gate, delay: .milliseconds(0), Data(held["data"] as! [UInt8]))
                    }
                    return .value(Data(value as! [UInt8]))
                })
            case "answer": gates.removeValue(forKey: action[1] as! String)!.leave()
            case "open": context = feed.forYouFeedContext(requestsHeld: action[1] as! Bool)
            case "wait":
                let state = try host.first(context.state |> filter { $0.didLoadSnapshot && !$0.isLoadingMore && !$0.isRefreshing })
                trace.append(stateValue(state))
            case "waitError":
                trace.append(stateValue(try host.first(context.state |> filter { $0.hasError && !$0.isLoadingMore })))
            case "current": trace.append(stateValue(context.currentState))
            case "release": context.releaseRequests()
            case "refresh": context.refresh()
            case "replace":
                let caller = action[1] as! String
                context.refreshReplacing { result in
                    _ = outcomes.modify { $0 + [caller + "/" + String(describing: result)] }
                }
            case "pull":
                let peer = peerId(action[1])
                context.replaceWithLastRefresh(shownMessageIds: Set((action[2] as! [Int32]).map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) }))
            case "outcomes": trace.append(outcomes.with { $0 })
            case "requests": trace.append(engine.payloads("feed.getForYou").map { Array($0) })
            case "prepend":
                trace.append(itemsValue(prependingForYouBatch((action[1] as! [Any]).map(seedItem), (action[2] as! [Any]).map(seedItem))))
            case "merge":
                let merge = mergingForYouRefresh((action[1] as! [Any]).map(seedItem), (action[2] as! [Any]).map(seedItem))
                trace.append([itemsValue(merge.items), merge.keptIds.map { $0.map { $0.id }.sorted() } as Any, merge.replacement.map(itemsValue) as Any])
            case "heldAsk":
                let hold = FeedRequestHold(isHeld: true)
                var events: [Any] = []
                var ask: ForYouReplacementAsk? = ForYouReplacementAsk(hold: hold)
                events.append(ask!.isWaiting)
                ask!.ask({ events.append(String(describing: $0)) }, start: { events.append("start") })
                events.append(ask!.isWaiting)
                if action[1] as! Bool {
                    ask = nil
                }
                hold.release()
                if let ask {
                    events.append(ask.answer(.replaced))
                    events.append(ask.answer(.kept))
                    events.append(ask.isWaiting)
                }
                trace.append(events)
            default: throw CocoaError(.featureUnsupported)
            }
        }
    }
    return trace
}
#endif

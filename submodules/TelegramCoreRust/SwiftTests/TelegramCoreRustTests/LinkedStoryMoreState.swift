#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerId(_ value: Any) -> PeerId {
    PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value((value as! NSNumber).int64Value))
}

private func emoji(_ value: MessageReaction.Reaction?) -> Any {
    guard let value = value, case let .builtin(string) = value else { return NSNull() }
    return string
}

private func views(_ value: Stories.Item.Views?) -> Any {
    guard let value = value else { return NSNull() }
    return [value.seenCount, value.reactedCount, value.reactions.map { [emoji($0.value), $0.count, optional($0.chosenOrder)] as [Any] }] as [Any]
}

private func item(_ value: Stories.StoredItem?) -> Any {
    guard case let .item(item)? = value else { return NSNull() }
    return ["timestamp": item.timestamp, "public": item.isPublic, "views": views(item.views), "reaction": emoji(item.myReaction), "privacy": optional(item.privacy.map { "\($0.base)" }), "pinned": item.isPinned] as [String: Any]
}

private func spin(_ condition: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20.0)
    while !condition() {
        if Date() >= deadline {
            return false
        }
        RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.01))
    }
    return true
}

private func completes<E>(_ signal: Signal<Never, E>) -> Any {
    let outcome = Atomic<String?>(value: nil)
    let disposable = signal.start(error: { error in
        _ = outcome.swap("\(error)")
    }, completed: {
        _ = outcome.swap("completed")
    })
    defer { disposable.dispose() }
    _ = spin { outcome.with { $0 } != nil }
    return optional(outcome.with { $0 })
}

func observeLinkedStoryMoreState(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        let engine = TelegramEngine(account: account)
        let context = StoryRefreshContext()
        var requests: [String: StoryRefreshContext.Request] = [:]
        var snapshots: [String: StoryRefreshSnapshot] = [:]
        var disposables: [String: Disposable] = [:]
        var groups: [String: DispatchGroup] = [:]
        var lists: [PeerStoryListContext] = []
        let logged = Atomic<[String]>(value: [])
        let previousTap = Logger.shared.tap
        let previousTags = Logger.shared.tapTags
        defer {
            Logger.shared.tap = previousTap
            Logger.shared.tapTags = previousTags
            for disposable in disposables.values { disposable.dispose() }
            for group in groups.values { group.leave() }
            lists.removeAll()
        }
        func snapshot(_ id: StoryId) throws -> StoryRefreshSnapshot {
            try host.first(account.postbox.transaction { StoryRefreshSnapshot(transaction: $0, peerId: id.peerId, id: id.id) })
        }
        for action in input["actions"] as! [[Any]] {
            switch action[0] as! String {
            case "peers":
                let peers = (action[1] as! [Any]).map { host.fixtureUser(($0 as! NSNumber).int64Value) }
                _ = try host.first(account.postbox.transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                })
            case "route":
                let reply = Data(action[2] as! [UInt8])
                network.route(action[1] as! String, { _ in .value(reply) })
            case "enqueue":
                network.enqueue(action[1] as! String, (action[2] as! [Any]).map { value in
                    if let error = value as? [Any], error.count == 2, error[1] is String { return .rpcError((error[0] as! NSNumber).int32Value, error[1] as! String) }
                    return .value(Data(value as! [UInt8]))
                })
            case "gate":
                let group = DispatchGroup()
                group.enter()
                groups[action[1] as! String] = group
                network.enqueue(action[1] as! String, [.after(group, delay: .milliseconds(0), Data(action[2] as! [UInt8]))])
            case "open":
                groups.removeValue(forKey: action[1] as! String)!.leave()
            case "tap":
                let peer = peerId(action[1])
                Logger.shared.tapTags = ["State"]
                Logger.shared.tap = { _, line in
                    if line.contains(" stories of ") {
                        _ = logged.modify { $0 + [line.replacingOccurrences(of: "\(peer)", with: "\(peer.id._internalGetInt64Value())")] }
                    }
                }
            case "logged":
                trace.append(logged.with { $0 })
            case "payloads":
                trace.append(network.payloads(action[1] as! String).map { Array($0) })
            case "requested":
                trace.append(spin { network.payloads(action[1] as! String).count >= action[2] as! Int })
            case "empty":
                let fields = action[1] as! [Any]
                trace.append(Stories.Item.Views(seenCount: fields[0] as! Int, reactedCount: fields[1] as! Int, forwardCount: fields[2] as! Int,
                    seenPeerIds: (fields[3] as! [Any]).map(peerId), reactions: (fields[4] as! [Any]).map { MessageReaction(value: .builtin($0 as! String), count: 1, chosenOrder: nil) },
                    hasList: fields[5] as! Bool).isEmpty)
            case "viewList":
                let entry = StoryViewList.Item(peer: EnginePeer(host.fixtureUser((action[1] as! NSNumber).int64Value)), timestamp: (action[2] as! NSNumber).int32Value)
                let list = StoryViewList(items: [entry, entry], totalCount: action[3] as! Int, totalReactedCount: action[4] as! Int)
                trace.append([list.items.map { [$0.peer.id.id._internalGetInt64Value(), $0.timestamp] as [Any] }, list.totalCount, list.totalReactedCount] as [Any])
            case "seenPinned":
                trace.append(completes(engine.messages.markStoryAsSeen(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value, asPinned: true)))
            case "pinTop":
                trace.append(completes(engine.messages.updatePinnedToTopStories(peerId: peerId(action[1]), ids: (action[2] as! [NSNumber]).map { $0.int32Value })))
            case "resolve":
                let result = try host.first(_internal_getStoriesById(accountPeerId: account.peerId, postbox: account.postbox, source: .network(account.network), peerId: peerId(action[1]), peerReference: nil, ids: (action[2] as! [NSNumber]).map { $0.int32Value }, allowFloodWait: false))
                if let result = result {
                    switch result.stories {
                    case let .stories(data):
                        trace.append(data.stories.map { $0.id })
                    }
                } else {
                    trace.append(NSNull())
                }
            case "store":
                let id = StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)
                let marker = Data(action[3] as! [UInt8])
                _ = try host.first(account.postbox.transaction { $0.setStory(id: id, value: CodableEntry(data: marker)) })
            case "snapshot":
                snapshots[action[1] as! String] = try snapshot(StoryId(peerId: peerId(action[2]), id: (action[3] as! NSNumber).int32Value))
            case "begin":
                let peer = peerId(action[2])
                let request = StoryRefreshContext.Request(storyIds: (action[3] as! [NSNumber]).map { StoryId(peerId: peer, id: $0.int32Value) })
                requests[action[1] as! String] = request
                context.begin(request)
            case "prepare":
                let request = requests[action[1] as! String]!
                var values: [Int32: StoryRefreshSnapshot] = [:]
                for id in request.storyIds { values[id.id] = try snapshot(id) }
                context.prepare(request, snapshots: values)
            case "sent":
                context.sent(requests[action[1] as! String]!)
            case "take":
                let request = requests[action[1] as! String]!
                var values: [Int32: StoryRefreshSnapshot] = [:]
                for id in request.storyIds { values[id.id] = try snapshot(id) }
                let accepted = context.take(values, for: request)
                trace.append(accepted.keys.sorted().map { [$0, optional(accepted[$0]!.views?.seenCount)] as [Any] })
            case "advance":
                let updated = (action[5] as? Int).map { Stories.Item.Views(seenCount: $0, reactedCount: 0, forwardCount: 0, seenPeerIds: [], reactions: [], hasList: false) }
                context.advance(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value, from: snapshots[action[3] as! String]!, to: snapshots[action[4] as! String]!, views: updated)
            case "finish":
                context.finish(requests[action[1] as! String]!)
            case "invalidate":
                context.invalidate(peerId: peerId(action[1]), ids: (action[2] as! [NSNumber]).map { $0.int32Value })
            case "isPending":
                trace.append(context.isPending(StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)))
            case "seenRefresh":
                trace.append(completes(_internal_refreshSeenStories(postbox: account.postbox, network: account.network)))
            case "seenState":
                let peer = peerId(action[1])
                trace.append(optional(try host.first(account.postbox.transaction { $0.getPeerStoryState(peerId: peer)?.maxSeenId })))
            case "refresh":
                trace.append(completes(engine.messages.refreshStories(peerId: peerId(action[1]), ids: (action[2] as! [NSNumber]).map { $0.int32Value })))
            case "story":
                let id = StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)
                trace.append(try host.first(account.postbox.transaction { transaction -> [Any] in
                    [item(transaction.getStory(id: id)?.get(Stories.StoredItem.self)), transaction.getStoryItems(peerId: id.peerId).map { $0.id }]
                }))
            case "list":
                let list = PeerStoryListContext(account: account, peerId: peerId(action[1]), isArchived: false, folderId: nil)
                lists.append(list)
                list.loadMore()
            case "cached":
                let id = StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)
                func read() throws -> Any {
                    try host.first(account.postbox.transaction { transaction -> Any in
                        item(_internal_cachedStoryItemValue(transaction: transaction, peerId: id.peerId, id: id.id).map { .item($0) })
                    })
                }
                var value: Any = NSNull()
                _ = spin { value = (try? read()) ?? NSNull(); return !(value is NSNull) }
                trace.append(value)
            case "react":
                let signal = engine.messages.setStoryReaction(peerId: peerId(action[2]), id: (action[3] as! NSNumber).int32Value, reaction: (action[4] as? String).map { .builtin($0) })
                let done = Atomic<Bool>(value: false)
                disposables[action[1] as! String] = signal.start(completed: { _ = done.swap(true) })
                if action.count > 5 {
                    trace.append(spin { done.with { $0 } })
                }
            case "dispose":
                disposables.removeValue(forKey: action[1] as! String)?.dispose()
            case "settled":
                let id = StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)
                trace.append(spin { !account.storyReactionContext.isPending(id) })
            case "pendingReaction":
                trace.append(account.storyReactionContext.isPending(StoryId(peerId: peerId(action[1]), id: (action[2] as! NSNumber).int32Value)))
            default:
                throw NSError(domain: "story_more_state", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown action \(action[0])"])
            }
        }
    }
    return trace
}
#endif

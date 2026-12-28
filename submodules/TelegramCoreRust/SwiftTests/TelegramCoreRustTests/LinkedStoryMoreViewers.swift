#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private func optional(_ value: Any?) -> Any {
    value ?? NSNull()
}

private func peerId(_ value: Any) -> PeerId {
    let fields = value as! [Any]
    let namespace = fields[0] as! String == "channel" ? Namespaces.Peer.CloudChannel : Namespaces.Peer.CloudUser
    return PeerId(namespace: namespace, id: ._internalFromInt64Value((fields[1] as! NSNumber).int64Value))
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

private func stats(_ value: PeerStoryStats?) -> Any {
    optional(value.map { [$0.totalCount, $0.unseenCount] as [Any] })
}

private func row(_ item: EngineStoryViewListContext.Item) -> [Any] {
    switch item {
    case let .view(view):
        return ["view", view.peer.id.id._internalGetInt64Value(), stats(view.storyStats)]
    case let .repost(repost):
        return ["repost", repost.peer.id.id._internalGetInt64Value(), repost.story.id, stats(repost.storyStats)]
    case let .forward(forward):
        return ["forward", forward.message.id.peerId.id._internalGetInt64Value(), forward.message.id.id, stats(forward.storyStats)]
    }
}

func observeLinkedStoryMoreViewers(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    var trace: [Any] = []
    try host.withAccount { account, network in
        let engine = TelegramEngine(account: account)
        var contexts: [String: EngineStoryViewListContext] = [:]
        var states: [String: EngineStoryViewListContext.State] = [:]
        var disposables: [Disposable] = []
        defer {
            for disposable in disposables { disposable.dispose() }
            contexts.removeAll()
        }
        func transaction<T>(_ body: @escaping (Transaction) -> T) throws -> T {
            try host.first(account.postbox.transaction(body))
        }
        for action in input["actions"] as! [[Any]] {
            let name = action.count > 1 ? action[1] as? String ?? "" : ""
            switch action[0] as! String {
            case "peers":
                let peers = (action[1] as! [Any]).map { value -> Peer in
                    let id = peerId(value)
                    if id.namespace == Namespaces.Peer.CloudUser {
                        return host.fixtureUser(id.id._internalGetInt64Value())
                    }
                    return TelegramChannel(id: id, accessHash: .personal(id.id._internalGetInt64Value() + 2000), title: "Channel", username: nil, photo: [],
                        creationDate: 1, version: 1, participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil,
                        bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                        sendPaidMessageStars: nil, linkedMonoforumId: nil, linkedCommunityId: nil)
                }
                _ = try transaction { transaction in
                    updatePeersCustom(transaction: transaction, peers: peers, update: { _, updated in updated })
                }
            case "route":
                let reply = Data(action[2] as! [UInt8])
                network.route(name, { _ in .value(reply) })
            case "open":
                let context = engine.messages.storyViewList(peerId: peerId(action[2]), id: 3, views: EngineStoryItem.Views(seenCount: 1, reactedCount: 1, forwardCount: 0, seenPeers: [], reactions: [], hasList: true), listMode: .everyone, sortMode: .reactionsFirst)
                contexts[name] = context
                disposables.append((context.state |> deliverOnMainQueue).start(next: { states[name] = $0 }))
                context.loadMore()
            case "items":
                let expected = action[2] as AnyObject
                _ = spin { states[name].map { ($0.items.map(row) as AnyObject).isEqual(expected) } ?? false }
                trace.append(optional(states[name].map { $0.items.map(row) }))
            case "keep":
                states[action[2] as! String] = states[name]
            case "compare":
                let first = states[name]!.items
                let second = states[action[2] as! String]!.items
                trace.append(zip(first, second).map { $0 == $1 })
            case "within":
                let items = states[name]!.items
                trace.append(items.map { $0 == items[action[2] as! Int] })
            case "stats":
                let peer = peerId(action[1])
                _ = try transaction { transaction in
                    transaction.setPeerStoryState(peerId: peer, state: Stories.PeerState(maxReadId: 9).postboxRepresentation)
                    let entries = [Int32(9), 10].compactMap { id -> StoryItemsTableEntry? in
                        CodableEntry(Stories.StoredItem.placeholder(Stories.Placeholder(id: id, timestamp: 1, expirationTimestamp: 2_100_000_000, isCloseFriends: false, isLiveItem: false))).map {
                            StoryItemsTableEntry(value: $0, id: id, expirationTimestamp: 2_100_000_000, isCloseFriends: false, isLiveStream: false)
                        }
                    }
                    transaction.setStoryItems(peerId: peer, items: entries)
                }
            case "viewEquality":
                let user = EnginePeer(host.fixtureUser(41))
                let base = EngineStoryViewListContext.Item.View(peer: user, timestamp: 5, storyStats: nil, reaction: nil, reactionFile: nil)
                let counted = EngineStoryViewListContext.Item.View(peer: user, timestamp: 5, storyStats: PeerStoryStats(totalCount: 2, unseenCount: 1, hasUnseenCloseFriends: false, hasLiveItems: false), reaction: nil, reactionFile: nil)
                trace.append([base == EngineStoryViewListContext.Item.View(peer: user, timestamp: 5, storyStats: nil, reaction: nil, reactionFile: nil), base == counted])
            case "barrier":
                _ = try transaction { _ in true }
                let done = Atomic<Bool>(value: false)
                Queue.mainQueue().justDispatch { _ = done.swap(true) }
                _ = spin { done.with { $0 } }
            case "sent":
                _ = spin { network.payloads(name).count >= action[2] as! Int }
                trace.append(network.payloads(name).map { Array($0) })
            case "payloads":
                trace.append(network.payloads(name).map { Array($0) })
            default:
                throw NSError(domain: "story_more_viewers", code: 1, userInfo: [NSLocalizedDescriptionKey: "unknown action \(action[0])"])
            }
        }
    }
    return trace
}
#endif

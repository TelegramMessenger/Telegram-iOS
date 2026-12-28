#if RUST_REFERENCE
import Foundation
import Postbox
import SwiftSignalKit
@testable import TelegramCore

private typealias SiftFields = [String: Any]

private func siftRequire<T>(_ value: T?) throws -> T {
    guard let value else { throw CocoaError(.fileReadCorruptFile) }
    return value
}

private func siftField<T>(_ input: SiftFields, _ key: String) throws -> T {
    try siftRequire(input[key] as? T)
}

private func siftNull<T>(_ value: T?) -> Any {
    value.map { $0 as Any } ?? NSNull()
}

private func siftWait(_ ready: () -> Bool) -> Bool {
    let deadline = Date().addingTimeInterval(20)
    while true {
        if ready() { return true }
        if Date() >= deadline { return false }
        RunLoop.current.run(until: Date().addingTimeInterval(0.02))
    }
}

private func siftIds(_ input: SiftFields) throws -> Set<MessageId> {
    let peer = PeerId(try siftField(input, "peer") as Int64)
    let ids: [Int32] = try siftField(input, "ids")
    return Set(ids.map { MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: $0) })
}

func observeLinkedViewmoreRefresh(_ input: [String: Any], host: OfflineAccountCase) throws -> Any {
    let steps: [SiftFields] = try siftField(input, "steps")
    let replies: [String: [String]] = try siftField(input, "replies")
    let methods: [String] = try siftField(input, "methods")
    var result: SiftFields = [:]
    try host.withAccount { account, engine in
        for (method, errors) in replies {
            engine.enqueue(method, errors.map { .error($0) })
        }
        let tracker = try siftRequire(account.viewTracker)
        let subscription = MetaDisposable()
        defer { subscription.dispose() }
        let transaction: (@escaping (Transaction) throws -> Any) throws -> Any = { body in
            let wrapped: Signal<Result<Any, Error>, NoError> = account.postbox.transaction { transaction in
                Result { try body(transaction) }
            }
            return try host.first(wrapped).get()
        }
        let trace: [Any] = try steps.map { step -> Any in
            let operation: String = try siftField(step, "op")
            switch operation {
            case "users":
                try host.seedUsers(try siftField(step, "ids") as [Int64], in: account)
                return NSNull()
            case "group":
                let id = PeerId(try siftField(step, "peer") as Int64)
                return try transaction { transaction in
                    let group = TelegramGroup(id: id, title: "G", photo: [], participantCount: 2, role: .member, membership: .Member,
                        flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
                    updatePeersCustom(transaction: transaction, peers: [group], update: { _, updated in updated })
                    return NSNull()
                }
            case "listed":
                let peer = PeerId(try siftField(step, "peer") as Int64)
                let premium: Bool = try siftField(step, "premium")
                return try transaction { transaction in
                    for hole in transaction.allChatListHoles(groupId: .root) {
                        transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
                    }
                    transaction.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
                    transaction.updatePeerCachedData(peerIds: [peer]) { _, _ -> CachedPeerData? in
                        if premium {
                            return CachedUserData().withUpdatedFlags([.premiumRequired])
                        }
                        return CachedGroupData()
                    }
                    return NSNull()
                }
            case "text":
                let ids = try siftIds(step)
                return try transaction { transaction in
                    let messages = ids.map { id in
                        StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                            timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                            authorId: id.peerId, text: "plain", attributes: [], media: [])
                    }
                    _ = transaction.addMessages(messages, location: .Random)
                    return NSNull()
                }
            case "stories":
                tracker.refreshStoriesForMessageIds(messageIds: try siftIds(step))
                return NSNull()
            case "calls":
                tracker.refreshInlineGroupCallsForMessageIds(messageIds: try siftIds(step))
                return NSNull()
            case "storyStats":
                for peers in try siftField(step, "batches") as [[Int64]] {
                    tracker.refreshStoryStatsForPeerIds(peerIds: peers.map { PeerId($0) })
                }
                return NSNull()
            case "canSend":
                for peers in try siftField(step, "batches") as [[Int64]] {
                    tracker.refreshCanSendMessagesForPeerIds(peerIds: peers.map { PeerId($0) })
                }
                return NSNull()
            case "maxStory":
                let peer = PeerId(try siftField(step, "peer") as Int64)
                return try transaction { transaction in
                    transaction.setStoryItemsInexactMaxId(peerId: peer, id: 7, hasLiveItems: true)
                    return NSNull()
                }
            case "storyState":
                let peer = PeerId(try siftField(step, "peer") as Int64)
                return try transaction { transaction in
                    siftNull(transaction.getPeerStoryStats(peerId: peer).map { stats -> Any in
                        [stats.totalCount, stats.unseenCount, stats.hasLiveItems ? 1 : 0] as [Any]
                    })
                }
            case "cached":
                let peer = PeerId(try siftField(step, "peer") as Int64)
                return try transaction { transaction in
                    transaction.getPeerCachedData(peerId: peer) == nil ? "none" : "stored"
                }
            case "await":
                let method: String = try siftField(step, "method")
                let count: Int = try siftField(step, "count")
                return siftWait { engine.payloads(method).count >= count }
            case "idle":
                RunLoop.current.run(until: Date().addingTimeInterval(try siftField(step, "seconds")))
                return methods.map { engine.payloads($0).count }
            case "chats":
                let entries = Atomic<[Any]?>(value: nil)
                let expected: [Any] = try siftField(step, "until")
                let premium: Bool = try siftField(step, "premium")
                let signal = tracker.tailChatListView(groupId: .root, count: 20, shouldLoadCanMessagePeer: premium)
                subscription.set(signal.start(next: { view, _ in
                    _ = entries.swap(view.entries.compactMap { entry -> Any? in
                        guard case let .MessageEntry(data) = entry else { return nil }
                        let extracted = data.extractedCachedData?.base as? ExtractedChatListItemCachedData
                        return [data.renderedPeer.peerId.toInt64(),
                            siftNull(extracted.map { [$0.isPremiumRequiredToMessage, $0.isSpam] as [Any] })] as [Any]
                    })
                }))
                _ = siftWait { entries.with { $0.map { NSArray(array: $0).isEqual(to: expected) } ?? false } }
                return siftNull(entries.with { $0 })
            default:
                throw CocoaError(.featureUnsupported)
            }
        }
        result["trace"] = trace
        result["requests"] = Dictionary(uniqueKeysWithValues: methods.map { ($0, engine.payloads($0).map { [UInt8]($0) } as Any) })
    }
    return result
}
#endif

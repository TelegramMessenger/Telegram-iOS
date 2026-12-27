import Foundation
import SwiftSignalKit
@testable import Postbox

private var storyWatch: Disposable?
private let storyUpdates = Atomic<[[Any]]>(value: [])

private func storyNumber(_ value: Any) -> Int32 { (value as! NSNumber).int32Value }
private func storyPeer(_ value: Any) -> PeerId { PeerId((value as! NSNumber).int64Value) }
private func storyEntry(_ value: Any) -> CodableEntry? {
    (value as? String).map { CodableEntry(data: bytes($0)) }
}
private func storyPayload(_ entry: CodableEntry?) -> Any { entry.map { hex($0.data) as Any } ?? NSNull() }
private func storyGroup(_ value: Any) -> PostboxStorySubscriptionsKey {
    PostboxStorySubscriptionsKey(rawValue: storyNumber(value))!
}
private func storyId(_ peer: Any, _ id: Any) -> StoryId {
    StoryId(peerId: storyPeer(peer), id: storyNumber(id))
}
private func storyIds(_ ids: [StoryId]) -> [[Any]] {
    ids.map { [$0.peerId.toInt64(), $0.id] }
}
private func storyItem(_ fields: [Any]) -> StoryItemsTableEntry {
    StoryItemsTableEntry(value: storyEntry(fields[1])!, id: storyNumber(fields[0]),
        expirationTimestamp: (fields[2] as? NSNumber)?.int32Value, isCloseFriends: fields[3] as! Bool,
        isLiveStream: fields[4] as! Bool)
}
private func storyItems(_ items: [StoryItemsTableEntry]) -> [[Any]] {
    items.map { [$0.id, storyPayload($0.value), $0.expirationTimestamp.map { $0 as Any } ?? NSNull(), $0.isCloseFriends, $0.isLiveStream] }
}
private func storyStats(_ stats: PeerStoryStats?) -> Any {
    guard let stats else { return NSNull() }
    return [stats.totalCount, stats.unseenCount, stats.hasUnseenCloseFriends, stats.hasLiveItems] as [Any]
}

private func storyTransaction(_ tx: Transaction, _ actions: [[Any]]) -> [Any] {
    var reads: [Any] = []
    for a in actions {
        switch a[0] as! String {
        case "putLocal": tx.setLocalStoryState(state: storyEntry(a[1]))
        case "local": reads.append(storyPayload(tx.getLocalStoryState()))
        case "putGroupState": tx.setSubscriptionsStoriesState(key: storyGroup(a[1]), state: storyEntry(a[2]))
        case "groupState": reads.append(storyPayload(tx.getSubscriptionsStoriesState(key: storyGroup(a[1]))))
        case "replaceGroup":
            tx.replaceAllStorySubscriptions(key: storyGroup(a[1]), state: storyEntry(a[2]), peerIds: (a[3] as! [Any]).map(storyPeer))
        case "group":
            let group = tx.getAllStorySubscriptions(key: storyGroup(a[1]))
            reads.append([storyPayload(group.state), group.peerIds.map { $0.toInt64() }])
        case "contains": reads.append(tx.storySubscriptionsContains(key: storyGroup(a[1]), peerId: storyPeer(a[2])))
        case "putPeer":
            let state = storyEntry(a[2]).map { StoredStoryPeerState(entry: $0, maxSeenId: storyNumber(a[3])) }
            tx.setPeerStoryState(peerId: storyPeer(a[1]), state: state)
        case "peer":
            let state = tx.getPeerStoryState(peerId: storyPeer(a[1]))
            reads.append(state.map { [storyPayload($0.entry), $0.maxSeenId] as Any } ?? NSNull())
        case "replaceItems": tx.setStoryItems(peerId: storyPeer(a[1]), items: (a[2] as! [[Any]]).map(storyItem))
        case "items": reads.append(storyItems(tx.getStoryItems(peerId: storyPeer(a[1]))))
        case "putStory": tx.setStory(id: storyId(a[1], a[2]), value: storyEntry(a[3])!)
        case "story": reads.append(storyPayload(tx.getStory(id: storyId(a[1], a[2]))))
        case "inexact": tx.setStoryItemsInexactMaxId(peerId: storyPeer(a[1]), id: storyNumber(a[2]), hasLiveItems: a[3] as! Bool)
        case "clearInexact": tx.clearStoryItemsInexactMaxId(peerId: storyPeer(a[1]))
        case "stats": reads.append(storyStats(tx.getPeerStoryStats(peerId: storyPeer(a[1]))))
        case "expired": reads.append(storyIds(tx.getExpiredStoryIds(belowTimestamp: storyNumber(a[1]))))
        default: fatalError("unknown story transaction action")
        }
    }
    return reads
}

private func storyViewKey(_ fields: [Any]) -> PostboxViewKey {
    switch fields[0] as! String {
    case "group": return .storySubscriptions(key: storyGroup(fields[1]))
    case "groupState": return .storiesState(key: .subscriptions(storyGroup(fields[1])))
    case "local": return .storiesState(key: .local)
    case "peer": return .storiesState(key: .peer(storyPeer(fields[1])))
    case "items": return .storyItems(peerId: storyPeer(fields[1]))
    case "story": return .story(id: storyId(fields[1], fields[2]))
    case "stats": return .peerStoryStats(peerIds: Set((fields[1] as! [Any]).map(storyPeer)))
    case "expiration": return .storyExpirationTimeItems
    default: fatalError("unknown story view")
    }
}

private func storySnapshot(_ view: CombinedView, _ keys: [PostboxViewKey]) -> [Any] {
    keys.map { key -> Any in
        switch view.views[key] {
        case let sub as StorySubscriptionsView: return sub.peerIds.map { $0.toInt64() }
        case let state as StoryStatesView: return storyPayload(state.value)
        case let items as StoryItemsView: return storyItems(items.items)
        case let story as StoryView: return storyPayload(story.item)
        case let stats as PeerStoryStatsView:
            return stats.storyStats.map { ($0.key.toInt64(), $0.value) }.sorted { $0.0 < $1.0 }.map { [$0.0, storyStats($0.1)] }
        case let expiration as StoryExpirationTimeItemsView:
            guard let top = expiration.topEntry else { return NSNull() }
            return [top.id.peerId.toInt64(), top.id.id, top.expirationTimestamp] as [Any]
        default: fatalError("missing story view")
        }
    }
}

private func storyLegacyRows(_ op: [Any]) -> [Any] {
    let queue = Queue(name: "story-legacy-rows")
    var reads: [Any] = []
    queue.sync {
        let valueBox = SqliteValueBox(basePath: CommandLine.arguments[1] + "/story-legacy-rows", queue: queue,
            isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: false,
            encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        defer { valueBox.internalClose() }
        let spec = StoryItemsTable.tableSpec(69)
        let table = StoryItemsTable(valueBox: valueBox, table: spec, useCaches: false)
        valueBox.begin()
        for row in op.dropFirst(5) {
            let fields = row as! [Any]
            let key = ValueBoxKey(length: 12)
            key.setInt64(0, value: storyPeer(fields[0]).toInt64())
            key.setInt32(8, value: storyNumber(fields[1]))
            valueBox.set(spec, key: key, value: MemoryBuffer(data: bytes(fields[2] as! String)))
        }
        valueBox.commit()

        let peer = storyPeer(op[2])
        let stats = table.getStats(peerId: peer, maxSeenId: storyNumber(op[3]))
        let total: [Any] = [stats.total, stats.unseen, stats.hasUnseenCloseFriends, stats.hasLiveItems]
        let earliest = table.getMinExpirationTimestamp().map { [$0.0.peerId.toInt64(), $0.0.id, $0.1] as [Any] }
        reads = [storyItems(table.get(peerId: peer)), total,
            storyIds(table.getExpiredIds(belowTimestamp: storyNumber(op[4]))), earliest.map { $0 as Any } ?? NSNull()]
    }
    return reads
}

func storiesProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "tx":
        let actions = op.dropFirst(2).map { $0 as! [Any] }
        let reads = first(box.transaction { storyTransaction($0, actions) })
        return [reads, storyUpdates.swap([])]
    case "watch":
        storyWatch?.dispose()
        _ = storyUpdates.swap([])
        let keys = op.dropFirst(2).map { storyViewKey($0 as! [Any]) }
        storyWatch = box.combinedView(keys: keys).start(next: { view in
            let snapshot = storySnapshot(view, keys)
            _ = storyUpdates.modify { $0 + [snapshot] }
        })
        barrier()
        return storyUpdates.swap([])
    case "snapshot":
        let keys = op.dropFirst(2).map { storyViewKey($0 as! [Any]) }
        return storySnapshot(first(box.combinedView(keys: keys)), keys)
    case "unwatch":
        storyWatch?.dispose()
        storyWatch = nil
        barrier()
        return storyUpdates.swap([])
    case "legacy": return storyLegacyRows(op)
    default: fatalError("unknown story operation")
    }
}

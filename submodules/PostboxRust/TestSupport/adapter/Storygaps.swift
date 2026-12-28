import Foundation
import SwiftSignalKit
@testable import Postbox

private func storyGapItem(_ f: [Any]) -> StoryItemsTableEntry {
    StoryItemsTableEntry(value: CodableEntry(data: bytes(f[1] as! String)), id: f[0] as! Int32,
        expirationTimestamp: f[2] as? Int32, isCloseFriends: f[3] as! Bool, isLiveStream: f[4] as! Bool)
}

private func storyGapOpen() -> Postbox {
    first(openPostbox(basePath: directory + "/storygaps-external", seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
        |> mapToSignal { state -> Signal<Postbox, NoError> in
            switch state {
            case .error: fatalError("story probe open failed")
            case .upgrading: return .complete()
            case let .postbox(db):
                return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
            }
        })
}

private func storyGapExternal(_ op: [Any]) -> [Any] {
    let writer = storyGapOpen()
    first(writer.transaction { tx in
        tx.setStoryItems(peerId: PeerId(76), items: [StoryItemsTableEntry(value: CodableEntry(data: bytes("ff")),
            id: 1, expirationTimestamp: nil, isCloseFriends: false, isLiveStream: false)])
        tx.replaceAllStorySubscriptions(key: .hidden, state: nil, peerIds: [PeerId(76)])
    })
    let reader = storyGapOpen()
    let peer = PeerId(77)
    let itemsKey = PostboxViewKey.storyItems(peerId: peer)
    let storyKey = PostboxViewKey.story(id: StoryId(peerId: peer, id: 9))
    let groupKey = PostboxViewKey.storySubscriptions(key: .filtered)
    let keys = [itemsKey, storyKey, groupKey]
    func snapshot(_ view: CombinedView) -> [Any] {
        let stories = view.views[itemsKey] as! StoryItemsView
        let story = view.views[storyKey] as! StoryView
        let group = view.views[groupKey] as! StorySubscriptionsView
        let fields = stories.items.map { item -> [Any] in
            [item.id, hex(item.value.data), item.expirationTimestamp as Any, item.isCloseFriends, item.isLiveStream]
        }
        return [fields, story.item.map { hex($0.data) } as Any, group.peerIds.map { $0.toInt64() }]
    }
    let (held, initial) = first(reader.transaction { tx -> (CombinedMutableView, [Any]) in
        let impl = tx.postboxImpl!
        let views = Dictionary(uniqueKeysWithValues: keys.map { ($0, postboxViewForKey(postbox: impl, key: $0)) })
        let view = CombinedMutableView(views: views)
        return (view, snapshot(view.immutableView()))
    })
    var reads: [Any] = [initial]
    for batch in op.dropFirst(2) {
        first(writer.transaction { tx -> Void in
            for action in batch as! [[Any]] {
                switch action[0] as! String {
                case "items": tx.setStoryItems(peerId: peer, items: (action[1] as! [[Any]]).map(storyGapItem))
                case "story":
                    let id = StoryId(peerId: peer, id: action[1] as! Int32)
                    tx.setStory(id: id, value: CodableEntry(data: bytes(action[2] as! String)))
                case "group":
                    let key = PostboxStorySubscriptionsKey(rawValue: action[1] as! Int32)!
                    tx.replaceAllStorySubscriptions(key: key, state: nil, peerIds: (action[2] as! [Int64]).map(PeerId.init))
                default: fatalError("unknown story write")
                }
            }
        })
        let refreshed = first(reader.transaction { tx -> [Any] in
            let changed = held.refreshDueToExternalTransaction(postbox: tx.postboxImpl!)
            return [changed, snapshot(held.immutableView())]
        })
        reads.append(refreshed + [snapshot(first(reader.combinedView(keys: keys)))])
    }
    return reads
}

private func storyGapTables(_ op: [Any]) -> [Any] {
    let queue = Queue(name: "storygaps.tables")
    var reads: [Any] = []
    queue.sync {
        let db = SqliteValueBox(basePath: directory + "/storygaps-tables", queue: queue, isTemporary: true,
            isReadOnly: false, useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil,
            upgradeProgress: { _ in }, inMemory: true)!
        defer { db.internalClose() }
        let stateSpec = StoryPeerStatesTable.tableSpec(71)
        let topSpec = StoryTopItemsTable.tableSpec(72)
        let subSpec = StorySubscriptionsTable.tableSpec(73)
        let states = StoryPeerStatesTable(valueBox: db, table: stateSpec, useCaches: false)
        let top = StoryTopItemsTable(valueBox: db, table: topSpec, useCaches: false)
        let subs = StorySubscriptionsTable(valueBox: db, table: subSpec, useCaches: false)
        let peer = PeerId(77)
        let stateKey = StoryPeerStatesTable.Key.peer(peer)
        let topKey = ValueBoxKey(length: 8)
        topKey.setInt64(0, value: peer.toInt64())
        db.begin()
        for a in op.dropFirst(2) {
            let action = a as! [Any]
            switch action[0] as! String {
            case "badVersion", "badLength", "negativeLength":
                let raw: Data
                switch action[0] as! String {
                case "badVersion": raw = bytes("630000000000000000")
                case "badLength": raw = bytes("6408000000aabb")
                default: raw = bytes("64ffffffff")
                }
                db.set(stateSpec, key: stateKey.asKey(), value: MemoryBuffer(data: raw))
                reads.append(states.get(key: stateKey)?.maxSeenId as Any)
            case "badTop":
                db.set(topSpec, key: topKey, value: MemoryBuffer(data: bytes("650100000003")))
                reads.append(top.get(peerId: peer)?.id as Any)
            case "write":
                var events: [StoryPeerStatesTable.Event] = []
                let state = StoredStoryPeerState(entry: CodableEntry(data: bytes(action[1] as! String)), maxSeenId: action[2] as! Int32)
                states.set(key: stateKey, value: state, events: &events)
                let stored = states.get(key: stateKey)!
                let k = stateKey.asKey()
                let result: [Any] = [hex(k.getData(0, length: k.length)), hex(db.get(stateSpec, key: k)!.makeData()),
                    hex(stored.entry.data), stored.maxSeenId, events.count]
                reads.append(result)
            case "membership":
                reads.append((action[1] as! [Int64]).map { subs.contains(subscriptionsKey: .filtered, peerId: PeerId($0)) })
            case "shortKey":
                db.set(subSpec, key: key("000001"), value: MemoryBuffer(data: bytes("ff")))
            case "replace":
                var events: [StorySubscriptionsTable.Event] = []
                subs.replaceAll(subscriptionsKey: .filtered, peerIds: (action[1] as! [Int64]).map(PeerId.init), events: &events)
                let result: [Any] = [subs.getAll(subscriptionsKey: .filtered).map { $0.toInt64() },
                    db.get(subSpec, key: key("000001")).map { hex($0.makeData()) } as Any, events.count]
                reads.append(result)
            default: fatalError("unknown story table action")
            }
        }
        db.commit()
    }
    return reads
}

func storygapsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "external": return storyGapExternal(op)
    case "tables": return storyGapTables(op)
    case "equal":
        let original = storyGapItem(op[2] as! [Any])
        return [original == original] + op.dropFirst(3).map { original == storyGapItem($0 as! [Any]) }
    case "keys":
        return op.dropFirst(2).map { raw -> Any in
            let k = key(raw as! String)
            precondition(k.length >= 1 && k.getUInt8(0) <= 1)
            guard let decoded = StoryGeneralStatesTable.Key(key: k) else { return NSNull() }
            let value = decoded.asKey()
            return hex(value.getData(0, length: value.length))
        }
    case "legacyPeer":
        let k = ValueBoxKey(length: 9)
        k.setUInt8(0, value: 0)
        k.setInt64(1, value: PeerId(op[2] as! Int64).toInt64())
        guard case let .peer(peer)? = StoryPeerStatesTable.Key(key: k) else { return [] }
        let new = StoryPeerStatesTable.Key.peer(peer).asKey()
        return [peer.toInt64(), hex(new.getData(0, length: new.length))]
    default: fatalError("unknown story gap probe")
    }
}

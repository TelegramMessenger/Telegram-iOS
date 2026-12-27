import Foundation
@testable import Postbox

private func countlastIndex(_ index: MessageCountersIndex, _ actions: ArraySlice<Any>) -> [Any] {
    let key = MessageCounterKey(peerId: PeerId(9611), threadId: 8, kind: .mention)
    var reads: [Any] = []
    for raw in actions {
        let action = raw as! [Any]
        func n(_ i: Int) -> Int32 { (action[i] as! NSNumber).int32Value }
        func ids(_ i: Int) -> [Int32] { (action[i] as! [NSNumber]).map { $0.int32Value } }
        switch action[0] as! String {
        case "reset": index.reset(key, holeUpperBound: n(1), count: n(2), confirmed: true, answerMessageIds: ids(3))
        case "touch": index.touch(key)
        case "confirm": index.setConfirmed(key, true)
        case "remove": index.removeRange(key, minId: n(1), maxId: n(2))
        case "fill": index.fillHole(key, range: n(1)...n(2), memberIds: ids(3), count: n(4))
        case "member": index.setMembership(key, id: n(1), isMember: action[2] as! Bool, wasMember: action[3] as! Bool)
        case "delete": index.delete(key, id: n(1))
        case "has": reads.append(index.hasEntry(key, id: n(1)))
        case "keys": reads.append(index.keysWithStats(peerId: key.peerId).map { $0.kind.rawValue }.sorted())
        case "state":
            guard let s = index.stats(key) else { reads.append(NSNull()); continue }
            let holes = index.holes(key).map { [$0.lowerBound, $0.upperBound] }
            reads.append([index.version(key) as Any, s.count, s.knownMembers, s.lowest as Any, s.confirmed,
                          holes, index.members(key, from: 0, limit: 0)] as [Any])
        default: fatalError("unknown counter action")
        }
    }
    return reads
}

private func countlastRead(_ db: PostboxImpl) -> [Any] {
    let table = MessageHistoryReadStateTable(valueBox: db.valueBox, table: db.readStateTable.table,
                                             useCaches: false, seedConfiguration: seed)
    let peer = PeerId(9612)
    func index(_ n: Int32, _ namespace: Int32 = 0) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: peer, namespace: namespace, id: n), timestamp: n * 10)
    }
    let initial = PeerReadState.idBased(maxIncomingReadId: 2, maxOutgoingReadId: 3, maxKnownId: 7, count: 4, markedUnread: true)
    let other = PeerReadState.indexBased(maxIncomingReadIndex: index(5, 1), maxOutgoingReadIndex: index(6, 1), count: 2, markedUnread: false)
    _ = table.resetStates(peer, namespaces: [0: initial, 1: other])
    table.beforeCommit()
    var reads: [Any] = [initial.description, other.description]
    let missing = table.applyIncomingMaxReadIndex(index(8, 2), topMessageIndex: nil) { _, _ in (0, false, []) }
    reads.append([missing.0?.count as Any, missing.1, missing.2.map { $0.id }] as [Any])
    for indices in [[index(8, 2)], [index(2), index(4), index(7)], [index(5, 1), index(6, 1)]] {
        var ids: [Int32] = []
        let (state, invalidate) = table.deleteMessages(peer, indices: indices) { _, namespace, unread in
            ids = unread.map { $0.id.id }
            return (unread.count, namespace == 0)
        }
        table.beforeCommit()
        reads.append([ids, state?.count as Any, invalidate, table.getCombinedState(peer)?.count as Any] as [Any])
    }
    return reads
}

private func countlastTotals(_ db: PostboxImpl) -> [Any] {
    let table = db.messageHistoryMetadataTable
    let tag = PeerSummaryCounterTags(rawValue: 1)
    var views: [MutableUnreadMessageCountsView] = []
    var reads: [Any] = []
    for group in [PeerGroupId.root, .group(78)] {
        let item: UnreadMessageCountsItem = group == .root ? .total(nil) : .totalInGroup(group)
        views.append(MutableUnreadMessageCountsView(postbox: db, items: [item]))
    }
    for group in [PeerGroupId.root, .group(78)] {
        let messages: Int32 = group == .root ? 8 : 3
        let state = ChatListTotalUnreadState(absoluteCounters: [tag: .init(messageCount: messages, chatCount: 3)],
                                             filteredCounters: [tag: .init(messageCount: messages - 2, chatCount: 1)])
        table.setTotalUnreadState(groupId: group, state: state)
        reads.append(views.map { $0.refreshDueToExternalTransaction(postbox: db) })
    }
    reads.append(views.map { $0.refreshDueToExternalTransaction(postbox: db) })
    return reads
}

func countlastProbe(_ op: [Any]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        switch op[1] as! String {
        case "index": return countlastIndex(db.messageCountersIndex, op.dropFirst(2))
        case "read": return countlastRead(db)
        case "totals": return countlastTotals(db)
        case "reload":
            db.messageHistoryMetadataTable.clearMemoryCache()
            return [PeerGroupId.root, .group(78)].map { group -> [Int32] in
                let s = db.messageHistoryMetadataTable.getTotalUnreadState(groupId: group)
                let tag = PeerSummaryCounterTags(rawValue: 1)
                return [s.count(for: .raw, in: .messages, with: tag), s.count(for: .filtered, in: .messages, with: tag),
                        s.count(for: .filtered, in: .chats, with: tag)]
            }
        default: fatalError("unknown counter probe")
        }
    })
}

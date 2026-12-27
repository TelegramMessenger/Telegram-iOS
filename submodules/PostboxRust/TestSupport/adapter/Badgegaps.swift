import Foundation
@testable import Postbox

func badgegapsProbe(_ op: [Any]) -> [Any] {
    if op[1] as! String == "refresh" {
        _ = registerTimingFixtures
        let key = MessageCounterKey(peerId: PeerId(817), threadId: nil, kind: MessageCounterKind(rawValue: 1))
        let held = first(box.transaction { tx in
            (MutableMessageCounterStatsView(postbox: tx.postboxImpl!, keys: [key]), MutablePeerTimeoutAttributesView(postbox: tx.postboxImpl!))
        })
        var result: [Any] = []
        for action in op.dropFirst(2) {
            if let fields = action as? [Any] {
                first(box.transaction { tx in
                    tx.resetMessageCounter(key, holeUpperBound: 30, count: fields[0] as! Int32, confirmed: true, answerMessageIds: [])
                    tx.updatePeersInternal([TimingPeer(id: key.peerId, timeout: fields[1] as? UInt32)], update: { _, updated in updated })
                })
            }
            result.append(first(box.transaction { tx -> [Any] in
                let statsChanged = held.0.refreshDueToExternalTransaction(postbox: tx.postboxImpl!)
                let timeoutChanged = held.1.refreshDueToExternalTransaction(postbox: tx.postboxImpl!)
                let stats = (held.0.immutableView() as! MessageCounterStatsView).stats[key]
                let timeout = (held.1.immutableView() as! PeerTimeoutAttributesView).minValue
                return [statsChanged, timeoutChanged, stats.map { $0.count as Any } ?? NSNull(), timeout.map { $0.timestamp as Any } ?? NSNull()]
            }))
        }
        return result
    }
    if op[1] as! String == "stored" {
        let group = PeerGroupId(rawValue: 4)
        if let rows = op[2] as? [[Int32]] {
            first(box.transaction { tx in
                var map: [Int32: PeerGroupUnreadCountersSummary] = [:]
                for row in rows {
                    map[row[0]] = PeerGroupUnreadCountersSummary(all: PeerGroupUnreadCounters(messageCount: row[1], chatCount: row[2]))
                }
                tx.postboxImpl!.groupMessageStatsTable.set(groupId: group, summary: PeerGroupUnreadCountersCombinedSummary(namespaces: map))
            })
        }
        return first(box.transaction { tx -> [Any] in
            let table = tx.postboxImpl!.groupMessageStatsTable
            table.clearMemoryCache()
            let summary = table.get(groupId: group)
            return [summary.count(countingCategory: .messages, mutedCategory: .all), summary.count(countingCategory: .chats, mutedCategory: .all)]
        })
    }
    if op[1] as! String == "summary" {
        let entries = op[2] as! [[Int32]]
        var map: [Int32: PeerGroupUnreadCountersSummary] = [:]
        for row in entries {
            map[row[0]] = PeerGroupUnreadCountersSummary(all: PeerGroupUnreadCounters(messageCount: row[1], chatCount: row[2]))
        }
        let encoder = PostboxEncoder()
        PeerGroupUnreadCountersCombinedSummary(namespaces: map).encode(encoder)
        let summary = PeerGroupUnreadCountersCombinedSummary(decoder: PostboxDecoder(buffer: ReadBuffer(data: encoder.makeData())))
        let rows = summary.namespaces.keys.sorted().map { ns -> [Int32] in
            let counters = summary.namespaces[ns]!.all
            return [ns, counters.messageCount, counters.chatCount]
        }
        return [rows,summary.count(countingCategory: .messages, mutedCategory: .all),summary.count(countingCategory: .chats, mutedCategory: .all)]
    }
    let index = MessageIndex(id: MessageId(peerId: PeerId(31), namespace: 0, id: 3), timestamp: 200)
    let a = PeerReadState.idBased(maxIncomingReadId: 2, maxOutgoingReadId: 3, maxKnownId: 6, count: 2, markedUnread: false)
    let b = PeerReadState.indexBased(maxIncomingReadIndex: index, maxOutgoingReadIndex: index, count: 1, markedUnread: true)
    let original = CombinedPeerReadState(states: [(0,a),(1,b)])
    let comparisons: [[(Int32, PeerReadState)]] = [[(Int32(1),b),(0,a)],[(0,a)],[(0,a),(2,b)],[(0,a),(1,b.withCount(2))]]
    return [a.maxKnownId as Any, b.maxKnownId.map { $0 as Any } ?? NSNull(), b.withCount(0).isUnread, a.withCount(0).isUnread, b.withAddedCount(3).count, original.count, original.markedUnread, original.isIncomingMessageIndexRead(index), original.isOutgoingMessageIndexRead(index),comparisons.map { original == CombinedPeerReadState(states:$0) }]
}

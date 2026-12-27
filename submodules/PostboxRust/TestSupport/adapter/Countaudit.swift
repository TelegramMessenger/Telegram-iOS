import Foundation
@testable import Postbox

func countauditProbe(_ op: [Any]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let peer = PeerId(9631)
        if op[1] as! String == "read-cache" {
            let table = db.readStateTable
            func store(_ count: Int32) {
                _ = table.resetStates(peer, namespaces: [0: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 10, count: count, markedUnread: false)])
            }
            store(3)
            table.beforeCommit()
            table.clearMemoryCache()
            let persisted = table.getCombinedState(peer)?.count
            store(5)
            let pending = table.getCombinedState(peer)?.count
            for _ in 0..<(op[2] as! Int) { table.ageMemoryCache() }
            table.beforeCommit()
            table.clearMemoryCache()
            return [persisted as Any, pending as Any, table.getCombinedState(peer)?.count as Any]
        }
        if op[1] as! String == "timeouts" {
            let table = PeerTimeoutPropertiesTable(valueBox: db.valueBox, table: db.peerTimeoutPropertiesTable.table, useCaches: false)
            var reads: [Any] = []
            for raw in op.dropFirst(2) {
                let n = (raw as! NSNumber).intValue
                if n > 0 {
                    table.add(peerId: peer, timestamp: UInt32(n))
                } else {
                    table.remove(peerId: peer, timestamp: UInt32(-n))
                }
                table.beforeCommit()
                reads.append(table.min()?.timestamp as Any)
            }
            return reads
        }
        let tag = MemoryBuffer(data: Data([0x9a]))
        let custom = db.messageCustomTagHoleIndexTable
        let paired = db.messageCustomTagWithTagHoleIndexTable
        var ops: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
        for range: ClosedRange<Int32> in [-5...0, 4...6, 14...17] {
            custom.add(peerId: peer, threadId: 9, tag: tag, namespace: 0, range: range, operations: &ops)
            paired.add(peerId: peer, threadId: 9, tag: tag, regularTag: 8, namespace: 0, range: range, operations: &ops)
        }
        let history = db.messageHistoryHoleIndexTable
        let threads = db.messageHistoryThreadHoleIndexTable
        history.add(peerId: peer, namespace: 1, space: .everywhere, range: 5...8, operations: &ops)
        threads.add(peerId: peer, threadId: 9, namespace: 2, space: .everywhere, range: 7...11, operations: &ops)
        let a = custom.closest(peerId: peer, threadId: 9, tag: tag, namespace: 0, range: 8...12)
        let b = paired.closest(peerId: peer, threadId: 9, tag: tag, regularTag: 8, namespace: 0, range: 8...12)
        let peers = history.peerNamespaces(space: .everywhere).filter { $0.peerId == peer }.map { $0.namespace }.sorted()
        let topics = threads.threads(space: .everywhere).filter { $0.peerId == peer }.map { [$0.threadId, Int64($0.namespace)] }
        return [Array(a), Array(b), peers, topics, ops.values.map { $0.count }.reduce(0, +)]
    })
}

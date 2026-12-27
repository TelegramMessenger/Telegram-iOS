import Foundation
@testable import Postbox

private func edgeIndex(_ index: MessageIndex) -> [Int64] {
    [index.id.peerId.toInt64(), Int64(index.id.namespace), Int64(index.id.id), Int64(index.timestamp)]
}

private func edgeKeys<T: Hashable>(_ keys: [T]) -> [Any] {
    var first: [T: Int] = [:]
    let positions = keys.enumerated().map { offset, key in
        if let position = first[key] { return position }
        first[key] = offset
        return offset
    }
    return [positions, Set(keys).count, keys.map { $0 == keys[0] },
        keys.allSatisfy { key in key != keys[0] || key.hashValue == keys[0].hashValue }]
}

func valueedgeProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "tags":
        return (op[2] as! [UInt32]).map { raw in
            let global = GlobalMessageTags(rawValue: raw)
            let local = LocalMessageTags(rawValue: raw)
            return [global.hashValue == raw.hashValue, local.hashValue == raw.hashValue]
        }
    case "keys":
        let rows = op[2] as! [[Int64]]
        let ids = rows.map { MessageId(peerId: PeerId($0[0]), namespace: Int32($0[1]), id: Int32($0[2])) }
        let threads = rows.indices.map { MessageThreadKey(peerId: ids[$0].peerId, threadId: rows[$0].count == 4 ? rows[$0][3] : 0) }
        let bound = threads.map { PeerAndBoundThreadId(peerId: $0.peerId, threadId: $0.threadId) }
        let messages = rows.indices.map { i in
            MessageAndThreadId(messageId: ids[i], threadId: rows[i].count == 4 ? rows[i][3] : nil)
        }
        return [edgeKeys(threads), edgeKeys(bound), edgeKeys(messages)]
    case "index":
        let fields = op[2] as! [Int64]
        let peer = PeerId(fields[0])
        let namespace = Int32(fields[1])
        let id = MessageId(peerId: peer, namespace: namespace, id: Int32(fields[2]))
        let time = Int32(fields[3])
        func store(_ identifier: StoreMessageId) -> StoreMessage {
            StoreMessage(id: identifier, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: time, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil,
                text: "", attributes: [], media: [])
        }
        let full = store(.Id(id))
        let partial = store(.Partial(peer, namespace))
        let index = full.index!
        return [full.id.namespace, partial.id.namespace, partial.index == nil, edgeIndex(index),
            edgeIndex(index.globalPredecessor()), edgeIndex(.upperBound(peerId: peer, timestamp: time, namespace: namespace))]
    default: fatalError("unknown value case")
    }
}

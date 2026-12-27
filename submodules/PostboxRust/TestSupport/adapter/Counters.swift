import Foundation
@testable import Postbox
import SwiftSignalKit

private func readSnapshot(_ state: CombinedPeerReadState?) -> Any {
    guard let state else { return NSNull() }
    let rows = state.states.sorted { $0.0 < $1.0 }.map { ns, value -> [Any] in
        switch value {
        case let .idBased(i, o, k, count, mark):
            return [ns, i, o, k, count, mark]
        case let .indexBased(i, o, count, mark):
            return [ns, i.id.id, i.timestamp, o.id.id, o.timestamp, count, mark]
        }
    }
    return [state.count, state.markedUnread, state.isUnread, rows] as [Any]
}

private func syncSnapshot(_ operation: PeerReadStateSynchronizationOperation?) -> Any {
    switch operation {
    case .none: return NSNull()
    case .Validate: return ["validate"]
    case let .Push(state, thenSync): return ["push", thenSync, readSnapshot(state)] as [Any]
    }
}

private func statsSnapshot(_ value: MessageCounterStats?) -> Any {
    guard let value else { return NSNull() }
    return [value.count, value.knownMembers, value.lowest as Any, value.confirmed] as [Any]
}

private var unreadSubscription: Disposable?
private let unreadUpdates = Atomic<[[Any]]>(value: [])

func countersProbe(_ op: [Any]) -> [Any] {
    func n(_ i: Int) -> Int32 { (op[i] as! NSNumber).int32Value }
    func thread(_ i: Int) -> Int64? { (op[i] as? NSNumber)?.int64Value }
    let action = op[1] as! String
    let peer = PeerId(namespace: ._internalFromInt32Value(0), id: ._internalFromInt64Value(Int64(n(2))))
    let ns = n(3)
    func id(_ v: Int32) -> MessageId { MessageId(peerId: peer, namespace: ns, id: v) }
    func index(_ i: Int) -> MessageIndex { MessageIndex(id: id(n(i)), timestamp: n(i + 1)) }
    let item = UnreadMessageCountsItem.peer(id: peer, handleThreads: false)
    switch action {
    case "watch":
        unreadSubscription?.dispose()
        unreadSubscription = box.unreadMessageCountsView(items: [item]).start(next: { view in
            if let (count, marked) = view.countOrUnread(for: item) {
                _ = unreadUpdates.modify { $0 + [[count, marked]] }
            }
        })
        barrier()
        return unreadUpdates.swap([])
    case "drain", "stop":
        if action == "stop" {
            unreadSubscription?.dispose()
            unreadSubscription = nil
        }
        barrier()
        return unreadUpdates.swap([])
    case "read":
        let direct = first(box.transaction { readSnapshot($0.getCombinedPeerReadState(peer)) })
        let key = PostboxViewKey.combinedReadState(peerId: peer, handleThreads: true)
        let view = first(box.combinedView(keys: [key])).views[key] as! CombinedReadStateView
        let unread = first(box.unreadMessageCountsView(items: [item]))
        return [direct, readSnapshot(view.state), unread.count(for: item) as Any]
    case "sync":
        let direct = first(box.transaction { syncSnapshot($0.getIncomingReadStateSynchronizationOperation(peer)) })
        return [direct, syncSnapshot(first(box.synchronizePeerReadStatesView()).operations[peer])]
    case "tag", "replace", "custom":
        let mask = MessageTags(rawValue: UInt32(n(4)))
        let tid = thread(5)
        if action == "custom" {
            return first(box.transaction { $0.getMessageTagSummaryCustomTags(peerId: peer, threadId: tid, tagMask: mask, namespace: ns).map { hex($0.makeData()) }.sorted() })
        }
        let custom = (op[6] as? String).map { MemoryBuffer(data: bytes($0)) }
        let direct = first(box.transaction { tx -> Any in
            if action == "replace" {
                tx.replaceMessageTagSummary(peerId: peer, threadId: tid, tagMask: mask, namespace: ns, customTag: custom, count: n(7), maxId: n(8))
            }
            guard let s = tx.getMessageTagSummary(peerId: peer, threadId: tid, tagMask: mask, namespace: ns, customTag: custom) else { return NSNull() }
            return [s.version, s.count, s.range.maxId, s.range.contains(n(9))] as [Any]
        })
        let key = PostboxViewKey.historyTagSummaryView(tag: mask, peerId: peer, threadId: tid, namespace: ns, customTag: custom)
        let view = first(box.combinedView(keys: [key])).views[key] as! MessageHistoryTagSummaryView
        return [direct, view.count as Any]
    case "stats", "reset", "member", "fill", "confirm", "touch":
        let counter = MessageCounterKey(peerId: peer, threadId: thread(4), kind: MessageCounterKind(rawValue: ns))
        if action == "stats" {
            var result = first(box.transaction { tx -> [Any] in
                let holes = tx.getMessageCounterHoles(counter).map { [$0.lowerBound, $0.upperBound] }
                return [statsSnapshot(tx.getMessageCounterStats(counter)), holes, tx.getMessageCounterMembers(counter, from: n(5), limit: Int(n(6)))]
            })
            let key = PostboxViewKey.messageCounterStats(keys: [counter])
            let view = first(box.combinedView(keys: [key])).views[key] as! MessageCounterStatsView
            result.append(statsSnapshot(view.stats[counter]))
            return result
        }
        let mark = first(box.transaction { tx -> Int64 in
            let mark = tx.messageCounterChangeMark()
            switch action {
            case "reset": tx.resetMessageCounter(counter, holeUpperBound: n(5), count: n(6), confirmed: op[7] as! Bool, answerMessageIds: [])
            case "member": tx.setUnstoredMessageCounterMembership(counter, id: n(5), isMember: op[6] as! Bool)
            case "fill": tx.fillMessageCounterHole(counter, range: n(5)...n(6), memberIds: (op[7] as! [NSNumber]).map { $0.int32Value }, count: (op[8] as? NSNumber)?.int32Value)
            case "confirm": tx.setMessageCounterConfirmed(counter, confirmed: op[5] as! Bool)
            default: tx.touchMessageCounter(counter)
            }
            return mark
        })
        return [first(box.transaction { $0.messageCounterChanged(counter, since: mark) })]
    default: break
    }
    return first(box.transaction { tx -> [Any] in
        switch action {
        case "ids":
            tx.resetIncomingReadStates([peer: [ns: .idBased(maxIncomingReadId: n(4), maxOutgoingReadId: n(5), maxKnownId: n(6), count: n(7), markedUnread: op[8] as! Bool)]])
        case "indices":
            tx.resetIncomingReadStates([peer: [ns: .indexBased(maxIncomingReadIndex: index(4), maxOutgoingReadIndex: index(6), count: n(8), markedUnread: op[9] as! Bool)]])
        case "boundary":
            let state = tx.getCombinedPeerReadState(peer)
            return [state?.isIncomingMessageIndexRead(index(4)) as Any, state?.isOutgoingMessageIndexRead(index(4)) as Any]
        case "incoming": tx.applyIncomingReadMaxId(id(n(4)))
        case "outgoing": tx.applyOutgoingReadMaxId(id(n(4)))
        case "mark": tx.applyMarkUnread(peerId: peer, namespace: ns, value: op[4] as! Bool, interactive: op[5] as! Bool)
        case "validate": tx.setNeedsIncomingReadStateSynchronization(peer)
        case "push": tx.setNeedsIncomingReadStatePush(peer, thenSync: op[4] as! Bool)
        case "ack": tx.confirmSynchronizedIncomingReadState(peer)
        case "add":
            tx.updatePeersInternal([FixturePeer(id: peer, title: "Counter")], update: { _, updated in updated })
            let messages = (op[4] as! [NSNumber]).map { number -> StoreMessage in
                let v = number.int32Value
                return StoreMessage(id: id(v), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000 + v, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "Unread", attributes: [], media: [])
            }
            _ = tx.addMessages(messages, location: .UpperHistoryBlock)
        case "delete": tx.deleteMessages((op[4] as! [NSNumber]).map { id($0.int32Value) }, forEachMedia: nil)
        default: fatalError("unknown counters operation")
        }
        return []
    })
}

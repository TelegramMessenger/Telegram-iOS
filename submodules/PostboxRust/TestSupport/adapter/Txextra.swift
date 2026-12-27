import Foundation
@testable import Postbox

private func txextraNumber(_ value: Any) -> NSNumber { value as! NSNumber }
private func txextraPeer(_ value: Any) -> PeerId { PeerId(Int64(value as! String)!) }
private func txextraOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

func txextraProbe(_ op: [Any]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var result: [Any] = []
        for item in op.dropFirst() {
            let a = item as! [Any]
            func n(_ i: Int) -> NSNumber { txextraNumber(a[i]) }
            func group(_ i: Int) -> PeerGroupId { PeerGroupId(rawValue: n(i).int32Value) }
            func peer(_ i: Int) -> PeerId { txextraPeer(a[i]) }
            func id(_ peerId: PeerId, _ namespace: Int32, _ value: Int32) -> MessageId {
                MessageId(peerId: peerId, namespace: namespace, id: value)
            }
            switch a[0] as! String {
            case "empty-delta":
                let peer = PeerId(42)
                let message = id(peer, 0, 11)
                let delta: PostboxTransaction
                switch a[1] as! String {
                case "none": delta = guardReplay([:])
                case "timestamp": delta = guardReplay([:], timestamps: [peer: .init(value: nil)])
                case "unsent": delta = guardReplay([:], unsent: [.Remove(message)])
                case "local": delta = guardReplay([:], local: [.Update(LocalMessageTags(rawValue: 1), message)])
                case "summary":
                    let key = PendingMessageActionsSummaryKey(type: .init(rawValue: 7), peerId: peer, namespace: 0)
                    delta = guardReplay([:], summaries: [key: 0])
                case "failed": delta = guardReplay([:], failed: [peer])
                case "subscriptions": delta = guardReplay([:], subscriptions: [.replaceAll(key: .hidden)])
                default: preconditionFailure()
                }
                result.append(delta.isEmpty)
            case "peers":
                tx.updatePeersInternal(a.dropFirst().map { FixturePeer(id: txextraPeer($0), title: $0 as! String) }) { _, updated in updated }
            case "put":
                let message = StoreMessage(id: id(peer(1), n(2).int32Value, n(3).int32Value), customStableId: nil,
                    globallyUniqueId: nil, groupingKey: nil, threadId: (a[5] as? NSNumber)?.int64Value,
                    timestamp: n(4).int32Value, flags: [], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: "transaction fixture", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "inclusion":
                let inclusion: PeerChatListInclusion
                if a[2] is NSNull {
                    inclusion = .notIncluded
                } else {
                    inclusion = .ifHasMessagesOrOneOf(groupId: group(2), pinningIndex: (a[3] as? NSNumber)?.uint16Value, minTimestamp: nil)
                }
                tx.updatePeerChatListInclusion(peer(1), inclusion: inclusion)
            case "get-inclusion":
                switch tx.getPeerChatListInclusion(peer(1)) {
                case .notIncluded: result.append(NSNull())
                case let .ifHasMessagesOrOneOf(group, pinning, _): result.append([group.rawValue, txextraOptional(pinning)] as [Any])
                }
            case "pins":
                result.append(tx.getPinnedItemIds(groupId: group(1)).map { item in
                    let pid: PeerId
                    switch item { case let .peer(peerId): pid = peerId }
                    return String(pid.toInt64())
                })
            case "hole-mark":
                result.append(String(tx.holeAdditionSequence()))
            case "add-hole":
                let range = n(3).int32Value ... n(4).int32Value
                for _ in 0 ..< n(5).intValue {
                    tx.addHole(peerId: peer(1), threadId: (a[6] as? NSNumber)?.int64Value, namespace: n(2).int32Value,
                        space: .everywhere, range: range)
                }
            case "hole-since":
                result.append(tx.holeAdded(peerId: peer(1), namespace: n(2).int32Value,
                    intersecting: n(3).int32Value ... n(4).int32Value, since: Int64(a[5] as! String)!))
            case "reset-custom":
                tx.resetCustomTagHoles()
            case "thread-count":
                let pid = peer(1)
                let namespace = n(2).int32Value
                let to = MessageIndex(id: id(pid, namespace, n(5).int32Value), timestamp: n(6).int32Value)
                result.append(txextraOptional(tx.getThreadMessageCount(peerId: pid, threadId: n(3).int64Value,
                    namespace: namespace, fromIdExclusive: (a[4] as? NSNumber)?.int32Value, toIndex: to)))
            case "set-thread":
                let info = (a[3] as? String).map { data in
                    StoredMessageHistoryThreadInfo(data: CodableEntry(data: bytes(data)),
                        summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
                }
                tx.setMessageHistoryThreadInfo(peerId: peer(1), threadId: n(2).int64Value, info: info)
            case "get-thread":
                result.append(txextraOptional(tx.getMessageHistoryThreadInfo(peerId: peer(1), threadId: n(2).int64Value).map { hex($0.data.data) }))
            case "threads":
                result.append(tx.setMessageHistoryThreads(peerId: peer(1)))
            case "stored":
                result.append(txextraOptional(tx.storedMessageId(peerId: peer(1), namespace: n(2).int32Value, timestamp: n(3).int32Value)?.id))
            case "top":
                result.append(txextraOptional(tx.getTopPeerMessageIndex(peerId: peer(1)).map { [$0.id.namespace, $0.id.id, $0.timestamp] }))
            case "read-reset":
                tx.resetIncomingReadStates([peer(1): [n(2).int32Value: .idBased(maxIncomingReadId: n(3).int32Value,
                    maxOutgoingReadId: 0, maxKnownId: n(4).int32Value, count: n(5).int32Value, markedUnread: false)]])
            case "count-incoming":
                tx.countIncomingMessage(id: id(peer(1), n(2).int32Value, n(3).int32Value))
            case "unread":
                result.append(txextraOptional(tx.getCombinedPeerReadState(peer(1))?.count))
            case "exists":
                result.append(tx.messageExists(id: id(peer(1), n(2).int32Value, n(3).int32Value)))
            default:
                fatalError("unknown transaction fixture action")
            }
        }
        return result
    })
}

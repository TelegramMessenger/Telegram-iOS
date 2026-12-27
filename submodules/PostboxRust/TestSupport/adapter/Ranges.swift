import Foundation
import Postbox

private func rangeMedia(_ tx: Transaction, _ lower: MessageIndex?, _ upper: MessageIndex?, _ limit: Int) -> [Any] {
    let (peers, media, next) = tx.enumerateMedia(lowerBound: lower, upperBound: upper, limit: limit)
    let page = tx.enumerateMediaMessages(lowerBound: lower, upperBound: upper, limit: limit)
    let byPeer = Dictionary(uniqueKeysWithValues: peers.map { (String($0.key.toInt64()), $0.value.map { $0.id }.sorted()) })
    let messages = Dictionary(uniqueKeysWithValues: page.messagesByMediaId.map { (String($0.key.id), $0.value.map { $0.id }) })
    return [byPeer, media.keys.map { $0.id }.sorted(), next?.id.id as Any, messages,
            page.mediaMap.keys.map { $0.id }.sorted(), page.nextLowerBound?.id.id as Any]
}

private func rangeAction(_ tx: Transaction, peer: PeerId, ns: Int32, action a: [Any]) -> Any? {
    func n(_ i: Int) -> Int32 { a[i] as! Int32 }
    func id(_ value: Int32) -> MessageId { MessageId(peerId: peer, namespace: ns, id: value) }
    func index(_ pair: [Int32]) -> MessageIndex { MessageIndex(id: id(pair[0]), timestamp: pair[1]) }
    func tag(_ i: Int) -> MessageTags { MessageTags(rawValue: a[i] as! UInt32) }
    switch a[0] as! String {
    case "store":
        let messages = (a[1] as! [[String: Any]]).map { row -> StoreMessage in
            let forward = (row["forward"] as? Int64).map { author in
                StoreMessageForwardInfo(authorId: PeerId(author), sourceId: PeerId(89), sourceMessageId: id(33),
                    date: 10, authorSignature: nil, psaType: nil, flags: [])
            }
            let attributes = (row["custom"] as? [String] ?? []).map { FixtureTag($0) }
            return StoreMessage(id: id(row["id"] as! Int32), customStableId: nil, globallyUniqueId: row["uid"] as? Int64,
                groupingKey: nil, threadId: row["thread"] as? Int64, timestamp: row["time"] as! Int32, flags: [],
                tags: MessageTags(rawValue: row["tag"] as? UInt32 ?? 0), globalTags: [], localTags: [],
                forwardInfo: forward, authorId: (row["author"] as? Int64).map(PeerId.init),
                text: "range", attributes: attributes, media: [])
        }
        _ = tx.addMessages(messages, location: .Random)
    case "all":
        var result: [[Int32]] = []
        tx.withAllMessages(peerId: peer, namespace: a[1] as? Int32) { message in
            result.append([message.id.namespace, message.id.id])
            return result.count < (a[2] as! Int)
        }
        return result
    case "fetch":
        let messages = tx.getMessages(peerId: peer, namespace: ns, from: index(a[1] as! [Int32]),
            includeFrom: a[2] as! Bool, to: index(a[3] as! [Int32]), limit: a[4] as! Int)
        return messages.map { $0.id.id }
    case "thread":
        let messages = tx.getMessagesWithThreadId(peerId: peer, namespace: ns, threadId: a[5] as! Int64,
            from: index(a[1] as! [Int32]), includeFrom: a[2] as! Bool, to: index(a[3] as! [Int32]), limit: a[4] as! Int)
        return messages.map { $0.id.id }
    case "deleteAuthor":
        tx.removeAllMessagesWithAuthor(peer, authorId: PeerId(a[1] as! Int64), namespace: ns, forEachMedia: nil)
    case "deleteForward":
        tx.removeAllMessagesWithForwardAuthor(peer, forwardAuthorId: PeerId(a[1] as! Int64), namespace: ns, forEachMedia: nil)
    case "recent": return (a[1] as! [Int32]).map { tx.wasMessageDeletedRecently(id($0)) }
    case "clear":
        let namespaces: MessageIdNamespaces
        switch a[4] as! String {
        case "just": namespaces = .just([ns])
        case "except": namespaces = .not([ns])
        default: namespaces = .all
        }
        tx.clearHistory(peer, threadId: a[1] as? Int64, minTimestamp: a[2] as? Int32, maxTimestamp: a[3] as? Int32,
            namespaces: namespaces, forEachMedia: nil)
    case "close":
        tx.closeHistoryRange(peerId: peer, threadId: a[1] as? Int64, namespace: ns, space: .everywhere, range: n(2)...n(3))
    case "holes":
        let gaps = tx.getHoles(peerId: peer, threadId: a[1] as? Int64, namespace: ns, space: .everywhere, in: n(2)...n(3))
        return gaps.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
    case "scan":
        var ids: [Int32] = []
        func collect(_ m: Message) -> Bool {
            ids.append(m.id.id)
            return a[3] as! Bool
        }
        if let thread = a[2] as? Int64 {
            tx.scanMessages(peerId: peer, threadId: thread, namespace: ns, tag: tag(1), collect)
        } else {
            tx.scanMessages(peerId: peer, namespace: ns, tag: tag(1), collect)
        }
        return ids
    case "top":
        var ids: [Int32] = []
        tx.scanTopMessages(peerId: peer, namespace: ns, limit: a[1] as! Int) { message in
            ids.append(message.id.id)
            return a[2] as! Bool
        }
        return ids
    case "attributes":
        var result: [[Any]] = []
        tx.scanMessageAttributes(peerId: peer, namespace: ns, limit: a[1] as! Int) { mid, attrs in
            result.append([mid.id, attrs.compactMap { ($0 as? FixtureTag).map { hex($0.tag.makeData()) } }])
            return a[2] as! Bool
        }
        return result
    case "reindex":
        tx.reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: peer, threadId: a[1] as? Int64,
            tag: MemoryBuffer(data: bytes(a[2] as! String)))
    case "summary":
        let summary = tx.getMessageTagSummary(peerId: peer, threadId: a[1] as? Int64, tagMask: tag(2),
            namespace: ns, customTag: MemoryBuffer(data: bytes(a[3] as! String)))
        return summary.map { $0.count as Any } ?? NSNull()
    case "first":
        let m = tx.firstMessageInRange(peerId: peer, namespace: ns, tag: tag(1), timestampMax: n(3), timestampMin: n(2))
        return m.map { $0.id.id as Any } ?? NSNull()
    case "pick":
        let ignored = (a[2] as! [Int32]).map(id)
        let result = tx.findRandomMessage(peerId: peer, namespace: ns, tag: tag(1), ignoreIds: (ignored, Set(ignored)))
        return result.map { $0.id.id as Any } ?? NSNull()
    case "media": return rangeMedia(tx, (a[1] as? [Int32]).map(index), (a[2] as? [Int32]).map(index), a[3] as! Int)
    default: fatalError("unknown range action")
    }
    return nil
}

func rangesProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId(namespace: ._internalFromInt32Value(op[1] as! Int32), id: ._internalFromInt64Value(op[2] as! Int64))
    return first(box.transaction { tx in
        op.dropFirst(4).compactMap { rangeAction(tx, peer: peer, ns: op[3] as! Int32, action: $0 as! [Any]) }
    })
}

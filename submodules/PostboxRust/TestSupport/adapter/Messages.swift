import Foundation
import Postbox
private func messageFields(_ message: Message) -> [Any] {
    [message.id.peerId.toInt64(), message.id.namespace, message.id.id, message.timestamp,
     message.text, message.groupingKey as Any, message.tags.rawValue, message.stableVersion]
}

func messagesProbe(_ op: [Any]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let peer = PeerId((op[1] as! NSNumber).int64Value)
        let ns = (op[2] as! NSNumber).int32Value
        func id(_ number: Int32) -> MessageId { MessageId(peerId: peer, namespace: ns, id: number) }
        var reads: [Any] = []
        for action in op.dropFirst(3) {
            let a = action as! [Any]
            func number(_ i: Int) -> NSNumber { a[i] as! NSNumber }
            func mid(_ i: Int) -> MessageId { id(number(i).int32Value) }
            switch a[0] as! String {
            case "add", "edit":
                let text = a[3] as? String ?? String(decoding: a[3] as! [UInt8], as: UTF8.self)
                let message = StoreMessage(id: mid(1), customStableId: nil, globallyUniqueId: nil,
                    groupingKey: (a[4] as? NSNumber)?.int64Value, threadId: nil, timestamp: number(2).int32Value,
                    flags: [], tags: MessageTags(rawValue: number(5).uint32Value), globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: text, attributes: [], media: [])
                if a[0] as! String == "add" {
                    _ = tx.addMessages([message], location: .Random)
                } else {
                    tx.updateMessage(mid(1)) { _ in .update(message) }
                }
            case "skip":
                tx.updateMessage(mid(1)) { old in
                    reads.append(messageFields(old))
                    return .skip
                }
            case "get":
                reads.append(tx.getMessage(mid(1)).map(messageFields) as Any)
            case "exists":
                reads.append(tx.messageExists(id: mid(1)))
            case "ids":
                let range = number(1).int32Value ... number(2).int32Value
                let ids = tx.messageIdsInRange(peerId: peer, namespace: ns, range: range,
                    limit: number(3).intValue, fromUpperBound: number(4).boolValue)
                reads.append(ids.map { $0.id })
            case "top":
                reads.append(tx.getTopPeerMessageId(peerId: peer, namespace: ns)?.id as Any)
            case "at":
                reads.append(tx.findMessageAtAbsoluteIndex(peerId: peer, namespace: ns, index: number(1).intValue)?.id.id as Any)
            case "exact":
                reads.append(tx.findMessageIdByTimestamp(peerId: peer, namespace: ns, timestamp: number(1).int32Value)?.id as Any)
            case "closest":
                reads.append(tx.findClosestMessageIdByTimestamp(peerId: peer, timestamp: number(1).int32Value)?.id as Any)
            case "group":
                reads.append(tx.getMessageGroup(mid(1))?.map { $0.id.id } as Any)
            case "regroup":
                tx.updateMessageGroupingKeysAtomically((a[1] as! [NSNumber]).map { id($0.int32Value) }, groupingKey: number(2).int64Value)
            case "global":
                reads.append(tx.messageIdsForGlobalIds(a[1] as! [Int32]).map { [$0.peerId.toInt64(),Int64($0.id)] })
            case "delete-global":
                tx.deleteMessagesWithGlobalIds(a[1] as! [Int32], forEachMedia: nil)
            case "stored":
                reads.append(tx.filterStoredMessageIds(Set((a[1] as! [Int32]).map(id))).map { $0.id }.sorted())
            case "delete":
                tx.deleteMessages((a[1] as! [NSNumber]).map { id($0.int32Value) }, forEachMedia: nil)
            case "deleteRange":
                tx.deleteMessagesInRange(peerId: peer, namespace: ns, minId: number(1).int32Value, maxId: number(2).int32Value, forEachMedia: nil)
            case "recent":
                reads.append(tx.wasMessageDeletedRecently(mid(1)))
            case "forget":
                tx.forgetRecentlyDeletedMessages(peerId: peer)
            case "search":
                let tags = (a[2] as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }
                let hits = tx.searchMessages(peerId: a[3] as! Bool ? nil : peer, query: a[1] as! String, tags: tags)
                reads.append(hits.map { [$0.id.peerId.toInt64(), Int64($0.id.namespace), Int64($0.id.id)] }.sorted { $0.lexicographicallyPrecedes($1) })
            default: fatalError("unknown message action")
            }
        }
        return reads
    })
}

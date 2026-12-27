import Foundation
@testable import Postbox
import SwiftSignalKit

final class FixtureTag: MessageAttribute {
    static let register: Void = {
        declareEncodable(FixtureTag.self, f: { FixtureTag(decoder: $0) })
    }()
    let tag: MemoryBuffer
    init(_ value: String) { tag = MemoryBuffer(data: bytes(value)) }
    init(decoder: PostboxDecoder) { tag = decoder.decodeBytesForKey("t")! }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeBytes(tag, forKey: "t") }
}

private func tagId(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.id)]
}

private func tagFields(_ message: Message) -> [Any] {
    [message.id.id, message.timestamp, message.tags.rawValue, message.localTags.rawValue,
     message.globalTags.rawValue, message.customTags.map { hex($0.makeData()) }, message.threadId as Any]
}

private func tagRead(_ tx: Transaction, _ peer: PeerId, _ a: [Any]) -> Any? {
    func n(_ i: Int) -> NSNumber { a[i] as! NSNumber }
    func id(_ i: Int) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n(i).int32Value) }
    func thread(_ i: Int) -> Int64? { (a[i] as? NSNumber)?.int64Value }
    func mask(_ i: Int) -> MessageTags { MessageTags(rawValue: n(i).uint32Value) }
    let name = a[0] as! String
    switch name {
    case "add", "edit":
        let attributes = (a[6] as! [String]).map { FixtureTag($0) }
        let message = StoreMessage(id: id(1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: thread(7), timestamp: n(2).int32Value, flags: [], tags: mask(3),
            globalTags: GlobalMessageTags(rawValue: n(5).uint32Value), localTags: LocalMessageTags(rawValue: n(4).uint32Value),
            forwardInfo: nil, authorId: nil, text: "tag", attributes: attributes, media: [])
        if name == "add" {
            _ = tx.addMessages([message], location: .Random)
        } else {
            tx.updateMessage(id(8)) { _ in .update(message) }
        }
    case "legacy-custom", "repair-custom", "inspect-custom":
        let db = tx.postboxImpl!
        let index = MessageIndex(id: id(1), timestamp: n(2).int32Value)
        let custom = MemoryBuffer(data: bytes(a[3] as! String))
        let topic = thread(4)
        if name == "legacy-custom" {
            db.messageCustomTagTable.add(threadId: topic, tag: custom, index: index)
        } else if name == "repair-custom" {
            tx.reindexSavedMessagesCustomTagsWithTagsIfNeeded(peerId: peer, threadId: topic, tag: custom)
        }
        let mapped = db.messageCustomTagIdTable.get(tag: custom)
        let ready = db.messageHistoryMetadataTable.isPeerCustomTagReindexed(peerId: peer, threadId: topic, tag: mapped)
        return [ready] + [UInt32(1), 2, 4].map {
            db.messageCustomTagWithTagTable.entryExists(threadId: topic, tag: custom, regularTag: $0, index: index)
        }
    case "delete": tx.deleteMessages([id(1)], forEachMedia: nil)
    case "get":
        guard let message = tx.getMessage(id(1)) else { return NSNull() }
        return tagFields(message)
    case "local":
        return tx.getMessageIdsWithLocalTag(LocalMessageTags(rawValue: n(1).uint32Value)).map(tagId)
    case "fill":
        tx.replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags(rawValue: n(1).uint32Value),
            index: .absoluteUpperBound(), with: nil, messages: [])
    case "purge": tx.removeAllMessagesWithGlobalTag(tag: GlobalMessageTags(rawValue: n(1).uint32Value))
    case "regular":
        return tx.getMessageIndicesWithTag(peerId: peer, threadId: thread(2), namespace: 0, tag: mask(1)).map { $0.id.id }
    case "id-range":
        return tx.messageIdsInRange(peerId: peer, namespace: n(1).int32Value, range: n(2).int32Value ... n(3).int32Value,
            limit: n(4).intValue, fromUpperBound: n(5).boolValue).map { $0.id }
    case "thread-range":
        let tag = (a[2] as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }
        return tx.messageIndicesInThread(peerId: peer, threadId: n(1).int64Value, namespace: 0, tag: tag,
            range: n(3).int32Value ... n(4).int32Value, limit: n(5).intValue, fromUpperBound: n(6).boolValue).map { $0.id.id }
    case "range":
        let limits = n(2).int32Value ... n(3).int32Value
        return tx.messageIndicesWithTag(peerId: peer, namespace: 0, tag: mask(1), range: limits,
            limit: n(4).intValue, fromUpperBound: n(5).boolValue).map { $0.id.id }
    case "custom":
        return tx.getMessagesWithCustomTag(peerId: peer, namespace: 0, threadId: thread(2),
            customTag: MemoryBuffer(data: bytes(a[1] as! String)), from: .upperBound(peerId: peer, namespace: 0),
            includeFrom: false, to: .lowerBound(peerId: peer, namespace: 0), limit: n(3).intValue).map { $0.id.id }
    case "replace":
        tx.replaceMessageTagSummary(peerId: peer, threadId: nil, tagMask: mask(1), namespace: 0, customTag: nil,
            count: n(2).int32Value, maxId: n(3).int32Value)
    case "summary":
        let tag = (a[2] as? String).map { MemoryBuffer(data: bytes($0)) }
        guard let s = tx.getMessageTagSummary(peerId: peer, threadId: thread(3), tagMask: mask(1), namespace: 0,
            customTag: tag) else { return NSNull() }
        return [s.version, s.count, s.range.maxId]
    default: fatalError("unknown tag action")
    }
    return nil
}

func tagsProbe(_ op: [Any]) -> [Any] {
    let peer = PeerId((op[1] as! NSNumber).int64Value)
    switch op[2] as! String {
    case "tx":
        return first(box.transaction { tx in op.dropFirst(3).compactMap { tagRead(tx, peer, $0 as! [Any]) } })
    case "global":
        let tag = GlobalMessageTags(rawValue: op[3] as! UInt32)
        let key = PostboxViewKey.globalMessageTags(globalTag: tag, position: .absoluteUpperBound(), count: 32, groupingPredicate: nil)
        let view = first(box.combinedView(keys: [key])).views[key] as! GlobalMessageTagsView
        return view.entries.map { entry -> Any in
            switch entry {
            case let .message(message): return tagId(message.id) + [Int64(message.timestamp)]
            case let .hole(index): return ["hole", index.timestamp]
            }
        }
    case "counts":
        let key = PostboxViewKey.historyCustomTagSummariesView(peerId: peer, threadId: op[3] as? Int64, namespace: 0)
        let view = first(box.combinedView(keys: [key])).views[key] as! MessageHistoryCustomTagSummariesView
        return [Dictionary(uniqueKeysWithValues: view.tags.map { (hex($0.key.makeData()), $0.value) })]
    case "history":
        let mask = (op[3] as? UInt32).map { MessageTags(rawValue: $0) }
        let tag: HistoryViewInputTag
        if let custom = op[4] as? String {
            tag = .customTag(MemoryBuffer(data: bytes(custom)), mask)
        } else {
            tag = .tag(mask!)
        }
        let location = ChatLocationInput.peer(peerId: peer, threadId: op[5] as? Int64)
        let view = first(box.aroundMessageHistoryViewForLocation(location, anchor: .upperBound, ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [], count: 32, trackHoles: false, clipHoles: false,
            fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: tag,
            appendMessagesFromTheSameGroup: false, namespaces: .just([0]), orderStatistics: []))
        return view.0.entries.map { $0.index.id.id }
    case "watchLocal":
        let key = PostboxViewKey.localMessageTag(LocalMessageTags(rawValue: op[3] as! UInt32))
        let events = Atomic<[[[Int64]]]>(value: [])
        let disposable = box.combinedView(keys: [key]).start(next: { combined in
            let view = combined.views[key] as! LocalMessageTagsView
            let rows = view.messages.values.map { tagId($0.id) + [Int64($0.timestamp)] }
            _ = events.modify { $0 + [rows.sorted { $0.lexicographicallyPrecedes($1) }] }
        })
        defer { disposable.dispose() }
        barrier()
        for batch in op.dropFirst(4) {
            first(box.transaction { tx -> Void in
                for action in batch as! [[Any]] { _ = tagRead(tx, peer, action) }
            })
            barrier()
        }
        return events.swap([])
    default: fatalError("unknown tag operation")
    }
}

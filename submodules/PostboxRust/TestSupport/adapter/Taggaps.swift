import Foundation
@testable import Postbox
import SwiftSignalKit

private func taggapsNumber(_ value: Any) -> NSNumber {
    value as! NSNumber
}

private func taggapsIndex(_ fields: [NSNumber]) -> MessageIndex {
    MessageIndex(id: MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value),
        timestamp: fields[3].int32Value)
}

private func taggapsFields(_ index: MessageIndex) -> [Int64] {
    [index.id.peerId.toInt64(), Int64(index.id.namespace), Int64(index.id.id), Int64(index.timestamp)]
}

private func taggapsLocation(_ location: MessageHistoryEntryLocation?) -> Any {
    location.map { [$0.index, $0.count] as Any } ?? NSNull()
}

private struct TaggapsScope {
    let peer: PeerId
    let namespace: Int32
    let thread: Int64?
    let tag: MessageTags
    let custom: MemoryBuffer?

    init(_ values: [Any]) {
        self.peer = PeerId(taggapsNumber(values[0]).int64Value)
        self.namespace = taggapsNumber(values[1]).int32Value
        self.thread = (values[2] as? NSNumber)?.int64Value
        self.tag = MessageTags(rawValue: taggapsNumber(values[3]).uint32Value)
        self.custom = (values[4] as? String).map { MemoryBuffer(data: bytes($0)) }
    }

    func index(_ value: Any) -> MessageIndex? {
        (value as? [NSNumber]).map {
            MessageIndex(id: MessageId(peerId: self.peer, namespace: self.namespace, id: $0[0].int32Value), timestamp: $0[1].int32Value)
        }
    }

    var invalidation: InvalidatedMessageHistoryTagsSummaryKey {
        InvalidatedMessageHistoryTagsSummaryKey(peerId: self.peer, namespace: self.namespace,
            tagMask: self.tag, threadId: self.thread, customTag: self.custom)
    }
}

private func taggapsIndexed(_ db: PostboxImpl, _ action: [Any]) -> Any {
    let name = action[0] as! String
    let scope = TaggapsScope(action[1] as! [Any])
    let tags = db.messageHistoryTagsTable
    let threads = db.messageHistoryThreadTagsTable
    let custom = db.messageCustomTagTable
    let combined = db.messageCustomTagWithTagTable
    switch name {
    case "location":
        let index = scope.index(action[2])!
        if let key = scope.custom {
            return taggapsLocation(combined.entryLocation(threadId: scope.thread, index: index, tag: key, regularTag: scope.tag.rawValue))
        }
        if let thread = scope.thread {
            return taggapsLocation(threads.entryLocation(at: index, threadId: thread, tag: scope.tag))
        }
        return taggapsLocation(tags.entryLocation(at: index, tag: scope.tag))
    case "sides":
        let from = scope.index(action[2])
        let include = action[3] as! Bool
        let minIndex = scope.index(action[4])
        let limit = taggapsNumber(action[5]).intValue
        let previous: [MessageIndex]
        let next: [MessageIndex]
        if let key = scope.custom {
            if scope.tag.isEmpty {
                previous = custom.earlierIndices(threadId: scope.thread, tag: key, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, minIndex: minIndex, count: limit)
                next = custom.laterIndices(threadId: scope.thread, tag: key, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, count: limit)
            } else {
                previous = combined.earlierIndices(threadId: scope.thread, tag: key, regularTag: scope.tag.rawValue, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, minIndex: minIndex, count: limit)
                next = combined.laterIndices(threadId: scope.thread, tag: key, regularTag: scope.tag.rawValue, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, count: limit)
            }
        } else if let thread = scope.thread {
            previous = threads.earlierIndices(tag: scope.tag, threadId: thread, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, minIndex: minIndex, count: limit)
            next = threads.laterIndices(tag: scope.tag, threadId: thread, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, count: limit)
        } else {
            previous = tags.earlierIndices(tag: scope.tag, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, minIndex: minIndex, count: limit)
            next = tags.laterIndices(tag: scope.tag, peerId: scope.peer, namespace: scope.namespace, index: from, includeFrom: include, count: limit)
        }
        return [previous, next].map { $0.map(taggapsFields) }
    case "range":
        let range = taggapsNumber(action[2]).int32Value...taggapsNumber(action[3]).int32Value
        return tags.indices(tag: scope.tag, peerId: scope.peer, namespace: scope.namespace, idRange: range,
            after: scope.index(action[4]), before: scope.index(action[5]), fromUpper: action[6] as! Bool,
            limit: taggapsNumber(action[7]).intValue).map(taggapsFields)
    case "count":
        let lower = scope.index(action[2])!
        let upper = scope.index(action[3])!
        if let key = scope.custom {
            return combined.getMessageCountInRange(threadId: scope.thread, tag: key, regularTag: scope.tag.rawValue,
                peerId: scope.peer, namespace: scope.namespace, lowerBound: lower, upperBound: upper)
        }
        return tags.getMessageCountInRange(tag: scope.tag, peerId: scope.peer, namespace: scope.namespace, lowerBound: lower, upperBound: upper)
    case "all":
        return tags.allIndices(tag: scope.tag, peerId: scope.peer, namespace: scope.namespace).map(taggapsFields)
    case "eligible":
        let ignored = (action[2] as! [NSNumber]).map { MessageId(peerId: scope.peer, namespace: scope.namespace, id: $0.int32Value) }
        let allowed = Set((action[3] as! [NSNumber]).map(\.int32Value))
        return tags.findRandomIndex(peerId: scope.peer, namespace: scope.namespace, tag: scope.tag,
            ignoreIds: (ignored, Set(ignored)), isMessage: { allowed.contains($0.id.id) }).map { taggapsFields($0) as Any } ?? NSNull()
    default: fatalError("unknown tag index query")
    }
}

private func taggapsGlobalEntry(_ entry: GlobalMessageHistoryTagsTableEntry?) -> Any {
    guard let entry else { return NSNull() }
    switch entry {
    case .message: return ["message", taggapsFields(entry.index)] as [Any]
    case .hole: return ["hole", taggapsFields(entry.index)] as [Any]
    }
}

private func taggapsGlobal(_ db: PostboxImpl, _ action: [Any]) -> Any {
    let name = action[0] as! String
    let tag = GlobalMessageTags(rawValue: taggapsNumber(action[1]).uint32Value)
    let table = db.globalMessageHistoryTagsTable
    let index = (action[2] as? [NSNumber]).map(taggapsIndex)
    switch name {
    case "global-get": return taggapsGlobalEntry(table.get(tag, index: index!))
    case "global-earlier":
        return table.earlierEntries(tag, index: index, count: taggapsNumber(action[3]).intValue).map { taggapsGlobalEntry($0) }
    case "global-later":
        return table.laterEntries(tag, index: index, count: taggapsNumber(action[3]).intValue).map { taggapsGlobalEntry($0) }
    case "global-window":
        let window = table.entriesAround(tag, index: index!, count: taggapsNumber(action[3]).intValue)
        return [window.entries.map { taggapsGlobalEntry($0) }, taggapsGlobalEntry(window.lower), taggapsGlobalEntry(window.upper)]
    case "global-resolved":
        let result = db.messageHistoryTable.entriesAround(globalTagMask: tag, index: index!, count: taggapsNumber(action[3]).intValue)
        return result.entries.map { taggapsFields($0.index) }
    default: fatalError("unknown global tag query")
    }
}

private func taggapsInvalidation(_ entry: InvalidatedMessageHistoryTagsSummaryEntry?) -> Any {
    guard let entry else { return NSNull() }
    let key = entry.key
    return [key.peerId.toInt64(), key.namespace, key.threadId as Any, key.tagMask.rawValue,
        key.customTag.map { hex($0.makeData()) } as Any, entry.version] as [Any]
}

func taggapsProbe(_ op: [Any]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let invalidated = db.invalidatedMessageHistoryTagsSummaryTable
        var reads: [Any] = []
        for action in op.dropFirst().map({ $0 as! [Any] }) {
            let name = action[0] as! String
            switch name {
            case "put":
                let messages = (action[1] as! [[Any]]).map { row -> StoreMessage in
                    let index = taggapsIndex(row[0] as! [NSNumber])
                    return StoreMessage(id: index.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: (row[1] as? NSNumber)?.int64Value, timestamp: index.timestamp, flags: [],
                        tags: MessageTags(rawValue: taggapsNumber(row[2]).uint32Value),
                        globalTags: GlobalMessageTags(rawValue: taggapsNumber(row[3]).uint32Value),
                        localTags: LocalMessageTags(rawValue: taggapsNumber(row[4]).uint32Value),
                        forwardInfo: nil, authorId: nil, text: "tag fixture",
                        attributes: (row[5] as! [String]).map(FixtureTag.init), media: [])
                }
                _ = tx.addMessages(messages, location: .Random)
            case "delete":
                tx.deleteMessages((action[1] as! [[NSNumber]]).map { taggapsIndex($0).id }, forEachMedia: nil)
            case "diagnostic-indices":
                reads.append(db.messageHistoryTagsTable.debugGetAllIndices().map(taggapsFields))
            case "global-replace-hole":
                tx.replaceGlobalMessageTagsHole(globalTags: GlobalMessageTags(rawValue: taggapsNumber(action[1]).uint32Value),
                    index: (action[2] as? [NSNumber]).map(taggapsIndex) ?? .absoluteUpperBound(),
                    with: (action[3] as? [NSNumber]).map(taggapsIndex), messages: [])
            case "global-get", "global-earlier", "global-later", "global-window", "global-resolved":
                reads.append(taggapsGlobal(db, action))
            case "local":
                let table = LocalMessageHistoryTagsTable(valueBox: db.valueBox, table: LocalMessageHistoryTagsTable.tableSpec(52), useCaches: false)
                let ids = table.get(tag: LocalMessageTags(rawValue: taggapsNumber(action[1]).uint32Value))
                reads.append(ids.map { [$0.peerId.toInt64(), Int64($0.namespace), Int64($0.id)] })
            case "tag-id":
                let table = MessageCustomTagIdTable(valueBox: db.valueBox, table: MessageCustomTagIdTable.tableSpec(81),
                    useCaches: false, metadataTable: db.messageHistoryMetadataTable)
                let tag = MemoryBuffer(data: bytes(action[1] as! String))
                reads.append(table.existingId(tag: tag).map { $0 as Any } ?? NSNull())
            case "invalidate", "get-invalidation", "get-including-custom":
                let scope = TaggapsScope(action[1] as! [Any])
                if name == "invalidate" {
                    var operations: [InvalidatedMessageHistoryTagsSummaryEntryOperation] = []
                    invalidated.insert(scope.invalidation, operations: &operations)
                } else if name == "get-invalidation" {
                    reads.append(taggapsInvalidation(invalidated.get(peerId: scope.peer, threadId: scope.thread,
                        tagMask: scope.tag, namespace: scope.namespace, customTag: scope.custom)))
                } else {
                    reads.append(invalidated.getIncludingCustomTags(peerId: scope.peer, threadId: scope.thread,
                        tagMask: scope.tag, namespace: scope.namespace).map { taggapsInvalidation($0) })
                }
            case "compare-invalidations":
                let lhs = TaggapsScope(action[1] as! [Any]).invalidation
                let rhs = TaggapsScope(action[2] as! [Any]).invalidation
                reads.append([lhs < rhs, rhs < lhs])
            case "sort-invalidations":
                let keys = (action[1] as! [[Any]]).map { TaggapsScope($0).invalidation }.sorted()
                reads.append(keys.map { taggapsInvalidation(InvalidatedMessageHistoryTagsSummaryEntry(key: $0, version: 0)) })
            default:
                reads.append(taggapsIndexed(db, action))
            }
        }
        return reads
    })
}

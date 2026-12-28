import Foundation
import Postbox
import SwiftSignalKit

private let tagauditPeer = PeerId(917)

private func tagauditInvalid(_ row: [Any]) -> InvalidatedMessageHistoryTagsSummaryKey {
    InvalidatedMessageHistoryTagsSummaryKey(peerId: tagauditPeer, namespace: 0, tagMask: MessageTags(rawValue: 2),
        threadId: row[0] as? Int64, customTag: (row[1] as? String).map { MemoryBuffer(data: bytes($0)) })
}

private func tagauditLocal(_ op: [Any]) -> [Any] {
    let id = MessageId(peerId: tagauditPeer, namespace: 0, id: op[2] as! Int32)
    let regular = MessageTags(rawValue: 8)
    let local = LocalMessageTags(rawValue: 1)
    let invalidationTag = MessageTags(rawValue: 2)
    let custom = MemoryBuffer(data: bytes(op[3] as! String))
    let keys: [PostboxViewKey] = [
        .localMessageTag(local), .historyTagInfo(peerId: tagauditPeer, tag: regular),
        .invalidatedMessageHistoryTagSummaries(peerId: tagauditPeer, threadId: nil, tagMask: invalidationTag, namespace: 0)
    ]
    first(box.transaction { tx -> Void in
        let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: id.id, flags: [.Incoming], tags: regular, globalTags: [], localTags: local,
            forwardInfo: nil, authorId: nil, text: op[4] as! String, attributes: [], media: [])
        _ = tx.addMessages([message], location: .Random)
    })
    func invalidatedRows(_ view: InvalidatedMessageHistoryTagSummariesView) -> [[Any]] {
        view.entries.sorted { $0.key < $1.key }.map { item in
            [item.key.threadId as Any, item.key.customTag.map { hex($0.makeData()) } as Any, item.version]
        }
    }
    func sample(_ combined: CombinedView) -> [Any] {
        let messages = (combined.views[keys[0]] as! LocalMessageTagsView).messages.values.sorted { $0.id < $1.id }
        let empty = (combined.views[keys[1]] as! HistoryTagInfoView).isEmpty
        let invalidated = combined.views[keys[2]] as! InvalidatedMessageHistoryTagSummariesView
        return [
            messages.map { [$0.id.id, $0.text] as [Any] },
            empty,
            invalidatedRows(invalidated)
        ]
    }
    let values = Atomic<[[Any]]>(value: [])
    let watch = box.combinedView(keys: keys).start(next: { view in _ = values.modify { $0 + [sample(view)] } })
    defer { watch.dispose() }
    barrier()
    let initial = values.swap([])
    first(box.transaction { tx -> Void in
        tx.resetIncomingReadStates([tagauditPeer: [0: .idBased(maxIncomingReadId: id.id,
            maxOutgoingReadId: id.id, maxKnownId: id.id, count: 0, markedUnread: false)]])
    })
    barrier()
    let readEvents = values.swap([])
    first(box.transaction { tx -> Void in
        tx.invalidateMessageHistoryTagsSummary(peerId: tagauditPeer, threadId: nil, namespace: 0,
            tagMask: invalidationTag, customTag: custom)
    })
    barrier()
    let inserted = values.swap([])
    let fresh = sample(first(box.combinedView(keys: keys)))
    let aggregateKey = PostboxViewKey.invalidatedMessageHistoryTagSummaries(peerId: nil, threadId: nil,
        tagMask: invalidationTag, namespace: 0)
    let aggregate = first(box.combinedView(keys: [aggregateKey])).views[aggregateKey] as! InvalidatedMessageHistoryTagSummariesView
    first(box.transaction { tx -> Void in
        tx.removeInvalidatedMessageHistoryTagsSummaryEntriesWithCustomTags(peerId: tagauditPeer, threadId: nil,
            namespace: 0, tagMask: invalidationTag)
    })
    barrier()
    return [initial, readEvents, inserted, fresh, invalidatedRows(aggregate), values.swap([])]
}

private func tagauditOpen() -> Postbox {
    first(openPostbox(basePath: directory + "/tagaudit-external", seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true,
        removeDatabaseOnError: false) |> mapToSignal { result -> Signal<Postbox, NoError> in
        switch result {
        case .error: fatalError("tag audit Postbox open failed")
        case .upgrading: return .complete()
        case let .postbox(db):
            return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
        }
    })
}

private func tagauditExternal(_ op: [Any]) -> [Any] {
    let global = GlobalMessageTags(rawValue: 1)
    let regular = MessageTags(rawValue: 8)
    func index(_ row: [Int32]) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: tagauditPeer, namespace: 0, id: row[0]), timestamp: row[1])
    }
    let firstIndex = index(op[2] as! [Int32])
    let secondIndex = index(op[3] as! [Int32])
    let keys: [PostboxViewKey] = [
        .globalMessageTags(globalTag: global, position: .absoluteUpperBound(), count: 4, groupingPredicate: nil),
        .historyTagSummaryView(tag: regular, peerId: tagauditPeer, threadId: nil, namespace: 0, customTag: nil)
    ]
    func sample(_ combined: CombinedView) -> [Any] {
        let view = combined.views[keys[0]] as! GlobalMessageTagsView
        let summary = (combined.views[keys[1]] as! MessageHistoryTagSummaryView).count
        let rows = view.entries.map { entry -> [Any] in
            switch entry {
            case let .hole(index): return ["hole", index.id.id, index.timestamp]
            case let .message(message): return ["message", message.id.id, message.timestamp]
            }
        }
        return [rows, summary as Any]
    }
    let reader = tagauditOpen()
    let writer = tagauditOpen()
    first(reader.transaction { tx -> Void in
        tx.replaceGlobalMessageTagsHole(globalTags: global, index: .absoluteUpperBound(), with: firstIndex, messages: [])
        tx.replaceMessageTagSummary(peerId: tagauditPeer, threadId: nil, tagMask: regular, namespace: 0,
            customTag: nil, count: op[4] as! Int32, maxId: firstIndex.id.id)
    })
    let values = Atomic<[[Any]]>(value: [])
    let watch = reader.combinedView(keys: keys).start(next: { view in _ = values.modify { $0 + [sample(view)] } })
    defer { watch.dispose() }
    let before = first(reader.transaction { $0.externalCommitSequence() })
    let initial = values.swap([])
    first(writer.transaction { tx -> Void in
        tx.replaceGlobalMessageTagsHole(globalTags: global, index: firstIndex, with: secondIndex, messages: [])
        tx.replaceMessageTagSummary(peerId: tagauditPeer, threadId: nil, tagMask: regular, namespace: 0,
            customTag: nil, count: op[5] as! Int32, maxId: secondIndex.id.id)
    })
    let after = first(reader.transaction { $0.externalCommitSequence() })
    let externalEvents = values.swap([])
    let fresh = sample(first(reader.combinedView(keys: keys)))
    first(reader.transaction { tx -> Void in
        tx.replaceGlobalMessageTagsHole(globalTags: global, index: secondIndex, with: firstIndex, messages: [])
    })
    first(reader.transaction { _ in () })
    let restoredEvents = values.swap([])
    return [initial, [before, after], externalEvents, fresh, restoredEvents, sample(first(reader.combinedView(keys: keys)))]
}

func tagauditProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "summaries":
        func summary(_ row: [Int32]) -> MessageHistoryTagNamespaceSummary {
            MessageHistoryTagNamespaceSummary(version: row[0], count: row[1],
                range: MessageHistoryTagNamespaceCountValidityRange(maxId: row[2]))
        }
        let lhs = summary(op[2] as! [Int32])
        return (op[3] as! [[Int32]]).map { row -> [Any] in
            let rhs = summary(row)
            return [lhs.range == rhs.range, lhs == rhs, rhs.description]
        }
    case "keys":
        return (op[2] as! [[[Any]]]).map { pair -> [Bool] in
            let lhs = tagauditInvalid(pair[0])
            let rhs = tagauditInvalid(pair[1])
            return [lhs < rhs, rhs < lhs, lhs == rhs]
        }
    case "local":
        return tagauditLocal(op)
    case "external":
        return tagauditExternal(op)
    default:
        fatalError("unknown tag audit action")
    }
}

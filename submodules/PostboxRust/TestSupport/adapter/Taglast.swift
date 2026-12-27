import Foundation
@testable import Postbox
import SwiftSignalKit

private func taglastReference(_ fields: [NSNumber]) -> ItemCollectionItemReverseIndexReference {
    ItemCollectionItemReverseIndexReference(
        collectionId: ItemCollectionId(namespace: fields[0].int32Value, id: fields[1].int64Value),
        itemIndex: ItemCollectionItemIndex(index: fields[2].int32Value, id: fields[3].int64Value))
}

private func taglastFields(_ reference: ItemCollectionItemReverseIndexReference) -> [Int64] {
    [Int64(reference.collectionId.namespace), reference.collectionId.id,
        Int64(reference.itemIndex.index), reference.itemIndex.id]
}

private func taglastReverse(_ actions: [[Any]]) -> [Any] {
    typealias Index = ReverseIndexReferenceTable<ItemCollectionItemReverseIndexReference>
    let queue = Queue(name: "taglast-reverse")
    let path = directory + "/taglast-" + UUID().uuidString
    defer { try? FileManager.default.removeItem(atPath: path) }
    var reads: [Any] = []
    queue.sync {
        let spec = Index.tableSpec(36)
        func open() -> SqliteValueBox {
            SqliteValueBox(basePath: path, queue: queue, isTemporary: false, isReadOnly: false,
                useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })!
        }
        var storage = open()
        var table = Index(valueBox: storage, table: spec, useCaches: false)
        storage.begin()
        for action in actions {
            let name = action[0] as! String
            if name == "flush" || name == "reopen" {
                table.beforeCommit()
                storage.commit()
                if name == "reopen" {
                    storage.internalClose()
                    storage = open()
                    table = Index(valueBox: storage, table: spec, useCaches: false)
                }
                storage.begin()
                continue
            }
            if name == "raw" {
                let stored = storage.get(spec, key: key(action[1] as! String))
                reads.append(stored.map { hex($0.makeData()) as Any } ?? NSNull())
                continue
            }
            let namespace = ReverseIndexNamespace((action[1] as? NSNumber)?.int32Value)
            switch name {
            case "add", "remove":
                let tokens = (action[2] as! [String]).map(key)
                let reference = taglastReference(action[3] as! [NSNumber])
                if name == "add" {
                    table.add(namespace: namespace, reference: reference, tokens: tokens)
                } else {
                    table.remove(namespace: namespace, reference: reference, tokens: tokens)
                }
            case "exact":
                let observed = table.exactReferences(namespace: namespace, token: key(action[2] as! String))
                reads.append(observed.map(taglastFields))
            case "match":
                let tokens = (action[2] as! [String]).map(key)
                let refs = table.matchingReferences(namespace: namespace, tokens: tokens, union: action[3] as! Bool)
                reads.append(refs.sorted().map(taglastFields))
            default:
                fatalError("unknown reverse index action")
            }
        }
        table.beforeCommit()
        storage.commit()
        storage.internalClose()
    }
    return reads
}

private let taglastPeer = PeerId(713)

private func taglastTag(_ value: Any) -> MemoryBuffer? {
    (value as? String).map { MemoryBuffer(data: bytes($0)) }
}

private func taglastSummaries(_ batches: [[[Any]]]) -> [Any] {
    let rootKey = PostboxViewKey.historyCustomTagSummariesView(peerId: taglastPeer, threadId: nil, namespace: 0)
    let threadKey = PostboxViewKey.historyCustomTagSummariesView(peerId: taglastPeer, threadId: 7, namespace: 0)
    let singleKey = PostboxViewKey.historyTagSummaryView(tag: [], peerId: taglastPeer, threadId: nil,
        namespace: 0, customTag: taglastTag("aa"))
    let snapshots = Atomic<[[Any]]>(value: [])
    let subscription = box.combinedView(keys: [rootKey, threadKey, singleKey]).start(next: { view in
        func custom(_ key: PostboxViewKey) -> [String: Int] {
            let updated = view.views[key] as! MessageHistoryCustomTagSummariesView
            return Dictionary(uniqueKeysWithValues: updated.tags.map { (hex($0.key.makeData()), $0.value) })
        }
        let single = view.views[singleKey] as! MessageHistoryTagSummaryView
        _ = snapshots.modify { $0 + [[custom(rootKey), custom(threadKey), single.count as Any]] }
    })
    defer { subscription.dispose() }
    barrier()
    var reads: [Any] = [snapshots.swap([])]
    for batch in batches {
        let observed = first(box.transaction { tx -> [Any] in
            let table = tx.postboxImpl!.messageHistoryTagsSummaryTable
            var observations: [Any] = []
            for action in batch {
                func n(_ i: Int) -> Int32 { (action[i] as! NSNumber).int32Value }
                let peer = PeerId((action[1] as! NSNumber).int64Value)
                let namespace = n(2)
                let thread = (action[3] as? NSNumber)?.int64Value
                let mask = MessageTags(rawValue: (action[4] as! NSNumber).uint32Value)
                switch action[0] as! String {
                case "set":
                    tx.replaceMessageTagSummary(peerId: peer, threadId: thread, tagMask: mask,
                        namespace: namespace, customTag: taglastTag(action[5]), count: n(6), maxId: n(7))
                case "custom":
                    observations.append(table.getCustomTags(tag: mask, peerId: peer, threadId: thread, namespace: namespace)
                        .map { hex($0.makeData()) }.sorted())
                case "summary":
                    let summary = table.get(MessageHistoryTagsSummaryKey(tag: mask, peerId: peer,
                        threadId: thread, namespace: namespace, customTag: taglastTag(action[5])))
                    observations.append(summary.map { [$0.version, $0.count, $0.range.maxId] as Any } ?? NSNull())
                default:
                    fatalError("unknown tag summary action")
                }
            }
            return observations
        })
        barrier()
        reads.append([observed, snapshots.swap([])] as [Any])
    }
    return reads
}

func taglastProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "reverse":
        return taglastReverse(op[2] as! [[Any]])
    case "summaries":
        return taglastSummaries(op[2] as! [[[Any]]])
    default:
        fatalError("unknown tag fixture")
    }
}

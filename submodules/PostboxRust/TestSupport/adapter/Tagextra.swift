import Foundation
import Postbox
import SwiftSignalKit

private func tagextraId(_ id: Int32) -> MessageId {
    MessageId(peerId: PeerId(909), namespace: 0, id: id)
}

private func tagextraIndex(_ fields: [Int32]) -> MessageIndex {
    MessageIndex(id: tagextraId(fields[0]), timestamp: fields[1])
}

private func tagextraSnapshot(_ combined: CombinedView, key: PostboxViewKey) -> [Any] {
    let view = combined.views[key] as! GlobalMessageTagsView
    let entries = view.entries.map { entry -> [Any] in
        let index = entry.index
        switch entry {
        case .message: return ["message", index.id.id, index.timestamp]
        case .hole: return ["hole", index.id.id, index.timestamp]
        }
    }
    let earlier = view.earlier.map { [$0.id.id, $0.timestamp] }
    let later = view.later.map { [$0.id.id, $0.timestamp] }
    return [earlier as Any, entries, later as Any]
}

private func tagextraWrite(_ client: Postbox, actions: [[Any]]) {
    first(client.transaction { tx -> Void in
        for action in actions {
            func n(_ i: Int) -> Int32 { (action[i] as! NSNumber).int32Value }
            switch action[0] as! String {
            case "hole":
                let tags = GlobalMessageTags(rawValue: action[1] as! UInt32)
                let old = (action[2] as? [Int32]).map(tagextraIndex) ?? .absoluteUpperBound()
                let new = (action[3] as? [Int32]).map(tagextraIndex)
                tx.replaceGlobalMessageTagsHole(globalTags: tags, index: old, with: new, messages: [])
            case "add":
                let message = StoreMessage(id: tagextraId(n(1)), customStableId: nil, globallyUniqueId: nil,
                    groupingKey: nil, threadId: nil, timestamp: n(2), flags: (action[4] as! Bool) ? [.Unsent] : [],
                    tags: [], globalTags: GlobalMessageTags(rawValue: action[3] as! UInt32), localTags: [],
                    forwardInfo: nil, authorId: nil, text: "tag", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "offset":
                tx.offsetPendingMessagesTimestamps(lowerBound: tagextraId(n(1)), excludeIds: [], timestamp: n(2))
            case "delete":
                tx.deleteMessages((action[1] as! [Int32]).map(tagextraId), forEachMedia: nil)
            default:
                fatalError("unknown global tag action")
            }
        }
    })
}

private func tagextraOpen() -> Postbox {
    first(openPostbox(basePath: directory + "/tagextra-external", seedConfiguration: seed,
        encryptionParameters: encryption.withForceEncryptionIfNoSet(false), timestampForAbsoluteTimeBasedOperations: 0,
        isMainProcess: false, isTemporary: true, isReadOnly: false, useCopy: false, useCaches: true,
        removeDatabaseOnError: false) |> mapToSignal { state -> Signal<Postbox, NoError> in
        switch state {
        case .error: fatalError("opening tag test store failed")
        case .upgrading: return .complete()
        case let .postbox(db):
            return combineLatest(db.mediaBox.storageBox.totalSize(), db.mediaBox.cacheStorageBox.totalSize()) |> map { _ in db }
        }
    })
}

func tagextraProbe(_ op: [Any]) -> [Any] {
    let external = op[1] as! String == "external"
    let mask = GlobalMessageTags(rawValue: op[2] as! UInt32)
    let anchor = (op[4] as? [Int32]).map(tagextraIndex) ?? .absoluteUpperBound()
    let key = PostboxViewKey.globalMessageTags(globalTag: mask, position: anchor, count: op[3] as! Int, groupingPredicate: nil)
    let client = external ? tagextraOpen() : box
    tagextraWrite(client, actions: op[5] as! [[Any]])
    let snapshots = Atomic<[[Any]]>(value: [])
    let subscription = client.combinedView(keys: [key]).start(next: { combined in
        let snapshot = tagextraSnapshot(combined, key: key)
        _ = snapshots.modify { $0 + [snapshot] }
    })
    defer { subscription.dispose() }
    let sequence = first(client.transaction { $0.externalCommitSequence() })
    var reads: [Any] = [snapshots.swap([])]
    if external {
        tagextraWrite(tagextraOpen(), actions: op[6] as! [[Any]])
        let updatedSequence = first(client.transaction { $0.externalCommitSequence() })
        reads.append(snapshots.swap([]))
        reads.append(updatedSequence > sequence)
        reads.append(tagextraSnapshot(first(client.combinedView(keys: [key])), key: key))
    } else {
        for batch in op.dropFirst(6) {
            tagextraWrite(client, actions: batch as! [[Any]])
            first(client.transaction { _ in () })
            reads.append(snapshots.swap([]))
        }
    }
    return reads
}

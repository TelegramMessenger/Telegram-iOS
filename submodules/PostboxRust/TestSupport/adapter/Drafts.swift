import Foundation
import Postbox
import SwiftSignalKit

private typealias DraftValue = (id: Int64, namespace: MessageId.Namespace, threadId: Int64?, authorId: PeerId, timestamp: Int32, text: String, attributes: [MessageAttribute], isStopped: Bool)

private func draftOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
private func draftPeer(_ value: Any) -> PeerId { PeerId(Int64(value as! String)!) }
private func draftNumber(_ value: Any) -> NSNumber { value as! NSNumber }

private func draftLocation(_ value: Any) -> PeerAndThreadId {
    let parts = value as! [Any]
    return PeerAndThreadId(peerId: draftPeer(parts[0]), threadId: (parts[1] as? String).map { Int64($0)! })
}

private func draftLocationFields(_ location: PeerAndThreadId) -> [Any] {
    [String(location.peerId.toInt64()), draftOptional(location.threadId.map { String($0) })]
}

private func draftLocationOrder(_ a: PeerAndThreadId, _ b: PeerAndThreadId) -> Bool {
    if a.peerId != b.peerId { return a.peerId < b.peerId }
    switch (a.threadId, b.threadId) {
    case let (left?, right?): return left < right
    case (nil, .some): return true
    default: return false
    }
}

private func draftAttributeFields(_ attributes: [MessageAttribute]) -> [String] {
    attributes.map { hex(($0 as! FixtureTag).tag.makeData()) }
}

private func draftValue(_ parts: [Any]) -> DraftValue {
    (Int64(parts[0] as! String)!, draftNumber(parts[1]).int32Value, (parts[2] as? String).map { Int64($0)! },
        draftPeer(parts[3]), draftNumber(parts[4]).int32Value, parts[5] as! String,
        (parts[6] as! [String]).map(FixtureTag.init), draftNumber(parts[7]).boolValue)
}

private func draftFields(_ draft: DraftValue) -> [Any] {
    [String(draft.id), draft.namespace, draftOptional(draft.threadId.map { String($0) }), String(draft.authorId.toInt64()),
        draft.timestamp, draft.text, draftAttributeFields(draft.attributes), draft.isStopped]
}

private func draftMessageFields(_ message: Message) -> [Any] {
    [String(message.id.peerId.toInt64()), message.id.namespace, message.id.id, message.stableId, message.stableVersion,
        draftOptional(message.threadId.map { String($0) }), draftOptional(message.author.map { String($0.id.toInt64()) }),
        message.timestamp, message.text, draftAttributeFields(message.attributes), message.flags.contains(.Incoming)]
}

private func draftHistoryFields(_ view: MessageHistoryView) -> [Any] {
    [view.holeLater, view.entries.map { [draftMessageFields($0.message), $0.isRead] as [Any] }]
}

private func draftMerge(_ tx: Transaction, _ actions: [[Any]]) -> [[Any]] {
    let instructions = Dictionary(uniqueKeysWithValues: actions.map { (draftLocation($0[0]), $0) })
    var reads: [PeerAndThreadId: Any] = [:]
    tx.combineTypingDrafts(locations: Set(instructions.keys)) { location, old in
        reads[location] = draftOptional(old.map(draftFields))
        let action = instructions[location]!
        switch action[1] as! String {
        case "replace": return draftValue(action[2] as! [Any])
        case "echo": return old
        case "extend":
            guard var old else { return nil }
            old.text += action[2] as! String
            old.attributes += (action[3] as! [String]).map(FixtureTag.init)
            return old
        case "remove": return nil
        default: fatalError("unknown draft merge")
        }
    }
    return reads.keys.sorted(by: draftLocationOrder).map { [draftLocationFields($0), reads[$0]!] }
}

private func draftTransaction(_ actions: ArraySlice<Any>) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var result: [Any] = []
        for item in actions {
            let action = item as! [Any]
            switch action[0] as! String {
            case "peers":
                let peers = action.dropFirst().map { FixturePeer(id: draftPeer($0), title: $0 as! String) }
                tx.updatePeersInternal(peers) { _, new in new }
            case "merge":
                result.append(draftMerge(tx, action.dropFirst().map { $0 as! [Any] }))
            case "get":
                let location = draftLocation(action[1])
                result.append(draftOptional(tx.getCurrentTypingDraft(location: location).map {
                    [String($0.id), $0.stableId, String($0.authorId.toInt64()), $0.timestamp, $0.text,
                        draftAttributeFields($0.attributes), $0.isStopped] as [Any]
                }))
            case "history":
                let location = draftLocation(action[1])
                let namespaces = Set((action[2] as! [NSNumber]).map { $0.int32Value })
                let view = tx.getMessagesHistoryViewState(input: .single(peerId: location.peerId, threadId: location.threadId),
                    ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10, clipHoles: true,
                    anchor: .upperBound, namespaces: .just(namespaces))
                result.append(draftHistoryFields(view))
            default:
                fatalError("unknown draft transaction command")
            }
        }
        return result
    })
}

private func draftActiveSignal() -> Signal<[[Any]], NoError> {
    let key = PostboxViewKey.allTypingDrafts
    return box.combinedView(keys: [key]) |> map {
        ($0.views[key] as! AllTypingDraftsView).keys.sorted(by: draftLocationOrder).map(draftLocationFields)
    }
}

private func draftViewSignal(_ selector: [Any]) -> Signal<Any, NoError> {
    switch selector[0] as! String {
    case "active":
        return draftActiveSignal() |> map { $0 as Any }
    case "typing":
        let key = PostboxViewKey.typingDrafts(draftLocation(selector[1]))
        return box.combinedView(keys: [key]) |> map {
            draftOptional(($0.views[key] as! TypingDraftsView).typingDraft.map(draftMessageFields))
        }
    case "history":
        let location = draftLocation(selector[1])
        let namespaces = Set((selector[2] as! [NSNumber]).map { $0.int32Value })
        let tag = (selector[3] as? NSNumber).map { HistoryViewInputTag.tag(MessageTags(rawValue: $0.uint32Value)) }
        return box.aroundMessageHistoryViewForLocation(.peer(peerId: location.peerId, threadId: location.threadId),
            anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10,
            trackHoles: false, ignoreRelatedChats: true, fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [], tag: tag, appendMessagesFromTheSameGroup: false,
            namespaces: .just(namespaces), orderStatistics: []) |> map { update in
            draftHistoryFields(update.0) as Any
        }
    default:
        fatalError("unknown draft view")
    }
}

private var draftWatches: [String: (Disposable, Atomic<[Any]>)] = [:]

private func awaitDraftExpiration() -> [Any] {
    let completed = DispatchSemaphore(value: 0)
    let samples = Atomic<[[[Any]]]>(value: [])
    let disposable = draftActiveSignal().start(next: { keys in
        let observations = samples.modify { $0 + [keys] }
        if keys.isEmpty && observations.contains(where: { !$0.isEmpty }) {
            completed.signal()
        }
    })
    defer { disposable.dispose() }
    guard completed.wait(timeout: .now() + 26) == .success else { fatalError("active draft expiry was not observed") }
    return samples.swap([])
}

func draftsProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "tx":
        return draftTransaction(op.dropFirst(2))
    case "watch":
        let id = op[2] as! String
        draftWatches.removeValue(forKey: id)?.0.dispose()
        let snapshots = Atomic<[Any]>(value: [])
        let disposable = draftViewSignal(op[3] as! [Any]).start(next: { snapshot in
            _ = snapshots.modify { $0 + [snapshot] }
        })
        draftWatches[id] = (disposable, snapshots)
        barrier()
        return snapshots.swap([])
    case "snapshot":
        return [first(draftViewSignal(op[2] as! [Any]))]
    case "drain":
        barrier()
        return op.dropFirst(2).map { draftWatches[$0 as! String]!.1.swap([]) }
    case "unwatch":
        for id in op.dropFirst(2) { draftWatches.removeValue(forKey: id as! String)?.0.dispose() }
        barrier()
        return []
    case "await-expiry":
        return awaitDraftExpiration()
    default:
        fatalError("unknown drafts request")
    }
}

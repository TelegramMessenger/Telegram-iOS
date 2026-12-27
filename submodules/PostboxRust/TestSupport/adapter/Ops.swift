import Foundation
import Postbox
import SwiftSignalKit

private struct OpsPayload: PendingMessageActionData {
    let value: String

    init(_ value: String) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeStringForKey("v", orElse: "") }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeString(self.value, forKey: "v") }
    func isEqual(to: PendingMessageActionData) -> Bool { (to as? OpsPayload)?.value == self.value }
}

private let registerOpsPayload: Void = {
    declareEncodable(OpsPayload.self, f: { OpsPayload(decoder: $0) })
}()

private func opsPeer(_ value: Any) -> PeerId {
    PeerId(Int64(value as! String)!)
}

private func opsNumber(_ value: Any) -> NSNumber {
    value as! NSNumber
}

private func opsActionType(_ value: Any) -> PendingMessageActionType {
    PendingMessageActionType(rawValue: opsNumber(value).uint32Value)
}

private func opsMessageId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: opsPeer(fields[0]), namespace: opsNumber(fields[1]).int32Value, id: opsNumber(fields[2]).int32Value)
}

private func opsMessageFields(_ id: MessageId) -> [Any] {
    [String(id.peerId.toInt64()), id.namespace, id.id]
}

private func opsPayload(_ data: PostboxCoding) -> String {
    (data as! OpsPayload).value
}

private func opsLogFields(_ peer: PeerId, _ local: Int32, _ merged: Int32?, _ payload: PostboxCoding) -> [Any] {
    [String(peer.toInt64()), local, merged.map { $0 as Any } ?? NSNull(), opsPayload(payload)]
}

private func opsPendingFields(_ entries: [PendingMessageActionsEntry]) -> [[Any]] {
    entries.map { opsMessageFields($0.id) + [opsPayload($0.action)] }
}

private var opsWatches: [String: (Disposable, Atomic<[Any]>)] = [:]

private func opsWatch(_ op: [Any]) -> [Any] {
    let id = op[3] as! String
    opsWatches.removeValue(forKey: id)?.0.dispose()
    let samples = Atomic<[Any]>(value: [])
    func record(_ value: Any) { _ = samples.modify { $0 + [value] } }

    let disposable: Disposable
    switch op[2] as! String {
    case "merged":
        let tag = PeerOperationLogTag(value: opsNumber(op[4]).intValue)
        let peer = op[5] is NSNull ? nil : opsPeer(op[5])
        disposable = box.mergedOperationLogView(tag: tag, filterByPeerId: peer, limit: opsNumber(op[6]).intValue).start(next: { view in
            record(view.entries.map { opsLogFields($0.peerId, $0.tagLocalIndex, $0.mergedIndex, $0.contents) })
        })
    case "pending":
        let key = PostboxViewKey.pendingMessageActions(type: opsActionType(op[4]))
        disposable = box.combinedView(keys: [key]).start(next: { view in
            record(opsPendingFields((view.views[key] as! PendingMessageActionsView).entries))
        })
    case "summary":
        let key = PostboxViewKey.pendingMessageActionsSummary(type: opsActionType(op[4]), peerId: opsPeer(op[5]), namespace: opsNumber(op[6]).int32Value)
        disposable = box.combinedView(keys: [key]).start(next: { view in
            record((view.views[key] as! PendingMessageActionsSummaryView).count)
        })
    case "unsent":
        disposable = box.unsentMessageIdsView().start(next: { record($0.ids.sorted().map(opsMessageFields)) })
    case "failed":
        disposable = box.failedMessageIdsView(peerId: opsPeer(op[4])).start(next: { record($0.ids.sorted().map(opsMessageFields)) })
    default:
        fatalError("unknown operations view")
    }
    opsWatches[id] = (disposable, samples)
    barrier()
    return samples.swap([])
}

private func opsMessage(_ id: MessageId, _ state: String) -> StoreMessage {
    let flags: StoreMessageFlags
    switch state {
    case "sent": flags = []
    case "unsent": flags = [.Unsent]
    case "sending": flags = [.Unsent, .Sending]
    case "failed": flags = [.Failed]
    case "failed-unsent": flags = [.Failed, .Unsent]
    default: fatalError("unknown message state")
    }
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: 1000 + id.id, flags: flags, tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: nil, text: "queue fixture", attributes: [], media: [])
}

func opsProbe(_ op: [Any]) -> [Any] {
    _ = registerOpsPayload
    switch op[1] as! String {
    case "watch":
        return opsWatch(op)
    case "drain":
        barrier()
        return op.dropFirst(2).map { opsWatches[$0 as! String]!.1.swap([]) }
    case "unwatch":
        for id in op.dropFirst(2) { opsWatches.removeValue(forKey: id as! String)?.0.dispose() }
        barrier()
        return []
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for item in op.dropFirst(2) {
                let a = item as! [Any]
                let action = a[0] as! String
                switch action {
                case "log-next", "log-reset", "log-add", "log-list", "log-update", "log-remove", "log-cut", "log-clear":
                    let peer = opsPeer(a[1])
                    let tag = PeerOperationLogTag(value: opsNumber(a[2]).intValue)
                    switch action {
                    case "log-next":
                        reads.append(tx.operationLogGetNextEntryLocalIndex(peerId: peer, tag: tag))
                    case "log-reset":
                        tx.operationLogResetIndices(peerId: peer, tag: tag, nextTagLocalIndex: opsNumber(a[3]).int32Value)
                    case "log-add":
                        let index = (a[3] as? NSNumber).map { StorePeerOperationLogEntryTagLocalIndex.manual($0.int32Value) } ?? .automatic
                        tx.operationLogAddEntry(peerId: peer, tag: tag, tagLocalIndex: index,
                            tagMergedIndex: opsNumber(a[4]).boolValue ? .automatic : .none, contents: OpsPayload(a[5] as! String))
                    case "log-list":
                        let limit = opsNumber(a[3]).intValue
                        var entries: [[Any]] = []
                        tx.operationLogEnumerateEntries(peerId: peer, tag: tag) { entry in
                            entries.append(opsLogFields(entry.peerId, entry.tagLocalIndex, entry.mergedIndex, entry.contents))
                            return limit == 0 || entries.count < limit
                        }
                        reads.append(entries)
                    case "log-update":
                        let merged: PeerOperationLogEntryUpdateTagMergedIndex
                        switch a[4] as! String {
                        case "keep": merged = .none
                        case "remove": merged = .remove
                        case "move": merged = .newAutomatic
                        default: fatalError("unknown merged index update")
                        }
                        let content = (a[5] as? String).map { PeerOperationLogEntryUpdateContents.update(OpsPayload($0)) } ?? .none
                        tx.operationLogUpdateEntry(peerId: peer, tag: tag, tagLocalIndex: opsNumber(a[3]).int32Value) { entry in
                            reads.append(entry.map { opsLogFields($0.peerId, $0.tagLocalIndex, $0.mergedIndex, $0.contents) as Any } ?? NSNull())
                            return PeerOperationLogEntryUpdate(mergedIndex: merged, contents: content)
                        }
                    case "log-remove":
                        reads.append(tx.operationLogRemoveEntry(peerId: peer, tag: tag, tagLocalIndex: opsNumber(a[3]).int32Value))
                    case "log-cut":
                        tx.operationLogRemoveEntries(peerId: peer, tag: tag, withTagLocalIndicesEqualToOrLowerThan: opsNumber(a[3]).int32Value)
                    case "log-clear":
                        tx.operationLogRemoveAllEntries(peerId: peer, tag: tag)
                    default:
                        fatalError("unknown operation log action")
                    }
                case "add", "update":
                    let id = opsMessageId(a[1])
                    let message = opsMessage(id, a[2] as! String)
                    if action == "add" {
                        _ = tx.addMessages([message], location: .Random)
                    } else {
                        tx.updateMessage(id) { _ in .update(message) }
                    }
                case "delete":
                    tx.deleteMessages(a.dropFirst().map(opsMessageId), forEachMedia: nil)
                case "pending-set":
                    tx.setPendingMessageAction(type: opsActionType(a[1]), id: opsMessageId(a[2]), action: (a[3] as? String).map(OpsPayload.init))
                case "pending-get":
                    reads.append(tx.getPendingMessageAction(type: opsActionType(a[1]), id: opsMessageId(a[2])).map { opsPayload($0) as Any } ?? NSNull())
                case "pending-list":
                    reads.append(opsPendingFields(tx.getPendingMessageActions(type: opsActionType(a[1]))))
                case "pending-count":
                    reads.append(tx.getPendingMessageActionsSummary(peerId: opsPeer(a[2]), type: opsActionType(a[1]), namespace: opsNumber(a[3]).int32Value).map { $0 as Any } ?? NSNull())
                case "failed-list":
                    reads.append(tx.failedMessageIds(for: opsPeer(a[1])).map(opsMessageFields))
                case "outbox":
                    reads.append(tx.getAllUnsentAndFailedMessageIds().sorted().map(opsMessageFields))
                default:
                    fatalError("unknown operations transaction action")
                }
            }
            return reads
        })
    default:
        fatalError("unknown operations request")
    }
}

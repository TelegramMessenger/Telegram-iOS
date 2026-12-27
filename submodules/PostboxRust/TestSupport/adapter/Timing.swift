import Foundation
@testable import Postbox
import SwiftSignalKit

private final class TimingAttribute: MessageAttribute {
    let tag: UInt16
    let timestamp: Int32

    init(tag: UInt16, timestamp: Int32) {
        self.tag = tag
        self.timestamp = timestamp
    }

    init(decoder: PostboxDecoder) {
        tag = UInt16(decoder.decodeInt32ForKey("g", orElse: 0))
        timestamp = decoder.decodeInt32ForKey("t", orElse: 0)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(Int32(tag), forKey: "g")
        encoder.encodeInt32(timestamp, forKey: "t")
    }

    var automaticTimestampBasedAttribute: (UInt16, Int32)? { (tag, timestamp) }
}

final class TimingPeer: Peer {
    let id: PeerId
    let timeoutAttribute: UInt32?

    init(id: PeerId, timeout: UInt32?) {
        self.id = id
        self.timeoutAttribute = timeout
    }

    init(decoder: PostboxDecoder) {
        id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
        timeoutAttribute = decoder.decodeOptionalInt64ForKey("t").map(UInt32.init)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(id.toInt64(), forKey: "i")
        if let timeoutAttribute {
            encoder.encodeInt64(Int64(timeoutAttribute), forKey: "t")
        }
    }

    var indexName: PeerIndexNameRepresentation { .title(title: "timing", addressNames: []) }
    var associatedPeerId: PeerId? { nil }
    var notificationSettingsPeerId: PeerId? { nil }
    var associatedMediaIds: [MediaId]? { nil }

    func isEqual(_ other: Peer) -> Bool {
        guard let other = other as? TimingPeer else { return false }
        return id == other.id && timeoutAttribute == other.timeoutAttribute
    }
}

let registerTimingFixtures: Void = {
    declareEncodable(TimingAttribute.self, f: { TimingAttribute(decoder: $0) })
    declareEncodable(TimingPeer.self, f: { TimingPeer(decoder: $0) })
}()

private func timingOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }
private func timingNumber(_ value: Any) -> NSNumber { value as! NSNumber }
private func timingPeer(_ value: Any) -> PeerId { PeerId(Int64(value as! String)!) }

private func timingId(_ value: Any) -> MessageId {
    let fields = value as! [Any]
    return MessageId(peerId: timingPeer(fields[0]), namespace: timingNumber(fields[1]).int32Value, id: timingNumber(fields[2]).int32Value)
}

private func timingIdFields(_ id: MessageId) -> [Any] {
    [String(id.peerId.toInt64()), id.namespace, id.id]
}

private func timingMessage(_ a: [Any]) -> StoreMessage {
    let state: StoreMessageFlags
    switch a[4] as! String {
    case "sent": state = []
    case "pending": state = [.Unsent, .Sending]
    case "failed": state = [.Failed]
    default: fatalError("unknown timing fixture message state")
    }
    let attributes = (a[5] as! [[NSNumber]]).map { TimingAttribute(tag: $0[0].uint16Value, timestamp: $0[1].int32Value) }
    return StoreMessage(id: timingId(a[1]), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
        timestamp: timingNumber(a[2]).int32Value, flags: state, tags: [], globalTags: [], localTags: [],
        forwardInfo: nil, authorId: (a[6] as? String).map { timingPeer($0) }, text: a[3] as! String, attributes: attributes, media: [])
}

private func timingSignal(_ fields: ArraySlice<Any>) -> Signal<Any, NoError> {
    switch fields.first as! String {
    case "attribute":
        let tag = timingNumber(fields.dropFirst().first!).uint16Value
        return box.timestampBasedMessageAttributesView(tag: tag) |> map { view in
            timingOptional(view.head.map { entry in timingIdFields(entry.messageId) + [entry.timestamp] })
        }
    case "peer":
        let key = PostboxViewKey.peerTimeoutAttributes
        return box.combinedView(keys: [key]) |> map { view in
            timingOptional((view.views[key] as! PeerTimeoutAttributesView).minValue.map { min in
                [String(min.peerId.toInt64()), min.timestamp] as [Any]
            })
        }
    default:
        fatalError("unknown timing view")
    }
}

private var timingWatches: [String: (Disposable, Atomic<[Any]>)] = [:]

private func timingTransactions(_ actions: ArraySlice<Any>) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var result: [Any] = []
        for item in actions {
            let a = item as! [Any]
            switch a[0] as! String {
            case "add":
                _ = tx.addMessages([timingMessage(a)], location: .Random)
            case "edit":
                let message = timingMessage(a)
                tx.updateMessage(a.count > 7 ? timingId(a[7]) : timingId(a[1])) { _ in .update(message) }
            case "delete":
                tx.deleteMessages(a.dropFirst().map(timingId), forEachMedia: nil)
            case "clear-history":
                tx.clearHistory(timingPeer(a[1]), threadId: nil, minTimestamp: timingNumber(a[3]).int32Value,
                    maxTimestamp: timingNumber(a[4]).int32Value, namespaces: .just([timingNumber(a[2]).int32Value]), forEachMedia: nil)
            case "deleted":
                result.append(tx.wasMessageDeletedRecently(timingId(a[1])))
            case "clear-attribute":
                tx.clearTimestampBasedAttribute(id: timingId(a[1]), tag: timingNumber(a[2]).uint16Value)
            case "set-peer":
                let peer = TimingPeer(id: timingPeer(a[1]), timeout: (a[2] as? NSNumber)?.uint32Value)
                tx.updatePeersInternal([peer], update: { _, updated in updated })
            case "get-peer":
                result.append(timingOptional(tx.getPeer(timingPeer(a[1]))?.timeoutAttribute))
            case "clear-peer":
                tx.removePeerTimeoutAttributeEntry(peerId: timingPeer(a[1]), timestamp: timingNumber(a[2]).uint32Value)
            case "offset-pending":
                tx.offsetPendingMessagesTimestamps(lowerBound: timingId(a[1]), excludeIds: Set((a[2] as! [Any]).map(timingId)), timestamp: timingNumber(a[3]).int32Value)
            case "message":
                result.append(timingOptional(tx.getMessage(timingId(a[1])).map {
                    [$0.timestamp, $0.text, $0.flags.contains(.Unsent), $0.flags.contains(.Sending), $0.flags.contains(.Failed)] as [Any]
                }))
            case "outbox":
                result.append(tx.getAllUnsentAndFailedMessageIds().sorted().map(timingIdFields))
            case "failed-group":
                result.append(timingOptional(tx.getMessageFailedGroup(timingId(a[1]))?.map { timingIdFields($0.id) }))
            case "record-edit":
                tx.recordMessageEdit(timingMessage(a))
            case "record-part":
                tx.recordMessagePart(a[3] as! String, part: timingNumber(a[2]).int32Value, of: timingId(a[1]))
            case "recent-edit":
                result.append(timingOptional(tx.recentMessageEdit(timingId(a[1]), since: timingNumber(a[2]).doubleValue)?.text))
            case "recent-part":
                result.append(timingOptional(tx.recentMessagePart(timingNumber(a[2]).int32Value, of: timingId(a[1]), since: timingNumber(a[3]).doubleValue) as? String))
            default:
                fatalError("unknown timing transaction command")
            }
        }
        return result
    })
}

private func timingRetention(_ op: [Any]) -> [Any] {
    var now: Double = 0
    let lifetime = timingNumber(op[2]).doubleValue
    let capacity = timingNumber(op[3]).intValue
    let edits = RecentlyEditedMessages(lifetime: lifetime, capacity: capacity, now: { now })
    let deletes = RecentlyDeletedMessages(lifetime: lifetime, capacity: capacity, rangeCapacity: timingNumber(op[4]).intValue, now: { now })
    var result: [Any] = []
    for item in op.dropFirst(5) {
        let a = item as! [Any]
        switch a[0] as! String {
        case "time": now = timingNumber(a[1]).doubleValue
        case "record-edit": edits.add(timingMessage(a))
        case "record-part": edits.addPart(a[3] as! String, part: timingNumber(a[2]).int32Value, of: timingId(a[1]))
        case "recent-edit": result.append(timingOptional(edits.edit(of: timingId(a[1]), since: timingNumber(a[2]).doubleValue)?.text))
        case "recent-part": result.append(timingOptional(edits.part(timingNumber(a[2]).int32Value, of: timingId(a[1]), since: timingNumber(a[3]).doubleValue) as? String))
        case "delete": deletes.add(ids: a.dropFirst().map(timingId))
        case "delete-global": deletes.add(globalIds: a.dropFirst().map { timingNumber($0).int32Value })
        case "delete-range":
            deletes.add(peerId: timingPeer(a[1]), namespace: timingNumber(a[2]).int32Value, range: timingNumber(a[3]).int32Value ... timingNumber(a[4]).int32Value)
        case "forget": deletes.forget(peerId: timingPeer(a[1]))
        case "deleted": result.append(deletes.contains(timingId(a[1]), matchesGlobalId: timingNumber(a[2]).boolValue))
        default: fatalError("unknown timed retention command")
        }
    }
    return result
}

func timingProbe(_ op: [Any]) -> [Any] {
    _ = registerTimingFixtures
    switch op[1] as! String {
    case "tx": return timingTransactions(op.dropFirst(2))
    case "snapshot": return [first(timingSignal(op.dropFirst(2)))]
    case "watch":
        let id = op[2] as! String
        timingWatches.removeValue(forKey: id)?.0.dispose()
        let snapshots = Atomic<[Any]>(value: [])
        let disposable = timingSignal(op.dropFirst(3)).start(next: { snapshot in
            _ = snapshots.modify { $0 + [snapshot] }
        })
        timingWatches[id] = (disposable, snapshots)
        barrier()
        return snapshots.swap([])
    case "drain":
        barrier()
        return op.dropFirst(2).map { timingWatches[$0 as! String]!.1.swap([]) }
    case "unwatch":
        for id in op.dropFirst(2) { timingWatches.removeValue(forKey: id as! String)?.0.dispose() }
        barrier()
        return []
    case "retention": return timingRetention(op)
    default: fatalError("unknown timing request")
    }
}

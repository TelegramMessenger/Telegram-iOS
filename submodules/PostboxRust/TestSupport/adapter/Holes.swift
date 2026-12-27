import Foundation
import SwiftSignalKit
@testable import Postbox

private final class ProbeInterestMedia: Media {
    static let register: Void = declareEncodable(ProbeInterestMedia.self, f: ProbeInterestMedia.init(decoder:))
    let id: MediaId?
    let label: String
    let peerIds: [PeerId] = []

    init(_ id: Int64?, _ label: String) {
        self.id = id.map { MediaId(namespace: 23, id: $0) }
        self.label = label
    }

    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeOptionalInt64ForKey("id"), decoder.decodeStringForKey("label", orElse: ""))
    }

    func encode(_ encoder: PostboxEncoder) {
        if let id {
            encoder.encodeInt64(id.id, forKey: "id")
        }
        encoder.encodeString(label, forKey: "label")
    }

    func isEqual(to other: Media) -> Bool {
        let typed = other as? ProbeInterestMedia
        return typed?.label == label && typed?.id == id
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        isEqual(to: other)
    }
}

private var holesSubscription: Disposable?
private let holesSnapshots = Atomic<[Any]>(value: [])

private func holesPeer(_ number: Int64) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(number))
}

private func holesSpace(_ fields: [Any]) -> MessageHistoryHoleOperationSpace {
    if let tag = fields.first as? String {
        let mask = (fields.dropFirst().first as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }
        return .customTag(MemoryBuffer(data: bytes(tag)), mask)
    }
    if let mask = fields.first as? NSNumber {
        return .tag(MessageTags(rawValue: mask.uint32Value))
    }
    return .everywhere
}

private func holesRanges(_ set: IndexSet) -> [[Int]] {
    set.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
}

private func holesSnapshot(_ view: MessageOfInterestHolesView) -> [Any] {
    var holeValue: Any = NSNull()
    if let current = view.closestHole, case let .peer(peer) = current.hole {
        let direction: [Any]
        switch current.direction {
        case let .range(start, end):
            direction = ["range", min(start.id, end.id), max(start.id, end.id)]
        case let .aroundId(id):
            direction = ["around", id.id]
        }
        holeValue = [peer.peerId.id._internalGetInt64Value(), peer.namespace, peer.threadId as Any, direction] as [Any]
    }
    let media = view.closestLaterMedia.map { item -> [Any] in
        [item.index.id.id, (item.media as! ProbeInterestMedia).label, (item.peer as! FixturePeer).title, item.authorIsContact]
    }
    return [holeValue, media]
}

func holesProbe(_ op: [Any]) -> [Any] {
    _ = ProbeInterestMedia.register
    switch op[1] as! String {
    case "interest":
        holesSubscription?.dispose()
        barrier()
        _ = holesSnapshots.swap([])
        let peer = holesPeer((op[2] as! NSNumber).int64Value)
        let key = PostboxViewKey.messageOfInterestHole(location: .peer(peerId: peer, threadId: op[4] as? Int64),
            namespace: op[3] as! Int32, count: op[5] as! Int)
        holesSubscription = box.combinedView(keys: [key]).start(next: { combined in
            let view = combined.views[key] as! MessageOfInterestHolesView
            _ = holesSnapshots.modify { $0 + [holesSnapshot(view)] }
        })
        barrier()
        return holesSnapshots.swap([])
    case "drain":
        barrier()
        return holesSnapshots.swap([])
    case "stop":
        holesSubscription?.dispose()
        holesSubscription = nil
        barrier()
        return holesSnapshots.swap([])
    case "tagView":
        let peer = holesPeer((op[2] as! NSNumber).int64Value)
        let thread = (op[4] as? NSNumber)?.int64Value
        let tag: HistoryViewInputTag?
        switch holesSpace(op[5] as! [Any]) {
        case .everywhere: tag = nil
        case let .tag(mask): tag = .tag(mask)
        case let .customTag(custom, mask): tag = .customTag(custom, mask)
        }
        let view = first(box.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: thread),
            anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20,
            fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: tag,
            appendMessagesFromTheSameGroup: false, namespaces: .just([op[3] as! Int32]), orderStatistics: [])).0
        return [view.isLoading, view.entries.map { $0.index.id.id }]
    case "tx":
        return first(box.transaction { tx -> [Any] in
            var reads: [Any] = []
            for field in op.dropFirst(2) {
                let a = field as! [Any]
                let action = a[0] as! String
                let peer = holesPeer((a[1] as! NSNumber).int64Value)
                func n(_ i: Int) -> Int32 { (a[i] as! NSNumber).int32Value }
                func namespace() -> Int32 { n(2) }
                func thread() -> Int64? { (a[3] as? NSNumber)?.int64Value }
                func space() -> MessageHistoryHoleOperationSpace { holesSpace(a[4] as! [Any]) }
                func id(_ value: Int32) -> MessageId { MessageId(peerId: peer, namespace: namespace(), id: value) }
                func makeMessage(_ value: Int32, media: [Media] = []) -> StoreMessage {
                    StoreMessage(id: id(value), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: thread(), timestamp: 1000 + value, flags: [.Incoming], tags: [], globalTags: [],
                        localTags: [], forwardInfo: nil, authorId: nil, text: "message", attributes: [], media: media)
                }
                func media(_ raw: [[Any]]) -> [Media] {
                    raw.map { ProbeInterestMedia(($0[0] as? NSNumber)?.int64Value, $0[1] as! String) }
                }
                switch action {
                case "open":
                    tx.addHole(peerId: peer, threadId: thread(), namespace: namespace(), space: space(), range: n(5)...n(6))
                case "close":
                    tx.closeHistoryRange(peerId: peer, threadId: thread(), namespace: namespace(), space: space(), range: n(5)...n(6))
                case "all":
                    tx.addHoleInEverySpace(peerId: peer, namespace: namespace(), range: n(5)...n(6))
                case "start":
                    tx.markHistoryStart(peerId: peer, namespace: namespace(), threadId: thread(), id: n(4))
                case "list":
                    let range = n(5)...n(6)
                    let holes: IndexSet
                    switch space() {
                    case let .customTag(custom, mask):
                        holes = tx.getCustomTagHoles(peerId: peer, threadId: thread(), namespace: namespace(), tag: custom, regularTag: mask, in: range)
                    case let .tag(mask):
                        holes = tx.getHoles(peerId: peer, threadId: thread(), namespace: namespace(), space: .tag(mask), in: range)
                    case .everywhere:
                        holes = tx.getHoles(peerId: peer, threadId: thread(), namespace: namespace(), space: .everywhere, in: range)
                    }
                    reads.append(holesRanges(holes))
                case "initialized":
                    switch space() {
                    case let .customTag(custom, mask):
                        reads.append(tx.isCustomTagHoleSpaceInitialized(peerId: peer, threadId: thread(), tag: custom, regularTag: mask))
                    case let .tag(mask):
                        reads.append(tx.isThreadTagHoleSpaceSeeded(peerId: peer, threadId: thread()!, tag: mask))
                    case .everywhere:
                        reads.append(tx.isThreadHoleIndexInitialized(peerId: peer, threadId: thread()!))
                    }
                case "contains":
                    let entries: [MessageHistoryHoleSpace: ClosedRange<Int32>]
                    if let thread = thread() {
                        entries = tx.getThreadIndexHole(peerId: peer, threadId: thread, namespace: namespace(), containing: n(4))
                    } else {
                        entries = tx.getHole(containing: id(n(4)))
                    }
                    reads.append(Dictionary(uniqueKeysWithValues: entries.map { ($0.key.description, [$0.value.lowerBound, $0.value.upperBound]) }))
                case "peer":
                    tx.updatePeersInternal([FixturePeer(id: peer, title: a[2] as! String)], update: { _, value in value })
                case "messages", "upper":
                    let messages = (n(4)...n(5)).map { makeMessage($0) }
                    _ = tx.addMessages(messages, location: action == "upper" ? .UpperHistoryBlock : .Random)
                case "message", "edit":
                    let message = makeMessage(n(4), media: media(a[5] as! [[Any]]))
                    if action == "edit" {
                        tx.updateMessage(id(n(4))) { _ in .update(message) }
                    } else {
                        _ = tx.addMessages([message], location: .Random)
                    }
                case "updateMedia":
                    let id = (a[2] as! NSNumber).int64Value
                    let update = (a[3] as? String).map { ProbeInterestMedia(id, $0) }
                    _ = tx.updateMedia(MediaId(namespace: 23, id: id), update: update)
                case "readState":
                    tx.resetIncomingReadStates([peer: [namespace(): .idBased(maxIncomingReadId: n(3),
                        maxOutgoingReadId: n(3), maxKnownId: n(4), count: n(5), markedUnread: false)]])
                case "applyRead":
                    tx.applyIncomingReadMaxId(id(n(3)))
                default:
                    fatalError("unknown hole action")
                }
            }
            return reads
        })
    default:
        fatalError("unknown holes operation")
    }
}

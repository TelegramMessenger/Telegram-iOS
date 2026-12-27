import Foundation
import SwiftSignalKit
@testable import Postbox

private final class InterestEdgeMedia: Media {
    static let register: Void = declareEncodable(InterestEdgeMedia.self, f: InterestEdgeMedia.init(decoder:))
    let id: MediaId?
    let peerIds: [PeerId]
    let label: String
    init(_ label: String, _ peer: Int64?) {
        self.label = label
        id = peer == nil ? nil : MediaId(namespace: 57, id: 11)
        peerIds = peer.map { [PeerId($0)] } ?? []
    }
    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeStringForKey("l", orElse: ""), decoder.decodeOptionalInt64ForKey("p"))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(label, forKey: "l")
        if let peer = peerIds.first { encoder.encodeInt64(peer.toInt64(), forKey: "p") }
    }
    func isEqual(to other: Media) -> Bool {
        (other as? InterestEdgeMedia)?.label == label && other.peerIds == peerIds
    }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private func interestEdgeSnapshot(_ view: MessageOfInterestHolesView) -> [Any] {
    let media = view.closestLaterMedia
    let rows = media.map { item -> [Any] in
        [item.index.id.id, (item.media as! InterestEdgeMedia).label, item.media.peerIds.map { $0.toInt64() }, item.authorIsContact]
    }
    let comparisons = zip(media, media.dropFirst()).map { $0 < $1 }
    let hole = view.closestHole.map { value -> [Int32] in
        switch value.direction {
        case let .aroundId(id): return [id.id]
        case let .range(start, end): return [start.id, end.id]
        }
    }
    return [hole as Any, rows, comparisons]
}

func interestedgeProbe(_ op: [Any]) -> [Any] {
    _ = InterestEdgeMedia.register
    let mode = op[1] as! String
    let channel = PeerId(namespace: ._internalFromInt32Value(3), id: ._internalFromInt64Value(615))
    let peer = mode == "loading" ? channel : PeerId(614)
    let author = PeerId(616)
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    first(box.transaction { tx -> Void in
        if mode == "media" {
            tx.updatePeersInternal([FixturePeer(id: peer, title: "Room"), FixturePeer(id: author, title: "Sender")]) { _, new in new }
            tx.replaceContactPeerIds([author])
            let shared = InterestEdgeMedia("old", 620)
            let messages = (1...3).map { n -> StoreMessage in
                let media: [Media] = n == 1 ? [] : n == 2 ? [InterestEdgeMedia("inline", nil), shared] : [shared]
                return StoreMessage(id: id(Int32(n)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                    timestamp: Int32(n * 10), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                    authorId: n == 2 ? author : peer, text: "media", attributes: [], media: media)
            }
            _ = tx.addMessages(messages, location: .Random)
            let anchor = MessageIndex(id: id(2), timestamp: 20)
            tx.resetIncomingReadStates([peer: [0: .indexBased(maxIncomingReadIndex: anchor,
                maxOutgoingReadIndex: anchor, count: 1, markedUnread: false)]])
        } else if mode == "loading" {
            tx.resetIncomingReadStates([peer: [0: .idBased(maxIncomingReadId: 3, maxOutgoingReadId: 3,
                maxKnownId: 5, count: 2, markedUnread: false)]])
        } else {
            tx.updatePeerCachedData(peerIds: [peer]) { _, _ in
                FixtureCachedPeerData(peerIds: [channel], associatedHistoryMessageId: MessageId(peerId: channel, namespace: 0, id: 4))
            }
        }
    })
    let key = PostboxViewKey.messageOfInterestHole(location: .peer(peerId: peer, threadId: nil), namespace: 0, count: 10)
    let samples = Atomic<[Any]>(value: [])
    let watch = box.combinedView(keys: [key]).start(next: { combined in
        let snapshot = interestEdgeSnapshot(combined.views[key] as! MessageOfInterestHolesView)
        _ = samples.modify { $0 + [snapshot] }
    })
    defer { watch.dispose() }
    barrier()
    var output: [Any] = [samples.swap([])]
    if mode == "media" {
        let flags = first(box.transaction { tx -> [Bool] in
            [Int32(1), 2, 3].map { n in
                let message = tx.postboxImpl!.getMessage(id(n))!
                let rendered = MessageHistoryMessageEntry(message: message, location: nil, monthLocation: nil,
                    attributes: .init(authorIsContact: false))
                return MutableMessageOfInterestHolesView.mightCarryMedia(.MessageEntry(rendered,
                    reloadAssociatedMessages: false, reloadPeers: false))
            }
        })
        output.append(flags)
    }
    for action in op[2] as! [[Any]] {
        first(box.transaction { tx -> Void in
            switch action[0] as! String {
            case "patch":
                tx.replaceContactPeerIds([])
                _ = tx.updateMedia(MediaId(namespace: 57, id: 11), update: InterestEdgeMedia(action[1] as! String, action[2] as! Int64))
            case "close":
                tx.closeHistoryRange(peerId: channel, threadId: nil, namespace: 0, space: .everywhere,
                    range: (action[1] as! Int32)...(action[2] as! Int32))
            default: fatalError()
            }
        })
        barrier()
        output.append(samples.swap([]))
    }
    return output
}

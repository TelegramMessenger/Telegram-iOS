import Foundation
import Postbox
import SwiftSignalKit

final class ProbeReferenceMedia: Media {
    static let register: Void = declareEncodable(ProbeReferenceMedia.self, f: { ProbeReferenceMedia(decoder: $0) })
    let id: MediaId?
    let label: String
    let peerIds: [PeerId] = []

    init(_ id: Int64?, _ label: String) {
        self.id = id.map { MediaId(namespace: 22, id: $0) }
        self.label = label
    }

    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeOptionalInt64ForKey("id"), decoder.decodeStringForKey("label", orElse: ""))
    }

    func encode(_ encoder: PostboxEncoder) {
        if let id { encoder.encodeInt64(id.id, forKey: "id") }
        encoder.encodeString(label, forKey: "label")
    }

    func isEqual(to other: Media) -> Bool {
        id == other.id && label == (other as? ProbeReferenceMedia)?.label
    }

    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private func referenceMessageId(_ number: Int32) -> MessageId {
    MessageId(peerId: PeerId(804), namespace: 0, id: number)
}

private func referenceFields(_ media: Media) -> [Any] {
    [media.id?.id as Any, (media as? ProbeReferenceMedia)?.label as Any]
}

private func referenceSnapshot(_ message: Message) -> [Any] {
    [message.id.id, message.text, message.media.map(referenceFields)]
}

private func referenceTransaction(_ actions: [[Any]]) -> [Any] {
    first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for a in actions {
            func mid(_ i: Int) -> MessageId { referenceMessageId((a[i] as! NSNumber).int32Value) }
            func mediaId() -> MediaId { MediaId(namespace: 22, id: (a[1] as! NSNumber).int64Value) }
            switch a[0] as! String {
            case "add", "edit":
                let parts = (a[3] as! [[Any]]).map { ProbeReferenceMedia(($0[0] as? NSNumber)?.int64Value, $0[1] as! String) }
                let id = mid(1)
                let message = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil,
                    groupingKey: a.count > 4 ? (a[4] as! NSNumber).int64Value : nil, threadId: nil,
                    timestamp: 200 + id.id, flags: [], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: a[2] as! String, attributes: [], media: parts)
                if a[0] as! String == "add" {
                    _ = tx.addMessages([message], location: .Random)
                } else {
                    tx.updateMessage(id) { _ in .update(message) }
                }
            case "confirm":
                tx.updateMessage(mid(1)) { old in
                    .update(StoreMessage(id: mid(2), customStableId: nil, globallyUniqueId: nil,
                        groupingKey: old.groupingKey, threadId: nil, timestamp: old.timestamp,
                        flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                        authorId: nil, text: old.text, attributes: [], media: old.media))
                }
            case "get": reads.append(tx.getMessage(mid(1)).map(referenceSnapshot) as Any)
            case "media": reads.append(tx.getMedia(mediaId()).map(referenceFields) as Any)
            case "store": tx.storeMediaIfNotPresent(media: ProbeReferenceMedia(mediaId().id, a[2] as! String))
            case "update":
                let value = (a[2] as? String).map { ProbeReferenceMedia(mediaId().id, $0) }
                reads.append(tx.updateMedia(mediaId(), update: value).map { $0.id.id }.sorted())
            case "missing":
                let ids = Set((a[1] as! [NSNumber]).map { $0.int64Value })
                reads.append(tx.filterStoredMediaIds(namespace: 22, ids: ids).sorted())
            case "delete":
                var deleted: [[Any]] = []
                tx.deleteMessages([mid(1)], forEachMedia: { deleted.append(referenceFields($0)) })
                reads.append(deleted)
            default: fatalError("unknown reference action")
            }
        }
        return reads
    })
}

func referencesProbe(_ op: [Any]) -> [Any] {
    _ = ProbeReferenceMedia.register
    let kind = op[1] as! String
    if kind == "tx" { return referenceTransaction(Array(op.dropFirst(2)) as! [[Any]]) }
    let ids = (op[2] as! [Int32]).map(referenceMessageId)
    let signal: Signal<[Any], NoError>
    if kind == "single" {
        signal = box.messageView(ids[0]) |> map { view -> [Any] in
            view.message.map { [referenceSnapshot($0)] } ?? []
        }
    } else {
        let key: PostboxViewKey = kind == "group" ? .messageGroup(id: ids[0]) : .messages(Set(ids))
        signal = box.combinedView(keys: [key]) |> map { view -> [Any] in
            if let group = view.views[key] as? MessageGroupView {
                return group.messages.map(referenceSnapshot)
            }
            let messages = (view.views[key] as! MessagesView).messages
            return ids.compactMap { messages[$0] }.map(referenceSnapshot)
        }
    }
    let updates = Atomic<[[Any]]>(value: [])
    let ready = DispatchSemaphore(value: 0)
    let subscription = signal.start(next: { value in
        _ = updates.modify { $0 + [value] }
        ready.signal()
    })
    defer { subscription.dispose() }
    guard ready.wait(timeout: .now() + 15) == .success else { fatalError("reference subscription timeout") }
    var output: [Any] = [updates.swap([])]
    for item in op.dropFirst(3) {
        _ = referenceTransaction(item as! [[Any]])
        barrier()
        output.append(updates.swap([]))
    }
    return output
}

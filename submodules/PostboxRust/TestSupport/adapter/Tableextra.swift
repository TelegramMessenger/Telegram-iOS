import Foundation
import Postbox

private func extraMediaId(_ n: Int64) -> MediaId { MediaId(namespace: 46, id: n) }

private final class TableExtraMedia: Media, MessageAttribute {
    static let register: Void = declareEncodable(TableExtraMedia.self, f: TableExtraMedia.init(decoder:))
    let number: Int64
    let references: [Int64]
    var id: MediaId? { extraMediaId(number) }
    var mediaIds: [MediaId] { references.map(extraMediaId) }
    var associatedMediaIds: [MediaId] { mediaIds }
    var peerIds: [PeerId] { [] }
    init(_ number: Int64, _ references: [Int64] = []) {
        self.number = number
        self.references = references
    }
    init(decoder: PostboxDecoder) {
        number = decoder.decodeInt64ForKey("n", orElse: 0)
        references = decoder.decodeInt64ArrayForKey("r")
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(number, forKey: "n")
        encoder.encodeInt64Array(references, forKey: "r")
    }
    func isEqual(to other: Media) -> Bool { id == other.id && mediaIds == other.mediaIds }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

func tableextraProbe(_ op: [Any]) -> [Any] {
    _ = TableExtraMedia.register
    let owner = PeerId(6620)
    func id(_ n: Int32) -> MessageId { MessageId(peerId: owner, namespace: 0, id: n) }
    return first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for item in op.dropFirst() {
            let a = item as! [Any]
            switch a[0] as! String {
            case "put":
                let n = a[1] as! Int32
                let options = a[2] as! [String:Any]
                let forward = options["forward"] as? Bool == true
                var info: StoreMessageForwardInfo?
                var attrs: [MessageAttribute] = []
                if forward {
                    tx.updatePeersInternal([FixturePeer(id: PeerId(101), title: "author"),
                        FixturePeer(id: PeerId(102), title: "source")]) { _, new in new }
                    info = StoreMessageForwardInfo(authorId: PeerId(101), sourceId: PeerId(102),
                        sourceMessageId: MessageId(peerId: PeerId(102), namespace: 0, id: 88),
                        date: 54, authorSignature: "é", psaType: "notice", flags: [])
                    attrs.append(FixtureTag("b00b"))
                }
                if let refs = options["attrs"] as? [Int64] { attrs.append(TableExtraMedia(0, refs)) }
                let media = (options["media"] as? [Int64] ?? []).map { TableExtraMedia($0, options["refs"] as? [Int64] ?? []) }
                let message = StoreMessage(id: id(n), customStableId: nil, globallyUniqueId: forward ? 5000 + Int64(n) : nil,
                    groupingKey: options["group"] as? Int64, threadId: forward ? 31 : nil, timestamp: n * 10,
                    flags: options["pending"] as? Bool == true ? [.Unsent] : [], tags: [],
                    globalTags: GlobalMessageTags(rawValue: forward ? 1 : 0), localTags: LocalMessageTags(rawValue: forward ? 2 : 0),
                    forwardInfo: info, authorId: forward ? PeerId(101) : nil, text: "m\(n)", attributes: attrs, media: media)
                _ = tx.addMessages([message], location: .Random)
            case "store":
                for n in a[1] as! [Int64] { tx.storeMediaIfNotPresent(media: TableExtraMedia(n)) }
            case "move":
                tx.offsetPendingMessagesTimestamps(lowerBound: id(a[1] as! Int32), excludeIds: [], timestamp: a[2] as! Int32)
            case "regroup":
                tx.updateMessageGroupingKeysAtomically((a[1] as! [Int32]).map(id), groupingKey: a[2] as! Int64)
            case "delete":
                var removed: [Int64] = []
                tx.deleteMessagesInRange(peerId: owner, namespace: 0, minId: a[1] as! Int32, maxId: a[2] as! Int32,
                    forEachMedia: { removed.append(($0 as! TableExtraMedia).number) })
                reads.append(removed)
            case "read", "rich":
                let key = id(a[1] as! Int32)
                guard let message = tx.getMessage(key) else { reads.append(NSNull()); continue }
                let mediaIds = message.media.map { ($0 as! TableExtraMedia).number }
                if a[0] as! String == "read" {
                    let linked = message.associatedMedia.values.map { ($0 as! TableExtraMedia).number }.sorted()
                    reads.append([message.timestamp, mediaIds, linked] as [Any])
                } else {
                    let f = message.forwardInfo
                    let forward: [Any] = [f?.author?.id.toInt64() as Any, f?.source?.id.toInt64() as Any,
                        f?.sourceMessageId?.id as Any, f?.date as Any, f?.authorSignature as Any, f?.psaType as Any]
                    let fields: [Any] = [message.text, message.timestamp, message.globallyUniqueId as Any,
                        message.threadId as Any, message.groupingKey as Any, message.globalTags.rawValue,
                        message.localTags.rawValue, message.customTags.map { hex($0.makeData()) }, forward, mediaIds]
                    reads.append(fields)
                }
            default: fatalError("unknown extra history action")
            }
        }
        return reads
    })
}

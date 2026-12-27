import Foundation
@testable import Postbox

private func valuePeer(_ row: [Int64]) -> PeerId {
    PeerId(namespace: ._internalFromInt32Value(Int32(row[0])), id: ._internalFromInt64Value(row[1]))
}

private func peerParts(_ p: PeerId) -> [Int64] {
    [Int64(p.namespace._internalGetInt32Value()), p.id._internalGetInt64Value()]
}

private func messageParts(_ m: MessageId) -> [Int64] {
    peerParts(m.peerId) + [Int64(m.namespace), Int64(m.id)]
}

private func mediaParts(_ m: MediaId) -> [Int64] {
    [Int64(m.namespace), m.id]
}

private func valueCoding<T: PostboxCoding>(_ item: T, _ decode: (PostboxDecoder) -> T) -> (String, T) {
    let encoder = PostboxEncoder()
    item.encode(encoder)
    let data = encoder.makeData()
    return (hex(data), decode(PostboxDecoder(buffer: ReadBuffer(data: data))))
}

private func valueArrays(_ kind: String, _ rows: [[Int64]]) -> [Any] {
    let buffer = WriteBuffer()
    switch kind {
    case "peers":
        let peers = rows.map(valuePeer)
        PeerId.encodeArrayToBuffer(peers, buffer: buffer)
        let data = buffer.makeData()
        let reader = ReadBuffer(data: data)
        let decoded = PeerId.decodeArrayFromBuffer(reader)
        let single = WriteBuffer()
        for peer in peers { peer.encodeToBuffer(single) }
        let json = try! JSONEncoder().encode(peers)
        let restored = try! JSONDecoder().decode([PeerId].self, from: json)
        return [hex(data), reader.offset, decoded.map(peerParts), hex(single.makeData()),
            peers.sorted().map(peerParts), peers.map { $0.toInt64() }, peers.map { $0.description },
            try! JSONSerialization.jsonObject(with: json), restored.map(peerParts)]
    case "messages":
        let ids = rows.map { MessageId(peerId: valuePeer($0), namespace: Int32($0[2]), id: Int32($0[3])) }
        MessageId.encodeArrayToBuffer(ids, buffer: buffer)
        let data = buffer.makeData()
        let reader = ReadBuffer(data: data)
        let decoded = MessageId.decodeArrayFromBuffer(reader)
        let bytes = MessageId.encodeArrayToData(ids)
        let coded = ids.map { valueCoding($0, MessageId.init(decoder:)) }
        return [hex(data), reader.offset, decoded.map(messageParts), hex(bytes),
            MessageId.decodeArrayFromData(bytes).map(messageParts), ids.sorted().map(messageParts),
            coded.map { $0.0 }, coded.map { messageParts($0.1) }, ids.map { $0.description }]
    case "media":
        let ids = rows.map { MediaId(namespace: Int32($0[0]), id: $0[1]) }
        MediaId.encodeArrayToBuffer(ids, buffer: buffer)
        let data = buffer.makeData()
        let reader = ReadBuffer(data: data)
        let decoded = MediaId.decodeArrayFromBuffer(reader)
        let coded = ids.map { valueCoding($0, MediaId.init(decoder:)) }
        return [hex(data), reader.offset, decoded.map(mediaParts), ids.sorted().map(mediaParts),
            coded.map { $0.0 }, coded.map { mediaParts($0.1) }, ids.map { $0.description }]
    default: fatalError("unknown value array")
    }
}

private final class ValueMedia: Media {
    static let register: Void = declareEncodable(ValueMedia.self, f: { ValueMedia(decoder: $0) })
    let id: MediaId?
    let revision: Int32
    let peerIds: [PeerId] = []
    init(_ id: Int64, _ revision: Int32) {
        self.id = MediaId(namespace: 6, id: id)
        self.revision = revision
    }
    convenience init(decoder: PostboxDecoder) {
        self.init(decoder.decodeInt64ForKey("i", orElse: 0), decoder.decodeInt32ForKey("r", orElse: 0))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(id!.id, forKey: "i")
        encoder.encodeInt32(revision, forKey: "r")
    }
    func isEqual(to other: Media) -> Bool { isSemanticallyEqual(to: other) && revision == (other as? ValueMedia)?.revision }
    func isSemanticallyEqual(to other: Media) -> Bool { id == other.id }
}

private func valueEquality(_ lhs: [[Int64]], _ rhs: [[Int64]]) -> [Any] {
    func peers(_ rows: [[Int64]]) -> [Peer] {
        rows.map { FixturePeer(id: PeerId($0[0]), title: String($0[1])) }
    }
    func media(_ rows: [[Int64]]) -> [Media] {
        rows.map { ValueMedia($0[0], Int32($0[1])) }
    }
    let p = peers(lhs), q = peers(rhs), m = media(lhs), n = media(rhs)
    let a = Dictionary(uniqueKeysWithValues: p.map { ($0.id, $0) })
    let b = Dictionary(uniqueKeysWithValues: q.map { ($0.id, $0) })
    let x = Dictionary(uniqueKeysWithValues: m.map { ($0.id!, $0) })
    let y = Dictionary(uniqueKeysWithValues: n.map { ($0.id!, $0) })
    return [arePeersEqual(p.first, q.first), arePeerArraysEqual(p, q), arePeerDictionariesEqual(a, b),
        arePeerDictionariesEqual(SimpleDictionary(a), SimpleDictionary(b)), areMediaArraysEqual(m, n),
        areMediaArraysSemanticallyEqual(m, n), areMediaDictionariesEqual(x, y)]
}

private func allocatedValues(_ op: [Any]) -> [Any] {
    _ = ValueMedia.register
    let peer = valuePeer(op[2] as! [Int64])
    let ns = op[3] as! Int32
    return first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        for action in op.dropFirst(4) {
            let a = action as! [Any]
            func id() -> MessageId { MessageId(peerId: peer, namespace: ns, id: a[1] as! Int32) }
            switch a[0] as! String {
            case "new":
                let uid = a[1] as! Int64
                let source = StoreMessage(peerId: peer, namespace: ns, customStableId: nil, globallyUniqueId: uid,
                    groupingKey: nil, threadId: 43, timestamp: 100, flags: [], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: nil, text: a[3] as! String, attributes: [], media: [])
                let copy = source.withUpdatedCustomStableId(a[2] as! UInt32).withUpdatedFlags(.CopyProtected)
                    .withUpdatedMedia([ValueMedia(uid, 2)]).withUpdatedAttributes([FixtureTag("aabb")])
                    .withUpdatedLocalTags(LocalMessageTags(rawValue: 4))
                let assigned = tx.addMessages([copy], location: .Random)[uid]!
                let identity: [Any] = [source.index?.id.id as Any, source.flags.rawValue, source.media.count,
                    source.attributes.count, source.localTags.rawValue, copy.id.peerId.toInt64(), copy.id.namespace,
                    copy === copy.withUpdatedFlags(copy.flags), copy === copy.withUpdatedLocalTags(copy.localTags), assigned.id]
                reads.append(identity)
            case "delete": tx.deleteMessages([id()], forEachMedia: nil)
            case "read":
                guard let m = tx.getMessage(id()) else { reads.append(NSNull()); continue }
                let media = m.media.compactMap { $0 as? ValueMedia }
                let fields: [Any] = [messageParts(m.id), m.globallyUniqueId as Any, m.stableId, m.threadId as Any, m.text,
                    m.flags.rawValue, m.localTags.rawValue, m.customTags.map { hex($0.makeData()) },
                    media.map { [$0.id!.id, Int64($0.revision)] }, media.map { $0.preventsAutomaticMessageSendingFailure() }]
                reads.append(fields)
            default: fatalError("unknown allocation")
            }
        }
        return reads
    })
}

func valuesProbe(_ op: [Any]) -> [Any] {
    let kind = op[1] as! String
    switch kind {
    case "peers", "messages", "media": return valueArrays(kind, op[2] as! [[Int64]])
    case "equal": return valueEquality(op[2] as! [[Int64]], op[3] as! [[Int64]])
    case "allocate": return allocatedValues(op)
    case "flags":
        let raw = op[2] as! UInt32
        let tags = MessageTags(rawValue: raw)
        return [tags.containsSingleElement, tags.map { $0.rawValue },
            GlobalMessageTags(rawValue: raw).map { $0.rawValue }, LocalMessageTags(rawValue: raw).map { $0.rawValue },
            StoreMessageFlags(MessageFlags(rawValue: raw)).rawValue, MessageFlags(StoreMessageFlags(rawValue: raw)).rawValue]
    case "story":
        let peer = valuePeer(op[2] as! [Int64])
        let item = StoryId(peerId: peer, id: op[3] as! Int32)
        let data = try! JSONEncoder().encode(item)
        let decoded = try! JSONDecoder().decode(StoryId.self, from: data)
        return [try! JSONSerialization.jsonObject(with: data), peerParts(decoded.peerId), decoded.id]
    case "thread":
        func topic(_ i: Int) -> Message.AssociatedThreadInfo {
            let fields = op[i] as! [Any]
            return .init(title: fields[0] as! String, icon: fields[1] as? Int64,
                iconColor: fields[2] as! Int32, isClosed: fields[3] as! Bool)
        }
        let a = topic(2), b = topic(3)
        return [a == a, a == b, b == a]
    default: fatalError("unknown values operation")
    }
}

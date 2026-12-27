import Foundation
@testable import Postbox

private func groupId(_ fields: [NSNumber]) -> MessageId {
    MessageId(peerId: PeerId(fields[0].int64Value), namespace: fields[1].int32Value, id: fields[2].int32Value)
}

private func groupFields(_ id: MessageId) -> [Int64] {
    [id.peerId.toInt64(), Int64(id.namespace), Int64(id.id)]
}

private final class GroupReference: MessageAttribute {
    static let register: Void = declareEncodable(GroupReference.self, f: { GroupReference(decoder: $0) })
    let target: MessageId
    var associatedMessageIds: [MessageId] { [target] }
    var associatedPeerIds: [PeerId] { [target.peerId] }

    init(_ target: MessageId) { self.target = target }
    init(decoder: PostboxDecoder) {
        target = MessageId(peerId: PeerId(decoder.decodeInt64ForKey("p", orElse: 0)),
            namespace: decoder.decodeInt32ForKey("n", orElse: 0), id: decoder.decodeInt32ForKey("i", orElse: 0))
    }
    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(target.peerId.toInt64(), forKey: "p")
        encoder.encodeInt32(target.namespace, forKey: "n")
        encoder.encodeInt32(target.id, forKey: "i")
    }
}

private func groupMessage(_ fields: [String: Any]) -> StoreMessage {
    func number(_ key: String) -> NSNumber? { fields[key] as? NSNumber }
    let forward = (fields["forward"] as? [Any]).map { f -> StoreMessageForwardInfo in
        StoreMessageForwardInfo(authorId: (f[0] as? NSNumber).map { PeerId($0.int64Value) },
            sourceId: (f[1] as? NSNumber).map { PeerId($0.int64Value) },
            sourceMessageId: (f[2] as? [NSNumber]).map(groupId), date: (f[3] as! NSNumber).int32Value,
            authorSignature: f[4] as? String, psaType: f[5] as? String,
            flags: .init(rawValue: (f[6] as! NSNumber).int32Value))
    }
    let refs = (fields["refs"] as? [[NSNumber]] ?? []).map { GroupReference(groupId($0)) }
    return StoreMessage(id: groupId(fields["id"] as! [NSNumber]), customStableId: nil,
        globallyUniqueId: number("uid")?.int64Value, groupingKey: number("album")?.int64Value,
        threadId: number("thread")?.int64Value, timestamp: number("time")!.int32Value,
        flags: StoreMessageFlags(rawValue: number("flags")?.uint32Value ?? 0), tags: [],
        globalTags: [], localTags: [], forwardInfo: forward, authorId: number("author").map { PeerId($0.int64Value) },
        text: fields["text"] as? String ?? "", attributes: refs, media: [])
}

private func groupForward(_ m: Message) -> Any {
    guard let f = m.forwardInfo else { return NSNull() }
    let value = StoreMessageForwardInfo(f)
    return [value.authorId?.toInt64() as Any, value.sourceId?.toInt64() as Any,
        value.sourceMessageId.map(groupFields) as Any, value.date, value.authorSignature as Any,
        value.psaType as Any, value.flags.rawValue] as [Any]
}

private func groupSnapshot(_ m: Message) -> [Any] {
    [groupFields(m.id), m.timestamp, m.text, m.author?.id.toInt64() as Any, m.globallyUniqueId as Any,
     m.groupingKey as Any, StoreMessageFlags(m.flags).rawValue, groupForward(m)]
}

private func groupRead(_ tx: Transaction, _ a: [Any]) -> Any? {
    func mid(_ i: Int) -> MessageId { groupId(a[i] as! [NSNumber]) }
    func n(_ i: Int) -> NSNumber { a[i] as! NSNumber }
    func ids(_ i: Int) -> [MessageId] { (a[i] as! [[NSNumber]]).map(groupId) }
    switch a[0] as! String {
    case "peers":
        let peers = (a[1] as! [NSNumber]).map { FixturePeer(id: PeerId($0.int64Value), title: $0.stringValue) }
        tx.updatePeersInternal(peers, update: { _, updated in updated })
    case "add":
        let messages = (a[1] as! [[String: Any]]).map(groupMessage)
        let mapping = tx.addMessages(messages, location: .Random)
        return mapping.keys.sorted().map { [$0, groupFields(mapping[$0]!)] as [Any] }
    case "edit":
        let value = groupMessage(a[2] as! [String: Any])
        tx.updateMessage(mid(1)) { _ in .update(value) }
    case "delete": tx.deleteMessages(ids(1), forEachMedia: nil)
    case "offset": tx.offsetPendingMessagesTimestamps(lowerBound: mid(1), excludeIds: Set(ids(2)), timestamp: n(3).int32Value)
    case "pending": return tx.getAllUnsentAndFailedMessageIds().sorted().map(groupFields)
    case "failed": return tx.failedMessageIds(for: PeerId(n(1).int64Value)).sorted().map(groupFields)
    case "unique": return tx.messageIdForGloballyUniqueMessageId(peerId: PeerId(n(1).int64Value), id: n(2).int64Value).map(groupFields) as Any
    case "get": return tx.getMessage(mid(1)).map(groupSnapshot) as Any
    case "sameForward": return tx.getMessage(mid(1))?.forwardInfo == tx.getMessage(mid(2))?.forwardInfo
    case "groups":
        let id = mid(1)
        let results = [tx.getMessageGroup(id), tx.getMessageForwardedGroup(id), tx.getMessageFailedGroup(id)]
        return results.map { $0?.map { $0.id.id } as Any }
    case "refs":
        guard let m = tx.getMessage(mid(1)) else { return NSNull() }
        let peers = m.peers.map { $0.0.toInt64() }.sorted()
        let resolved = m.associatedMessages.sorted { $0.0 < $1.0 }.map { id, r -> [Any] in
            [groupFields(id), r.text, r.associatedMessageIds.map(groupFields), r.associatedMessages.count]
        }
        return [peers, m.associatedMessageIds.map(groupFields), resolved] as [Any]
    case "copy":
        guard let m = tx.getMessage(mid(1)) else { return NSNull() }
        let copy = m.withUpdatedStableId(stableId: n(2).uint32Value)
            .withUpdatedStableVersion(stableVersion: n(3).uint32Value).withUpdatedId(id: mid(4))
            .withUpdatedText(a[5] as! String).withUpdatedTimestamp(n(6).int32Value)
            .withUpdatedFlags(.init(rawValue: n(7).uint32Value)).withUpdatedAuthor(nil)
            .withUpdatedForwardInfo(nil).withUpdatedAttributes([]).withUpdatedMedia([])
            .withUpdatedPeers(.init()).withUpdatedAssociatedMessages(.init()).withUpdatedGroupInfo(nil)
        return [copy.stableId, copy.stableVersion, groupSnapshot(copy), copy.attributes.count,
                copy.associatedMessages.count, copy.peers.count, copy.groupInfo != nil] as [Any]
    case "ordering":
        let values = (a[1] as! [[NSNumber]]).map { MessageIndex(id: groupId($0), timestamp: $0[3].int32Value) }
        func fields(_ index: MessageIndex) -> [Int64] { groupFields(index.id) + [Int64(index.timestamp)] }
        return [values.map { $0.id }.sorted().map(groupFields), values.sorted().map(fields)] as [Any]
    case "neighbors":
        let value = MessageIndex(id: mid(1), timestamp: n(2).int32Value)
        return [value.peerLocalPredecessor(), value.peerLocalSuccessor(), value.globalPredecessor(), value.globalSuccessor()].map {
            groupFields($0.id) + [Int64($0.timestamp)]
        }
    default: fatalError("unknown group operation")
    }
    return nil
}

func groupsProbe(_ op: [Any]) -> [Any] {
    _ = GroupReference.register
    return first(box.transaction { tx in op.dropFirst().compactMap { groupRead(tx, $0 as! [Any]) } })
}

import Foundation
@testable import Postbox
import SwiftSignalKit

private final class LastPeer: Peer {
    let id: PeerId
    let name: String
    var indexName: PeerIndexNameRepresentation { return .title(title: self.name, addressNames: []) }
    var associatedPeerId: PeerId? { return nil }
    var notificationSettingsPeerId: PeerId? { return nil }
    var associatedMediaIds: [MediaId]? { return nil }
    var timeoutAttribute: UInt32? { return nil }

    init(_ id: PeerId, _ name: String) {
        self.id = id
        self.name = name
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
        self.name = decoder.decodeStringForKey("n", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id.toInt64(), forKey: "i")
        encoder.encodeString(self.name, forKey: "n")
    }

    func isEqual(_ other: Peer) -> Bool {
        return self.id == other.id && self.indexName == other.indexName
    }
}

private final class LastSettings: PeerNotificationSettings {
    let flag: Int32
    var behavior: PeerNotificationSettingsBehavior { return .none }

    init(_ flag: Int32) { self.flag = flag }
    init(decoder: PostboxDecoder) { self.flag = decoder.decodeInt32ForKey("f", orElse: -1) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.flag, forKey: "f") }
    func isEqual(to other: PeerNotificationSettings) -> Bool { return (other as? LastSettings)?.flag == self.flag }

    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool {
        return self.flag < 0 ? defaultValue : self.flag != 0
    }
}

private final class LastPresence: PeerPresence {
    let value: Int32

    init(_ value: Int32) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeInt32ForKey("v", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.value, forKey: "v") }
    func isEqual(to other: PeerPresence) -> Bool { return (other as? LastPresence)?.value == self.value }
}

private let lastRegistration: Void = {
    declareEncodable(LastPeer.self, f: { LastPeer(decoder: $0) })
    declareEncodable(LastSettings.self, f: { LastSettings(decoder: $0) })
    declareEncodable(LastPresence.self, f: { LastPresence(decoder: $0) })
}()

private func lastOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func lastPeerId(_ value: Any) -> PeerId {
    return PeerId(value as! Int64)
}

private func lastIdParts(_ id: PeerId) -> [String] {
    return [id.namespace.description, id.id.description]
}

private func lastId(_ fields: [Any]) -> [Any] {
    let id = PeerId(namespace: ._internalFromInt32Value(fields[0] as! Int32),
                    id: ._internalFromInt64Value(Int64(fields[1] as! String)!))
    return [lastIdParts(id), String(id.toInt64()), lastIdParts(PeerId(id.toInt64())),
            lastIdParts(id.predecessor), lastIdParts(id.successor)] as [Any]
}

private struct LastLegacyPeerSummary: Encodable {
    let u: Int32?
    let h: Bool?
}

private struct LastDamagedPeerSummary: Encodable {
    struct Tag: Encodable {
        let c: Int32
    }

    let ts: [Tag]
}

private func lastThreadIndex(_ fields: [Any]) -> StoredPeerThreadCombinedState.Index {
    return .init(timestamp: fields[0] as! Int32, threadId: fields[1] as! Int64, messageId: fields[2] as! Int32)
}

private func lastSummary(_ summary: StoredPeerThreadsSummary) -> [Any] {
    return [
        summary.totalUnreadCount, summary.hasUnmutedUnread, summary.effectiveUnreadCount,
        summary.tagSummaries.map { [$0.tag.rawValue, $0.count] as [Any] },
    ]
}

private func lastThreadSummary(_ row: [Any]) -> [Any] {
    let data: Data
    if row[0] as! String == "legacy" {
        data = try! AdaptedPostboxEncoder().encode(LastLegacyPeerSummary(u: row[1] as? Int32, h: row[2] as? Bool))
    } else {
        let tags = (row[3] as! [[Any]]).map {
            StoredPeerThreadsSummary.ThreadsTagSummary(tag: MessageTags(rawValue: $0[0] as! UInt32), count: $0[1] as! Int32)
        }
        data = try! AdaptedPostboxEncoder().encode(StoredPeerThreadsSummary(totalUnreadCount: row[1] as! Int32,
                                                                          hasUnmutedUnread: row[2] as! Bool, tagSummaries: tags))
    }
    return lastSummary(try! AdaptedPostboxDecoder().decode(StoredPeerThreadsSummary.self, from: data))
}

private func lastNotificationBehavior(_ row: [Any]) -> [Any] {
    let command = row[0] as! String
    let encoder = PostboxEncoder()
    switch command {
    case "none":
        PeerNotificationSettingsBehavior.none.encode(encoder)
    case "reset":
        PeerNotificationSettingsBehavior.reset(atTimestamp: row[1] as! Int32, toValue: LastSettings(row[2] as! Int32)).encode(encoder)
    case "legacy":
        encoder.encodeInt32(1, forKey: "_v")
        encoder.encodeObject(LastSettings(row[1] as! Int32), forKey: "toValue")
    case "empty":
        break
    default:
        fatalError("unknown notification behavior fixture")
    }
    let data = encoder.makeData()
    let decoder = PostboxDecoder(buffer: ReadBuffer(data: data))
    let behavior = PeerNotificationSettingsBehavior(decoder: decoder)
    let fields = PostboxDecoder(buffer: ReadBuffer(data: data))
    let version = lastOptional(fields.decodeOptionalInt32ForKey("_v"))
    let timestamp = lastOptional(fields.decodeOptionalInt32ForKey("atTimestamp"))
    switch behavior {
    case .none:
        return ["none", hex(data), version]
    case let .reset(atTimestamp, toValue):
        return ["reset", atTimestamp, (toValue as! LastSettings).flag, version, timestamp]
    }
}

private func lastPeerOperations(_ rows: [[Any]]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        var reads: [Any] = []
        let impl = tx.postboxImpl!
        for a in rows {
            let action = a[0] as! String
            let peer = lastPeerId(a[1])
            switch action {
            case "badCombined":
                let data = try! AdaptedPostboxEncoder().encode(LastLegacyPeerSummary(u: 1, h: true))
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: peer.toInt64())
                let table = impl.peerThreadCombinedStateTable
                table.valueBox.set(table.table, key: key, value: ReadBuffer(data: data))
            case "badSummary":
                let data = try! AdaptedPostboxEncoder().encode(LastDamagedPeerSummary(ts: [.init(c: 1)]))
                let key = ValueBoxKey(length: 8)
                key.setInt64(0, value: peer.toInt64())
                let table = impl.peerThreadsSummaryTable
                table.valueBox.set(table.table, key: key, value: ReadBuffer(data: data))
            case "combined":
                let state = tx.getPeerThreadCombinedState(peerId: peer)
                reads.append(lastOptional(state.map { hex($0.data.data) }))
            case "summary":
                reads.append(lastOptional(impl.peerThreadsSummaryTable.get(peerId: peer).map(lastSummary)))
            case "repairCombined":
                tx.setPeerThreadCombinedState(peerId: peer, state: StoredPeerThreadCombinedState(data: CodableEntry(data: bytes(a[2] as! String)), validIndexBoundary: nil))
            case "pinIndexMessage":
                let messageId = MessageId(peerId: peer, namespace: a[3] as! Int32, id: a[4] as! Int32)
                let message = StoreMessage(id: messageId, customStableId: nil, globallyUniqueId: nil,
                    groupingKey: nil, threadId: a[2] as? Int64, timestamp: messageId.id + 100, flags: [.TopIndexable],
                    tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "top tagged", attributes: [], media: [])
                _ = tx.addMessages([message], location: .Random)
            case "topTagged":
                let id = impl.peerChatTopTaggedMessageIdsTable.get(peerId: peer, threadId: a[2] as? Int64, namespace: a[3] as! Int32)
                reads.append(lastOptional(id?.id))
            case "peer":
                let value = LastPeer(peer, a[2] as! String)
                tx.updatePeersInternal([value]) { _, incoming in incoming }
            case "contacts":
                tx.replaceContactPeerIds(a[2] as! Bool ? [peer] : [])
            case "presence":
                let value = LastPresence(a[2] as! Int32)
                tx.updatePeerPresencesInternal(presences: [peer: value]) { _, next in next }
            case "setThreadInterface":
                let state = (a[3] as? [Int32]).map { ids -> StoredPeerChatInterfaceState in
                    let related = ids.map { MessageId(peerId: peer, namespace: 0, id: $0) }
                    return StoredPeerChatInterfaceState(overrideChatTimestamp: nil, historyScrollMessageIndex: nil,
                                                        associatedMessageIds: related, data: (a[4] as? String).map(bytes))
                }
                tx.setPeerChatThreadInterfaceState(peer, threadId: a[2] as! Int64, state: state)
            case "threadInterface":
                let state = tx.getPeerChatThreadInterfaceState(peer, threadId: a[2] as! Int64)
                reads.append(lastOptional(state.map { [$0.associatedMessageIds.map(\.id), lastOptional($0.data.map(hex))] as [Any] }))
            case "group":
                let group = (a[2] as? Int32).map {
                    PeerChatListInclusion.ifHasMessagesOrOneOf(groupId: PeerGroupId(rawValue: $0), pinningIndex: nil, minTimestamp: 10)
                }
                tx.updatePeerChatListInclusion(peer, inclusion: group ?? .notIncluded)
            case "inclusion":
                reads.append(lastOptional(tx.getPeerChatListInclusion(peer).groupId?.rawValue))
            default:
                fatalError("unknown peer last action")
            }
        }
        return reads
    })
}

private func lastPeerWatch(_ key: PostboxViewKey, _ operations: [Any]) -> [Any] {
    let samples = Atomic<[[Any]]>(value: [])
    let subscription = box.combinedView(keys: [key]).start(next: { combined in
        let sample: [Any]
        switch combined.views[key] {
        case let view as BasicPeerView:
            sample = [lastOptional((view.peer as? LastPeer)?.name), view.isContact, lastOptional(view.groupId?.rawValue)]
        case let view as ContactPeersView:
            sample = [view.peers.map { $0.id.toInt64() }.sorted(),
                      Dictionary(uniqueKeysWithValues: view.peerPresences.map { (String($0.key.toInt64()), ($0.value as! LastPresence).value) })]
        default:
            fatalError("unknown last peer watch")
        }
        _ = samples.modify { $0 + [sample] }
    })
    defer { subscription.dispose() }
    barrier()
    var output: [Any] = [samples.swap([])]
    for group in operations {
        let reads = lastPeerOperations(group as! [[Any]])
        barrier()
        output.append([reads, samples.swap([])] as [Any])
    }
    return output
}

func peerlastProbe(_ op: [Any]) -> [Any] {
    _ = lastRegistration
    switch op[1] as! String {
    case "ids":
        return op.dropFirst(2).map { lastId($0 as! [Any]) }
    case "comparisons":
        let indices = (op[2] as! [[Any]]).map(lastThreadIndex)
        return [indices.sorted().map { [$0.timestamp, $0.threadId, $0.messageId] as [Any] }]
    case "summaries":
        return op.dropFirst(2).map { lastThreadSummary($0 as! [Any]) }
    case "behaviors":
        return op.dropFirst(2).map { lastNotificationBehavior($0 as! [Any]) }
    case "notificationResolve":
        let peer = LastPeer(PeerId(1), "Fixture")
        return op.dropFirst(2).map { row in
            let args = row as! [Any]
            let settings = (args[1] as? Int32).map(LastSettings.init)
            let global = PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in args[0] as! Bool })
            return resolvedIsRemovedFromTotalUnreadCount(globalSettings: global, peer: peer, peerSettings: settings)
        }
    case "defaults":
        let peer: any Peer = LastPeer(PeerId(1), "Fixture")
        let summary = PeerSummaryCounterData(tags: PeerSummaryCounterTags(rawValue: op[2] as! Int32), usesThreadSummary: op[3] as! Bool)
        return [peer.associatedPeerOverridesIdentity, lastOptional(peer.containerPeerId?.toInt64()),
                summary.tags.map { $0.rawValue }, summary.usesThreadSummary]
    case "tx":
        return lastPeerOperations(op.dropFirst(2).map { $0 as! [Any] })
    case "basic":
        return lastPeerWatch(.basicPeer(lastPeerId(op[2])), Array(op.dropFirst(3)))
    case "contactWatch":
        return lastPeerWatch(.contacts(accountPeerId: nil, includePresences: true), Array(op.dropFirst(2)))
    default:
        fatalError("unknown peer last operation")
    }
}

import Foundation
@testable import Postbox
import SwiftSignalKit

private final class AuditExtraPeer: Peer {
    let id: PeerId
    let additionalAssociatedPeerId: PeerId?
    var indexName: PeerIndexNameRepresentation { return .title(title: "Owner", addressNames: []) }
    var associatedPeerId: PeerId? { return nil }
    var notificationSettingsPeerId: PeerId? { return nil }
    var associatedMediaIds: [MediaId]? { return nil }
    var timeoutAttribute: UInt32? { return nil }

    init(id: PeerId, additional: PeerId?) {
        self.id = id
        self.additionalAssociatedPeerId = additional
    }

    init(decoder: PostboxDecoder) {
        self.id = PeerId(decoder.decodeInt64ForKey("i", orElse: 0))
        self.additionalAssociatedPeerId = decoder.decodeOptionalInt64ForKey("a").map(PeerId.init)
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.id.toInt64(), forKey: "i")
        if let extra = self.additionalAssociatedPeerId {
            encoder.encodeInt64(extra.toInt64(), forKey: "a")
        }
    }

    func isEqual(_ other: Peer) -> Bool {
        return self.id == other.id && self.additionalAssociatedPeerId == other.additionalAssociatedPeerId
    }
}

private final class AuditMedia: Media {
    let id: MediaId? = MediaId(namespace: 1, id: 1)
    let peerIds: [PeerId] = []

    init() {}
    init(decoder: PostboxDecoder) {}
    func encode(_ encoder: PostboxEncoder) {}
    func isEqual(to other: Media) -> Bool { return self.id == other.id }
    func isSemanticallyEqual(to other: Media) -> Bool { return self.isEqual(to: other) }
}

private let registerPeerAudit: Void = {
    declareEncodable(AuditExtraPeer.self, f: { AuditExtraPeer(decoder: $0) })
    declareEncodable(AuditSettings.self, f: { AuditSettings(decoder: $0) })
    declareEncodable(AuditMessageCache.self, f: { AuditMessageCache(decoder: $0) })
}()

private func auditOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func auditRefresh() -> [Any] {
    let owner = PeerId(1)
    let author = PeerId(2)
    let location = PeerAndThreadId(peerId: owner, threadId: 77)
    let views = first(box.transaction { tx -> [MutablePostboxView] in
        let postbox = tx.postboxImpl!
        return [
            MutablePeerView(postbox: postbox, peerId: owner, components: .all),
            MutableCachedPeerDataView(postbox: postbox, peerId: owner, trackAssociatedMessages: true),
            MutableIsContactView(postbox: postbox, id: owner),
            MutablePeerChatInclusionView(postbox: postbox, peerId: owner),
            MutableAllTypingDraftsView(postbox: postbox),
            MutableAssociatedPeerIdsView(postbox: postbox, peerIds: [owner]),
            MutableTypingDraftsView(postbox: postbox, peerAndThreadId: location),
        ]
    })
    first(box.transaction { tx in
        tx.updatePeersInternal([FixturePeer(id: owner, title: "Owner"), FixturePeer(id: author, title: "Author", associatedPeerId: owner)]) { _, peer in peer }
        let seedMessage = StoreMessage(id: MessageId(peerId: owner, namespace: 0, id: 1), customStableId: nil,
            globallyUniqueId: nil, groupingKey: nil, threadId: 77, timestamp: 40, flags: [], tags: [], globalTags: [],
            localTags: [], forwardInfo: nil, authorId: author, text: "topic", attributes: [], media: [])
        _ = tx.addMessages([seedMessage], location: .Random)
        tx.setMessageHistoryThreadInfo(peerId: owner, threadId: 77, info: StoredMessageHistoryThreadInfo(
            data: CodableEntry(data: Data([1])), summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)))
        tx.combineTypingDrafts(locations: [location]) { _, _ in
            (9, 0, 77, author, 41, "topic draft", [], false)
        }
    })
    return first(box.transaction { tx -> [Any] in
        let postbox = tx.postboxImpl!
        let firstRefresh = views.map { $0.refreshDueToExternalTransaction(postbox: postbox) }
        let secondRefresh = views.map { $0.refreshDueToExternalTransaction(postbox: postbox) }
        let draftKeys = (views[4].immutableView() as! AllTypingDraftsView).keys.map { [$0.peerId.toInt64(), $0.threadId as Any] }
        let associated = views[5].immutableView() as! AssociatedPeerIdsView
        let message = (views[6].immutableView() as! TypingDraftsView).typingDraft!
        let multiple = MutableMultiplePeersView(peerIds: [owner], getPeer: { postbox.peerTable.get($0) }, getPeerPresence: { _ in nil })
        return [firstRefresh, secondRefresh, draftKeys,
                associated.associatedPeerIds[owner]?.map { $0.toInt64() }.sorted() ?? [],
                [message.text, message.author!.id.toInt64(), auditOptional(message.threadId), message.timestamp] as [Any],
                multiple.replay(updatedPeers: [:], updatedPeerPresences: [:])]
    })
}

private func auditCachedReplay() -> [Any] {
    let owner = PeerId(1)
    let linked = PeerId(2)
    first(box.transaction { tx in
        tx.updatePeersInternal([AuditExtraPeer(id: owner, additional: linked), FixturePeer(id: linked, title: "Linked"),
            FixturePeer(id: PeerId(3), title: "Old"), FixturePeer(id: PeerId(4), title: "New")]) { _, peer in peer }
    })
    let key = PostboxViewKey.peer(peerId: owner, components: .all)
    let events = Atomic<[[Any]]>(value: [])
    let subscription = box.combinedView(keys: [key]).start(next: { value in
        let view = value.views[key] as! PeerView
        let peers = view.peers.keys.map { $0.toInt64() }.sorted()
        let cached = view.cachedData?.peerIds.map { $0.toInt64() }.sorted()
        _ = events.modify { $0 + [[peers, auditOptional(cached)]] }
    })
    defer { subscription.dispose() }
    barrier()
    first(box.transaction { tx in
        for member in [PeerId(3), PeerId(4)] {
            tx.updatePeerCachedData(peerIds: [owner]) { _, _ in FixtureCachedPeerData(peerIds: [member]) }
        }
    })
    barrier()
    return events.swap([])
}

private func auditTableOps(_ rows: [[Any]]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        let impl = tx.postboxImpl!
        var output: [Any] = []
        for row in rows {
            switch row[0] as! String {
            case "chatState":
                let id = PeerId(row[1] as! Int64)
                let state = (row[2] as? String).map { CodableEntry(legacyValue: FixturePeer(id: id, title: $0)) }
                impl.peerChatStateTable.set(id, state: state)
            case "readChatState":
                let entry = impl.peerChatStateTable.get(PeerId(row[1] as! Int64))
                output.append(auditOptional(entry?.getLegacy(FixturePeer.self)?.title))
            case "incompatibleContact":
                let table = impl.deviceContactImportInfoTable
                let encoder = PostboxEncoder()
                encoder.encodeInt32(8, forKey: "fixture")
                table.valueBox.set(table.table, key: key(row[1] as! String), value: ReadBuffer(data: encoder.makeData()))
            case "contact":
                let value = FixturePeer(id: PeerId(1), title: row[2] as! String)
                tx.setDeviceContactImportInfo(key(row[1] as! String), value: value)
            case "contacts":
                var entries: [[String]] = []
                tx.enumerateDeviceContactImportInfoItems { itemKey, item in
                    entries.append([hex(itemKey.getData(0, length: itemKey.length)), (item as! FixturePeer).title])
                    return true
                }
                output.append(entries)
            default:
                fatalError("unknown peer audit table operation")
            }
        }
        return output
    })
}

func peerauditProbe(_ op: [Any]) -> [Any] {
    _ = registerPeerAudit
    switch op[1] as! String {
    case "refresh": return auditRefresh()
    case "cacheReplay": return auditCachedReplay()
    case "absentPeer": return auditSettingsBeforePeer()
    case "messageReplay": return auditMessageReferenceReplay()
    case "table": return auditTableOps(op.dropFirst(2).map { $0 as! [Any] })
    case "rendered":
        let owner = FixturePeer(id: PeerId(1), title: "Owner")
        let neighbor = FixturePeer(id: PeerId(2), title: "Other")
        let media = AuditMedia()
        let base = RenderedPeer(peer: owner)
        let linked = RenderedPeer(peerId: owner.id, peers: SimpleDictionary([owner.id: owner, neighbor.id: neighbor]), associatedMedia: [:])
        let withMedia = RenderedPeer(peerId: owner.id, peers: SimpleDictionary([owner.id: owner]), associatedMedia: [media.id!: media])
        return [base == linked, linked == base, base == withMedia, withMedia == base, base == RenderedPeer(peer: owner)]
    default:
        fatalError("unknown peer audit operation")
    }
}

private final class AuditSettings: PeerNotificationSettings {
    let value: Int32
    var behavior: PeerNotificationSettingsBehavior { return .none }

    init(_ value: Int32) { self.value = value }
    init(decoder: PostboxDecoder) { self.value = decoder.decodeInt32ForKey("v", orElse: 0) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(self.value, forKey: "v") }
    func isRemovedFromTotalUnreadCount(default defaultValue: Bool) -> Bool { return defaultValue }
    func isEqual(to other: PeerNotificationSettings) -> Bool { return (other as? AuditSettings)?.value == self.value }
}

private final class AuditMessageCache: CachedPeerData {
    let reference: MessageId
    var peerIds: Set<PeerId> { return [] }
    var messageIds: Set<MessageId> { return [self.reference] }
    var associatedHistoryMessageId: MessageId? { return nil }

    init(_ reference: MessageId) { self.reference = reference }

    init(decoder: PostboxDecoder) {
        self.reference = MessageId(peerId: PeerId(decoder.decodeInt64ForKey("p", orElse: 0)),
                                   namespace: decoder.decodeInt32ForKey("n", orElse: 0),
                                   id: decoder.decodeInt32ForKey("i", orElse: 0))
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.reference.peerId.toInt64(), forKey: "p")
        encoder.encodeInt32(self.reference.namespace, forKey: "n")
        encoder.encodeInt32(self.reference.id, forKey: "i")
    }

    func isEqual(to other: CachedPeerData) -> Bool { return (other as? AuditMessageCache)?.reference == self.reference }
}

private func auditSettingsBeforePeer() -> [Any] {
    let peer = PeerId(91)
    let preferenceKey = ValueBoxKey("audit-preference")
    first(box.transaction { tx in
        tx.updateCurrentPeerNotificationSettings([peer: AuditSettings(7)])
    })
    let viewKey = PostboxViewKey.peer(peerId: peer, components: .all)
    let events = Atomic<[[Any]]>(value: [])
    let subscription = box.combinedView(keys: [viewKey]).start(next: { value in
        let view = value.views[viewKey] as! PeerView
        let ids = view.peers.keys.map { $0.toInt64() }.sorted()
        let settings = (view.notificationSettings as? AuditSettings)?.value
        _ = events.modify { $0 + [[ids, auditOptional(settings)]] }
    })
    defer { subscription.dispose() }
    barrier()
    var output: [Any] = [events.swap([])]
    for value in [UInt8(1), UInt8(2)] {
        let stored = first(box.transaction { tx -> Int32 in
            tx.setPreferencesEntry(key: preferenceKey, value: PreferencesEntry(data: Data([value])))
            return (tx.getPeerNotificationSettings(id: peer) as! AuditSettings).value
        })
        barrier()
        output.append([stored, events.swap([])] as [Any])
    }
    first(box.transaction { tx in
        tx.updatePeersInternal([FixturePeer(id: peer, title: "Arrived")]) { _, updated in updated }
        tx.updateCurrentPeerNotificationSettings([peer: AuditSettings(8)])
    })
    barrier()
    output.append(events.swap([]))
    return output
}

private func auditMessageReferenceReplay() -> [Any] {
    let owner = PeerId(21)
    let reference = MessageId(peerId: owner, namespace: 0, id: 1)
    let unrelated = MessageId(peerId: owner, namespace: 0, id: 2)
    first(box.transaction { tx in
        tx.updatePeersInternal([FixturePeer(id: owner, title: "Owner")]) { _, peer in peer }
        let messages = [reference, unrelated].map {
            StoreMessage(id: $0, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                         threadId: nil, timestamp: $0.id + 40, flags: [.Incoming], tags: [],
                         globalTags: [], localTags: [], forwardInfo: nil, authorId: owner,
                         text: "fixture message", attributes: [], media: [])
        }
        _ = tx.addMessages(messages, location: .Random)
        tx.updatePeerCachedData(peerIds: [owner]) { _, _ in AuditMessageCache(reference) }
    })
    let peerKey = PostboxViewKey.peer(peerId: owner, components: .all)
    let cacheKey = PostboxViewKey.cachedPeerDataWithMessages(peerId: owner)
    let events = Atomic<[[[Int32]]]>(value: [])
    let subscription = box.combinedView(keys: [peerKey, cacheKey]).start(next: { view in
        let peer = view.views[peerKey] as! PeerView
        let cached = view.views[cacheKey] as! CachedPeerDataView
        let ids = [peer.messages.keys.map(\.id).sorted(), cached.associatedMessages.keys.map(\.id).sorted()]
        _ = events.modify { $0 + [ids] }
    })
    defer { subscription.dispose() }
    barrier()
    var output: [Any] = [events.swap([])]
    let readCount = first(box.transaction { tx in
        tx.resetIncomingReadStates([owner: [0: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 2, count: 2, markedUnread: false)]])
        return tx.getCombinedPeerReadState(owner)!.count
    })
    barrier()
    output.append([readCount, events.swap([])] as [Any])
    for id in [unrelated, reference] {
        let exists = first(box.transaction { tx -> [Bool] in
            tx.deleteMessages([id], forEachMedia: nil)
            return [tx.getMessage(reference) != nil, tx.getMessage(unrelated) != nil]
        })
        barrier()
        output.append([exists, events.swap([])] as [Any])
    }
    return output
}

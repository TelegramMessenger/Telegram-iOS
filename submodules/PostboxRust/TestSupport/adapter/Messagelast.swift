import Foundation
import SwiftSignalKit
@testable import Postbox

private final class LastAttachment: Media, MessageAttribute {
    static let register: Void = declareEncodable(LastAttachment.self, f: LastAttachment.init(decoder:))
    let number: Int64?
    let revision: Int32
    var id: MediaId? { number.map { MediaId(namespace: 41, id: $0) } }
    var peerIds: [PeerId] { [] }
    var automaticTimestampBasedAttribute: (UInt16, Int32)? { (81, revision) }
    init(_ pair: [Int64]) {
        number = pair[0] == 0 ? nil : pair[0]
        revision = Int32(pair[1])
    }
    init(decoder: PostboxDecoder) {
        number = decoder.decodeOptionalInt64ForKey("n")
        revision = decoder.decodeInt32ForKey("r", orElse: 0)
    }
    func encode(_ encoder: PostboxEncoder) {
        if let number { encoder.encodeInt64(number, forKey: "n") }
        encoder.encodeInt32(revision, forKey: "r")
    }
    func isLikelyToBeUpdated() -> Bool { true }
    func isEqual(to other: Media) -> Bool { id == other.id && revision == (other as? LastAttachment)?.revision }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
}

private let lastPeer = PeerId(920)
private let lastStore: PostboxImpl = {
    let q = Queue(name: "messagelast.fixture")
    let path = directory + "/messagelast"
    let config = SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil), messageHoles: [:],
        upgradedMessageHoles: [:], messageThreadHoles: { _, _ in nil }, existingMessageTags: [], messageTagsWithSummary: [],
        existingGlobalMessageTags: [], peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: seed.peerSummaryCounterTags, peerSummaryIsThreadBased: seed.peerSummaryIsThreadBased,
        additionalChatListIndexNamespace: nil, messageNamespacesRequiringGroupStatsValidation: [],
        defaultMessageNamespaceReadStates: [:], chatMessagesNamespaces: [0,1], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: seed.defaultGlobalNotificationSettings, mergeMessageAttributes: seed.mergeMessageAttributes,
        decodeMessageThreadInfo: seed.decodeMessageThreadInfo, decodeAutoremoveTimeout: seed.decodeAutoremoveTimeout,
        decodeDisplayPeerAsRegularChat: seed.decodeDisplayPeerAsRegularChat, isPeerUpgradeMessage: seed.isPeerUpgradeMessage,
        automaticThreadIndexInfo: { _, tid in
            StoredMessageHistoryThreadInfo(data: CodableEntry(data: Data([UInt8(tid)])),
                summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0))
        }, customTagsFromAttributes: seed.customTagsFromAttributes, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"))
    var result: PostboxImpl!
    q.sync {
        let db = SqliteValueBox(basePath: path, queue: q, isTemporary: true, isReadOnly: false, useCaches: true,
            removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        result = PostboxImpl(queue: q, basePath: path, seedConfiguration: config, valueBox: db,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: true, isInTransaction: Atomic(value: false))
    }
    return result
}()

private typealias LastIndex = StoredPeerThreadCombinedState.Index

private func lastIndex(_ fields: [Int64]) -> LastIndex {
    LastIndex(timestamp: Int32(fields[0]), threadId: fields[1], messageId: Int32(fields[2]))
}

private func lastBoundary(_ arg: Any) -> MessageHistoryThreadIndexTable.IndexBoundary {
    if let fields = arg as? [Int64] { return .index(lastIndex(fields)) }
    return arg as! String == "lower" ? .lowerBound : .upperBound
}

private func lastAction(_ tx: Transaction, _ a: [Any]) -> Any? {
    let store = lastStore
    let threads = store.messageHistoryThreadIndexTable
    let peer = lastPeer
    let name = a[0] as! String
    func n(_ i: Int) -> Int32 { a[i] as! Int32 }
    func mid(_ i: Int) -> MessageId { MessageId(peerId: peer, namespace: n(1), id: n(i)) }
    let counter = MessageCounterKey(peerId: peer, threadId: nil, kind: .pollVote)
    switch name {
    case "put", "edit":
        let row = a[4] as! [String:Any]
        let media = (row["media"] as? [[Int64]] ?? []).map(LastAttachment.init)
        var attributes: [MessageAttribute] = []
        if let time = row["time"] as? Int64 { attributes.append(LastAttachment([0,time])) }
        let message = StoreMessage(id: mid(2), customStableId: nil, globallyUniqueId: nil,
            groupingKey: row["group"] as? Int64, threadId: row["thread"] as? Int64, timestamp: n(3),
            flags: row["incoming"] as? Bool == true ? [.Incoming] : [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: nil, text: "value", attributes: attributes, media: media)
        if name == "put" { _ = tx.addMessages([message], location: .Random) }
        else { tx.updateMessage(mid(5)) { _ in .update(message) } }
    case "delete": tx.deleteMessages([mid(2)], forEachMedia: nil)
    case "top":
        guard let i = store.messageHistoryTable.topIndex(peerId: peer) else { return NSNull() }
        return [i.id.namespace,i.id.id,i.timestamp]
    case "nearest":
        guard let i = tx.findClosestMessageIdByTimestamp(peerId: peer, timestamp: n(1)) else { return NSNull() }
        return [i.namespace,i.id]
    case "page":
        let rows = threads.fetch(peerId: peer, namespace: 0, start: lastBoundary(a[1]), end: lastBoundary(a[2]), limit: a[3] as! Int)
        return rows.map { item -> [Any] in [item.index.timestamp,item.threadId,item.index.id.id,hex(item.info.data.data)] }
    case "legacy":
        let tid = a[1] as! Int64
        let k = ValueBoxKey(length: 28)
        k.setInt64(0, value: peer.toInt64())
        k.setInt32(8, value: 12)
        k.setInt64(12, value: tid)
        k.setInt32(20, value: 0)
        k.setInt32(24, value: 19)
        let reverse = store.messageHistoryThreadReverseIndexTable
        reverse.set(peerId: peer, threadId: tid, timestamp: 12, namespace: 0, id: 19, hasValue: true)
        let missing = threads.get(peerId: peer, threadId: tid)
        store.valueBox.set(threads.table, key: k, value: MemoryBuffer())
        let empty = threads.get(peerId: peer, threadId: tid)
        let all = threads.getAll(peerId: peer).map { $0.threadId }
        let page = threads.fetch(peerId: peer, namespace: 0, start: .lowerBound, end: .upperBound, limit: 0).map { $0.threadId }
        store.valueBox.remove(threads.table, key: k, secure: false)
        reverse.set(peerId: peer, threadId: tid, timestamp: 12, namespace: 0, id: 19, hasValue: false)
        return [missing == nil, empty == nil, all, page] as [Any]
    case "evict": store.peerChatThreadInterfaceStateTable.clearMemoryCache()
    case "draft":
        let table = store.peerChatThreadInterfaceStateTable
        let key = PeerChatThreadId(peerId: peer, threadId: a[1] as! Int64)
        let state = (a[2] as? String).map { StoredPeerChatInterfaceState(overrideChatTimestamp: nil,
            historyScrollMessageIndex: nil, associatedMessageIds: [], data: bytes($0)) }
        let changed = table.set(key, state: state)
        return [changed,table.get(key)?.data.map(hex) as Any] as [Any]
    case "timer":
        guard let head = store.timestampBasedMessageAttributesTable.head(tag: 81) else { return NSNull() }
        return [head.messageId.namespace,head.messageId.id,head.timestamp]
    case "media":
        guard let message = tx.getMessage(mid(2)) else { return NSNull() }
        return message.media.map { m -> [Any] in [m.id?.id as Any,(m as! LastAttachment).revision] }
    case "update":
        let m = LastAttachment(a[1] as! [Int64])
        return tx.updateMedia(m.id!, update: m).map { $0.id.id }.sorted()
    case "reset":
        tx.resetMessageCounter(counter, holeUpperBound: 1, count: 0, confirmed: true, answerMessageIds: [])
    case "members": return tx.getMessageCounterMembers(counter, from: -1, limit: 0)
    case "group":
        tx.updateMessageGroupingKeysAtomically((a[2] as! [Int32]).map { MessageId(peerId: peer, namespace: n(1), id: $0) }, groupingKey: 913)
        return tx.getMessage(mid(3))?.groupingKey.map { $0 as Any } ?? NSNull()
    default: fatalError("unknown message operation")
    }
    return nil
}

func messagelastProbe(_ op: [Any]) -> [Any] {
    _ = LastAttachment.register
    switch op[1] as! String {
    case "sort":
        return (op[2] as! [[Int64]]).map(lastIndex).sorted().map { [Int64($0.timestamp),$0.threadId,Int64($0.messageId)] }
    case "summary":
        let tags = (op[2] as! [[Int64]]).map { StoredPeerThreadsSummary.ThreadsTagSummary(
            tag: MessageTags(rawValue: UInt32($0[0])), count: Int32($0[1])) }
        let value = StoredPeerThreadsSummary(totalUnreadCount: op[3] as! Int32, hasUnmutedUnread: op[4] as! Bool, tagSummaries: tags)
        let data = try! AdaptedPostboxEncoder().encode(value)
        let result = try! AdaptedPostboxDecoder().decode(StoredPeerThreadsSummary.self, from: data)
        let fields = result.tagSummaries.map { [Int64($0.tag.rawValue),Int64($0.count)] }
        return [try! JSONSerialization.jsonObject(with: JSONEncoder().encode(value)), fields, result.effectiveUnreadCount]
    case "tx": return first(lastStore.transaction { tx in op.dropFirst(2).compactMap { lastAction(tx, $0 as! [Any]) } })
    default: fatalError("unknown message case")
    }
}

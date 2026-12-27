import Foundation
@testable import Postbox
import SwiftSignalKit

private final class CounterAttribute: MessageAttribute {
    static let register: Void = declareEncodable(CounterAttribute.self, f: { CounterAttribute(decoder: $0) })
    let kinds: MessageCounterKind
    init(_ kinds: MessageCounterKind) { self.kinds = kinds }
    init(decoder: PostboxDecoder) { kinds = .init(rawValue: decoder.decodeInt32ForKey("k", orElse: 0)) }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeInt32(kinds.rawValue, forKey: "k") }
}

private func conversionSeed(mentionsOnly: Bool) -> SeedConfiguration {
    SeedConfiguration(
    globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
    messageHoles: [._internalFromInt32Value(0): [0: []]],
    upgradedMessageHoles: [:], messageThreadHoles: { _, _ in [0] },
    existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
    peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
    peerSummaryIsThreadBased: { _, _ in (false, false) }, additionalChatListIndexNamespace: nil,
    messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
    chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
    defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
    mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil },
    decodeAutoremoveTimeout: { _ in nil }, decodeDisplayPeerAsRegularChat: { _ in false },
    isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil },
    customTagsFromAttributes: { _ in [] }, displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"),
    messageCounterKinds: { _, attributes, media in
        var kinds = (attributes.first as? CounterAttribute)?.kinds ?? []
        if media.contains(where: { ($0 as? ProbeReferenceMedia)?.label == "counter:pollVote" }) { kinds.insert(.pollVote) }
        return kinds
    },
    legacyMessageCounterTags: mentionsOnly ? [.mention: .init(rawValue: 32)] : [.mention: .init(rawValue: 32), .reaction: .init(rawValue: 2048), .pollVote: .init(rawValue: 32768)],
    messageCounterKeptKinds: { _, peer, thread in
        thread == nil || (peer as? FixturePeer)?.isForum == true ? [.mention, .reaction, .pollVote] : []
    },
    messageCounterPendingReads: [FixturePendingRead.consumeMention: .mention, FixturePendingRead.readReactionOrPollVote: [.reaction, .pollVote]],
    messageCounterKeptOutVersion: { kinds, attributes, media in
        let stored = (attributes.first as? CounterAttribute)?.kinds ?? []
        return ([CounterAttribute(stored.subtracting(kinds))], media)
    }
)
}

private func conversionKeys(_ keys: [MessageCounterKey]) -> [[Int64]] {
    keys.map { [$0.peerId.toInt64(), $0.threadId ?? 0, Int64($0.kind.rawValue)] }.sorted { $0.lexicographicallyPrecedes($1) }
}

private func conversionStep(_ tx: Transaction, _ a: [Any], mark: inout Int64) -> Any? {
    let action = a[0] as! String
    func n(_ i: Int) -> Int32 { (a[i] as! NSNumber).int32Value }
    func thread(_ i: Int) -> Int64? { (a[i] as? NSNumber)?.int64Value }
    func tag(_ i: Int) -> MessageTags { .init(rawValue: UInt32(n(i))) }
    func key() -> MessageCounterKey {
        MessageCounterKey(peerId: PeerId(Int64(n(1))), threadId: thread(2), kind: MessageCounterKind(rawValue: n(3)))
    }
    switch action {
    case "convert": return tx.runLegacyMessageCounterConversion(asIfUnconverted: a[1] as! Bool)
    case "keys": return conversionKeys(tx.getMessageCounterKeys(where: { _ in true }))
    case "takeClear": return conversionKeys(tx.takeMessageCounterKeysMovedAfterClear(since: Double(n(1))))
    case "takeAhead": return conversionKeys(tx.takeMessageCounterKeysMovedBeforeCatchingUp(caughtUp: { _, pts in pts <= n(1) }))
    default: break
    }
    let peer = PeerId(Int64(n(1)))
    func id(_ value: Int32, _ ns: Int32 = 0) -> MessageId { MessageId(peerId: peer, namespace: ns, id: value) }
    switch action {
    case "peer":
        tx.updatePeersInternal([FixturePeer(id: peer, title: "Legacy", isForum: a[2] as! Bool)], update: { _, value in value })
    case "add", "edit":
        let message = StoreMessage(id: id(n(2),n(3)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: thread(4), timestamp: n(5), flags: [], tags: tag(6), globalTags: [], localTags: [],
            forwardInfo: a.count > 8 && action == "add" ? StoreMessageForwardInfo(authorId: peer, sourceId: peer, sourceMessageId: id(1), date: 10, authorSignature: "author", psaType: nil, flags: [.isImported]) : nil,
            authorId: peer, text: a.count > 8 ? a[8] as! String : "item", attributes: [CounterAttribute(.init(rawValue: n(7)))], media: [])
        if action == "add" { _ = tx.addMessages([message], location: .Random) }
        else { tx.updateMessage(id(a.count > 9 ? n(9) : n(2), n(3))) { _ in .update(message) } }
    case "get":
        guard let message = tx.getMessage(id(n(2),n(3))) else { return NSNull() }
        let kinds = (message.attributes.first as? CounterAttribute)?.kinds.rawValue
        return [message.tags.rawValue, kinds as Any, message.threadId as Any, message.text, message.forwardInfo?.authorSignature as Any] as [Any]
    case "markChanges":
        mark = tx.messageCounterChangeMark()
    case "changed":
        return tx.messageCounterChanged(key(), since: mark)
    case "hasPending":
        return tx.getPendingMessageAction(type: FixturePendingRead.consumeMention, id: id(n(2), n(3))) != nil
    case "poll":
        _ = ProbeReferenceMedia.register
        let media = ProbeReferenceMedia(Int64(n(3)), a[4] as! String)
        let message = StoreMessage(id: id(n(2)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: n(2), flags: [], tags: [], globalTags: [], localTags: [],
            forwardInfo: nil, authorId: peer, text: "poll", attributes: [], media: [media])
        _ = tx.addMessages([message], location: .Random)
    case "updatePoll":
        let media = ProbeReferenceMedia(Int64(n(2)), a[3] as! String)
        _ = tx.updateMedia(media.id!, update: media)
    case "pending":
        let type = n(4) == 0 ? FixturePendingRead.consumeMention : FixturePendingRead.readReactionOrPollVote
        tx.setPendingMessageAction(type: type, id: id(n(2),n(3)), action: (a[5] as! Bool) ? FixturePendingRead() : nil)
    case "summary":
        tx.replaceMessageTagSummary(peerId: peer, threadId: thread(2), tagMask: tag(3), namespace: n(4), customTag: nil, count: n(5), maxId: n(6))
    case "legacy":
        return tx.getMessageTagSummary(peerId: peer, threadId: thread(2), tagMask: tag(3), namespace: n(4), customTag: nil)?.count as Any
    case "invalidate":
        tx.invalidateMessageHistoryTagsSummary(peerId: peer, threadId: thread(2), namespace: 0, tagMask: tag(3), customTag: nil)
    case "hole":
        tx.addHole(peerId: peer, threadId: thread(2), namespace: 0, space: .tag(tag(3)), range: n(4)...n(5))
    case "holes":
        return tx.getHoles(peerId: peer, threadId: thread(2), namespace: 0, space: .tag(tag(3)), in: 1...12).rangeView.map { [$0.lowerBound,$0.upperBound - 1] }
    case "version": return tx.getMessageCounterVersion(key()) as Any
    case "stats":
        let k = key()
        guard let stats = tx.getMessageCounterStats(k) else { return NSNull() }
        let holes = tx.getMessageCounterHoles(k).map { [$0.lowerBound,$0.upperBound] }
        let members = tx.getMessageCounterMembers(k, from: -1, limit: 0)
        return [stats.count, stats.knownMembers, stats.lowest as Any, stats.confirmed, holes, members] as [Any]
    case "reset": tx.resetMessageCounter(key(), holeUpperBound: n(4), count: n(5), confirmed: a[6] as! Bool, answerMessageIds: (a[7] as! [NSNumber]).map { $0.int32Value })
    case "member": tx.setUnstoredMessageCounterMembership(key(), id: n(4), isMember: a[5] as! Bool)
    case "confirm": tx.setMessageCounterConfirmed(key(), confirmed: a[4] as! Bool)
    case "forget": tx.unconfirmMessageCounters(except: [key()])
    case "list": return conversionKeys(tx.getMessageCounterKeys(peerId: peer))
    case "delete": tx.deleteMessages((a[2] as! [NSNumber]).map { id($0.int32Value) }, forEachMedia: nil)
    case "range": tx.deleteMessagesInRange(peerId: peer, namespace: 0, minId: n(2), maxId: n(3), forEachMedia: nil)
    case "clear": tx.clearHistory(peer, threadId: thread(2), minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
    case "dates": tx.clearHistory(peer, threadId: thread(2), minTimestamp: n(3), maxTimestamp: n(4), namespaces: .all, forEachMedia: nil)
    case "ahead": tx.noteMessageCounterWriteAhead(key(), answerPts: n(4))
    case "drop": tx.dropMessageCounterWriteAhead(key())
    case "note": tx.noteMessageCounterClear(key(), at: Double(n(4)))
    case "touch": tx.touchMessageCounter(key())
    default: fatalError("unknown conversion operation")
    }
    return nil
}

func convertProbe(_ op: [Any]) -> [Any] {
    _ = CounterAttribute.register
    let queue = Queue(name: "convert-probe")
    let path = directory + "/convert-" + UUID().uuidString
    var storage: SqliteValueBox?
    queue.sync {
        storage = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
    }
    var db: Postbox? = Postbox(queue: queue, basePath: path, seedConfiguration: conversionSeed(mentionsOnly: op[2] as? String == "mentions"), valueBox: storage!,
        timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: op[1] as! Bool, isTemporary: true,
        tempDir: nil, useCaches: true)
    defer {
        db = nil
        queue.sync { storage = nil }
        try? FileManager.default.removeItem(atPath: path)
    }
    _ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
    var reads: [Any] = []
    var mark: Int64 = 0
    for batch in op.dropFirst(op[2] is String ? 3 : 2) {
        let actions = batch as! [[Any]]
        if actions.first?[0] as? String == "flush" { db!.clearCaches(); continue }
        if actions.first?[0] as? String == "invalid" {
            let tag = MessageTags(rawValue: (actions[0][1] as! NSNumber).uint32Value)
            let key = PostboxViewKey.invalidatedMessageHistoryTagSummaries(peerId: nil, threadId: nil, tagMask: tag, namespace: 0)
            let view = first(db!.combinedView(keys: [key])).views[key] as! InvalidatedMessageHistoryTagSummariesView
            reads.append(view.entries.count)
            continue
        }
        reads.append(contentsOf: first(db!.transaction { tx in actions.compactMap { conversionStep(tx, $0, mark: &mark) } }))
    }
    return reads
}

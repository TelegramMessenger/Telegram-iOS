import Foundation
import SwiftSignalKit
@testable import Postbox

private let rulegapsNamespace = PeerId.Namespace._internalFromInt32Value(0)
private let rulegapsPeer = PeerId(namespace: rulegapsNamespace, id: ._internalFromInt64Value(17))

private func rulegapsSeed(custom: Bool, normalizeAnchor: Bool) -> SeedConfiguration {
    SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
        messageHoles: [rulegapsNamespace: [0: [MessageTags(rawValue: 2), MessageTags(rawValue: 4)]]],
        upgradedMessageHoles: [:], messageThreadHoles: { _, thread in
            if thread == 99 || (thread == nil && !custom) { return nil }
            return [0]
        },
        existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
        peerSummaryIsThreadBased: { _, _ in (false, false) }, additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
        mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil }, decodeAutoremoveTimeout: { _ in nil },
        decodeDisplayPeerAsRegularChat: { _ in false }, isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil },
        customTagsFromAttributes: { $0.compactMap { ($0 as? FixtureTag)?.tag } },
        displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"),
        messageHistoryAnchoredNamespaces: [rulegapsNamespace: [0]],
        storedMessageHistoryAnchor: { _, _, _, anchor in
            if normalizeAnchor, case .id(10) = anchor { return .id(12) }
            return anchor
        }
    )
}

private func rulegapsId(_ id: Int32) -> MessageId {
    MessageId(peerId: rulegapsPeer, namespace: 0, id: id)
}

private func rulegapsMessage(_ row: [Any]) -> StoreMessage {
    let id = row[0] as! Int32
    let attributes = (row[3] as! [String]).map(FixtureTag.init)
    return StoreMessage(id: rulegapsId(id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
        threadId: row[1] as? Int64, timestamp: id, flags: [], tags: MessageTags(rawValue: row[2] as! UInt32),
        globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "history", attributes: attributes, media: [])
}

private func rulegapsMove(_ tx: Transaction, _ action: [Any]) -> [Any]? {
    let peer = rulegapsPeer
    func n(_ i: Int) -> Int32 { (action[i] as! NSNumber).int32Value }
    func thread() -> Int64? { (action[1] as? NSNumber)?.int64Value }
    func space() -> MessageHistoryHoleOperationSpace {
        let mask = MessageTags(rawValue: (action[2] as! NSNumber).uint32Value)
        if let tag = action[3] as? String {
            return .customTag(MemoryBuffer(data: bytes(tag)), mask.isEmpty ? nil : mask)
        }
        return mask.isEmpty ? .everywhere : .tag(mask)
    }
    func rows(_ i: Int) -> [StoreMessage] { (action[i] as! [[Any]]).map(rulegapsMessage) }
    func range() -> ClosedRange<Int32> { n(4)...n(5) }
    switch action[0] as! String {
    case "open":
        tx.addHole(peerId: peer, threadId: thread(), namespace: 0, space: space(), range: range())
    case "close":
        tx.closeHistoryRange(peerId: peer, threadId: thread(), namespace: 0, space: space(), range: range())
    case "all":
        tx.addHoleInEverySpace(peerId: peer, namespace: 0, range: n(1)...n(2))
    case "holes":
        let holes: IndexSet
        switch space() {
        case .everywhere:
            holes = tx.getHoles(peerId: peer, threadId: thread(), namespace: 0, space: .everywhere, in: range())
        case let .tag(tag):
            holes = tx.getHoles(peerId: peer, threadId: thread(), namespace: 0, space: .tag(tag), in: range())
        case let .customTag(custom, tag):
            holes = tx.getCustomTagHoles(peerId: peer, threadId: thread(), namespace: 0, tag: custom, regularTag: tag, in: range())
        }
        return holes.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
    case "initialized":
        switch space() {
        case .everywhere:
            return [tx.isThreadHoleIndexInitialized(peerId: peer, threadId: thread()!)]
        case let .tag(tag):
            return [tx.isThreadTagHoleSpaceSeeded(peerId: peer, threadId: thread()!, tag: tag)]
        case let .customTag(custom, tag):
            return [tx.isCustomTagHoleSpaceInitialized(peerId: peer, threadId: thread(), tag: custom, regularTag: tag)]
        }
    case "anchor":
        let anchor = (action[1] as? NSNumber).map { MessageHistoryAnchor.id($0.int32Value) } ?? .none
        tx.setMessageHistoryAnchor(peerId: peer, namespace: 0, anchor: anchor)
    case "anchorRead":
        if case let .id(id)? = tx.getMessageHistoryAnchor(peerId: peer, namespace: 0) { return [id] }
        return [NSNull()]
    case "store":
        _ = tx.addMessages(rows(2), location: action[1] as! String == "order" ? .InOrder : .Random)
    case "fill":
        _ = tx.addMessages(rows(6), location: .Fill(space(), threadId: thread(), range: range()))
    case "mark":
        let closed = IndexSet(integersIn: Int(n(2))...Int(n(3)))
        let accepted = tx.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: thread()!, namespace: 0,
            closed: closed, to: n(4))
        return [accepted, tx.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread()!, namespace: 0) as Any]
    case "markRead":
        return [tx.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread()!, namespace: 0) as Any,
            tx.isThreadHoleIndexInitialized(peerId: peer, threadId: thread()!)]
    case "clear":
        tx.clearHistory(peer, threadId: thread(), minTimestamp: nil, maxTimestamp: nil, namespaces: .just([0]), forEachMedia: nil)
    case "clearTo":
        tx.clearHistoryToTop(peer, namespace: 0, top: n(1), forEachMedia: nil)
    case "rows":
        return (action[1] as! [Int32]).compactMap { value -> [Any]? in
            guard let message = tx.getMessage(rulegapsId(value)) else { return nil }
            return [value, message.threadId as Any, message.tags.rawValue, message.customTags.map { hex($0.makeData()) }.sorted()]
        }
    default:
        fatalError("unknown anchor rule action")
    }
    return nil
}

private func rulegapsView(_ decision: PostboxIndexDecision) -> [Any]? {
    func fields(_ items: [SyncIndexItem]) -> [[Any]] {
        items.map { [$0.id, Int64(bitPattern: $0.thread), $0.tags, $0.custom.count] }
    }
    switch decision.view {
    case let .store(view):
        return [String(describing: decision.rule), fields(view.items)]
    case let .fill(view):
        return ["fill", fields(view.items), view.spaceNewest as Any, view.mark]
    default:
        return nil
    }
}

func rulegapsProbe(_ op: [Any]) -> [Any] {
    let rules: PostboxIndexRules
    switch op[1] as! String {
    case "swift": rules = .swift
    case "lean": rules = .lean
    case "checked": rules = .checked
    default: fatalError("unknown anchor rule mode")
    }
    let views = Atomic<[[Any]]>(value: [])
    let failures = Atomic<[String]>(value: [])
    let fault = op[2] as! Bool
    let hooks = PostboxIndexCheckHooks(failure: { message in
        let diagnostic = message.components(separatedBy: "vs the index after Postbox's Swift rule: ").last!
        _ = failures.modify { $0 + [diagnostic.components(separatedBy: "; the decision's writes: ")[0]] }
    }, perturb: { rule, writes in
        if fault {
            if rule == .writeAnchor { return writes + [.setAnchor(a: 99)] }
            if rule == .raiseMark { return writes + [.setMark(thread: 7, mark: 77)] }
        }
        return writes
    })
    let queue = Queue(name: "postbox-rulegaps")
    let root = directory + "/rulegaps-" + UUID().uuidString
    var storage: SqliteValueBox?
    queue.sync {
        storage = SqliteValueBox(basePath: root + "/db", queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
    }
    var db: Postbox? = Postbox(queue: queue, basePath: root, seedConfiguration: rulegapsSeed(custom: op[3] as! Bool, normalizeAnchor: op.count > 5 && (op[5] as! Bool)),
        valueBox: storage!, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true,
        tempDir: nil, useCaches: true, indexRules: rules, indexDecisionObserver: { decision in
            if let view = rulegapsView(decision) { _ = views.modify { $0 + [view] } }
        }, indexCheckHooks: hooks)
    defer {
        db = nil
        queue.sync { storage = nil }
        try? FileManager.default.removeItem(atPath: root)
    }
    _ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
    let reads = (op[4] as! [[Any]]).compactMap { row in
        first(db!.transaction { rulegapsMove($0, row) })
    }
    return [reads, views.swap([]), failures.swap([])]
}

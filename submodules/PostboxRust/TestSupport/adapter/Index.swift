import Foundation
@testable import Postbox
import SwiftSignalKit

private let indexNamespace = PeerId.Namespace._internalFromInt32Value(0)
private func indexConfiguration(_ initial: @escaping (Transaction, PeerId, MessageId.Namespace) -> MessageHistoryAnchor) -> SeedConfiguration {
    SeedConfiguration(
    globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
    messageHoles: [indexNamespace: [0: [MessageTags(rawValue: 2), MessageTags(rawValue: 4)]], ._internalFromInt32Value(1): [0: []]],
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
    messageHistoryAnchoredNamespaces: [indexNamespace: [0]], initialMessageHistoryAnchor: initial
    )
}

private let indexSeed = indexConfiguration { _, _, _ in .none }

private func indexMove(_ tx: Transaction, _ move: [Any], peer: PeerId = PeerId(namespace: indexNamespace, id: ._internalFromInt64Value(17))) -> [Any] {
    let name = move[0] as! String
    func n(_ i: Int) -> Int32 { (move[i] as! NSNumber).int32Value }
    func thread(_ i: Int) -> Int64? { (move[i] as? NSNumber)?.int64Value }
    func id(_ value: Int32, _ ns: Int32 = 0) -> MessageId { MessageId(peerId: peer, namespace: ns, id: value) }
    func message(_ value: Int32, _ ns: Int32 = 0, _ tid: Int64? = nil, _ tags: UInt32 = 0) -> StoreMessage {
        StoreMessage(id: id(value, ns), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: tid, timestamp: value, flags: [], tags: MessageTags(rawValue: tags), globalTags: [],
            localTags: [], forwardInfo: nil, authorId: nil, text: "index", attributes: [], media: [])
    }
    switch name {
    case "add", "close":
        let space: MessageHistoryHoleOperationSpace = n(2) == 0 ? .everywhere : .tag(MessageTags(rawValue: UInt32(n(2))))
        if name == "add" {
            tx.addHole(peerId: peer, threadId: thread(1), namespace: 0, space: space, range: n(3)...n(4))
        } else {
            tx.closeHistoryRange(peerId: peer, threadId: thread(1), namespace: 0, space: space, range: n(3)...n(4))
        }
    case "all": tx.addHoleInEverySpace(peerId: peer, namespace: 0, range: n(1)...n(2))
    case "start": tx.markHistoryStart(peerId: peer, namespace: 0, threadId: thread(1), id: n(2))
    case "anchor": tx.setMessageHistoryAnchor(peerId: peer, namespace: 0, anchor: .id(n(1)))
    case "random", "upper", "order", "fill", "local":
        let location: AddMessagesLocation
        switch name {
        case "order": location = .InOrder
        case "upper": location = .UpperHistoryBlock
        case "fill": location = .Fill(.everywhere, threadId: thread(2), range: n(4)...n(5))
        default: location = .Random
        }
        let namespace: Int32 = name == "local" ? (move.count > 4 ? n(4) : 1) : 0
        let messages = (move[1] as! [NSNumber]).map { message($0.int32Value, namespace, thread(2), UInt32(n(3))) }
        _ = tx.addMessages(messages, location: location)
    case "tag":
        tx.updateMessage(id(n(1)), update: { _ in .update(message(n(1), 0, nil, UInt32(n(2)))) })
    case "rename":
        let local = StoreMessage(id: id(n(1), 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
            threadId: nil, timestamp: n(2), flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
            authorId: nil, text: "index", attributes: [], media: [])
        _ = tx.addMessages([local], location: .Random)
        tx.updateMessage(id(n(1), 1), update: { _ in .update(message(n(2))) })
    case "none":
        tx.setMessageHistoryAnchor(peerId: peer, namespace: 0, anchor: .none)
    case "sent":
        _ = tx.addMessages([message(n(1), 1)], location: .Random)
        tx.updateMessage(id(n(1), 1), update: { _ in .update(message(n(1))) })
        tx.storeSentMessageInPlace(id(n(1)), sequenced: move[2] as! Bool)
    case "mark":
        let closed = IndexSet(integersIn: Int(n(2))...Int(n(3)))
        let ok = tx.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: thread(1)!, namespace: 0, closed: closed, to: n(4))
        return [ok, tx.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread(1)!, namespace: 0) as Any]
    case "clear":
        let namespaces: MessageIdNamespaces = move.count == 2 ? .just([0]) : (move[2] as? NSNumber).map { .just([$0.int32Value]) } ?? .all
        tx.clearHistory(peer, threadId: thread(1), minTimestamp: nil, maxTimestamp: nil, namespaces: namespaces, forEachMedia: nil)
    case "clearTo": tx.clearHistoryToTop(peer, namespace: 0, top: n(1), forEachMedia: nil)
    case "holes":
        let space: MessageHistoryHoleSpace = n(2) == 0 ? .everywhere : .tag(MessageTags(rawValue: UInt32(n(2))))
        let holes = tx.getHoles(peerId: peer, threadId: thread(1), namespace: 0, space: space, in: n(3)...n(4))
        return [holes.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }]
    case "rows":
        let ns = n(1)
        let ids = (move[2] as! [NSNumber]).filter { tx.getMessage(id($0.int32Value, ns)) != nil }
        switch tx.getMessageHistoryAnchor(peerId: peer, namespace: ns) {
        case .none: return ["untracked", ids]
        case .some(.none): return [NSNull(), ids]
        case let .some(.id(a)): return [a, ids]
        }
    default: fatalError("unknown index move")
    }
    return []
}

func indexProbe(_ op: [Any]) -> [Any] {
    let mode: PostboxIndexRules
    switch op[1] as! String {
    case "swift": mode = .swift
    case "lean": mode = .lean
    case "checked": mode = .checked
    default: fatalError("unknown index mode")
    }
    let perturb = op[2] as! Bool
    let decisions = Atomic<[String]>(value: [])
    let checks = Atomic<[String]>(value: [])
    let failures = Atomic<[String]>(value: [])
    let hooks = PostboxIndexCheckHooks(failure: { message in
        _ = failures.modify { $0 + [message.components(separatedBy: "; the decision's writes: ")[0]] }
    }, checked: { rule in
        _ = checks.modify { $0 + [String(describing: rule)] }
    }, perturb: { rule, writes in
        guard perturb, rule == .random else { return writes }
        return writes + [.addIn(sp: SyncIndexSpace(thread: 0, tag: 0, custom: 0), lo: 30, hi: 30)]
    })
    let queue = Queue(name: "index-probe")
    let path = directory + "/index-" + UUID().uuidString
    var storage: SqliteValueBox?
    queue.sync {
        storage = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
    }
    var db: Postbox? = Postbox(queue: queue, basePath: path, seedConfiguration: indexSeed,
        valueBox: storage!, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true,
        tempDir: nil, useCaches: true, indexRules: mode, indexDecisionObserver: { decision in
            _ = decisions.modify { $0 + [String(describing: decision.rule)] }
        }, indexCheckHooks: hooks)
    defer {
        db = nil
        queue.sync { storage = nil }
        try? FileManager.default.removeItem(atPath: path)
    }
    _ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
    var reads: [Any] = []
    for move in op[3] as! [[Any]] {
        let values = first(db!.transaction { indexMove($0, move) })
        if !values.isEmpty { reads.append(values) }
    }
    return [reads, decisions.swap([]), checks.swap([]), failures.swap([])]
}

func anchorSeedProbe(_ op: [Any]) -> [Any] {
    let queue = Queue(name: "index-seed")
    let path = directory + "/anchor-seed"
    let callbacks = Atomic<[[Any]]>(value: [])
    let initial = (op[1] as? NSNumber)?.int32Value
    let config = indexConfiguration { tx, peer, namespace in
        let top = tx.getTopPeerMessageIndex(peerId: peer, namespace: namespace)?.id.id
        _ = callbacks.modify { $0 + [[peer.toInt64(), namespace, top as Any]] }
        return initial.map { .id($0) } ?? .none
    }
    var storage: SqliteValueBox?
    queue.sync {
        storage = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: false, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })
    }
    var db: Postbox? = Postbox(queue: queue, basePath: path, seedConfiguration: config, valueBox: storage!,
        timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil, useCaches: true)
    let signals = Atomic<[[Any]]>(value: [])
    let changed = DispatchSemaphore(value: 0)
    var watch: Disposable?
    defer {
        watch?.dispose()
        db = nil
        queue.sync { storage = nil }
    }
    _ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
    var reads: [Any] = []
    for action in op[2] as! [[Any]] {
        let peer = PeerId(namespace: ._internalFromInt32Value(action[0] as! Int32), id: ._internalFromInt64Value(action[1] as! Int64))
        let move = Array(action.dropFirst(2))
        if move[0] as! String == "watch" {
            watch = db!.aroundMessageHistoryViewForLocation(.peer(peerId: peer, threadId: nil), anchor: .upperBound,
                ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 20, fixedCombinedReadStates: nil,
                topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false,
                namespaces: .all, orderStatistics: []).start(next: { view, _, _ in
                    _ = signals.modify { $0 + [[view.entries.map { $0.message.id.id }, view.isLoading]] }
                    changed.signal()
                })
        } else if move[0] as! String == "wait" {
            precondition(changed.wait(timeout: .now() + 5) == .success)
        } else {
            let values = first(db!.transaction { indexMove($0, move, peer: peer) })
            if !values.isEmpty { reads.append(values) }
        }
    }
    queue.sync {}
    return [reads, callbacks.swap([]), signals.swap([])]
}

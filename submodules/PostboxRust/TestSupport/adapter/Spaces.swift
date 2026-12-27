import Foundation
@testable import Postbox
import SwiftSignalKit

private let spacesCloud = PeerId.Namespace._internalFromInt32Value(0)
private let spacesGroup = PeerId.Namespace._internalFromInt32Value(1)
private let spacesTags: Set<MessageTags> = [MessageTags(rawValue: 2), MessageTags(rawValue: 4)]
private let spacesSeed = SeedConfiguration(
    globalMessageIdsPeerIdNamespaces: [], initializeChatListWithHole: (nil, nil),
    messageHoles: [spacesCloud: [0: spacesTags, 1: []], spacesGroup: [0: spacesTags, 1: []]],
    upgradedMessageHoles: [:], messageThreadHoles: { namespace, thread in
        namespace == spacesCloud && thread != 99 ? [0] : nil
    }, existingMessageTags: [], messageTagsWithSummary: [], existingGlobalMessageTags: [],
    peerNamespacesRequiringMessageTextIndex: [], peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
    peerSummaryIsThreadBased: { _, _ in (false, false) }, additionalChatListIndexNamespace: nil,
    messageNamespacesRequiringGroupStatsValidation: [], defaultMessageNamespaceReadStates: [:],
    chatMessagesNamespaces: [0], getGlobalNotificationSettings: { _ in nil },
    defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
    mergeMessageAttributes: { _, _, _, _ in }, decodeMessageThreadInfo: { _ in nil },
    decodeAutoremoveTimeout: { _ in nil }, decodeDisplayPeerAsRegularChat: { _ in false },
    isPeerUpgradeMessage: { _ in false }, automaticThreadIndexInfo: { _, _ in nil },
    customTagsFromAttributes: { $0.compactMap { ($0 as? FixtureTag)?.tag } },
    displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey("topics"),
    messageHistoryAnchoredNamespaces: [spacesCloud: [0]]
)

private struct SpaceSelection {
    let thread: Int64?
    let regularTag: MessageTags?
    let customTag: MemoryBuffer?

    init(_ fields: [Any]) {
        self.thread = (fields[0] as? NSNumber)?.int64Value
        self.regularTag = (fields[1] as? NSNumber).map { MessageTags(rawValue: $0.uint32Value) }
        self.customTag = (fields[2] as? String).map { MemoryBuffer(data: bytes($0)) }
    }

    var history: MessageHistoryHoleSpace {
        self.regularTag.map { .tag($0) } ?? .everywhere
    }

    var operation: MessageHistoryHoleOperationSpace {
        if let customTag { return .customTag(customTag, self.regularTag) }
        return self.regularTag.map { .tag($0) } ?? .everywhere
    }
}

private func spacesMessage(peer: PeerId, _ row: [Any]) -> StoreMessage {
    let id = MessageId(peerId: peer, namespace: 0, id: (row[0] as! NSNumber).int32Value)
    let timestamp = (row[1] as! NSNumber).int32Value
    let thread = (row[2] as? NSNumber)?.int64Value
    let tags = MessageTags(rawValue: (row[3] as! NSNumber).uint32Value)
    let attributes = (row[4] as! [String]).map(FixtureTag.init)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: thread,
        timestamp: timestamp, flags: [], tags: tags, globalTags: [], localTags: [], forwardInfo: nil,
        authorId: nil, text: "history", attributes: attributes, media: [])
}

private func spacesMove(_ tx: Transaction, metadata: MessageHistoryMetadataTable, action: [Any]) -> Any? {
    let name = action[0] as! String
    if name == "reset-cloud-holes" {
        let namespaces = (action[1] as! [NSNumber]).map { PeerId.Namespace._internalFromInt32Value($0.int32Value) }
        tx.addHolesEverywhere(peerNamespaces: namespaces, holeNamespace: (action[2] as! NSNumber).int32Value)
        return nil
    }
    func n(_ index: Int) -> Int32 { (action[index] as! NSNumber).int32Value }
    let peer = PeerId((action[1] as! NSNumber).int64Value)
    switch name {
    case "orphan-thread-tag":
        tx.postboxImpl!.messageHistoryMetadataTable.setPeerCustomTagInitialized(peerId: peer, threadId: 12, tag: 1002, regularTag: 2)
    case "orphan-spaces":
        let db = tx.postboxImpl!
        let mapped = db.messageCustomTagIdTable.get(tag: MemoryBuffer(data: Data([0xaa])))
        let thread = Int64(n(2))
        db.messageHistoryMetadataTable.setPeerCustomTagInitialized(peerId: peer, threadId: thread, tag: mapped + 1000)
        db.messageHistoryMetadataTable.setPeerCustomTagInitialized(peerId: peer, threadId: thread, tag: mapped + 1001, regularTag: 2)
        return [db.messageCustomTagIdTable.tag(id: mapped + 1000) == nil, db.messageCustomTagIdTable.tag(id: mapped + 1001) == nil]
    case "all-ranges":
        return tx.getHoles(peerId: peer, namespace: 0).rangeView.map { [$0.lowerBound,$0.upperBound-1] }
    case "seeded":
        return tx.isThreadTagHoleSpaceSeeded(peerId: peer, threadId: Int64(n(2)), tag: MessageTags(rawValue: UInt32(n(3))))
    case "thread-indices":
        return tx.messageIndicesInThread(peerId: peer, threadId: Int64(n(2)), namespace: 0, tag: MessageTags(rawValue: UInt32(n(3))), range: n(4)...n(5), limit: Int(n(6)), fromUpperBound: action[7] as! Bool).map { $0.id.id }
    case "anchor":
        tx.setMessageHistoryAnchor(peerId: peer, namespace: 0, anchor: .id(n(2)))
    case "anchor-read":
        switch tx.getMessageHistoryAnchor(peerId: peer, namespace: 0) {
        case let .some(.id(id)): return id
        case nil, .some(.none): return NSNull()
        }
    case "store":
        let location: AddMessagesLocation
        switch action[2] as! String {
        case "random": location = .Random
        case "ordered": location = .InOrder
        case "fill":
            let space = SpaceSelection(action[4] as! [Any])
            location = .Fill(space.operation, threadId: space.thread, range: n(5)...n(6))
        default: fatalError("unknown history operation")
        }
        let messages = (action[3] as! [[Any]]).map { spacesMessage(peer: peer, $0) }
        _ = tx.addMessages(messages, location: location)
    case "retag":
        let replacement = spacesMessage(peer: peer, action[2] as! [Any])
        if case let .Id(id) = replacement.id {
            tx.updateMessage(id) { _ in .update(replacement) }
        }
    case "add", "close", "holes":
        let space = SpaceSelection(action[2] as! [Any])
        let range = n(3)...n(4)
        let namespace = action.count > 5 ? n(5) : 0
        if name == "add" {
            tx.addHole(peerId: peer, threadId: space.thread, namespace: namespace, space: space.operation, range: range)
        } else if name == "close" {
            tx.closeHistoryRange(peerId: peer, threadId: space.thread, namespace: namespace, space: space.operation, range: range)
        } else {
            let ids: IndexSet
            if let customTag = space.customTag {
                ids = tx.getCustomTagHoles(peerId: peer, threadId: space.thread, namespace: namespace,
                    tag: customTag, regularTag: space.regularTag, in: range)
            } else {
                ids = tx.getHoles(peerId: peer, threadId: space.thread, namespace: namespace, space: space.history, in: range)
            }
            return ids.rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
        }
    case "all":
        tx.addHoleInEverySpace(peerId: peer, namespace: 0, range: n(2)...n(3))
    case "newest":
        let space = SpaceSelection(action[2] as! [Any])
        return tx.getMessageHistorySpaceNewestId(peerId: peer, threadId: space.thread, namespace: 0,
            space: space.operation, floor: n(3)).map { $0 as Any } ?? NSNull()
    case "mark":
        return tx.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: Int64(n(2)), namespace: 0,
            closed: IndexSet(integersIn: Int(n(3))...Int(n(4))), to: n(5))
    case "chat":
        tx.updatePeersInternal([FixturePeer(id: peer, title: "history peer")]) { _, updated in updated }
        tx.updatePeerChatListInclusion(peer, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: 1))
    case "initialized": return metadata.isInitialized(peer)
    default: fatalError("unknown history-space action")
    }
    return nil
}

func spacesProbe(_ op: [Any]) -> [Any] {
    let rules: PostboxIndexRules
    switch op[1] as! String {
    case "swift": rules = .swift
    case "lean": rules = .lean
    default: fatalError("unknown history rules")
    }
    let queue = Queue(name: "history-spaces-probe")
    let path = directory + "/spaces-" + UUID().uuidString
    var valueBox: SqliteValueBox?
    var metadata: MessageHistoryMetadataTable?
    queue.sync {
        let storage = SqliteValueBox(basePath: path + "/db", queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        valueBox = storage
        metadata = MessageHistoryMetadataTable(valueBox: storage, table: MessageHistoryMetadataTable.tableSpec(10), useCaches: false)
    }
    var db: Postbox? = Postbox(queue: queue, basePath: path, seedConfiguration: spacesSeed,
        valueBox: valueBox!, timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true,
        tempDir: nil, useCaches: true, indexRules: rules)
    defer {
        db = nil
        queue.sync {
            metadata = nil
            valueBox = nil
        }
        try? FileManager.default.removeItem(atPath: path)
    }
    _ = first(combineLatest(db!.mediaBox.storageBox.totalSize(), db!.mediaBox.cacheStorageBox.totalSize()))
    var observations: [Any] = []
    for action in op[2] as! [[Any]] {
        if let result = first(db!.transaction { spacesMove($0, metadata: metadata!, action: action) }) {
            observations.append(result)
        }
    }
    return observations
}

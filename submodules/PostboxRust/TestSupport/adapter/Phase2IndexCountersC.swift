import Foundation
@testable import Postbox
import SwiftSignalKit

private final class P2CMedia: Media {
    static let register: Void = {
        declareEncodable(P2CMedia.self, f: { P2CMedia(decoder: $0) })
    }()

    let id: MediaId?
    let label: String

    init(id: MediaId, label: String = "") {
        self.id = id
        self.label = label
    }

    init(decoder: PostboxDecoder) {
        self.id = MediaId(namespace: decoder.decodeInt32ForKey("n", orElse: 0), id: decoder.decodeInt64ForKey("i", orElse: 0))
        self.label = decoder.decodeStringForKey("l", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt32(self.id!.namespace, forKey: "n")
        encoder.encodeInt64(self.id!.id, forKey: "i")
        encoder.encodeString(self.label, forKey: "l")
    }

    var peerIds: [PeerId] { return [] }
    var indexableText: String? { return nil }
    func isLikelyToBeUpdated() -> Bool { return false }
    func preventsAutomaticMessageSendingFailure() -> Bool { return false }
    func isEqual(to other: Media) -> Bool {
        guard let other = other as? P2CMedia else { return false }
        return other.id == self.id && other.label == self.label
    }
    func isSemanticallyEqual(to other: Media) -> Bool { return self.isEqual(to: other) }
}

private final class P2CCustomTagsAttribute: MessageAttribute {
    static let register: Void = {
        declareEncodable(P2CCustomTagsAttribute.self, f: { P2CCustomTagsAttribute(decoder: $0) })
    }()

    let names: [String]

    init(names: [String]) {
        self.names = names
    }

    init(decoder: PostboxDecoder) {
        self.names = decoder.decodeStringArrayForKey("t")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeStringArray(self.names, forKey: "t")
    }

    static func tag(_ name: String) -> MemoryBuffer {
        return MemoryBuffer(data: name.data(using: .utf8)!)
    }
}

private let p2cNamespace: MessageId.Namespace = 0
private let p2cLocalNamespace: MessageId.Namespace = 1
private let p2cTop: Int32 = Int32.max - 1

private func p2cPeerId(_ id: Int64, namespace: Int32 = 0) -> PeerId {
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
}

private func p2cStoreMessage(
    id: MessageId,
    timestamp: Int32,
    text: String = "",
    media: [Media] = [],
    flags: StoreMessageFlags = [],
    tags: MessageTags = [],
    globalTags: GlobalMessageTags = [],
    threadId: Int64? = nil,
    customTags: [String] = []
) -> StoreMessage {
    return StoreMessage(
        id: id,
        customStableId: nil,
        globallyUniqueId: nil,
        groupingKey: nil,
        threadId: threadId,
        timestamp: timestamp,
        flags: flags,
        tags: tags,
        globalTags: globalTags,
        localTags: [],
        forwardInfo: nil,
        authorId: nil,
        text: text,
        attributes: customTags.isEmpty ? [] : [P2CCustomTagsAttribute(names: customTags)],
        media: media
    )
}

private func p2cMakeSeed(
    anchoredNamespaces: [PeerId.Namespace: Set<MessageId.Namespace>] = [:],
    initialAnchor: @escaping (Transaction, PeerId, MessageId.Namespace) -> MessageHistoryAnchor = { _, _, _ in .none },
    storedAnchor: @escaping (Transaction, PeerId, MessageId.Namespace, MessageHistoryAnchor) -> MessageHistoryAnchor = { _, _, _, anchor in anchor },
    holeTags: Set<MessageTags> = [],
    threadHoles: Bool = false,
    noThreadHoles: Set<Int64> = [],
    holePeerNamespaces: [Int32] = [0]
) -> SeedConfiguration {
    let _ = P2CCustomTagsAttribute.register
    let _ = P2CMedia.register
    let _ = FixturePeer.register
    var messageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]] = [:]
    for peerNamespace in holePeerNamespaces {
        messageHoles[PeerId.Namespace._internalFromInt32Value(peerNamespace)] = [p2cNamespace: holeTags]
    }
    return SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [],
        initializeChatListWithHole: (topLevel: nil, groups: nil),
        messageHoles: messageHoles,
        upgradedMessageHoles: [:],
        messageThreadHoles: { _, threadId in
            threadHoles && !(threadId.flatMap { noThreadHoles.contains($0) } ?? false) ? [p2cNamespace] : nil
        },
        existingMessageTags: [],
        messageTagsWithSummary: [],
        existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
        peerSummaryIsThreadBased: { peer, _ in ((peer as? FixturePeer)?.isForum ?? false, false) },
        additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [],
        defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [p2cNamespace],
        getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
        mergeMessageAttributes: { _, _, _, _ in },
        decodeMessageThreadInfo: { _ in nil },
        decodeAutoremoveTimeout: { _ in nil },
        decodeDisplayPeerAsRegularChat: { _ in false },
        isPeerUpgradeMessage: { $0.text == "[upgrade]" },
        automaticThreadIndexInfo: { _, _ in nil },
        customTagsFromAttributes: { attributes in
            attributes.compactMap { $0 as? P2CCustomTagsAttribute }.flatMap { $0.names.map(P2CCustomTagsAttribute.tag) }
        },
        displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey(length: 0),
        messageCounterKinds: { _, _, media in
            var kinds: MessageCounterKind = []
            for item in media {
                switch (item as? P2CMedia)?.label {
                case "counter:mention": kinds.insert(.mention)
                case "counter:reaction": kinds.insert(.reaction)
                case "counter:pollVote": kinds.insert(.pollVote)
                default: break
                }
            }
            return kinds
        },
        legacyMessageCounterTags: [.mention: MessageTags(rawValue: 1 << 5), .reaction: MessageTags(rawValue: 1 << 11), .pollVote: MessageTags(rawValue: 1 << 15)],
        messageCounterKeptKinds: { _, peer, threadId in
            if threadId == nil || ((peer as? FixturePeer)?.isForum ?? false) {
                return [.mention, .reaction, .pollVote]
            }
            return []
        },
        messageCounterPendingReads: [FixturePendingRead.consumeMention: .mention, FixturePendingRead.readReactionOrPollVote: [.reaction, .pollVote]],
        messageCounterKeptOutVersion: { kinds, attributes, media in
            let seen: [Media] = media.map { item in
                guard let fixture = item as? P2CMedia else { return item }
                for (kind, name) in [(MessageCounterKind.mention, "mention"), (.reaction, "reaction"), (.pollVote, "pollVote")] where kinds.contains(kind) && fixture.label == "counter:" + name {
                    return P2CMedia(id: fixture.id!, label: "kept:" + name)
                }
                return fixture
            }
            return (attributes, seen)
        },
        messageHistoryAnchoredNamespaces: anchoredNamespaces,
        initialMessageHistoryAnchor: initialAnchor,
        storedMessageHistoryAnchor: storedAnchor
    )
}

private final class P2CPostboxFixture {
    let queue: Queue
    let basePath: String
    private(set) var postbox: Postbox!

    private final class Storage {
        let valueBox: SqliteValueBox
        init(valueBox: SqliteValueBox) { self.valueBox = valueBox }
    }
    private var storage: Storage?
    private var disposables: [Disposable] = []
    private var seedConfiguration: SeedConfiguration
    private let isMainProcess: Bool
    private let indexRules: PostboxIndexRules
    private let indexDecisionObserver: PostboxIndexDecisionObserver?
    private let indexCheckHooks: PostboxIndexCheckHooks

    init(
        name: String,
        isMainProcess: Bool = true,
        seedConfiguration: SeedConfiguration = p2cMakeSeed(),
        indexRules: PostboxIndexRules = .swift,
        indexDecisionObserver: PostboxIndexDecisionObserver? = nil,
        indexCheckHooks: PostboxIndexCheckHooks = PostboxIndexCheckHooks()
    ) {
        let _ = P2CMedia.register
        let _ = FixturePeer.register
        let _ = P2CCustomTagsAttribute.register
        self.queue = Queue(name: name)
        self.basePath = directory + "/" + name + "-" + UUID().uuidString
        self.seedConfiguration = seedConfiguration
        self.isMainProcess = isMainProcess
        self.indexRules = indexRules
        self.indexDecisionObserver = indexDecisionObserver
        self.indexCheckHooks = indexCheckHooks
        let queue = self.queue
        let basePath = self.basePath
        var valueBox: SqliteValueBox?
        queue.sync {
            valueBox = SqliteValueBox(basePath: basePath + "/db", queue: queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
        }
        self.storage = Storage(valueBox: valueBox!)
        self.postbox = self.makePostbox(valueBox: valueBox!)
    }

    private func makePostbox(valueBox: SqliteValueBox) -> Postbox {
        return Postbox(
            queue: self.queue,
            basePath: self.basePath,
            seedConfiguration: self.seedConfiguration,
            valueBox: valueBox,
            timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970),
            isMainProcess: self.isMainProcess,
            isTemporary: true,
            tempDir: nil,
            useCaches: true,
            indexRules: self.indexRules,
            indexDecisionObserver: self.indexDecisionObserver,
            indexCheckHooks: self.indexCheckHooks
        )
    }

    func reopen(seedConfiguration: SeedConfiguration? = nil) {
        if let seedConfiguration {
            self.seedConfiguration = seedConfiguration
        }
        self.releasePostbox()
        if let valueBox = self.storage?.valueBox {
            self.postbox = self.makePostbox(valueBox: valueBox)
        }
    }

    private func releasePostbox() {
        for disposable in self.disposables {
            disposable.dispose()
        }
        self.disposables = []
        let storageReady = DispatchSemaphore(value: 0)
        let disposable = self.postbox.mediaBox.storageBox.totalSize().start(next: { _ in
            storageReady.signal()
        })
        let _ = storageReady.wait(timeout: .now() + 10.0)
        disposable.dispose()
        self.postbox = nil
        self.queue.sync {}
    }

    func close() {
        self.releasePostbox()
        self.queue.sync {
            self.storage = nil
        }
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
    }

    @discardableResult
    func transaction<T>(_ f: @escaping (Transaction) -> T) -> T {
        let semaphore = DispatchSemaphore(value: 0)
        var result: T?
        let disposable = self.postbox.transaction(f).start(next: { value in
            result = value
            semaphore.signal()
        })
        if semaphore.wait(timeout: .now() + 30.0) == .timedOut {
            fatalError("p2c transaction timed out")
        }
        disposable.dispose()
        return result!
    }

    final class Recorder<Value> {
        private let lock = NSLock()
        private var recorded: [Value] = []
        private let semaphore = DispatchSemaphore(value: 0)

        fileprivate func record(_ value: Value) {
            self.lock.lock()
            self.recorded.append(value)
            self.lock.unlock()
            self.semaphore.signal()
        }

        var values: [Value] {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.recorded
        }

        @discardableResult
        func waitForValues(count: Int) -> [Value] {
            let deadline = DispatchTime.now() + 10.0
            while self.values.count < count {
                if self.semaphore.wait(timeout: deadline) == .timedOut {
                    fatalError("p2c recorder timed out waiting for \(count), got \(self.values.count)")
                }
            }
            return self.values
        }
    }

    func observe<Value>(_ signal: Signal<Value, NoError>) -> Recorder<Value> {
        let recorder = Recorder<Value>()
        self.disposables.append(signal.start(next: { value in
            recorder.record(value)
        }))
        return recorder
    }

    func observe<View: PostboxView>(_ key: PostboxViewKey, as type: View.Type) -> Recorder<View> {
        return self.observe(self.postbox.combinedView(keys: [key]) |> mapToSignal { combined -> Signal<View, NoError> in
            if let view = combined.views[key] as? View {
                return .single(view)
            }
            return .complete()
        })
    }

    func observeHistory(peerId: PeerId, additionalData: [AdditionalMessageHistoryViewData]) -> Recorder<MessageHistoryView> {
        return self.observe(self.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: [], count: 10, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: [], tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .all, orderStatistics: [], additionalData: additionalData) |> map { $0.0 })
    }
}

private final class P2CTableFixture {
    final class Tables {
        let valueBox: SqliteValueBox
        let readStateTable: MessageHistoryReadStateTable
        let messageHistoryTable: MessageHistoryTable
        let allTables: [Table]

        init(valueBox: SqliteValueBox, seedConfiguration: SeedConfiguration) {
            self.valueBox = valueBox
            let useCaches = false
            let messageHistoryMetadataTable = MessageHistoryMetadataTable(valueBox: valueBox, table: MessageHistoryMetadataTable.tableSpec(10), useCaches: useCaches)
            let messageHistoryHoleIndexTable = MessageHistoryHoleIndexTable(valueBox: valueBox, table: MessageHistoryHoleIndexTable.tableSpec(56), useCaches: useCaches, metadataTable: messageHistoryMetadataTable, seedConfiguration: seedConfiguration)
            let globalMessageIdsTable = GlobalMessageIdsTable(valueBox: valueBox, table: GlobalMessageIdsTable.tableSpec(3), useCaches: useCaches, seedConfiguration: seedConfiguration)
            let globallyUniqueMessageIdsTable = MessageGloballyUniqueIdTable(valueBox: valueBox, table: MessageGloballyUniqueIdTable.tableSpec(32), useCaches: useCaches)
            let messageCustomTagIdTable = MessageCustomTagIdTable(valueBox: valueBox, table: MessageCustomTagIdTable.tableSpec(81), useCaches: useCaches, metadataTable: messageHistoryMetadataTable)
            let messageCustomTagTable = MessageCustomTagTable(valueBox: valueBox, table: MessageCustomTagTable.tableSpec(83), useCaches: useCaches, messageCustomTagIdTable: messageCustomTagIdTable)
            let unsentTable = MessageHistoryUnsentTable(valueBox: valueBox, table: MessageHistoryUnsentTable.tableSpec(11), useCaches: useCaches)
            let failedTable = MessageHistoryFailedTable(valueBox: valueBox, table: MessageHistoryFailedTable.tableSpec(49), useCaches: useCaches)
            let invalidatedMessageHistoryTagsSummaryTable = InvalidatedMessageHistoryTagsSummaryTable(valueBox: valueBox, table: InvalidatedMessageHistoryTagsSummaryTable.tableSpec(47), useCaches: useCaches)
            let messageHistoryTagsSummaryTable = MessageHistoryTagsSummaryTable(valueBox: valueBox, table: MessageHistoryTagsSummaryTable.tableSpec(44), useCaches: useCaches, invalidateTable: invalidatedMessageHistoryTagsSummaryTable)
            let messageCustomTagWithTagTable = MessageCustomTagWithTagTable(valueBox: valueBox, table: MessageCustomTagWithTagTable.tableSpec(85), useCaches: useCaches, messageCustomTagIdTable: messageCustomTagIdTable, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let pendingMessageActionsMetadataTable = PendingMessageActionsMetadataTable(valueBox: valueBox, table: PendingMessageActionsMetadataTable.tableSpec(45), useCaches: useCaches)
            let pendingMessageActionsTable = PendingMessageActionsTable(valueBox: valueBox, table: PendingMessageActionsTable.tableSpec(46), useCaches: useCaches, metadataTable: pendingMessageActionsMetadataTable)
            let tagsTable = MessageHistoryTagsTable(valueBox: valueBox, table: MessageHistoryTagsTable.tableSpec(12), useCaches: useCaches, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let threadsTable = MessageHistoryThreadsTable(valueBox: valueBox, table: MessageHistoryThreadsTable.tableSpec(62), useCaches: useCaches)
            let threadTagsTable = MessageHistoryThreadTagsTable(valueBox: valueBox, table: MessageHistoryThreadTagsTable.tableSpec(71), useCaches: useCaches, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let globalMessageHistoryTagsTable = GlobalMessageHistoryTagsTable(valueBox: valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(39), useCaches: useCaches)
            let localMessageHistoryTagsTable = LocalMessageHistoryTagsTable(valueBox: valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(52), useCaches: useCaches)
            let messageHistoryIndexTable = MessageHistoryIndexTable(valueBox: valueBox, table: MessageHistoryIndexTable.tableSpec(4), useCaches: useCaches, messageHistoryHoleIndexTable: messageHistoryHoleIndexTable, globalMessageIdsTable: globalMessageIdsTable, metadataTable: messageHistoryMetadataTable, seedConfiguration: seedConfiguration)
            let mediaTable = MessageMediaTable(valueBox: valueBox, table: MessageMediaTable.tableSpec(6), useCaches: useCaches)
            let readStateTable = MessageHistoryReadStateTable(valueBox: valueBox, table: MessageHistoryReadStateTable.tableSpec(14), useCaches: useCaches, seedConfiguration: seedConfiguration)
            self.readStateTable = readStateTable
            let synchronizeReadStateTable = MessageHistorySynchronizeReadStateTable(valueBox: valueBox, table: MessageHistorySynchronizeReadStateTable.tableSpec(15), useCaches: useCaches)
            let timestampBasedMessageAttributesIndexTable = TimestampBasedMessageAttributesIndexTable(valueBox: valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(33), useCaches: useCaches)
            let timestampBasedMessageAttributesTable = TimestampBasedMessageAttributesTable(valueBox: valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(34), useCaches: useCaches, indexTable: timestampBasedMessageAttributesIndexTable)
            let textIndexTable = MessageHistoryTextIndexTable(valueBox: valueBox, table: MessageHistoryTextIndexTable.tableSpec(41))
            self.messageHistoryTable = MessageHistoryTable(valueBox: valueBox, table: MessageHistoryTable.tableSpec(7), useCaches: useCaches, seedConfiguration: seedConfiguration, messageHistoryIndexTable: messageHistoryIndexTable, messageHistoryHoleIndexTable: messageHistoryHoleIndexTable, messageMediaTable: mediaTable, historyMetadataTable: messageHistoryMetadataTable, globallyUniqueMessageIdsTable: globallyUniqueMessageIdsTable, unsentTable: unsentTable, failedTable: failedTable, tagsTable: tagsTable, threadsTable: threadsTable, threadTagsTable: threadTagsTable, customTagTable: messageCustomTagTable, customTagWithTagTable: messageCustomTagWithTagTable, globalTagsTable: globalMessageHistoryTagsTable, localTagsTable: localMessageHistoryTagsTable, timeBasedAttributesTable: timestampBasedMessageAttributesTable, readStateTable: readStateTable, synchronizeReadStateTable: synchronizeReadStateTable, textIndexTable: textIndexTable, summaryTable: messageHistoryTagsSummaryTable, pendingActionsTable: pendingMessageActionsTable)
            self.allTables = [messageHistoryMetadataTable, messageHistoryHoleIndexTable, globalMessageIdsTable, globallyUniqueMessageIdsTable, messageCustomTagIdTable, messageCustomTagTable, unsentTable, failedTable, invalidatedMessageHistoryTagsSummaryTable, messageHistoryTagsSummaryTable, messageCustomTagWithTagTable, pendingMessageActionsMetadataTable, pendingMessageActionsTable, tagsTable, threadsTable, threadTagsTable, globalMessageHistoryTagsTable, localMessageHistoryTagsTable, messageHistoryIndexTable, mediaTable, readStateTable, synchronizeReadStateTable, timestampBasedMessageAttributesIndexTable, timestampBasedMessageAttributesTable, self.messageHistoryTable]
        }
    }

    final class Operations {
        var operationsByPeerId: [PeerId: [MessageHistoryOperation]] = [:]
        var updatedMedia: [MediaId: Media?] = [:]
        var unsentMessageOperations: [IntermediateMessageHistoryUnsentOperation] = []
        var updatedPeerReadStateOperations: [PeerId: PeerReadStateSynchronizationOperation?] = [:]
        var globalTagsOperations: [GlobalMessageHistoryTagsOperation] = []
        var pendingActionsOperations: [PendingMessageActionsOperation] = []
        var updatedMessageActionsSummaries: [PendingMessageActionsSummaryKey: Int32] = [:]
        var updatedMessageTagSummaries: [MessageHistoryTagsSummaryKey: MessageHistoryTagNamespaceSummary] = [:]
        var invalidateMessageTagSummaries: [InvalidatedMessageHistoryTagsSummaryEntryOperation] = []
        var localTagsOperations: [IntermediateMessageHistoryLocalTagsOperation] = []
        var timestampBasedMessageAttributesOperations: [TimestampBasedMessageAttributesOperation] = []
    }

    let queue: Queue
    let basePath: String
    private var tables: Tables?

    var valueBox: SqliteValueBox { return self.tables!.valueBox }
    var readStateTable: MessageHistoryReadStateTable { return self.tables!.readStateTable }
    var messageHistoryTable: MessageHistoryTable { return self.tables!.messageHistoryTable }

    init(name: String) {
        let _ = P2CMedia.register
        self.queue = Queue(name: name)
        self.basePath = directory + "/" + name + "-" + UUID().uuidString
        let queue = self.queue
        let basePath = self.basePath
        var valueBox: SqliteValueBox?
        queue.sync {
            valueBox = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
        }
        self.tables = Tables(valueBox: valueBox!, seedConfiguration: p2cMakeSeed())
    }

    func close() {
        self.queue.sync {
            self.tables?.valueBox.internalClose()
            self.tables = nil
        }
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
    }

    func transaction<T>(_ f: (MessageHistoryTable, Operations) -> T) -> T {
        var result: T?
        self.queue.sync {
            self.valueBox.begin()
            result = f(self.messageHistoryTable, Operations())
            for table in self.tables!.allTables {
                table.beforeCommit()
            }
            self.valueBox.commit()
        }
        return result!
    }

    func addMessages(_ messages: [StoreMessage]) -> Operations {
        return self.transaction { table, ops in
            let _ = table.addMessages(messages: messages, operationsByPeerId: &ops.operationsByPeerId, updatedMedia: &ops.updatedMedia, unsentMessageOperations: &ops.unsentMessageOperations, updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations, globalTagsOperations: &ops.globalTagsOperations, pendingActionsOperations: &ops.pendingActionsOperations, updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries, updatedMessageTagSummaries: &ops.updatedMessageTagSummaries, invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries, localTagsOperations: &ops.localTagsOperations, timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations, processMessages: nil)
            return ops
        }
    }

    func removeMessages(_ ids: [MessageId]) -> Operations {
        return self.transaction { table, ops in
            table.removeMessages(ids, operationsByPeerId: &ops.operationsByPeerId, updatedMedia: &ops.updatedMedia, unsentMessageOperations: &ops.unsentMessageOperations, updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations, globalTagsOperations: &ops.globalTagsOperations, pendingActionsOperations: &ops.pendingActionsOperations, updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries, updatedMessageTagSummaries: &ops.updatedMessageTagSummaries, invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries, localTagsOperations: &ops.localTagsOperations, timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations, forEachMedia: nil)
            return ops
        }
    }
}

private func p2cFormatIndexSet(_ set: IndexSet) -> String {
    return "[" + set.rangeView.map { range in
        range.count == 1 ? "\(range.lowerBound)" : "\(range.lowerBound)-\(range.upperBound - 1)"
    }.joined(separator: ",") + "]"
}

private func p2cStatsJson(_ s: MessageCounterStats?) -> Any {
    guard let s else { return NSNull() }
    return [s.count, s.knownMembers, s.lowest as Any, s.confirmed] as [Any]
}

private func p2cHolesJson(_ holes: [ClosedRange<MessageId.Id>]) -> [[Int32]] {
    return holes.map { [$0.lowerBound, $0.upperBound] }
}

private func p2cReadStateJson(_ state: PeerReadState?) -> Any {
    guard let state else { return NSNull() }
    switch state {
    case let .idBased(i, o, k, c, m):
        return ["idBased", i, o, k, c, m] as [Any]
    case let .indexBased(i, o, c, m):
        return ["indexBased", i.id.id, i.timestamp, o.id.id, o.timestamp, c, m] as [Any]
    }
}

private func p2cSyncOpJson(_ op: PeerReadStateSynchronizationOperation?) -> Any {
    switch op {
    case .none: return NSNull()
    case .Validate: return "validate"
    case .Push: return "push"
    }
}

private func p2cCustomSuffix(_ custom: UInt64) -> String {
    return custom == 0 ? "" : " c\(custom)"
}

private func p2cDescribePrim(_ prim: SyncIndexPrim) -> String {
    switch prim {
    case let .add(sp, lo, hi): return "add \(sp.thread)/\(sp.tag)\(p2cCustomSuffix(sp.custom)) \(lo)-\(hi)"
    case let .addIn(sp, lo, hi): return "addIn \(sp.thread)/\(sp.tag)\(p2cCustomSuffix(sp.custom)) \(lo)-\(hi)"
    case let .addEverywhere(lo, hi): return "addEverywhere \(lo)-\(hi)"
    case let .addThreadEverywhere(thread, custom, lo, hi): return "addThreadEverywhere \(thread)\(p2cCustomSuffix(custom)) \(lo)-\(hi)"
    case let .addThreadTags(thread, custom, lo, hi): return "addThreadTags \(thread)\(p2cCustomSuffix(custom)) \(lo)-\(hi)"
    case let .removeEverywhere(lo, hi): return "removeEverywhere \(lo)-\(hi)"
    case let .removeThreadEverywhere(thread, custom, lo, hi): return "removeThreadEverywhere \(thread)\(p2cCustomSuffix(custom)) \(lo)-\(hi)"
    case let .removeIn(sp, lo, hi): return "removeIn \(sp.thread)/\(sp.tag)\(p2cCustomSuffix(sp.custom)) \(lo)-\(hi)"
    case let .removeWritten(lo, hi): return "removeWritten \(lo)-\(hi)"
    case let .setAnchor(a): return "setAnchor \(a)"
    case let .setMark(thread, mark): return "setMark \(thread) \(mark)"
    case let .noteStored(id): return "noteStored \(id)"
    case let .noteDeleted(id): return "noteDeleted \(id)"
    case .noteCleared: return "noteCleared"
    case let .dropMarks(thread): return "dropMarks \(thread)"
    }
}

// MARK: - Group 1: IndexMovesTests (13)

private enum P2CIndexMoves {
    static let media = MessageTags(rawValue: 1 << 0)
    static let pinned = MessageTags(rawValue: 1 << 1)
    static let peer = p2cPeerId(1)

    static func seed() -> SeedConfiguration {
        return p2cMakeSeed(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2cNamespace]],
            initialAnchor: { _, _, _ in .none },
            holeTags: [media, pinned],
            threadHoles: true,
            holePeerNamespaces: [0, 1]
        )
    }

    static func clean(_ f: P2CPostboxFixture, anchor: MessageHistoryAnchor) {
        f.transaction { tx -> Void in
            tx.setMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace, anchor: anchor)
            tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop)
        }
    }

    static func store(_ f: P2CPostboxFixture, _ ids: [Int32], tags: MessageTags = [], threadId: Int64? = nil, customTags: [String] = [], location: AddMessagesLocation) {
        f.transaction { tx -> Void in
            let _ = tx.addMessages(ids.map { p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: $0), timestamp: $0, tags: tags, threadId: threadId, customTags: customTags) }, location: location)
        }
    }

    static func holes(_ f: P2CPostboxFixture, _ space: MessageHistoryHoleSpace = .everywhere) -> IndexSet {
        return f.transaction { tx -> IndexSet in
            var result = IndexSet()
            for id: Int32 in 1 ... 60 where tx.getHole(containing: MessageId(peerId: peer, namespace: p2cNamespace, id: id))[space] != nil {
                result.insert(Int(id))
            }
            return result
        }
    }

    static func threadHoles(_ f: P2CPostboxFixture, _ threadId: Int64, _ space: MessageHistoryHoleSpace = .everywhere) -> IndexSet {
        return f.transaction { tx -> IndexSet in
            tx.getHoles(peerId: peer, threadId: threadId, namespace: p2cNamespace, space: space, in: 1 ... 60)
        }
    }

    static func customHoles(_ f: P2CPostboxFixture, _ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) -> IndexSet {
        return f.transaction { tx -> IndexSet in
            tx.getCustomTagHoles(peerId: peer, threadId: threadId, namespace: p2cNamespace, tag: P2CCustomTagsAttribute.tag(name), regularTag: regularTag, in: 1 ... 60)
        }
    }

    static func customInitialized(_ f: P2CPostboxFixture, _ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) -> Bool {
        return f.transaction { tx -> Bool in
            tx.isCustomTagHoleSpaceInitialized(peerId: peer, threadId: threadId, tag: P2CCustomTagsAttribute.tag(name), regularTag: regularTag)
        }
    }

    static func clearCustom(_ f: P2CPostboxFixture, _ name: String, threadId: Int64? = nil, regularTag: MessageTags? = nil) {
        f.transaction { tx -> Void in
            tx.closeHistoryRange(peerId: peer, threadId: threadId, namespace: p2cNamespace, space: .customTag(P2CCustomTagsAttribute.tag(name), regularTag), range: 1 ... p2cTop)
        }
    }

    static func anchor(_ f: P2CPostboxFixture) -> Any {
        return f.transaction { tx -> Any in
            switch tx.getMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace) {
            case nil: return "missing"
            case .some(.none): return "none"
            case let .some(.id(v)): return v
            }
        }
    }

    static func isStored(_ f: P2CPostboxFixture, _ id: Int32) -> Bool {
        return f.transaction { tx -> Bool in
            tx.getMessage(MessageId(peerId: peer, namespace: p2cNamespace, id: id)) != nil
        }
    }

    static func runRuleSets(_ ruleSets: [PostboxIndexRules], _ body: (P2CPostboxFixture) -> [Any]) -> [Any] {
        var out: [Any] = []
        for rules in ruleSets {
            let lock = NSLock()
            var failures: [String] = []
            let hooks = PostboxIndexCheckHooks(failure: { msg in
                lock.lock(); failures.append(msg); lock.unlock()
            })
            let f = P2CPostboxFixture(name: "p2c-im-\(rules)", seedConfiguration: seed(), indexRules: rules, indexCheckHooks: hooks)
            defer { f.close() }
            var row = body(f)
            row.append(failures.count)
            out.append(row)
        }
        return out
    }

    static func handle(_ name: String) -> [Any] {
        switch name {
        case "im-restore-held-pinned":
            return runRuleSets([.swift, .lean, .checked]) { f in
                clean(f, anchor: .id(10))
                store(f, [20], location: .Random)
                let beforePinned = p2cFormatIndexSet(holes(f, .tag(pinned)))
                store(f, [20], tags: pinned, location: .Random)
                return [beforePinned, p2cFormatIndexSet(holes(f, .tag(pinned))), p2cFormatIndexSet(holes(f, .tag(media))), p2cFormatIndexSet(holes(f))]
            }
        case "im-restore-held-custom":
            return runRuleSets([.swift, .lean, .checked]) { f in
                clean(f, anchor: .id(10))
                clearCustom(f, "a")
                store(f, [20], location: .Random)
                let before = p2cFormatIndexSet(customHoles(f, "a"))
                store(f, [20], customTags: ["a"], location: .Random)
                return [before, p2cFormatIndexSet(customHoles(f, "a"))]
            }
        case "im-restore-held-main-fill":
            return runRuleSets([.swift, .lean, .checked]) { f in
                clean(f, anchor: .id(10))
                store(f, [30], location: .Random)
                let beforePinned = p2cFormatIndexSet(holes(f, .tag(pinned)))
                let beforeMain = p2cFormatIndexSet(holes(f))
                f.transaction { tx -> Void in
                    let page = [p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: 30), timestamp: 30, tags: pinned)]
                    let _ = tx.addMessages(page, location: .Fill(.everywhere, threadId: nil, range: 25 ... p2cTop))
                    tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 25 ... p2cTop)
                }
                return [beforePinned, beforeMain, p2cFormatIndexSet(holes(f, .tag(pinned))), p2cFormatIndexSet(holes(f, .tag(media))), p2cFormatIndexSet(holes(f))]
            }
        case "im-restore-held-dialog-top":
            return runRuleSets([.swift, .lean, .checked]) { f in
                clean(f, anchor: .id(10))
                store(f, [20], location: .Random)
                store(f, [20], tags: pinned, location: .UpperHistoryBlock)
                return [p2cFormatIndexSet(holes(f, .tag(pinned))), p2cFormatIndexSet(holes(f))]
            }
        case "im-restore-held-in-order-or-unpinned":
            return runRuleSets([.swift, .lean, .checked]) { f in
                clean(f, anchor: .id(10))
                store(f, [20], location: .Random)
                f.transaction { tx -> Void in
                    let _ = tx.addMessages((11 ... 20).map { p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: $0), timestamp: $0, tags: $0 == 20 ? pinned : []) }, location: .InOrder)
                }
                let afterOrderPinned = p2cFormatIndexSet(holes(f, .tag(pinned)))
                let afterOrderMain = p2cFormatIndexSet(holes(f))
                store(f, [30], tags: pinned, location: .Random)
                f.transaction { tx -> Void in
                    tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .tag(pinned), range: 21 ... 29)
                }
                store(f, [30], location: .Random)
                return [afterOrderPinned, afterOrderMain, p2cFormatIndexSet(holes(f, .tag(pinned)))]
            }
        case "im-custom-tag-holes-below-random":
            return runRuleSets([.swift, .lean]) { f in
                clean(f, anchor: .id(10))
                clearCustom(f, "a")
                clearCustom(f, "a", threadId: 7)
                clearCustom(f, "a", regularTag: media)
                store(f, [20], tags: media, threadId: 7, customTags: ["a"], location: .Random)
                return [
                    p2cFormatIndexSet(customHoles(f, "a")),
                    p2cFormatIndexSet(customHoles(f, "a", threadId: 7)),
                    p2cFormatIndexSet(customHoles(f, "a", regularTag: media)),
                    customInitialized(f, "a", threadId: 7, regularTag: media)
                ]
            }
        case "im-custom-tag-seeded-once-after-upgrade":
            return runRuleSets([.swift, .lean]) { f in
                clean(f, anchor: .id(10))
                let init0 = customInitialized(f, "a")
                store(f, [20], customTags: ["a"], location: .Random)
                let init1 = customInitialized(f, "a")
                let holes1 = p2cFormatIndexSet(customHoles(f, "a"))
                clearCustom(f, "a")
                store(f, [30], customTags: ["a"], location: .Random)
                let holes2 = p2cFormatIndexSet(customHoles(f, "a"))
                return [init0, init1, holes1, holes2]
            }
        case "im-in-order-clears-custom-space":
            return runRuleSets([.swift, .lean]) { f in
                clean(f, anchor: .id(10))
                let beforeReg = p2cFormatIndexSet(customHoles(f, "a", regularTag: media))
                store(f, [11, 12], tags: media, customTags: ["a"], location: .InOrder)
                return [
                    beforeReg,
                    customInitialized(f, "a"),
                    p2cFormatIndexSet(customHoles(f, "a")),
                    p2cFormatIndexSet(customHoles(f, "a", regularTag: media))
                ]
            }
        case "im-interactive-clear-to-top":
            let f = P2CPostboxFixture(name: "p2c-im-clear-to", seedConfiguration: seed())
            defer { f.close() }
            clean(f, anchor: .id(10))
            store(f, [15], tags: media, threadId: 5, customTags: ["a"], location: .Random)
            store(f, [20], location: .Random)
            f.transaction { tx -> Void in
                tx.addHole(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 25 ... 30)
            }
            let preThreadNonEmpty = !threadHoles(f, 5).intersection(IndexSet(integersIn: 11 ... 14)).isEmpty
            let customBefore = customHoles(f, "a")
            let preCustomNonEmpty = !customBefore.intersection(IndexSet(integersIn: 11 ... 14)).isEmpty
            f.transaction { tx -> Void in
                tx.clearHistoryToTop(peer, namespace: p2cNamespace, top: 20, forEachMedia: nil)
            }
            return [
                preThreadNonEmpty,
                preCustomNonEmpty,
                p2cFormatIndexSet(holes(f)),
                p2cFormatIndexSet(holes(f, .tag(media))),
                p2cFormatIndexSet(threadHoles(f, 5).intersection(IndexSet(integersIn: 1 ... 20))),
                customHoles(f, "a") == customBefore,
                anchor(f),
                isStored(f, 15),
                isStored(f, 20)
            ]
        case "im-deleting-chat-holes-whole-history":
            let f = P2CPostboxFixture(name: "p2c-im-delete-chat", seedConfiguration: seed())
            defer { f.close() }
            clean(f, anchor: .id(10))
            store(f, [12], threadId: 5, location: .Random)
            store(f, [15], tags: media, location: .Random)
            store(f, [18], customTags: ["a"], location: .Random)
            let anchorBefore = anchor(f)
            f.transaction { tx -> Void in
                tx.clearHistory(peer, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
            }
            let r18 = IndexSet(integersIn: 1 ... 18)
            return [
                p2cFormatIndexSet(holes(f)),
                p2cFormatIndexSet(holes(f, .tag(media))),
                p2cFormatIndexSet(holes(f, .tag(pinned))),
                r18.isSubset(of: threadHoles(f, 5)),
                r18.isSubset(of: customHoles(f, "a")),
                anchorBefore,
                anchor(f),
                isStored(f, 12),
                isStored(f, 15),
                isStored(f, 18)
            ]
        case "im-thread-clear-holes-deleted-range":
            let f = P2CPostboxFixture(name: "p2c-im-thread-clear", seedConfiguration: seed())
            defer { f.close() }
            clean(f, anchor: .id(10))
            store(f, [11, 12], location: .InOrder)
            store(f, [13], threadId: 5, location: .InOrder)
            store(f, [14, 15, 16], location: .InOrder)
            store(f, [17], tags: media, threadId: 5, location: .InOrder)
            store(f, [18], location: .InOrder)
            let pre = p2cFormatIndexSet(holes(f).intersection(IndexSet(integersIn: 11 ... 18)))
            f.transaction { tx -> Void in
                tx.clearHistory(peer, threadId: 5, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
            }
            return [
                pre,
                p2cFormatIndexSet(holes(f).intersection(IndexSet(integersIn: 1 ... 30))),
                p2cFormatIndexSet(holes(f, .tag(media)).intersection(IndexSet(integersIn: 11 ... 30))),
                p2cFormatIndexSet(holes(f, .tag(pinned)).intersection(IndexSet(integersIn: 11 ... 30))),
                IndexSet(integersIn: 13 ... 17).isSubset(of: threadHoles(f, 5)),
                isStored(f, 14),
                isStored(f, 15),
                isStored(f, 16),
                isStored(f, 13),
                isStored(f, 17)
            ]
        case "im-date-range-clear-holes-deleted-range":
            let f = P2CPostboxFixture(name: "p2c-im-date-clear", seedConfiguration: seed())
            defer { f.close() }
            clean(f, anchor: .id(10))
            store(f, [11, 12, 13, 14, 15, 16], location: .InOrder)
            f.transaction { tx -> Void in
                tx.clearHistory(peer, threadId: nil, minTimestamp: 13, maxTimestamp: 15, namespaces: .all, forEachMedia: nil)
            }
            return [
                p2cFormatIndexSet(holes(f).intersection(IndexSet(integersIn: 1 ... 30))),
                isStored(f, 12),
                isStored(f, 13),
                isStored(f, 14),
                isStored(f, 15),
                isStored(f, 16)
            ]
        case "im-group-created-removes-every-hole-below":
            let f = P2CPostboxFixture(name: "p2c-im-group-created", seedConfiguration: seed())
            defer { f.close() }
            clean(f, anchor: .none)
            f.transaction { tx -> Void in
                tx.addHole(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 1 ... 40)
                tx.addHole(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop)
            }
            f.transaction { tx -> Void in
                tx.markHistoryStart(peerId: peer, namespace: p2cNamespace, threadId: nil, id: 20)
            }
            return [
                p2cFormatIndexSet(holes(f)),
                p2cFormatIndexSet(holes(f, .tag(media))),
                p2cFormatIndexSet(threadHoles(f, 5))
            ]
        default:
            fatalError("unknown P2CIndexMoves op \(name)")
        }
    }
}

// MARK: - Group 2 & 9: ProvedIndexRulesTests (20) & IndexSideBySideTests (4)

private enum P2CProvedIndex {
    static let tagA = MessageTags(rawValue: 1 << 1)
    static let tagB = MessageTags(rawValue: 1 << 2)
    static let tagC = MessageTags(rawValue: 1 << 3)
    static let peerA = p2cPeerId(1)
    static let peerB = p2cPeerId(2)
    static let peerC = p2cPeerId(3)
    static let storeRules: Set<PostboxIndexRule> = [.random, .inOrder, .upper, .fill]

    struct Chat {
        let peerId: PeerId
        var namespace: MessageId.Namespace = p2cNamespace
        var threads: [Int64] = []
    }

    typealias Step = (Transaction) -> Void

    struct Decision {
        let rule: PostboxIndexRule
        let peerId: PeerId
        let namespace: MessageId.Namespace
        let read: PostboxIndexView
        let prims: [SyncIndexPrim]

        var described: [String] { prims.map(p2cDescribePrim) }

        var view: SyncIndexStoreView {
            switch read {
            case let .store(v): return v
            case let .fill(r): return SyncIndexStoreView(anchor: r.anchor, newest: r.newest, lowestAboveAnchor: r.lowestAboveAnchor, lowestAboveBatch: nil, threads: [], items: r.items)
            default: return SyncIndexStoreView(anchor: nil, newest: nil, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [])
            }
        }
    }

    final class Decisions {
        private let lock = NSLock()
        private var recorded: [Decision] = []
        func record(_ d: PostboxIndexDecision) {
            lock.lock()
            recorded.append(Decision(rule: d.rule, peerId: d.peerId, namespace: d.namespace, read: d.view, prims: d.prims))
            lock.unlock()
        }
        var all: [Decision] {
            lock.lock(); defer { lock.unlock() }; return recorded
        }
    }

    final class Report {
        private let lock = NSLock()
        private var recordedFailures: [String] = []
        private var recordedChecks: [PostboxIndexRule] = []
        func fail(_ msg: String) { lock.lock(); recordedFailures.append(msg); lock.unlock() }
        func check(_ rule: PostboxIndexRule) { lock.lock(); recordedChecks.append(rule); lock.unlock() }
        var failures: [String] { lock.lock(); defer { lock.unlock() }; return recordedFailures }
        var checked: [PostboxIndexRule] { lock.lock(); defer { lock.unlock() }; return recordedChecks }
        func hooks() -> PostboxIndexCheckHooks { PostboxIndexCheckHooks(failure: fail, checked: check, perturb: nil) }
    }

    static func seed(
        initialAnchor: @escaping (PeerId) -> MessageHistoryAnchor = { _ in .none },
        storedAnchor: @escaping (PeerId, MessageHistoryAnchor) -> MessageHistoryAnchor = { _, anchor in anchor },
        noThreadHoles: Set<Int64> = []
    ) -> SeedConfiguration {
        return p2cMakeSeed(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2cNamespace]],
            initialAnchor: { _, peerId, _ in initialAnchor(peerId) },
            storedAnchor: { _, peerId, _, anchor in storedAnchor(peerId, anchor) },
            holeTags: [tagA, tagB],
            threadHoles: true,
            noThreadHoles: noThreadHoles
        )
    }

    static func message(_ peerId: PeerId, _ id: Int32, namespace: MessageId.Namespace = p2cNamespace, tags: MessageTags = [], thread: Int64? = nil, timestamp: Int32? = nil) -> StoreMessage {
        return p2cStoreMessage(id: MessageId(peerId: peerId, namespace: namespace, id: id), timestamp: timestamp ?? id, tags: tags, threadId: thread)
    }

    static func store(_ messages: [StoreMessage], _ location: AddMessagesLocation) -> Step {
        return { tx in let _ = tx.addMessages(messages, location: location) }
    }

    static func store(_ peerId: PeerId, _ ids: [Int32], _ location: AddMessagesLocation) -> Step {
        return store(ids.map { message(peerId, $0) }, location)
    }

    static func clean(_ peerId: PeerId, threads: [Int64] = []) -> Step {
        return { tx in
            tx.closeHistoryRange(peerId: peerId, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop)
            for thread in threads {
                tx.closeHistoryRange(peerId: peerId, threadId: thread, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop)
            }
        }
    }

    static func seedThreadTag(_ peerId: PeerId, _ thread: Int64, _ tag: MessageTags) -> Step {
        return { tx in let _ = tx.getHoles(peerId: peerId, threadId: thread, namespace: p2cNamespace, space: .tag(tag), in: 1 ... 60) }
    }

    static func rename(_ peerId: PeerId, to id: Int32) -> Step {
        return { tx in
            let local = MessageId(peerId: peerId, namespace: p2cLocalNamespace, id: id)
            let _ = tx.addMessages([p2cStoreMessage(id: local, timestamp: id)], location: .Random)
            tx.updateMessage(local, update: { _ in .update(message(peerId, id)) })
        }
    }

    static func retag(_ peerId: PeerId, _ id: Int32, tags: MessageTags) -> Step {
        return { tx in
            tx.updateMessage(MessageId(peerId: peerId, namespace: p2cNamespace, id: id), update: { current in
                .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: current.globallyUniqueId, groupingKey: current.groupingKey, threadId: current.threadId, timestamp: current.timestamp, flags: StoreMessageFlags(current.flags), tags: tags, globalTags: current.globalTags, localTags: current.localTags, forwardInfo: nil, authorId: current.author?.id, text: current.text, attributes: current.attributes, media: current.media))
            })
        }
    }

    static func sentInPlace(_ peerId: PeerId, _ id: Int32, sequenced: Bool) -> Step {
        return { tx in tx.storeSentMessageInPlace(MessageId(peerId: peerId, namespace: p2cNamespace, id: id), sequenced: sequenced) }
    }

    static func addMainHole(_ peerId: PeerId, _ range: ClosedRange<Int32>) -> Step {
        return { tx in tx.addHole(peerId: peerId, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: range) }
    }

    static func removeMainHole(_ peerId: PeerId, _ range: ClosedRange<Int32>) -> Step {
        return { tx in tx.closeHistoryRange(peerId: peerId, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: range) }
    }

    static func text(_ tx: Transaction, chats: [Chat]) -> String {
        let tags = [tagA, tagB, tagC]
        var lines: [String] = []
        for chat in chats {
            let (peerId, namespace) = (chat.peerId, chat.namespace)
            let initialized = chat.threads.map { tx.isThreadHoleIndexInitialized(peerId: peerId, threadId: $0) }
            let seeded = chat.threads.map { thread in tags.map { tx.isThreadTagHoleSpaceSeeded(peerId: peerId, threadId: thread, tag: $0) } }
            func holes(_ threadId: Int64?, _ space: MessageHistoryHoleSpace) -> String {
                let low = tx.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: 1 ... 60)
                let high = tx.getHoles(peerId: peerId, threadId: threadId, namespace: namespace, space: space, in: (p2cTop - 59) ... p2cTop)
                return p2cFormatIndexSet(low.union(high))
            }
            var stored = IndexSet()
            for id in Array(Int32(1) ... 60) + Array((p2cTop - 59) ... p2cTop) where tx.messageExists(id: MessageId(peerId: peerId, namespace: namespace, id: id)) {
                stored.insert(Int(id))
            }
            var line = "peer \(peerId.id._internalGetInt64Value()) ns \(namespace): stored \(p2cFormatIndexSet(stored)) main \(holes(nil, .everywhere))"
            for tag in tags {
                line += " t\(tag.rawValue) \(holes(nil, .tag(tag)))"
            }
            for (i, thread) in chat.threads.enumerated() {
                line += "; thread \(thread)"
                line += initialized[i] ? " own \(holes(thread, .everywhere))" : " uninitialized"
                for (j, tag) in tags.enumerated() {
                    line += seeded[i][j] ? " t\(tag.rawValue) \(holes(thread, .tag(tag)))" : " t\(tag.rawValue) unseeded"
                }
            }
            let anchorStr: String
            switch tx.getMessageHistoryAnchor(peerId: peerId, namespace: namespace) {
            case let .id(id)?: anchorStr = "\(id)"
            case .none?: anchorStr = "none"
            case nil: anchorStr = "not kept"
            }
            line += "; anchor \(anchorStr)"
            lines.append(line)
        }
        lines.append("hole additions \(tx.holeAdditionSequence())")
        return lines.joined(separator: "\n")
    }

    static func run(_ rules: PostboxIndexRules, seed: SeedConfiguration, chats: [Chat], steps: [Step], hooks: PostboxIndexCheckHooks = PostboxIndexCheckHooks(), observer: PostboxIndexDecisionObserver? = nil) -> String {
        let f = P2CPostboxFixture(name: "p2c-pir-\(rules)", seedConfiguration: seed, indexRules: rules, indexDecisionObserver: observer, indexCheckHooks: hooks)
        defer { f.close() }
        for step in steps {
            f.transaction(step)
        }
        return f.transaction { tx in text(tx, chats: chats) }
    }

    static func compareBothRules(seed: SeedConfiguration = seed(), chats: [Chat], steps: [Step], of rules: Set<PostboxIndexRule> = storeRules) -> (equal: Bool, swiftAsked: Int, decisions: [Decision], text: String) {
        let swiftD = Decisions()
        let leanD = Decisions()
        let swiftText = run(.swift, seed: seed, chats: chats, steps: steps, observer: swiftD.record)
        let leanText = run(.lean, seed: seed, chats: chats, steps: steps, observer: leanD.record)
        return (swiftText == leanText, swiftD.all.count, leanD.all.filter { rules.contains($0.rule) }, leanText)
    }

    static func everyRuleScenario() -> (seed: SeedConfiguration, chats: [Chat], steps: [Step]) {
        let (a, b, c) = (peerA, peerB, peerC)
        let cfg = seed(initialAnchor: { $0 == b ? .id(3) : .none }, storedAnchor: { $0 == c && $1 == .id(5) ? .id(6) : $1 })
        let steps: [Step] = [
            clean(a, threads: [1]),
            store(a, [1, 2, 3, 4, 5], .InOrder),
            store(a, [9], .Random),
            store(a, [12], .UpperHistoryBlock),
            store(a, [7], .Fill(.everywhere, threadId: nil, range: 6 ... 8)),
            store([message(a, 14, thread: 1)], .Random),
            { tx in
                tx.addHole(peerId: a, threadId: 1, namespace: p2cNamespace, space: .everywhere, range: 20 ... 22)
                tx.addHole(peerId: a, threadId: nil, namespace: p2cNamespace, space: .tag(tagA), range: 20 ... 21)
                tx.addHole(peerId: a, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 30 ... 30)
                tx.addHoleInEverySpace(peerId: a, namespace: p2cNamespace, range: 40 ... 41)
                tx.closeHistoryRange(peerId: a, threadId: nil, namespace: p2cNamespace, space: .tag(tagA), range: 20 ... 20)
                tx.closeHistoryRange(peerId: a, threadId: 1, namespace: p2cNamespace, space: .everywhere, range: 21 ... 21)
                tx.markHistoryStart(peerId: a, namespace: p2cNamespace, threadId: nil, id: 1)
                tx.markHistoryStart(peerId: a, namespace: p2cNamespace, threadId: nil, id: 2)
                tx.markHistoryStart(peerId: a, namespace: p2cNamespace, threadId: 1, id: 3)
            },
            retag(a, 9, tags: tagA),
            rename(a, to: 45),
            sentInPlace(a, 45, sequenced: false),
            rename(a, to: 47),
            sentInPlace(a, 47, sequenced: true),
            { tx in
                let _ = tx.raiseMessageHistoryThreadFillMark(peerId: a, threadId: 1, namespace: p2cNamespace, closed: IndexSet(integersIn: 13 ... 14), to: 14)
                tx.clearHistory(a, threadId: 1, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([p2cNamespace])), forEachMedia: nil)
                tx.clearHistory(a, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([p2cNamespace])), forEachMedia: nil)
                tx.clearHistoryToTop(a, namespace: p2cNamespace, top: 50, forEachMedia: nil)
                tx.setMessageHistoryAnchor(peerId: a, namespace: p2cNamespace, anchor: .id(60))
                tx.setMessageHistoryAnchor(peerId: a, namespace: p2cNamespace, anchor: .none)
            },
            store(b, [5], .Random),
            { tx in
                tx.setMessageHistoryAnchor(peerId: c, namespace: p2cNamespace, anchor: .id(5))
                let _ = tx.getMessageHistoryAnchor(peerId: c, namespace: p2cNamespace)
            }
        ]
        return (cfg, [Chat(peerId: a, threads: [1]), Chat(peerId: b), Chat(peerId: c)], steps)
    }

    final class DecisionCount {
        private let lock = NSLock()
        private var counts: [PostboxIndexRule: Int] = [:]
        func add(_ rule: PostboxIndexRule) { lock.lock(); counts[rule, default: 0] += 1; lock.unlock() }
        func value(_ rule: PostboxIndexRule) -> Int { lock.lock(); defer { lock.unlock() }; return counts[rule] ?? 0 }
        var total: Int { lock.lock(); defer { lock.unlock() }; return counts.values.reduce(0, +) }
    }

    static func benchmarkSeed() -> SeedConfiguration {
        let holeTags = Set([1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384].map { MessageTags(rawValue: UInt32($0)) })
        return p2cMakeSeed(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2cNamespace]],
            holeTags: holeTags,
            threadHoles: true
        )
    }

    static func benchmarkPost(_ peer: PeerId, _ id: Int32, thread: Int64 = 1) -> StoreMessage {
        let tags: MessageTags = id % 3 == 0 ? MessageTags(rawValue: 1) : (id % 7 == 0 ? MessageTags(rawValue: 4) : [])
        return p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: id), timestamp: id, tags: tags, threadId: thread)
    }

    static func benchmarkChat(_ f: P2CPostboxFixture, _ peer: PeerId, top: Int32, gaps: Int32) {
        let gapEvery: Int32 = 100
        f.transaction { tx -> Void in clean(peer, threads: [1])(tx) }
        var lo: Int32 = 1
        while lo <= top {
            let hi = min(lo + 999, top)
            let messages = (lo ... hi).filter { $0 % gapEvery != 0 || $0 > gapEvery * gaps }.map { benchmarkPost(peer, $0) }
            f.transaction { tx -> Void in let _ = tx.addMessages(messages, location: .InOrder) }
            lo = hi + 1
        }
        f.transaction { tx -> Void in
            for k in 1 ... gaps {
                tx.addHole(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: (k * gapEvery) ... (k * gapEvery))
            }
        }
    }

    static func benchmarkState(_ f: P2CPostboxFixture, _ peer: PeerId, upTo: Int32, threads: [Int64] = [1]) -> String {
        return f.transaction { tx -> String in
            let range: ClosedRange<Int32> = 1 ... upTo
            var out: String
            if case let .id(anchor)? = tx.getMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace) {
                out = "anchor \(anchor)"
            } else {
                out = "anchor not an id"
            }
            out += " main \(p2cFormatIndexSet(tx.getHoles(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, in: range)))"
            for tag in [MessageTags(rawValue: 1), MessageTags(rawValue: 4), MessageTags(rawValue: 8)] {
                out += " t\(tag.rawValue) \(p2cFormatIndexSet(tx.getHoles(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .tag(tag), in: range)))"
            }
            for thread in threads {
                out += " thread \(thread) \(p2cFormatIndexSet(tx.getHoles(peerId: peer, threadId: thread, namespace: p2cNamespace, space: .everywhere, in: range)))"
                if let mark = tx.getMessageHistoryThreadFillMark(peerId: peer, threadId: thread, namespace: p2cNamespace) {
                    out += " mark \(mark)"
                }
            }
            return out
        }
    }

    static func handleSideBySide(_ name: String) -> [Any] {
        switch name {
        case "sbs-checked-every-rule":
            let (cfg, chats, steps) = everyRuleScenario()
            let lock = NSLock()
            var leanRules: [String] = []
            let _ = run(.lean, seed: cfg, chats: chats, steps: steps, observer: { d in
                lock.lock(); leanRules.append("\(d.rule)"); lock.unlock()
            })
            let swiftText = run(.swift, seed: cfg, chats: chats, steps: steps)
            let report = Report()
            let checkedText = run(.checked, seed: cfg, chats: chats, steps: steps, hooks: report.hooks())
            let checkedRules = report.checked.map { "\($0)" }
            return [
                report.failures.count,
                checkedRules == leanRules,
                Set(report.checked) == Set(PostboxIndexRule.allCases),
                checkedRules.count,
                checkedText == swiftText
            ]
        case "sbs-checked-seeds-fresh-space-once":
            let chats = [Chat(peerId: peerA, threads: [1])]
            let steps: [Step] = [
                clean(peerA, threads: [1]),
                store([message(peerA, 7, tags: tagA, thread: 1)], .Fill(.tag(tagA), threadId: 1, range: 3 ... 9))
            ]
            let cfg = seed()
            let swiftText = run(.swift, seed: cfg, chats: chats, steps: steps)
            let report = Report()
            let checkedText = run(.checked, seed: cfg, chats: chats, steps: steps, hooks: report.hooks())
            return [
                report.failures.count,
                report.checked.contains(.fill),
                checkedText == swiftText,
                checkedText.contains("thread 1 own"),
                !checkedText.contains("t2 unseeded")
            ]
        case "sbs-checked-repeated-id-two-threads-unchecked":
            let chats = [Chat(peerId: peerA, threads: [7, 8])]
            let steps: [Step] = [
                clean(peerA),
                store(peerA, Array(1 ... 3), .InOrder),
                { tx in
                    let _ = tx.getHoles(peerId: peerA, threadId: 7, namespace: p2cNamespace, space: .everywhere, in: 1 ... 60)
                    let _ = tx.getHoles(peerId: peerA, threadId: 8, namespace: p2cNamespace, space: .everywhere, in: 1 ... 60)
                },
                clean(peerA, threads: [7, 8]),
                store([message(peerA, 9, thread: 7), message(peerA, 9, thread: 8)], .Random)
            ]
            let cfg = seed()
            let swiftText = run(.swift, seed: cfg, chats: chats, steps: steps)
            let report = Report()
            let checkedText = run(.checked, seed: cfg, chats: chats, steps: steps, hooks: report.hooks())
            return [
                report.failures.count,
                report.checked.contains(.inOrder),
                report.checked.contains(.random),
                checkedText == swiftText
            ]
        case "sbs-checked-only-anchored":
            let report = Report()
            let _ = run(.checked, seed: seed(), chats: [Chat(peerId: peerA)], steps: [
                store([message(peerA, 5, namespace: p2cLocalNamespace)], .Random),
                store(peerA, [1], .InOrder),
                { tx in
                    tx.clearHistory(peerA, threadId: nil, minTimestamp: 1, maxTimestamp: 10, namespaces: .just(Set([p2cNamespace])), forEachMedia: nil)
                }
            ], hooks: report.hooks())
            return [report.failures.count, report.checked.map { "\($0)" }]
        default:
            fatalError("unknown sbs op \(name)")
        }
    }

    static func handleRules(_ name: String) -> [Any] {
        switch name {
        case "pir-index-bindings":
            let view = SyncIndexStoreView(anchor: 10, newest: 12, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [SyncIndexItem(id: 20, stored: false, thread: 0, tags: [], custom: [])])
            return [syncIndexRandom(v: view).map(p2cDescribePrim)]
        case "pir-every-decision-bindings":
            let d: ([SyncIndexPrim]) -> [String] = { $0.map(p2cDescribePrim) }
            let main = SyncIndexSpace(thread: 0, tag: 0, custom: 0)
            let tag = SyncIndexSpace(thread: 0, tag: 4, custom: 0)
            let topic = SyncIndexSpace(thread: 11, tag: 0, custom: 0)
            let topicTag = SyncIndexSpace(thread: 11, tag: 4, custom: 0)
            let start = SyncIndexStartView(spaces: [tag, topic])
            let mark = SyncIndexMarkRead(anchor: nil, mark: 2, closed: [SyncIndexIdRange(lo: 3, hi: 7)], holes: [])
            let stored = SyncIndexItem(id: 9, stored: true, thread: 0, tags: [4], custom: [])
            let sent = SyncIndexStoreView(anchor: 3, newest: 7, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [SyncIndexItem(id: 9, stored: false, thread: 0, tags: [], custom: [])])
            let cleared = SyncIndexClearView(anchor: 3, newest: 7, threads: [], items: [])
            let topicItem = SyncIndexItem(id: 5, stored: true, thread: 11, tags: [4], custom: [])
            let fill = SyncIndexFillRead(anchor: nil, newest: nil, lowestAboveAnchor: nil, space: topic, spaceNewest: nil, mark: 2, closed: SyncIndexIdRange(lo: 5, hi: 9), items: [SyncIndexItem(id: 7, stored: false, thread: 11, tags: [], custom: [])])
            let page = [SyncIndexItem(id: 12, stored: false, thread: 11, tags: [], custom: []), SyncIndexItem(id: 13, stored: false, thread: 11, tags: [], custom: [])]
            var full = SyncIndexFillRead(anchor: 2, newest: 6, lowestAboveAnchor: 4, space: topic, spaceNewest: 7, mark: 5, closed: SyncIndexIdRange(lo: 10, hi: 14), items: page)
            let full1 = d(syncIndexFill(v: full))
            full.mark = 8
            let full2 = d(syncIndexFill(v: full))
            return [
                d(syncIndexAddHole(sp: main, lo: 3, hi: 5)),
                d(syncIndexAddHole(sp: topic, lo: 3, hi: 5)),
                d(syncIndexAddHole(sp: topicTag, lo: 3, hi: 5)),
                d(syncIndexAddHole(sp: main, lo: 5, hi: 3)),
                d(syncIndexCloseRange(sp: main, lo: 3, hi: 5)),
                d(syncIndexCloseRange(sp: topic, lo: 3, hi: 5)),
                d(syncIndexCloseRange(sp: topicTag, lo: 3, hi: 5)),
                d(syncIndexAddHoleEverywhere(threads: [SyncIndexThreadMark(thread: 11, mark: 4, custom: 0)], lo: 2, hi: 9)),
                d(syncIndexHistoryStart(v: start, thread: 0, id: 5)),
                d(syncIndexHistoryStart(v: start, thread: 11, id: 5)),
                d(syncIndexRaiseAnchor(v: SyncIndexAnchorView(anchor: 3, newest: 9, lowestAbove: 6))),
                d(syncIndexWriteAnchor(v: SyncIndexAnchorView(anchor: 3, newest: 9, lowestAbove: 7), a: 4)),
                d(syncIndexRaiseMark(v: mark, thread: 11, top: 7)),
                d(syncIndexRaiseMark(v: mark, thread: 11, top: 9)),
                d(syncIndexRetag(v: SyncIndexStoreView(anchor: 3, newest: 9, lowestAboveAnchor: nil, lowestAboveBatch: nil, threads: [], items: [stored]), joined: [tag])),
                d(syncIndexSentInPlace(v: sent, sequenced: true)),
                d(syncIndexSentInPlace(v: sent, sequenced: false)),
                d(syncIndexClearTo(v: cleared, top: 9)),
                d(syncIndexClearTo(v: cleared, top: 0)),
                d(syncIndexClear(v: cleared, thread: 0)),
                d(syncIndexClear(v: SyncIndexClearView(anchor: 3, newest: 7, threads: [], items: [topicItem]), thread: 11)),
                d(syncIndexUpper(v: SyncIndexStoreView(anchor: 3, newest: 9, lowestAboveAnchor: 6, lowestAboveBatch: nil, threads: [], items: []))),
                d(syncIndexFill(v: fill)),
                full1,
                full2
            ]
        case "pir-view-anchor-after-seed":
            let r = compareBothRules(seed: seed(initialAnchor: { _ in .id(3) }), chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, [7], .Random)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions.first?.view.anchor as Any, r.decisions.first?.view.newest as Any, r.decisions.first?.described ?? [], r.text.contains("main [4-6]"), r.text.contains("anchor 3")]
        case "pir-view-newest-before-rows":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 10), .InOrder),
                rename(peerA, to: 12),
                store(peerA, [20], .Random)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions[1].view.anchor as Any, r.decisions[1].view.newest as Any, r.decisions[1].view.lowestAboveAnchor as Any, r.decisions[1].described, r.text.contains("main [13-19]"), r.text.contains("anchor 12")]
        case "pir-view-lowest-hole-above-anchor":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 10), .InOrder),
                rename(peerA, to: 14),
                addMainHole(peerA, 12 ... 13),
                store(peerA, [30], .Random)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions[1].view.anchor as Any, r.decisions[1].view.newest as Any, r.decisions[1].view.lowestAboveAnchor as Any, r.decisions[1].described, r.text.contains("main [12-29]"), r.text.contains("anchor 11")]
        case "pir-view-lowest-hole-above-batch":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 5), .InOrder),
                store(peerA, [20], .Random),
                removeMainHole(peerA, 11 ... 13),
                store(peerA, Array(6 ... 10), .InOrder)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions[2].view.anchor as Any, r.decisions[2].view.newest as Any, r.decisions[2].view.lowestAboveAnchor as Any, r.decisions[2].view.lowestAboveBatch as Any, r.decisions[2].described, r.text.contains("main [14-19]"), r.text.contains("anchor 13")]
        case "pir-view-threads-and-marks-without-anchor":
            let r = compareBothRules(chats: [Chat(peerId: peerA, threads: [7, 9, 11])], steps: [
                clean(peerA),
                store([message(peerA, 2, thread: 7), message(peerA, 5, tags: tagA, thread: 7)], .Random),
                seedThreadTag(peerA, 7, tagA),
                clean(peerA, threads: [7]),
                { tx in
                    let _ = tx.raiseMessageHistoryThreadFillMark(peerId: peerA, threadId: 7, namespace: p2cNamespace, closed: IndexSet(integersIn: 1 ... 3), to: 3)
                    let _ = tx.getHoles(peerId: peerA, threadId: 9, namespace: p2cNamespace, space: .everywhere, in: 1 ... 60)
                },
                clean(peerA, threads: [9]),
                store([message(peerA, 10, thread: 7), message(peerA, 11), message(peerA, 12, thread: 11)], .InOrder)
            ])
            return [
                r.equal,
                r.swiftAsked,
                r.decisions.count,
                r.decisions[0].view.threads.count,
                r.decisions[0].view.lowestAboveBatch as Any,
                r.decisions[1].view.anchor as Any,
                r.decisions[1].view.threads.map { "\($0.thread):\($0.mark)" },
                Array(r.decisions[1].described.prefix(7)),
                r.text.contains("thread 7 own [4-9] t2 [1-9]"),
                r.text.contains("thread 9 own [1-9]")
            ]
        case "pir-apply-adds-below-message-every-space":
            let tags: MessageTags = [tagA, tagB, tagC]
            let r = compareBothRules(chats: [Chat(peerId: peerA, threads: [7])], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 3), .InOrder),
                seedThreadTag(peerA, 7, tagA),
                clean(peerA, threads: [7]),
                store([message(peerA, 9, tags: tags, thread: 7)], .Random)
            ])
            return [
                r.equal,
                r.swiftAsked,
                r.decisions.count,
                r.decisions.last!.view.items.map { $0.tags },
                r.decisions.last!.described,
                r.text.contains("main [4-8] t2 [4-8] t4 [4-8] t8 []; thread 7 own [4-8] t2 [4-8] t4 unseeded t8 unseeded")
            ]
        case "pir-apply-add-everywhere-records-addition":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, [5, 6], .InOrder)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions.first?.described.first as Any, r.text.contains("main [1-4] t2 [1-4] t4 [1-4]"), r.text.hasSuffix("hole additions 1")]
        case "pir-apply-removes-over-in-order-batch":
            let r = compareBothRules(chats: [Chat(peerId: peerA, threads: [7])], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 3), .InOrder),
                seedThreadTag(peerA, 7, tagA),
                store([message(peerA, 10, tags: tagA, thread: 7)], .Random),
                store((4 ... 10).map { id in id == 6 || id == 10 ? message(peerA, id, tags: tagA, thread: 7) : message(peerA, id) }, .InOrder)
            ])
            return [
                r.equal,
                r.swiftAsked,
                r.decisions.count,
                r.decisions.last!.view.items.map { $0.stored },
                r.decisions.last!.described,
                r.text.contains("main [] t2 [] t4 [] t8 []; thread 7 own [1-3,11-60,\(p2cTop - 59)-\(p2cTop)] t2 [1-3,11-60,")
            ]
        case "pir-apply-set-anchor":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 3), .InOrder),
                rename(peerA, to: 6),
                store(peerA, [6], .Random)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions.last!.view.items.map { $0.stored }, r.decisions.last!.described, r.text.contains("main []"), r.text.contains("anchor 6")]
        case "pir-apply-empty-range-writes-nothing":
            let r = compareBothRules(chats: [Chat(peerId: peerA, threads: [7]), Chat(peerId: peerB, threads: [8])], steps: [
                clean(peerA),
                clean(peerB),
                store([message(peerA, 1, tags: tagA, thread: 7)], .Random),
                store([message(peerB, 1), message(peerB, 2, thread: 8)], .InOrder)
            ])
            return [r.equal, r.swiftAsked, r.decisions.count, r.decisions.first!.described, r.text.contains("thread 7 uninitialized"), r.text.contains("thread 8 uninitialized"), r.text.hasSuffix("hole additions 0")]
        case "pir-every-rule-kind-decided-by-lean":
            let (cfg, chats, steps) = everyRuleScenario()
            let r = compareBothRules(seed: cfg, chats: chats, steps: steps, of: Set(PostboxIndexRule.allCases))
            return [r.equal, r.swiftAsked, r.decisions.map { "\($0.rule)" }, Set(r.decisions.map { $0.rule }) == Set(PostboxIndexRule.allCases)]
        case "pir-fill-mark-raise-initializes-thread":
            let r = compareBothRules(chats: [Chat(peerId: peerA, threads: [2, 3])], steps: [
                clean(peerA),
                { tx in
                    let _ = tx.raiseMessageHistoryThreadFillMark(peerId: peerA, threadId: 2, namespace: p2cNamespace, closed: IndexSet(integersIn: 5 ... 6), to: 6)
                    let _ = tx.raiseMessageHistoryThreadFillMark(peerId: peerA, threadId: 3, namespace: p2cNamespace, closed: IndexSet(integersIn: 1 ... 6), to: 6)
                }
            ], of: [.raiseMark])
            return [r.equal, r.swiftAsked, r.decisions.map { $0.described }, r.text.contains("thread 2 own [1-60,"), r.text.contains("thread 3 uninitialized")]
        case "pir-mixed-batch-decides-per-chat":
            let local = message(peerA, 3, namespace: p2cLocalNamespace)
            let r = compareBothRules(chats: [Chat(peerId: peerA), Chat(peerId: peerB), Chat(peerId: peerA, namespace: p2cLocalNamespace)], steps: [
                clean(peerA),
                clean(peerB),
                store([message(peerA, 5), message(peerB, 4), local, message(peerA, 9)], .Random),
                store([message(peerA, 10), message(peerB, 5), message(peerA, 11)], .InOrder),
                store([message(peerA, 14), message(peerB, 8), local], .UpperHistoryBlock),
                store([message(peerA, 12), message(peerB, 6)], .Fill(.everywhere, threadId: nil, range: 6 ... 13))
            ])
            func groups(_ s: ArraySlice<Decision>) -> [String] {
                return s.map { "\($0.rule) \($0.peerId.id._internalGetInt64Value())/\($0.namespace): \($0.view.items.map { $0.id })" }.sorted()
            }
            return [r.equal, r.swiftAsked, r.decisions.count, groups(r.decisions.prefix(2)), groups(r.decisions.dropFirst(2).prefix(2)), groups(r.decisions.dropFirst(4).prefix(2)), groups(r.decisions.dropFirst(6))]
        case "pir-edge-ids-write-nothing-extra":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 5), .InOrder),
                store(peerA, [5], .Random),
                store(peerA, [6], .Random),
                store(peerA, [p2cTop], .Random),
                store(peerA, [p2cTop], .InOrder)
            ])
            return [r.equal, r.swiftAsked, r.decisions.map { $0.described }, r.text.contains("stored [1-6,\(p2cTop)] main [] t2 [] t4 [] t8 []"), r.text.contains("anchor \(p2cTop)")]
        case "pir-thread-ids-round-trip":
            let big: Int64 = (1 << 40) + 7
            let newTopic = Message.newTopicThreadId
            let r = compareBothRules(seed: seed(noThreadHoles: [newTopic]), chats: [Chat(peerId: peerA, threads: [big, newTopic]), Chat(peerId: peerB, threads: [big])], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 3), .InOrder),
                { tx in let _ = tx.getHoles(peerId: peerA, threadId: big, namespace: p2cNamespace, space: .everywhere, in: 1 ... 60) },
                clean(peerA, threads: [big]),
                store([message(peerA, 9, thread: big), message(peerA, 10, thread: newTopic)], .Random),
                clean(peerB),
                store([message(peerB, 3, thread: big)], .Random),
                clean(peerB, threads: [big]),
                store(peerB, [10], .InOrder)
            ])
            return [
                r.equal,
                r.swiftAsked,
                r.decisions.count,
                r.decisions[1].view.items.map { Int64(bitPattern: $0.thread) },
                r.decisions[3].view.threads.map { Int64(bitPattern: $0.thread) },
                r.text.contains("peer 1 ns 0: stored [1-3,9-10] main [4-9] t2 [] t4 [] t8 []; thread \(big) own [4-8]"),
                r.text.contains("thread \(newTopic) uninitialized"),
                r.text.contains("peer 2 ns 0: stored [3,10] main [1-9] t2 [1-9] t4 [1-9] t8 []; thread \(big) own [1-9]")
            ]
        case "pir-newest-highest-id-whatever-date":
            let r = compareBothRules(chats: [Chat(peerId: peerA)], steps: [
                clean(peerA),
                store(peerA, Array(1 ... 10), .InOrder),
                store([message(peerA, 11, timestamp: 5)], .Random)
            ])
            return [r.equal, r.swiftAsked, r.decisions.last!.described, r.text.hasSuffix("anchor 11\nhole additions 0")]
        case "pir-benchmark-large-chat":
            let peer = peerA
            let setupTop: Int32 = 2_100
            let gaps: Int32 = 20
            let rounds = 10
            let (swiftCount, leanCount) = (DecisionCount(), DecisionCount())
            let swiftChannel = P2CPostboxFixture(name: "p2c-bench-large-swift", seedConfiguration: benchmarkSeed(), indexRules: .swift, indexDecisionObserver: { swiftCount.add($0.rule) })
            let leanChannel = P2CPostboxFixture(name: "p2c-bench-large-lean", seedConfiguration: benchmarkSeed(), indexRules: .lean, indexDecisionObserver: { leanCount.add($0.rule) })
            defer { swiftChannel.close(); leanChannel.close() }
            benchmarkChat(swiftChannel, peer, top: setupTop, gaps: gaps)
            benchmarkChat(leanChannel, peer, top: setupTop, gaps: gaps)
            let leanBefore = leanCount.value(.random) + leanCount.value(.inOrder)
            var top = setupTop
            for round in 0 ..< rounds {
                let page = ((top + 1) ... (top + 100)).map { benchmarkPost(peer, $0) }
                let next = [benchmarkPost(peer, top + 101)]
                let order: [P2CPostboxFixture] = round % 2 == 0 ? [swiftChannel, leanChannel] : [leanChannel, swiftChannel]
                for f in order { f.transaction(store(page, .Random)) }
                for f in order { f.transaction(store(next, .InOrder)) }
                top += 101
            }
            let swiftState = benchmarkState(swiftChannel, peer, upTo: top + 200)
            let leanState = benchmarkState(leanChannel, peer, upTo: top + 200)
            return [
                swiftCount.total,
                leanCount.value(.random) + leanCount.value(.inOrder) - leanBefore,
                swiftState.hasPrefix("anchor \(top) main [100,200,"),
                leanState == swiftState
            ]
        case "pir-benchmark-every-rule":
            let peer = peerA
            let setupTop: Int32 = 2_100
            let gaps: Int32 = 20
            let rounds = 4
            let clearRounds = 2
            let commentThread: Int64 = 2
            let (swiftCount, leanCount) = (DecisionCount(), DecisionCount())
            let swiftChannel = P2CPostboxFixture(name: "p2c-bench-every-swift", seedConfiguration: benchmarkSeed(), indexRules: .swift, indexDecisionObserver: { swiftCount.add($0.rule) })
            let leanChannel = P2CPostboxFixture(name: "p2c-bench-every-lean", seedConfiguration: benchmarkSeed(), indexRules: .lean, indexDecisionObserver: { leanCount.add($0.rule) })
            defer { swiftChannel.close(); leanChannel.close() }
            benchmarkChat(swiftChannel, peer, top: setupTop, gaps: gaps)
            benchmarkChat(leanChannel, peer, top: setupTop, gaps: gaps)
            var undecided: [String] = []
            var unwritten: [String] = []
            var order: [(name: String, fixture: P2CPostboxFixture, count: DecisionCount)] = []
            func runMove(_ key: String, _ rule: PostboxIndexRule, prepare: ((P2CPostboxFixture) -> Void)? = nil, wrote: ((Transaction) -> Bool)? = nil, _ step: @escaping Step) {
                for side in order {
                    prepare?(side.fixture)
                    let before = side.count.value(rule)
                    side.fixture.transaction(step)
                    if side.name == "lean" && side.count.value(rule) == before {
                        undecided.append(key)
                    }
                    if let wrote, !side.fixture.transaction({ wrote($0) }) {
                        unwritten.append("\(key) \(side.name)")
                    }
                }
            }
            var next = setupTop + 1
            var threads: [Int64] = [1, commentThread]
            var unraised = 0
            for round in 0 ..< rounds {
                let r = Int32(round)
                order = round % 2 == 0 ? [("swift", swiftChannel, swiftCount), ("lean", leanChannel, leanCount)] : [("lean", leanChannel, leanCount), ("swift", swiftChannel, swiftCount)]
                runMove("random", .random, store((next ... next + 99).map { benchmarkPost(peer, $0) }, .Random))
                runMove("retag", .retag, retag(peer, next + 50, tags: MessageTags(rawValue: 8)))
                next += 100
                runMove("inOrder", .inOrder, store([benchmarkPost(peer, next)], .InOrder))
                next += 1
                runMove("sentInPlace", .sentInPlace, prepare: { [next] f in f.transaction(rename(peer, to: next)) }, wrote: { [next] tx in
                    if case .id(next)? = tx.getMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace) { return true }
                    return false
                }, sentInPlace(peer, next, sequenced: true))
                next += 1
                runMove("upper", .upper, store([benchmarkPost(peer, next + 9)], .UpperHistoryBlock))
                next += 10
                let filled = (11 + r) * 100
                runMove("fill", .fill, store([benchmarkPost(peer, filled)], .Fill(.everywhere, threadId: nil, range: filled ... filled)))
                runMove("writeAnchor", .writeAnchor, { [next] tx in
                    tx.setMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace, anchor: .id(next + 4))
                })
                next += 5
                runMove("raiseMark", .raiseMark, { [next] tx in
                    if !tx.raiseMessageHistoryThreadFillMark(peerId: peer, threadId: commentThread, namespace: p2cNamespace, closed: IndexSet(integersIn: Int(next) ... Int(next + 9)), to: next + 9) {
                        unraised += 1
                    }
                })
                let added = 601 + r * 20
                runMove("addHole", .addHole, { tx in
                    tx.addHole(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: added ... added + 9)
                })
                let everywhere = 701 + r * 20
                runMove("addHoleEverywhere", .addHoleEverywhere, { tx in
                    tx.addHoleInEverySpace(peerId: peer, namespace: p2cNamespace, range: everywhere ... everywhere + 9)
                })
                runMove("closeRange", .closeRange, { tx in
                    tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: everywhere ... everywhere + 9)
                })
                let start = (r + 1) * 100 + 1
                runMove("historyStart", .historyStart, { tx in
                    tx.markHistoryStart(peerId: peer, namespace: p2cNamespace, threadId: nil, id: start)
                })
                let thread = 1_000 + Int64(round)
                threads.append(thread)
                runMove("clearThread", .clear, prepare: { [next] f in
                    f.transaction(store((next ... next + 99).map { benchmarkPost(peer, $0, thread: thread) }, .InOrder))
                }, { tx in
                    tx.clearHistory(peer, threadId: thread, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([p2cNamespace])), forEachMedia: nil)
                })
                next += 100
            }
            for round in 0 ..< clearRounds {
                order = round % 2 == 0 ? [("swift", swiftChannel, swiftCount), ("lean", leanChannel, leanCount)] : [("lean", leanChannel, leanCount), ("swift", swiftChannel, swiftCount)]
                let clearedTo = p2cPeerId(10_000 + Int64(round))
                runMove("clearTo", .clearTo, prepare: { f in benchmarkChat(f, clearedTo, top: 300, gaps: 3) }, { tx in
                    tx.clearHistoryToTop(clearedTo, namespace: p2cNamespace, top: 300, forEachMedia: nil)
                })
                let cleared = p2cPeerId(20_000 + Int64(round))
                runMove("clearChat", .clear, prepare: { f in benchmarkChat(f, cleared, top: 300, gaps: 3) }, { tx in
                    tx.clearHistory(cleared, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .just(Set([p2cNamespace])), forEachMedia: nil)
                })
            }
            let missingRules = PostboxIndexRule.allCases.filter { leanCount.value($0) == 0 }.map { "\($0)" }
            let swiftState = benchmarkState(swiftChannel, peer, upTo: next + 200, threads: threads)
            let leanState = benchmarkState(leanChannel, peer, upTo: next + 200, threads: threads)
            var clearedMatches = true
            for round in 0 ..< clearRounds {
                for chat in [p2cPeerId(10_000 + Int64(round)), p2cPeerId(20_000 + Int64(round))] {
                    if benchmarkState(swiftChannel, chat, upTo: 400) != benchmarkState(leanChannel, chat, upTo: 400) {
                        clearedMatches = false
                    }
                }
            }
            return [undecided, unraised, unwritten, swiftCount.total, missingRules, leanState == swiftState, clearedMatches]
        default:
            fatalError("unknown pir op \(name)")
        }
    }
}

// MARK: - Group 3: MessageCounterConversionTests (5)

private enum P2CCounterConversion {
    static let chatId = p2cPeerId(960)
    static let mentionTag = MessageTags(rawValue: 1 << 5)
    static let reactionTag = MessageTags(rawValue: 1 << 11)

    static func key(_ kind: MessageCounterKind, thread: Int64? = nil) -> MessageCounterKey {
        MessageCounterKey(peerId: chatId, threadId: thread, kind: kind)
    }

    static func seedChat(_ f: P2CPostboxFixture, tagsOnFour: MessageTags = [], isForum: Bool = false) {
        f.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: chatId, title: "Chat", isForum: isForum)], update: { _, updated in updated })
            tx.updatePeerChatListInclusion(chatId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            var messages: [StoreMessage] = []
            for id: Int32 in 1 ... 5 {
                let isMention = id == 4 && tagsOnFour.contains(mentionTag)
                let media: [Media] = isMention ? [P2CMedia(id: MediaId(namespace: 7, id: Int64(id)), label: "counter:mention")] : []
                messages.append(p2cStoreMessage(id: MessageId(peerId: chatId, namespace: p2cNamespace, id: id), timestamp: 1000 + id, media: media, tags: id == 4 ? tagsOnFour : []))
            }
            let _ = tx.addMessages(messages, location: .Random)
        }
    }

    static func seedSummary(_ f: P2CPostboxFixture, _ tag: MessageTags, thread: Int64? = nil, count: Int32, maxId: Int32) {
        f.transaction { tx in
            tx.replaceMessageTagSummary(peerId: chatId, threadId: thread, tagMask: tag, namespace: p2cNamespace, customTag: nil, count: count, maxId: maxId)
        }
    }

    static func convert(_ f: P2CPostboxFixture, fresh: Bool = true) {
        f.transaction { tx in let _ = tx.runLegacyMessageCounterConversion(asIfUnconverted: fresh) }
    }

    static func handle(_ name: String) -> [Any] {
        let f = P2CPostboxFixture(name: "p2c-mcc-\(name)")
        defer { f.close() }
        switch name {
        case "mcc-old-summaries-become-keys":
            seedChat(f, isForum: true)
            seedSummary(f, mentionTag, count: 2, maxId: 10)
            seedSummary(f, reactionTag, thread: 3, count: 1, maxId: 4)
            convert(f)
            return f.transaction { tx -> [Any] in
                [
                    p2cStatsJson(tx.getMessageCounterStats(key(.mention))),
                    p2cHolesJson(tx.getMessageCounterHoles(key(.mention))),
                    p2cStatsJson(tx.getMessageCounterStats(key(.reaction, thread: 3))),
                    p2cHolesJson(tx.getMessageCounterHoles(key(.reaction, thread: 3))),
                    tx.getMessageTagSummary(peerId: chatId, threadId: nil, tagMask: mentionTag, namespace: p2cNamespace, customTag: nil) == nil,
                    tx.getMessageTagSummary(peerId: chatId, threadId: 3, tagMask: reactionTag, namespace: p2cNamespace, customTag: nil) == nil
                ]
            }
        case "mcc-key-with-stats-is-kept":
            seedChat(f)
            f.transaction { tx in tx.resetMessageCounter(key(.mention), holeUpperBound: 5, count: 5, confirmed: true, answerMessageIds: []) }
            seedSummary(f, mentionTag, count: 2, maxId: 5)
            convert(f)
            return f.transaction { tx -> [Any] in
                [
                    p2cStatsJson(tx.getMessageCounterStats(key(.mention))),
                    tx.getMessageTagSummary(peerId: chatId, threadId: nil, tagMask: mentionTag, namespace: p2cNamespace, customTag: nil) == nil
                ]
            }
        case "mcc-tags-are-stripped":
            seedChat(f, tagsOnFour: mentionTag)
            seedSummary(f, mentionTag, count: 1, maxId: 5)
            f.transaction { tx in tx.addHole(peerId: chatId, threadId: nil, namespace: p2cNamespace, space: .tag(mentionTag), range: 1 ... 3) }
            let holeBefore = f.transaction { tx in tx.getHole(containing: MessageId(peerId: chatId, namespace: p2cNamespace, id: 2))[.tag(mentionTag)] != nil }
            convert(f)
            return f.transaction { tx -> [Any] in
                let msg = tx.getMessage(MessageId(peerId: chatId, namespace: p2cNamespace, id: 4))
                let tagIndices = tx.getMessageIndicesWithTag(peerId: chatId, threadId: nil, namespace: p2cNamespace, tag: mentionTag)
                let holeAfter = tx.getHole(containing: MessageId(peerId: chatId, namespace: p2cNamespace, id: 2))[.tag(mentionTag)] != nil
                return [
                    holeBefore,
                    msg != nil,
                    msg?.tags.contains(mentionTag) ?? true,
                    tagIndices.count,
                    holeAfter,
                    tx.getMessageCounterStats(key(.mention))?.count as Any
                ]
            }
        case "mcc-conversion-runs-once":
            seedChat(f)
            convert(f, fresh: true)
            seedSummary(f, mentionTag, count: 2, maxId: 5)
            convert(f, fresh: false)
            return f.transaction { tx -> [Any] in
                [
                    tx.getMessageCounterStats(key(.mention)) == nil,
                    tx.getMessageTagSummary(peerId: chatId, threadId: nil, tagMask: mentionTag, namespace: p2cNamespace, customTag: nil)?.count as Any
                ]
            }
        case "mcc-converted-count-shows-before-confirmed":
            seedChat(f)
            seedSummary(f, mentionTag, count: 3, maxId: 5)
            convert(f)
            let recorder = f.observe(f.postbox.tailChatListView(groupId: .root, filterPredicate: nil, count: 10, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention])) |> map { $0.0 })
            var row: ChatListEntry.MessageEntryData?
            for entry in recorder.waitForValues(count: 1).last?.entries ?? [] {
                if case let .MessageEntry(data) = entry, data.index.messageIndex.id.peerId == chatId {
                    row = data
                }
            }
            return [p2cStatsJson(row?.messageCounters[.mention])]
        default:
            fatalError("unknown mcc op \(name)")
        }
    }
}

// MARK: - Group 4: MessageCounterStatsViewTests (2)

private enum P2CCounterStatsView {
    static let key = MessageCounterKey(peerId: p2cPeerId(1), threadId: nil, kind: .mention)
    static let otherKey = MessageCounterKey(peerId: p2cPeerId(2), threadId: nil, kind: .mention)

    static func handle(_ name: String) -> [Any] {
        let f = P2CPostboxFixture(name: "p2c-mcsv-\(name)")
        defer { f.close() }
        switch name {
        case "mcsv-sees-each-change":
            let recorder = f.observe(.messageCounterStats(keys: [key]), as: MessageCounterStatsView.self)
            let v1Empty = recorder.waitForValues(count: 1).last?.stats.isEmpty ?? false
            f.transaction { tx in tx.resetMessageCounter(key, holeUpperBound: 100, count: 3, confirmed: true, answerMessageIds: []) }
            let v2Count = recorder.waitForValues(count: 2).last?.stats[key]?.count as Any
            f.transaction { tx in tx.setUnstoredMessageCounterMembership(key, id: 120, isMember: true) }
            let v3Count = recorder.waitForValues(count: 3).last?.stats[key]?.count as Any
            return [v1Empty, v2Count, v3Count]
        case "mcsv-ignores-other-keys":
            let recorder = f.observe(.messageCounterStats(keys: [key]), as: MessageCounterStatsView.self)
            let _ = recorder.waitForValues(count: 1)
            f.transaction { tx in tx.resetMessageCounter(otherKey, holeUpperBound: 100, count: 5, confirmed: true, answerMessageIds: []) }
            f.transaction { tx in tx.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: true, answerMessageIds: []) }
            let values = recorder.waitForValues(count: 2)
            let last = values.last!
            return [values.count, last.stats[key]?.count as Any, last.stats[otherKey] == nil, last.stats.count]
        default:
            fatalError("unknown mcsv op \(name)")
        }
    }
}

// MARK: - Group 5: MessageCountersIndexTests (10)

private enum P2CCountersIndex {
    static let key = MessageCounterKey(peerId: p2cPeerId(1), threadId: nil, kind: .mention)

    static func keyDesc(_ k: MessageCounterKey) -> String {
        "\(k.peerId.id._internalGetInt64Value())/\(k.threadId.map(String.init) ?? "-")/\(k.kind.rawValue)"
    }

    static func handle(_ name: String) -> [Any] {
        let f = P2CPostboxFixture(name: "p2c-mci-\(name)")
        defer { f.close() }
        func reset(_ upper: Int32, _ count: Int32, answerIds: [Int32] = []) {
            f.transaction { tx in tx.resetMessageCounter(key, holeUpperBound: upper, count: count, confirmed: true, answerMessageIds: answerIds) }
        }
        func setMember(_ id: Int32, _ isMember: Bool) {
            f.transaction { tx in tx.setUnstoredMessageCounterMembership(key, id: id, isMember: isMember) }
        }
        switch name {
        case "mci-keys-where":
            let other = MessageCounterKey(peerId: p2cPeerId(2), threadId: nil, kind: .reaction)
            let thread = MessageCounterKey(peerId: p2cPeerId(2), threadId: 7, kind: .pollVote)
            f.transaction { tx in
                tx.resetMessageCounter(key, holeUpperBound: 10, count: 1, confirmed: true, answerMessageIds: [])
                tx.resetMessageCounter(other, holeUpperBound: 0, count: 0, confirmed: true, answerMessageIds: [])
            }
            let listed = f.transaction { tx -> [String] in
                tx.resetMessageCounter(thread, holeUpperBound: 5, count: 2, confirmed: false, answerMessageIds: [])
                return tx.getMessageCounterKeys(where: { _ in true }).map(keyDesc).sorted()
            }
            let reactions = f.transaction { tx -> [String] in
                tx.getMessageCounterKeys(where: { $0.kind == .reaction }).map(keyDesc).sorted()
            }
            return [listed, reactions]
        case "mci-change-after-mark":
            let other = MessageCounterKey(peerId: p2cPeerId(2), threadId: nil, kind: .mention)
            reset(100, 3)
            let mark = f.transaction { $0.messageCounterChangeMark() }
            let before = f.transaction { $0.messageCounterChanged(key, since: mark) }
            setMember(120, true)
            let afterKey = f.transaction { $0.messageCounterChanged(key, since: mark) }
            let afterOther = f.transaction { $0.messageCounterChanged(other, since: mark) }
            let newMark = f.transaction { $0.messageCounterChangeMark() }
            let afterNewMark = f.transaction { $0.messageCounterChanged(key, since: newMark) }
            return [before, afterKey, afterOther, afterNewMark]
        case "mci-touch-moves-version-only":
            reset(100, 3)
            let beforeVer = f.transaction { $0.getMessageCounterVersion(key) }
            let statsBefore = f.transaction { $0.getMessageCounterStats(key) }
            let mark = f.transaction { $0.messageCounterChangeMark() }
            f.transaction { $0.touchMessageCounter(key) }
            let afterVer = f.transaction { $0.getMessageCounterVersion(key) }
            let statsAfter = f.transaction { $0.getMessageCounterStats(key) }
            let holesAfter = f.transaction { $0.getMessageCounterHoles(key) }
            let changed = f.transaction { $0.messageCounterChanged(key, since: mark) }
            return [beforeVer != nil, beforeVer != afterVer, statsAfter == statsBefore, p2cHolesJson(holesAfter), changed]
        case "mci-change-in-checking-tx-not-seen":
            reset(100, 3)
            let mark = f.transaction { $0.messageCounterChangeMark() }
            let seenInside = f.transaction { tx -> Bool in
                tx.setUnstoredMessageCounterMembership(key, id: 120, isMember: true)
                return tx.messageCounterChanged(key, since: mark)
            }
            let seenAfter = f.transaction { $0.messageCounterChanged(key, since: mark) }
            return [seenInside, seenAfter]
        case "mci-version-moves-with-membership-not-confirmation":
            reset(100, 3)
            let afterReset = f.transaction { $0.getMessageCounterVersion(key) }
            setMember(120, true)
            let afterMember = f.transaction { $0.getMessageCounterVersion(key) }
            f.transaction { $0.setMessageCounterConfirmed(key, confirmed: false) }
            let afterConfirm = f.transaction { $0.getMessageCounterVersion(key) }
            return [afterReset != nil, afterMember != afterReset, afterConfirm == afterMember]
        case "mci-member-stops-counts-minus-one":
            reset(100, 3)
            setMember(120, true)
            setMember(120, false)
            let s = f.transaction { $0.getMessageCounterStats(key) }
            return [s?.count as Any, s?.lowest as Any]
        case "mci-unknown-non-member-with-counted-unconfirms":
            reset(100, 3)
            setMember(60, false)
            let s = f.transaction { $0.getMessageCounterStats(key) }
            return [s?.confirmed as Any, s?.count as Any]
        case "mci-unknown-non-member-nothing-uncounted-stays-confirmed":
            f.transaction { tx in
                tx.resetMessageCounter(key, holeUpperBound: 100, count: 1, confirmed: true, answerMessageIds: [90])
                tx.setUnstoredMessageCounterMembership(key, id: 90, isMember: true)
            }
            setMember(60, false)
            return [p2cStatsJson(f.transaction { $0.getMessageCounterStats(key) })]
        case "mci-filling-last-hole-exact":
            reset(100, 5)
            setMember(40, true)
            f.transaction { $0.fillMessageCounterHole(key, range: 1 ... 100, memberIds: [40], count: nil) }
            let holes = f.transaction { $0.getMessageCounterHoles(key) }
            let s = f.transaction { $0.getMessageCounterStats(key) }
            return [p2cHolesJson(holes), s?.count as Any, s?.knownMembers as Any]
        case "mci-fill-with-count-confirms":
            reset(100, 5)
            setMember(40, true)
            f.transaction { $0.fillMessageCounterHole(key, range: 30 ... 100, memberIds: [40], count: 4) }
            let holes = f.transaction { $0.getMessageCounterHoles(key) }
            let s = f.transaction { $0.getMessageCounterStats(key) }
            return [p2cHolesJson(holes), p2cStatsJson(s)]
        default:
            fatalError("unknown mci op \(name)")
        }
    }
}

// MARK: - Group 6: MessageCountersReferenceTests (2)

private enum P2CCountersReference {
    struct Random {
        var state: UInt64
        mutating func next(_ bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    static func msg(peerId: PeerId, id: MessageId.Id, isMember: Bool) -> StoreMessage {
        let media: [Media] = isMember ? [P2CMedia(id: MediaId(namespace: 7, id: peerId.toInt64() &* 100_000 &+ Int64(id)), label: "counter:mention")] : []
        return p2cStoreMessage(id: MessageId(peerId: peerId, namespace: p2cNamespace, id: id), timestamp: id, media: media)
    }

    static func handle(_ name: String) -> [Any] {
        let f = P2CPostboxFixture(name: "p2c-mcr-\(name)")
        defer { f.close() }
        switch name {
        case "mcr-survive-cache-clear":
            let peerId = p2cPeerId(1)
            let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
            let first = msg(peerId: peerId, id: 120, isMember: true)
            f.transaction { tx in
                tx.resetMessageCounter(key, holeUpperBound: 100, count: 2, confirmed: true, answerMessageIds: [])
                let _ = tx.addMessages([first], location: .Random)
            }
            let before = f.transaction { $0.getMessageCounterStats(key) }
            f.postbox.clearCaches()
            let afterStats = f.transaction { $0.getMessageCounterStats(key) }
            let afterHoles = f.transaction { $0.getMessageCounterHoles(key) }
            let second = msg(peerId: peerId, id: 130, isMember: true)
            f.transaction { tx in let _ = tx.addMessages([second], location: .Random) }
            let finalCount = f.transaction { $0.getMessageCounterStats(key)?.count }
            return [p2cStatsJson(before), afterStats == before, p2cHolesJson(afterHoles), finalCount as Any]
        case "mcr-random-sessions":
            var totalSteps = 0
            var failures: [String] = []
            for seed in 1 ... 120 {
                var random = Random(state: UInt64(seed) &* 0x9E3779B97F4A7C15)
                let peerId = p2cPeerId(Int64(1000 + seed))
                let key = MessageCounterKey(peerId: peerId, threadId: nil, kind: .mention)
                var server: [MessageId.Id: Bool] = [:]
                var maxId: MessageId.Id = 0
                var stored = Set<MessageId.Id>()
                for _ in 0 ..< 10 {
                    maxId += 1
                    server[maxId] = random.next(3) == 0
                }
                func existing() -> MessageId.Id? {
                    let ids = server.keys.sorted()
                    return ids.isEmpty ? nil : ids[random.next(ids.count)]
                }
                func doReset() {
                    let top = maxId
                    let count = Int32(server.values.filter { $0 }.count)
                    let answer: StoreMessage? = server[top].map { msg(peerId: peerId, id: top, isMember: $0) }
                    f.transaction { tx in
                        tx.resetMessageCounter(key, holeUpperBound: top, count: count, confirmed: true, answerMessageIds: answer == nil ? [] : [top])
                        if let answer { let _ = tx.addMessages([answer], location: .Random) }
                    }
                    if answer != nil { stored.insert(top) }
                }
                doReset()
                for step in 0 ..< 40 {
                    switch random.next(6) {
                    case 0:
                        maxId += 1
                        let id = maxId
                        let isMember = random.next(2) == 0
                        server[id] = isMember
                        let m = msg(peerId: peerId, id: id, isMember: isMember)
                        f.transaction { tx in let _ = tx.addMessages([m], location: .Random) }
                        stored.insert(id)
                    case 1:
                        guard let id = existing() else { continue }
                        let isMember = !(server[id] ?? false)
                        server[id] = isMember
                        if stored.contains(id) {
                            let replacement = msg(peerId: peerId, id: id, isMember: isMember)
                            f.transaction { tx in
                                tx.updateMessage(MessageId(peerId: peerId, namespace: p2cNamespace, id: id), update: { current in
                                    .update(StoreMessage(id: current.id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: current.threadId, timestamp: current.timestamp, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: replacement.media))
                                })
                            }
                        } else {
                            f.transaction { tx in tx.setUnstoredMessageCounterMembership(key, id: id, isMember: isMember) }
                        }
                    case 2:
                        guard let id = existing() else { continue }
                        server.removeValue(forKey: id)
                        stored.remove(id)
                        f.transaction { tx in tx.deleteMessages([MessageId(peerId: peerId, namespace: p2cNamespace, id: id)], forEachMedia: nil) }
                    case 3:
                        doReset()
                    case 4:
                        let unstored = server.keys.filter { !stored.contains($0) }.sorted()
                        if unstored.isEmpty { continue }
                        let id = unstored[random.next(unstored.count)]
                        let m = msg(peerId: peerId, id: id, isMember: server[id]!)
                        f.transaction { tx in let _ = tx.addMessages([m], location: .Random) }
                        stored.insert(id)
                    default:
                        let lower = MessageId.Id(1 + random.next(Int(maxId)))
                        let upper = min(maxId, lower + MessageId.Id(random.next(8)))
                        let members = server.filter { $0.value && $0.key >= lower && $0.key <= upper }.keys.sorted()
                        let pageMessages = members.filter { !stored.contains($0) }.map { msg(peerId: peerId, id: $0, isMember: true) }
                        let count = Int32(server.values.filter { $0 }.count)
                        f.transaction { tx in
                            let _ = tx.addMessages(pageMessages, location: .Random)
                            tx.fillMessageCounterHole(key, range: lower ... upper, memberIds: members, count: count)
                        }
                        stored.formUnion(members)
                    }
                    totalSteps += 1
                    let (stats, holes, members) = f.transaction { tx in
                        (tx.getMessageCounterStats(key), tx.getMessageCounterHoles(key), tx.getMessageCounterMembers(key, from: Int32.min, limit: 0))
                    }
                    guard let stats else {
                        failures.append("seed \(seed) step \(step): nil stats")
                        break
                    }
                    if stats.count < stats.knownMembers { failures.append("seed \(seed) step \(step): count < known") }
                    if holes.isEmpty && stats.count != stats.knownMembers { failures.append("seed \(seed) step \(step): no holes but count != known") }
                    if Int(stats.knownMembers) != members.count { failures.append("seed \(seed) step \(step): known != members.count") }
                    if stats.lowest != members.first { failures.append("seed \(seed) step \(step): lowest mismatch") }
                    if members != members.sorted() { failures.append("seed \(seed) step \(step): members unsorted") }
                    for (lhs, rhs) in zip(holes, holes.dropFirst()) where lhs.upperBound >= rhs.lowerBound {
                        failures.append("seed \(seed) step \(step): holes overlap")
                    }
                    let serverMembers = server.filter { $0.value }.keys.sorted()
                    if stats.confirmed && Int(stats.count) != serverMembers.count {
                        failures.append("seed \(seed) step \(step): confirmed count mismatch")
                    }
                    if !Set(members).isSubset(of: Set(serverMembers)) {
                        failures.append("seed \(seed) step \(step): extra member")
                    }
                    for id in 1 ... max(maxId, 1) where !holes.contains(where: { $0.contains(id) }) {
                        if members.contains(id) != (server[id] ?? false) {
                            failures.append("seed \(seed) step \(step): outside hole mismatch id \(id)")
                        }
                    }
                    if !failures.isEmpty { break }
                }
                if !failures.isEmpty { break }
            }
            return [totalSteps, totalSteps > 120 * 30, failures]
        default:
            fatalError("unknown mcr op \(name)")
        }
    }
}

// MARK: - Group 7: MessageHistoryReadStateTableTests (9)

private enum P2CReadStateTable {
    static let peer = p2cPeerId(200)

    static func index(_ id: Int32) -> MessageIndex {
        MessageIndex(id: MessageId(peerId: peer, namespace: p2cNamespace, id: id), timestamp: 1000 + id)
    }

    static func setUnreadCount(_ f: P2CTableFixture, _ count: Int32) {
        f.transaction { _, _ in
            let _ = f.readStateTable.resetStates(peer, namespaces: [p2cNamespace: .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 10, count: count, markedUnread: false)])
        }
    }

    static func setServerTopUnstored(_ f: P2CTableFixture, count: Int32) {
        f.transaction { _, _ in
            let _ = f.readStateTable.resetStates(peer, namespaces: [p2cNamespace: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 0, maxKnownId: 12, count: count, markedUnread: false)])
        }
    }

    static func storedUnreadCount(_ f: P2CTableFixture) -> Int32? {
        var count: Int32?
        f.queue.sync {
            f.readStateTable.clearMemoryCache()
            count = f.readStateTable.getCombinedState(peer)?.states.first(where: { $0.0 == p2cNamespace })?.1.count
        }
        return count
    }

    static func handle(_ name: String) -> [Any] {
        let f = P2CTableFixture(name: "p2c-rst-\(name)")
        defer { f.close() }
        switch name {
        case "rst-delete-more-unread":
            setUnreadCount(f, 2)
            let (state, invalidate) = f.transaction { _, _ in
                f.readStateTable.deleteMessages(peer, indices: (1 ... 5).map(index), incomingStatsInIndices: { _, _, indices in (indices.count, false) })
            }
            return [invalidate, state?.states.first?.1.count as Any, storedUnreadCount(f) as Any]
        case "rst-delete-fewer-unread":
            setUnreadCount(f, 7)
            let (state, invalidate) = f.transaction { _, _ in
                f.readStateTable.deleteMessages(peer, indices: (1 ... 5).map(index), incomingStatsInIndices: { _, _, indices in (indices.count, false) })
            }
            return [invalidate, state?.states.first?.1.count as Any, storedUnreadCount(f) as Any]
        case "rst-interactive-past-stored-at-server-top":
            setServerTopUnstored(f, count: 2)
            let (state, holes) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 12), incomingStatsInRange: { _, _, _ in (1, false) }, topMessageId: (11, false), interactive: true)
            }
            return [state?.states.first?.1.count as Any, p2cReadStateJson(state?.states.first?.1), holes, storedUnreadCount(f) as Any]
        case "rst-interactive-past-stored-short-of-server":
            setServerTopUnstored(f, count: 3)
            let (state, _) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 11), incomingStatsInRange: { _, _, _ in (1, false) }, topMessageId: (9, false), interactive: true)
            }
            return [state?.states.first?.1.count as Any]
        case "rst-interactive-below-mark":
            f.transaction { _, _ in
                let _ = f.readStateTable.resetStates(peer, namespaces: [p2cNamespace: .idBased(maxIncomingReadId: 14, maxOutgoingReadId: 0, maxKnownId: 12, count: 1, markedUnread: false)])
            }
            let (state, _) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 13), incomingStatsInRange: { _, _, _ in (0, false) }, topMessageId: (11, false), interactive: true)
            }
            return [state == nil, storedUnreadCount(f) as Any]
        case "rst-server-read-past-stored-top":
            setServerTopUnstored(f, count: 2)
            let (state, holes) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 12), incomingStatsInRange: { _, _, _ in (1, false) }, topMessageId: (11, false))
            }
            return [state?.states.first?.1.count as Any, holes]
        case "rst-remove-more-unread-schedules-validation":
            let messages = (1 ... 5).map { id in
                p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: id), timestamp: 1000 + id, text: "m\(id)", flags: [.Incoming])
            }
            setUnreadCount(f, 0)
            let addOps = f.addMessages(messages)
            setUnreadCount(f, 2)
            let removeOps = f.removeMessages(messages.map { $0.index!.id })
            return [p2cSyncOpJson(addOps.updatedPeerReadStateOperations[peer] ?? nil), storedUnreadCount(f) as Any, p2cSyncOpJson(removeOps.updatedPeerReadStateOperations[peer] ?? nil)]
        case "rst-older-incoming-never-lowers-mark":
            f.transaction { _, _ in
                let _ = f.readStateTable.resetStates(peer, namespaces: [p2cNamespace: .idBased(maxIncomingReadId: 25, maxOutgoingReadId: 0, maxKnownId: 30, count: 1, markedUnread: false)])
            }
            let (state, _) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 23), incomingStatsInRange: { _, _, _ in (0, false) }, topMessageId: (30, true))
            }
            guard case let .idBased(maxIncomingReadId, _, _, count, _)? = state?.states.first(where: { $0.0 == p2cNamespace })?.1 else {
                return [NSNull(), NSNull()]
            }
            return [maxIncomingReadId, count]
        case "rst-read-over-maximal-mark":
            f.transaction { _, _ in
                let _ = f.readStateTable.resetStates(peer, namespaces: [p2cNamespace: .idBased(maxIncomingReadId: Int32.max, maxOutgoingReadId: 0, maxKnownId: 30, count: 2, markedUnread: true)])
            }
            let (state, holes) = f.transaction { _, _ in
                f.readStateTable.applyIncomingMaxReadId(MessageId(peerId: peer, namespace: p2cNamespace, id: 30), incomingStatsInRange: { _, _, _ in (0, false) }, topMessageId: (30, false), interactive: true)
            }
            return [p2cReadStateJson(state?.states.first?.1), holes, storedUnreadCount(f) as Any]
        default:
            fatalError("unknown rst op \(name)")
        }
    }
}

// MARK: - Group 8: NonMemberChannelReadStateTests (6)

private enum P2CNonMemberChannel {
    static let channel = FixturePeer(id: p2cPeerId(910), title: "channel")
    static let nonMemberState: PeerReadState = .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 1, maxKnownId: Int32.max - 1, count: 0, markedUnread: false)
    static let legacyResetState: PeerReadState = .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 1, count: 0, markedUnread: false)

    static func msg(_ id: Int32) -> StoreMessage {
        StoreMessage(id: MessageId(peerId: channel.id, namespace: p2cNamespace, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1000 + id, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "post \(id)", attributes: [], media: [])
    }

    static func install(_ f: P2CPostboxFixture, _ state: PeerReadState) {
        f.transaction { tx in
            tx.updatePeersInternal([channel], update: { _, updated in updated })
            tx.resetIncomingReadStates([channel.id: [p2cNamespace: state]])
        }
    }

    static func store(_ f: P2CPostboxFixture, _ ids: ClosedRange<Int32>, location: AddMessagesLocation) {
        f.transaction { tx in let _ = tx.addMessages(ids.map(msg), location: location) }
    }

    static func openHistoryWithoutHoles(_ f: P2CPostboxFixture) -> MessageHistoryView {
        f.transaction { tx in
            tx.closeHistoryRange(peerId: channel.id, threadId: nil, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop)
        }
        return f.observeHistory(peerId: channel.id, additionalData: []).waitForValues(count: 1).last!
    }

    static func handle(_ name: String) -> [Any] {
        let f = P2CPostboxFixture(name: "p2c-nmc-\(name)")
        defer { f.close() }
        switch name {
        case "nmc-posts-non-member-not-counted":
            install(f, nonMemberState)
            store(f, 2 ... 6, location: .Random)
            store(f, 7 ... 9, location: .UpperHistoryBlock)
            return [f.transaction { $0.getCombinedPeerReadState(channel.id)?.count } as Any]
        case "nmc-posts-legacy-reset-counted":
            install(f, legacyResetState)
            store(f, 2 ... 6, location: .Random)
            store(f, 7 ... 9, location: .UpperHistoryBlock)
            return [f.transaction { $0.getCombinedPeerReadState(channel.id)?.count } as Any]
        case "nmc-history-view-non-member":
            install(f, nonMemberState)
            store(f, 2 ... 6, location: .Random)
            let view = openHistoryWithoutHoles(f)
            return [view.entries.count, view.maxReadIndex == nil]
        case "nmc-history-view-legacy-reset":
            install(f, legacyResetState)
            store(f, 2 ... 6, location: .Random)
            let view = openHistoryWithoutHoles(f)
            return [view.entries.count, view.maxReadIndex != nil]
        case "nmc-interactive-read-schedules-push":
            install(f, nonMemberState)
            store(f, 2 ... 4, location: .Random)
            let ops = f.observe(f.postbox.synchronizePeerReadStatesView() |> map { $0.operations })
            let initialNil = ops.waitForValues(count: 1).last?[channel.id] == nil
            f.transaction { tx in
                let _ = tx.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: channel.id, namespace: p2cNamespace, id: 4), timestamp: 1004))
            }
            let afterOp = ops.waitForValues(count: 2).last?[channel.id]
            return [initialNil, p2cSyncOpJson(afterOp)]
        case "nmc-server-reset-replaces":
            install(f, nonMemberState)
            store(f, 2 ... 6, location: .Random)
            let server: PeerReadState = .idBased(maxIncomingReadId: 0, maxOutgoingReadId: 0, maxKnownId: 6, count: 5, markedUnread: false)
            f.transaction { tx in tx.resetIncomingReadStates([channel.id: [p2cNamespace: server]]) }
            let stateAfter = f.transaction { tx in tx.getPeerReadStates(channel.id)?.first(where: { $0.0 == p2cNamespace })?.1 }
            store(f, 7 ... 7, location: .UpperHistoryBlock)
            let unreadAfter = f.transaction { $0.getCombinedPeerReadState(channel.id)?.count }
            return [p2cReadStateJson(stateAfter), stateAfter == server, unreadAfter as Any]
        default:
            fatalError("unknown nmc op \(name)")
        }
    }
}

// MARK: - Group 11: ThreadTagHoleSpacesTests (6)

private enum P2CThreadTagHoles {
    static let peer = p2cPeerId(1)
    static let tagA = MessageTags(rawValue: 1)
    static let tagB = MessageTags(rawValue: 2)
    static let tagC = MessageTags(rawValue: 4)

    static func seed(holeTags: Set<MessageTags>) -> SeedConfiguration {
        p2cMakeSeed(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2cNamespace]],
            holeTags: holeTags,
            threadHoles: true
        )
    }

    static func holes(_ f: P2CPostboxFixture, _ threadId: Int64, _ space: MessageHistoryHoleSpace) -> IndexSet {
        f.transaction { $0.getHoles(peerId: peer, threadId: threadId, namespace: p2cNamespace, space: space, in: 1 ... 100) }
    }

    static func seeded(_ f: P2CPostboxFixture, _ threadId: Int64, _ tag: MessageTags) -> Bool {
        f.transaction { $0.isThreadTagHoleSpaceSeeded(peerId: peer, threadId: threadId, tag: tag) }
    }

    static func clearThread(_ f: P2CPostboxFixture, _ threadId: Int64) {
        f.transaction { $0.closeHistoryRange(peerId: peer, threadId: threadId, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop) }
    }

    static func handle(_ name: String) -> [Any] {
        switch name {
        case "tths-seeded-at-first-read":
            let f = P2CPostboxFixture(name: "p2c-tths-1", seedConfiguration: seed(holeTags: [tagA, tagB, tagC]))
            defer { f.close() }
            return [
                p2cFormatIndexSet(holes(f, 5, .everywhere)),
                seeded(f, 5, tagA),
                p2cFormatIndexSet(holes(f, 5, .tag(tagA))),
                seeded(f, 5, tagA),
                seeded(f, 5, tagB)
            ]
        case "tths-thread-hole-reaches-only-seeded":
            let f = P2CPostboxFixture(name: "p2c-tths-2", seedConfiguration: seed(holeTags: [tagA, tagB, tagC]))
            defer { f.close() }
            let _ = holes(f, 5, .tag(tagA))
            clearThread(f, 5)
            let clearedA = p2cFormatIndexSet(holes(f, 5, .tag(tagA)))
            f.transaction { tx in
                tx.addHole(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .everywhere, range: 10 ... 20)
                tx.closeHistoryRange(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .everywhere, range: 12 ... 14)
            }
            return [
                clearedA,
                p2cFormatIndexSet(holes(f, 5, .everywhere)),
                p2cFormatIndexSet(holes(f, 5, .tag(tagA))),
                seeded(f, 5, tagB),
                p2cFormatIndexSet(holes(f, 5, .tag(tagB)))
            ]
        case "tths-out-of-order-holes-only-seeded":
            let f = P2CPostboxFixture(name: "p2c-tths-3", seedConfiguration: seed(holeTags: [tagA, tagB, tagC]))
            defer { f.close() }
            let _ = holes(f, 5, .tag(tagB))
            let _ = holes(f, 5, .tag(tagC))
            clearThread(f, 5)
            let tags = tagA.union(tagB)
            f.transaction { tx in
                tx.setMessageHistoryAnchor(peerId: peer, namespace: p2cNamespace, anchor: .id(10))
                let m = p2cStoreMessage(id: MessageId(peerId: peer, namespace: p2cNamespace, id: 30), timestamp: 30, tags: tags, threadId: 5)
                let _ = tx.addMessages([m], location: .Random)
            }
            return [
                p2cFormatIndexSet(holes(f, 5, .everywhere)),
                p2cFormatIndexSet(holes(f, 5, .tag(tagB))),
                p2cFormatIndexSet(holes(f, 5, .tag(tagC))),
                seeded(f, 5, tagA),
                p2cFormatIndexSet(holes(f, 5, .tag(tagA)))
            ]
        case "tths-gap-reaches-only-seeded":
            let f = P2CPostboxFixture(name: "p2c-tths-4", seedConfiguration: seed(holeTags: [tagA, tagB, tagC]))
            defer { f.close() }
            let _ = holes(f, 5, .tag(tagA))
            clearThread(f, 5)
            f.transaction { tx in
                tx.addHoleInEverySpace(peerId: peer, namespace: p2cNamespace, range: 10 ... 20)
            }
            return [
                p2cFormatIndexSet(holes(f, 5, .everywhere)),
                p2cFormatIndexSet(holes(f, 5, .tag(tagA))),
                seeded(f, 5, tagB)
            ]
        case "tths-write-naming-tag-seeds-first":
            let f = P2CPostboxFixture(name: "p2c-tths-5", seedConfiguration: seed(holeTags: [tagA, tagB, tagC]))
            defer { f.close() }
            let firstOwn = p2cFormatIndexSet(holes(f, 5, .everywhere))
            let seededABefore = seeded(f, 5, tagA)
            f.transaction { tx in
                tx.closeHistoryRange(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .tag(tagA), range: 1 ... 50)
                tx.addHole(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .tag(tagB), range: 60 ... 70)
            }
            return [
                firstOwn,
                seededABefore,
                seeded(f, 5, tagA),
                p2cFormatIndexSet(holes(f, 5, .tag(tagA))),
                seeded(f, 5, tagB),
                p2cFormatIndexSet(holes(f, 5, .tag(tagB)))
            ]
        case "tths-seeded-once-upgrade-reopen":
            let f = P2CPostboxFixture(name: "p2c-tths-6", seedConfiguration: seed(holeTags: []))
            defer { f.close() }
            let h0 = p2cFormatIndexSet(holes(f, 5, .everywhere))
            f.reopen(seedConfiguration: seed(holeTags: [tagA, tagB]))
            let h1 = p2cFormatIndexSet(holes(f, 5, .everywhere))
            let seededA1 = seeded(f, 5, tagA)
            let hA1 = p2cFormatIndexSet(holes(f, 5, .tag(tagA)))
            f.transaction { tx in
                tx.closeHistoryRange(peerId: peer, threadId: 5, namespace: p2cNamespace, space: .tag(tagA), range: 1 ... 100)
            }
            let hA2 = p2cFormatIndexSet(holes(f, 5, .tag(tagA)))
            f.reopen()
            let hA3 = p2cFormatIndexSet(holes(f, 5, .tag(tagA)))
            return [h0, h1, seededA1, hA1, hA2, hA3]
        default:
            fatalError("unknown tths op \(name)")
        }
    }
}

// MARK: - Group 10: ProvedIndexTrustedRowsTests (8) + Exact Mirror of Model/IndexAbs.lean

private enum P2CTrustedRows {
    static let tagBits: [UInt32] = [1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384]
    static let hTags: [UInt64] = tagBits.map(UInt64.init)
    static let topU64: UInt64 = UInt64(p2cTop)
    static let thread: Int64 = 11
    static let farThread: Int64 = (1 << 40) + 3
    static let customA = "a"
    static let customB = "b"

    struct ModelSpace: Equatable, Hashable {
        var thread: UInt64
        var tag: UInt64
        var custom: UInt64

        static let main = ModelSpace(thread: 0, tag: 0, custom: 0)
        var isMain: Bool { thread == 0 && tag == 0 && custom == 0 }
        var isCustom: Bool { custom > 0 }
        var hasThread: Bool { thread != 0 || custom != 0 }
        var threadTag: Bool { hasThread && tag != 0 }
        var text: String { "\(thread)/\(tag)/\(custom)" }
    }

    struct ThreadKey: Equatable, Hashable {
        var thread: UInt64
        var custom: UInt64
    }

    struct HoleMsg {
        var id: UInt64
        var thread: UInt64
        var tags: UInt64
        var custom: [UInt64]

        func threads() -> [ThreadKey] {
            var out: [ThreadKey] = []
            if thread != 0 { out.append(ThreadKey(thread: thread, custom: 0)) }
            for c in custom {
                out.append(ThreadKey(thread: 0, custom: c + 1))
                if thread != 0 { out.append(ThreadKey(thread: thread, custom: c + 1)) }
            }
            return out
        }

        func tagList() -> [UInt64] {
            hTags.filter { (tags & $0) != 0 }
        }

        func spaces() -> [ModelSpace] {
            let ts = tagList()
            var out: [ModelSpace] = [.main]
            for tk in threads() {
                out.append(ModelSpace(thread: tk.thread, tag: 0, custom: tk.custom))
                for t in ts {
                    out.append(ModelSpace(thread: tk.thread, tag: t, custom: tk.custom))
                }
            }
            for t in ts {
                out.append(ModelSpace(thread: 0, tag: t, custom: 0))
            }
            return out
        }
    }

    struct AbsSpace {
        var space: ModelSpace
        var holes: [(UInt64, UInt64)]
    }

    struct AbsMark {
        var thread: ThreadKey
        var mark: UInt64
    }

    struct AbsStore {
        var msgs: [HoleMsg]
        var anchor: UInt64?
        var main: [(UInt64, UInt64)]
        var spaces: [AbsSpace]
        var marks: [AbsMark]

        func toHStore() -> HStore {
            HStore(
                stored: msgs.map { $0.id },
                holes: main,
                synced: anchor,
                spaceHoles: spaces.map { ($0.space, $0.holes) },
                marks: marks.map { ($0.thread, $0.mark) }
            )
        }

        func msgOf(_ batch: [HoleMsg], _ id: UInt64) -> HoleMsg? {
            if let m = batch.first(where: { $0.id == id }) { return m }
            if let m = msgs.first(where: { $0.id == id }) { return m }
            return nil
        }
    }

    static let tagSpaces: [ModelSpace] = hTags.map { ModelSpace(thread: 0, tag: $0, custom: 0) }
    static func threadTagSpaces(_ tk: ThreadKey) -> [ModelSpace] {
        hTags.map { ModelSpace(thread: tk.thread, tag: $0, custom: tk.custom) }
    }
    static func threadSpaces(_ tk: ThreadKey) -> [ModelSpace] {
        [ModelSpace(thread: tk.thread, tag: 0, custom: tk.custom)] + threadTagSpaces(tk)
    }

    static func subtractRange(_ holes: [(UInt64, UInt64)], _ a: UInt64, _ b: UInt64) -> [(UInt64, UInt64)] {
        var out: [(UInt64, UInt64)] = []
        out.reserveCapacity(holes.count)
        for h in holes {
            if h.1 < a || b < h.0 {
                out.append(h)
            } else {
                if h.0 < a { out.append((h.0, a - 1)) }
                if b < h.1 { out.append((b + 1, h.1)) }
            }
        }
        return out
    }

    static func uncovered(_ holes: [(UInt64, UInt64)], _ lo: UInt64, _ hi: UInt64) -> [(UInt64, UInt64)] {
        guard lo <= hi else { return [] }
        var acc: [(UInt64, UInt64)] = [(lo, hi)]
        for h in holes {
            acc = subtractRange(acc, h.0, h.1)
            if acc.isEmpty { break }
        }
        return acc
    }

    static func lowestHoledAbove(_ holes: [(UInt64, UInt64)], _ a: UInt64) -> UInt64? {
        var acc: UInt64? = nil
        for h in holes {
            if h.0 <= h.1 && a < h.1 {
                let l = max(h.0, a + 1)
                acc = acc.map { min($0, l) } ?? l
            }
        }
        return acc
    }

    static func normRanges(_ l: [(UInt64, UInt64)]) -> [(UInt64, UInt64)] {
        let sorted = l.filter { $0.0 <= $0.1 }.sorted { $0.0 < $1.0 }
        var acc: [(UInt64, UInt64)] = []
        for r in sorted {
            if let last = acc.last, r.0 <= last.1 + 1 {
                acc[acc.count - 1] = (last.0, max(last.1, r.1))
            } else {
                acc.append(r)
            }
        }
        return acc
    }

    static func sortedNats(_ l: [UInt64]) -> [UInt64] {
        var s = l.sorted()
        var out: [UInt64] = []
        for v in s where out.last != v { out.append(v) }
        s.removeAll()
        return out
    }

    static func sortedStrings(_ l: [String]) -> [String] {
        let s = l.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var out: [String] = []
        for v in s where out.last != v { out.append(v) }
        return out
    }

    static func rangesText(_ l: [(UInt64, UInt64)]) -> String {
        "[" + normRanges(l).map { $0.0 == $0.1 ? "\($0.0)" : "\($0.0)-\($0.1)" }.joined(separator: ",") + "]"
    }

    static func optText(_ v: UInt64?) -> String { v.map(String.init) ?? "-" }
    static func natsText(_ l: [UInt64]) -> String { "[" + l.map(String.init).joined(separator: ",") + "]" }

    static func itemText(_ i: SyncIndexItem) -> String {
        "\(i.id):\(i.stored):\(i.thread):\(natsText(sortedNats(i.tags))):\(natsText(sortedNats(i.custom)))"
    }

    static func threadsText(_ l: [SyncIndexThreadMark]) -> String {
        "[" + sortedStrings(l.map { "\($0.thread)/\($0.custom):\($0.mark)" }).joined(separator: ",") + "]"
    }

    static func storeViewText(_ v: SyncIndexStoreView, anchorFacts: Bool, batchFacts: Bool) -> String {
        var s = "anchor=\(optText(v.anchor))"
        if anchorFacts { s += " newest=\(optText(v.newest)) aboveAnchor=\(optText(v.lowestAboveAnchor))" }
        if batchFacts { s += " aboveBatch=\(optText(v.lowestAboveBatch)) threads=\(threadsText(v.threads))" }
        s += " items=[" + v.items.map(itemText).joined(separator: ",") + "]"
        return s
    }

    static func fillReadText(_ v: SyncIndexFillRead) -> String {
        let floor = max(max(v.anchor ?? 0, v.spaceNewest ?? 0), v.mark)
        return "anchor=\(optText(v.anchor)) newest=\(optText(v.newest)) aboveAnchor=\(optText(v.lowestAboveAnchor)) space=\(v.space.thread)/\(v.space.tag)/\(v.space.custom) floor=\(floor) mark=\(v.mark) closed=\(v.closed.lo)-\(v.closed.hi) items=[" + v.items.map(itemText).joined(separator: ",") + "]"
    }

    static func anchorViewText(_ v: SyncIndexAnchorView) -> String {
        "anchor=\(optText(v.anchor)) newest=\(optText(v.newest)) above=\(optText(v.lowestAbove))"
    }

    static func markReadText(_ v: SyncIndexMarkRead) -> String {
        "anchor=\(optText(v.anchor)) mark=\(v.mark) closed=\(rangesText(v.closed.map { ($0.lo, $0.hi) })) holes=\(rangesText(v.holes.map { ($0.lo, $0.hi) }))"
    }

    static func startViewText(_ v: SyncIndexStartView) -> String {
        "spaces=[" + sortedStrings(v.spaces.map { "\($0.thread)/\($0.tag)/\($0.custom)" }).joined(separator: ",") + "]"
    }

    static func clearViewText(_ v: SyncIndexClearView) -> String {
        let sortedItems = v.items.sorted { $0.id < $1.id }
        return "anchor=\(optText(v.anchor)) newest=\(optText(v.newest)) threads=\(threadsText(v.threads)) items=[" + sortedItems.map(itemText).joined(separator: ",") + "]"
    }

    struct HStore {
        var stored: [UInt64]
        var holes: [(UInt64, UInt64)]
        var synced: UInt64?
        var spaceHoles: [(ModelSpace, [(UInt64, UInt64)])]
        var marks: [(ThreadKey, UInt64)]

        func holesIn(_ sp: ModelSpace) -> [(UInt64, UInt64)] {
            if sp.isMain { return holes }
            return spaceHoles.first(where: { $0.0 == sp })?.1 ?? [(UInt64(1), topU64)]
        }

        func withHolesIn(_ sp: ModelSpace, _ l: [(UInt64, UInt64)]) -> HStore {
            var copy = self
            if sp.isMain {
                copy.holes = l
            } else if let idx = copy.spaceHoles.firstIndex(where: { $0.0 == sp }) {
                copy.spaceHoles[idx] = (sp, l)
            } else {
                copy.spaceHoles.append((sp, l))
            }
            return copy
        }

        func seeded(_ sp: ModelSpace) -> Bool {
            spaceHoles.contains(where: { $0.0 == sp })
        }

        func reaches(_ sp: ModelSpace) -> Bool {
            !sp.threadTag || seeded(sp)
        }

        func addIn(_ sp: ModelSpace, _ lo: UInt64, _ hi: UInt64) -> HStore {
            let cur = holesIn(sp)
            return withHolesIn(sp, cur + uncovered(cur, lo, hi))
        }

        func removeIn(_ sp: ModelSpace, _ lo: UInt64, _ hi: UInt64) -> HStore {
            withHolesIn(sp, subtractRange(holesIn(sp), lo, hi))
        }

        func addFanIn(_ sp: ModelSpace, _ lo: UInt64, _ hi: UInt64) -> HStore {
            reaches(sp) ? addIn(sp, lo, hi) : self
        }

        func removeFanIn(_ sp: ModelSpace, _ lo: UInt64, _ hi: UInt64) -> HStore {
            reaches(sp) ? removeIn(sp, lo, hi) : self
        }

        func addAllIn(_ sps: [ModelSpace], _ lo: UInt64, _ hi: UInt64) -> HStore {
            sps.reduce(self) { $0.addIn($1, lo, hi) }
        }

        func addFanAllIn(_ sps: [ModelSpace], _ lo: UInt64, _ hi: UInt64) -> HStore {
            sps.reduce(self) { $0.addFanIn($1, lo, hi) }
        }

        func removeFanAllIn(_ sps: [ModelSpace], _ lo: UInt64, _ hi: UInt64) -> HStore {
            sps.reduce(self) { $0.removeFanIn($1, lo, hi) }
        }

        func removeTags(_ lo: UInt64, _ hi: UInt64) -> HStore {
            tagSpaces.reduce(self) { $0.removeIn($1, lo, hi) }
        }

        func markOf(_ tk: ThreadKey) -> UInt64 {
            marks.first(where: { $0.0 == tk })?.1 ?? 0
        }

        func markIn(_ sp: ModelSpace) -> UInt64 {
            sp.hasThread && sp.tag == 0 ? markOf(ThreadKey(thread: sp.thread, custom: sp.custom)) : 0
        }

        func writtenThreads() -> [ThreadKey] {
            spaceHoles.compactMap { $0.0.hasThread ? ThreadKey(thread: $0.0.thread, custom: $0.0.custom) : nil }
        }

        func threadMarks() -> [SyncIndexThreadMark] {
            writtenThreads().map { SyncIndexThreadMark(thread: $0.thread, mark: markOf($0), custom: $0.custom) }
        }

        func apply(_ prim: SyncIndexPrim) -> HStore {
            switch prim {
            case let .add(sp, lo, hi):
                return addFanIn(ModelSpace(thread: sp.thread, tag: sp.tag, custom: sp.custom), lo, hi)
            case let .addIn(sp, lo, hi):
                return addIn(ModelSpace(thread: sp.thread, tag: sp.tag, custom: sp.custom), lo, hi)
            case let .addEverywhere(lo, hi):
                return addIn(.main, lo, hi).addAllIn(tagSpaces, lo, hi)
            case let .addThreadEverywhere(th, cu, lo, hi):
                return addFanAllIn(threadSpaces(ThreadKey(thread: th, custom: cu)), lo, hi)
            case let .addThreadTags(th, cu, lo, hi):
                return addFanAllIn(threadTagSpaces(ThreadKey(thread: th, custom: cu)), lo, hi)
            case let .removeEverywhere(lo, hi):
                return removeIn(.main, lo, hi).removeTags(lo, hi)
            case let .removeThreadEverywhere(th, cu, lo, hi):
                return removeFanAllIn(threadSpaces(ThreadKey(thread: th, custom: cu)), lo, hi)
            case let .removeIn(sp, lo, hi):
                return removeIn(ModelSpace(thread: sp.thread, tag: sp.tag, custom: sp.custom), lo, hi)
            case let .removeWritten(lo, hi):
                var copy = self
                copy.spaceHoles = copy.spaceHoles.map { ($0.0, $0.0.isCustom ? $0.1 : subtractRange($0.1, lo, hi)) }
                return copy
            case let .setAnchor(a):
                var copy = self
                copy.synced = a
                return copy
            case let .setMark(th, mk):
                var copy = self
                let key = ThreadKey(thread: th, custom: 0)
                copy.marks = [(key, mk)] + copy.marks.filter { $0.0 != key }
                return copy
            case let .noteStored(id):
                var copy = self
                copy.stored.append(id)
                return copy
            case let .noteDeleted(id):
                var copy = self
                copy.stored = copy.stored.filter { $0 != id }
                return copy
            case .noteCleared:
                var copy = self
                copy.stored = []
                return copy
            case let .dropMarks(th):
                var copy = self
                if th == 0 {
                    copy.marks = []
                } else {
                    let key = ThreadKey(thread: th, custom: 0)
                    copy.marks = copy.marks.filter { $0.0 != key }
                }
                return copy
            }
        }

        func absText() -> String {
            let fullNorm: [(UInt64, UInt64)] = [(1, topU64)]
            let spStrings = sortedStrings(spaceHoles.compactMap { entry -> String? in
                let norm = normRanges(entry.1)
                if norm.count == 1 && norm[0].0 == fullNorm[0].0 && norm[0].1 == fullNorm[0].1 { return nil }
                return " \(entry.0.text)=\(rangesText(entry.1))"
            })
            let mkStrings = sortedStrings(marks.filter { $0.1 != 0 }.map { "\($0.0.thread):\($0.1)" })
            return "stored=\(natsText(sortedNats(stored))) anchor=\(optText(synced)) main=\(rangesText(holes))" + spStrings.joined() + " marks=[\(mkStrings.joined(separator: ","))]"
        }
    }

    static func item(_ s: HStore, _ a: AbsStore, _ batch: [HoleMsg], _ id: UInt64) -> SyncIndexItem {
        let m = a.msgOf(batch, id)
        return SyncIndexItem(
            id: id,
            stored: s.stored.contains(id),
            thread: m?.thread ?? 0,
            tags: m?.tagList() ?? [],
            custom: m?.custom ?? []
        )
    }

    static func absStoreText(_ a: AbsStore) -> String { a.toHStore().absText() }
    static func absApplyText(_ a: AbsStore, _ p: SyncIndexPrim) -> String { a.toHStore().apply(p).absText() }

    static func absRaiseViewText(_ a: AbsStore) -> String {
        let s = a.toHStore()
        return anchorViewText(SyncIndexAnchorView(anchor: s.synced, newest: s.stored.max(), lowestAbove: s.synced.flatMap { lowestHoledAbove(s.holes, $0) }))
    }

    static func absAnchorViewText(_ a: AbsStore, _ x: UInt64) -> String {
        let s = a.toHStore()
        return anchorViewText(SyncIndexAnchorView(anchor: s.synced, newest: s.stored.max(), lowestAbove: lowestHoledAbove(s.holes, x)))
    }

    static func absStoreViewText(_ a: AbsStore, _ batch: [HoleMsg], anchorFacts: Bool, batchFacts: Bool) -> String {
        let s = a.toHStore()
        let ids = batch.map { $0.id }
        let v = SyncIndexStoreView(
            anchor: s.synced,
            newest: s.stored.max(),
            lowestAboveAnchor: s.synced.flatMap { lowestHoledAbove(s.holes, $0) },
            lowestAboveBatch: ids.max().flatMap { lowestHoledAbove(s.holes, $0) },
            threads: s.synced == nil ? s.threadMarks() : [],
            items: ids.map { item(s, a, batch, $0) }
        )
        return storeViewText(v, anchorFacts: anchorFacts, batchFacts: batchFacts)
    }

    static func absMarkViewText(_ a: AbsStore, _ th: UInt64, _ closed: [(UInt64, UInt64)]) -> String {
        let s = a.toHStore()
        let tk = ThreadKey(thread: th, custom: 0)
        let v = SyncIndexMarkRead(
            anchor: s.synced,
            mark: s.markOf(tk),
            closed: closed.map { SyncIndexIdRange(lo: $0.0, hi: $0.1) },
            holes: s.holesIn(ModelSpace(thread: th, tag: 0, custom: 0)).map { SyncIndexIdRange(lo: $0.0, hi: $0.1) }
        )
        return markReadText(v)
    }

    static func absFillViewText(_ a: AbsStore, _ sp: SyncIndexSpace, _ page: [HoleMsg], _ closed: (UInt64, UInt64)) -> String {
        let s = a.toHStore()
        let msp = ModelSpace(thread: sp.thread, tag: sp.tag, custom: sp.custom)
        let spaceNewest = s.stored.filter { id in
            let spList = a.msgOf(page, id)?.spaces() ?? [.main]
            return spList.contains(msp)
        }.max()
        let v = SyncIndexFillRead(
            anchor: s.synced,
            newest: s.stored.max(),
            lowestAboveAnchor: s.synced.flatMap { lowestHoledAbove(s.holes, $0) },
            space: sp,
            spaceNewest: spaceNewest,
            mark: s.markIn(msp),
            closed: SyncIndexIdRange(lo: closed.0, hi: closed.1),
            items: page.map { item(s, a, page, $0.id) }
        )
        return fillReadText(v)
    }

    static func absStartViewText(_ a: AbsStore) -> String {
        let s = a.toHStore()
        let sps = s.spaceHoles.map { $0.0 }.filter { !$0.isCustom }.map { SyncIndexSpace(thread: $0.thread, tag: $0.tag, custom: $0.custom) }
        return startViewText(SyncIndexStartView(spaces: sps))
    }

    static func absThreadsText(_ a: AbsStore) -> String {
        threadsText(a.toHStore().threadMarks())
    }

    static func absClearViewText(_ a: AbsStore, _ th: UInt64) -> String {
        let s = a.toHStore()
        let items: [SyncIndexItem]
        if th == 0 {
            items = []
        } else {
            let target = ModelSpace(thread: th, tag: 0, custom: 0)
            let thIds = s.stored.filter { id in (a.msgOf([], id)?.spaces() ?? [.main]).contains(target) }
            items = thIds.map { item(s, a, [], $0) }
        }
        let v = SyncIndexClearView(anchor: s.synced, newest: s.stored.max(), threads: th == 0 ? s.threadMarks() : [], items: items)
        return clearViewText(v)
    }

    // MARK: - Trusted rows runner

    struct Msg {
        var id: Int32
        var thread: Int64? = nil
        var tags: UInt32 = 0
        var customs: [String] = []
    }

    struct CustomSpace: Hashable {
        var thread: Int64?
        var name: String
        var tag: UInt32?
    }

    struct Chat {
        var messages: [Msg] = []
        var main: [ClosedRange<Int32>]? = nil
        var tagHoles: [ClosedRange<Int32>] = []
        var tagOverrides: [UInt32: [ClosedRange<Int32>]] = [:]
        var threads: [Int64: [ClosedRange<Int32>]] = [:]
        var threadTags: [Int64: [UInt32: [ClosedRange<Int32>]]] = [:]
        var customs: [CustomSpace: [ClosedRange<Int32>]] = [:]
        var customIds: [String] = []
        var anchor: Int32? = nil
        var marks: [Int64: Int32] = [:]
    }

    static func holeSets(n: Int32, runs: Int) -> [[ClosedRange<Int32>]] {
        var result: [[ClosedRange<Int32>]] = [[]]
        func extend(_ current: [ClosedRange<Int32>], from: Int32) {
            guard current.count < runs, from <= n else { return }
            for lo in from ... n {
                for hi in lo ... n {
                    let next = current + [lo ... hi]
                    result.append(next)
                    extend(next, from: hi + 2)
                }
            }
        }
        extend([], from: 1)
        return result
    }

    static func subsets(n: Int32) -> [[ClosedRange<Int32>]] {
        return (0 ..< (1 << Int(n))).map { mask in
            var holes: [ClosedRange<Int32>] = []
            var id: Int32 = 1
            while id <= n {
                if mask & (1 << Int(id - 1)) != 0 {
                    var hi = id
                    while hi + 1 <= n, mask & (1 << Int(hi)) != 0 { hi += 1 }
                    holes.append(id ... hi)
                    id = hi + 1
                } else {
                    id += 1
                }
            }
            return holes
        }
    }

    static func ranges(n: UInt64) -> [(UInt64, UInt64)] {
        var result: [(UInt64, UInt64)] = []
        for lo in 1 ... n {
            for hi in lo ... n { result.append((lo, hi)) }
        }
        result.append((4, 3))
        return result
    }

    static func indexSet(_ holes: [ClosedRange<Int32>]) -> IndexSet {
        var set = IndexSet()
        for r in holes { set.insert(integersIn: Int(r.lowerBound) ... Int(r.upperBound)) }
        return set
    }

    static func toPairs(_ set: IndexSet) -> [(UInt64, UInt64)] {
        set.rangeView.map { (UInt64($0.lowerBound), UInt64($0.upperBound - 1)) }
    }

    static func toPairs(_ list: [ClosedRange<Int32>]) -> [(UInt64, UInt64)] {
        list.map { (UInt64($0.lowerBound), UInt64($0.upperBound)) }
    }

    static func storeMsg(_ peerId: PeerId, _ m: Msg) -> StoreMessage {
        p2cStoreMessage(id: MessageId(peerId: peerId, namespace: p2cNamespace, id: m.id), timestamp: m.id, tags: MessageTags(rawValue: m.tags), threadId: m.thread, customTags: m.customs)
    }

    static func holeMsg(_ m: Message, _ impl: PostboxImpl) -> HoleMsg {
        let peerNamespace = m.id.peerId.namespace
        var th: UInt64 = 0
        if let threadId = m.threadId, impl.seedConfiguration.messageThreadHoles(peerNamespace, threadId)?.contains(p2cNamespace) ?? false {
            th = UInt64(bitPattern: threadId)
        }
        var tags: UInt64 = 0
        for tag in impl.seedConfiguration.messageHoles[peerNamespace]?[p2cNamespace] ?? [] where m.tags.contains(tag) {
            tags |= UInt64(tag.rawValue)
        }
        var custom: [UInt64] = []
        if impl.seedConfiguration.messageThreadHoles(peerNamespace, nil)?.contains(p2cNamespace) ?? false {
            custom = Set(impl.seedConfiguration.customTagsFromAttributes(m.attributes).compactMap { impl.messageCustomTagIdTable.existingId(tag: $0) }.map { UInt64(max(0, $0)) }).sorted()
        }
        return HoleMsg(id: UInt64(max(0, m.id.id)), thread: th, tags: tags, custom: custom)
    }

    static func holeMsg(_ m: Msg, _ impl: PostboxImpl) -> HoleMsg {
        let custom = Set(m.customs.compactMap { impl.messageCustomTagIdTable.existingId(tag: P2CCustomTagsAttribute.tag($0)) }.map { UInt64(max(0, $0)) }).sorted()
        let holeTags = tagBits.reduce(UInt64(0)) { $0 | UInt64($1) }
        return HoleMsg(id: UInt64(m.id), thread: m.thread.map { UInt64(bitPattern: $0) } ?? 0, tags: UInt64(m.tags) & holeTags, custom: custom)
    }

    static func designed(_ chat: Chat, _ impl: PostboxImpl) -> AbsStore {
        var spaces: [AbsSpace] = []
        if chat.main != nil {
            for bit in tagBits {
                spaces.append(AbsSpace(space: ModelSpace(thread: 0, tag: UInt64(bit), custom: 0), holes: toPairs(chat.tagOverrides[bit] ?? chat.tagHoles)))
            }
        }
        for (threadId, own) in chat.threads {
            spaces.append(AbsSpace(space: ModelSpace(thread: UInt64(bitPattern: threadId), tag: 0, custom: 0), holes: toPairs(own)))
        }
        for (threadId, tags) in chat.threadTags {
            for (bit, holes) in tags {
                spaces.append(AbsSpace(space: ModelSpace(thread: UInt64(bitPattern: threadId), tag: UInt64(bit), custom: 0), holes: toPairs(holes)))
            }
        }
        for (space, holes) in chat.customs {
            let id = impl.messageCustomTagIdTable.existingId(tag: P2CCustomTagsAttribute.tag(space.name)) ?? 0
            spaces.append(AbsSpace(space: ModelSpace(thread: space.thread.map { UInt64(bitPattern: $0) } ?? 0, tag: UInt64(space.tag ?? 0), custom: UInt64(max(0, id)) + 1), holes: toPairs(holes)))
        }
        return AbsStore(
            msgs: chat.messages.map { holeMsg($0, impl) },
            anchor: chat.anchor.map { UInt64($0) },
            main: chat.main.map(toPairs) ?? [(UInt64(1), topU64)],
            spaces: spaces,
            marks: chat.marks.map { AbsMark(thread: ThreadKey(thread: UInt64(bitPattern: $0.key), custom: 0), mark: UInt64($0.value)) }
        )
    }

    static func abs(_ tx: Transaction, _ impl: PostboxImpl, _ peerId: PeerId) -> AbsStore {
        let seed = impl.seedConfiguration
        let full: [(UInt64, UInt64)] = [(1, topU64)]
        let holeTags = (seed.messageHoles[peerId.namespace]?[p2cNamespace] ?? []).sorted(by: { $0.rawValue < $1.rawValue })
        func threadHoles(_ threadId: Int64?) -> Bool {
            seed.messageThreadHoles(peerId.namespace, threadId)?.contains(p2cNamespace) ?? false
        }
        func holes(_ threadId: Int64?, _ space: MessageHistoryHoleSpace) -> [(UInt64, UInt64)] {
            toPairs(tx.getHoles(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: space, in: 1 ... p2cTop))
        }
        let msgs = tx.messageIdsInRange(peerId: peerId, namespace: p2cNamespace, range: 1 ... p2cTop, limit: 10_000).compactMap { id -> HoleMsg? in
            tx.getMessage(id).map { holeMsg($0, impl) }
        }
        var anchor: UInt64?
        if case let .id(id)? = tx.getMessageHistoryAnchor(peerId: peerId, namespace: p2cNamespace) {
            anchor = UInt64(max(0, id))
        }
        let initialized = impl.messageHistoryMetadataTable.isInitialized(peerId)
        var spaces: [AbsSpace] = []
        if initialized {
            for tag in holeTags {
                spaces.append(AbsSpace(space: ModelSpace(thread: 0, tag: UInt64(tag.rawValue), custom: 0), holes: holes(nil, .tag(tag))))
            }
        }
        let threadIds = impl.messageHistoryThreadsTable.threadIds(peerId: peerId, namespace: p2cNamespace).union(impl.messageHistoryMetadataTable.threadIdsWithInitializedHoleIndex(peerId: peerId))
        for threadId in threadIds.sorted() where threadHoles(threadId) {
            let th = UInt64(bitPattern: threadId)
            let own = impl.messageHistoryMetadataTable.isThreadHoleIndexInitialized(peerId: peerId, threadId: threadId) ? holes(threadId, .everywhere) : full
            spaces.append(AbsSpace(space: ModelSpace(thread: th, tag: 0, custom: 0), holes: own))
            let seeded = impl.messageHistoryMetadataTable.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
            for tag in holeTags where seeded.contains(tag) {
                spaces.append(AbsSpace(space: ModelSpace(thread: th, tag: UInt64(tag.rawValue), custom: 0), holes: holes(threadId, .tag(tag))))
            }
        }
        for space in impl.messageHistoryMetadataTable.initializedCustomTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = impl.messageCustomTagIdTable.tag(id: space.tag) else { continue }
            let covered = tx.getCustomTagHoles(peerId: peerId, threadId: space.threadId, namespace: p2cNamespace, tag: tag, regularTag: nil, in: 1 ... p2cTop)
            spaces.append(AbsSpace(space: ModelSpace(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: 0, custom: UInt64(max(0, space.tag)) + 1), holes: toPairs(covered)))
        }
        for space in impl.messageHistoryMetadataTable.initializedCustomTagWithTagSpaces(peerId: peerId) where threadHoles(space.threadId) {
            guard let tag = impl.messageCustomTagIdTable.tag(id: space.tag) else { continue }
            let covered = tx.getCustomTagHoles(peerId: peerId, threadId: space.threadId, namespace: p2cNamespace, tag: tag, regularTag: MessageTags(rawValue: space.regularTag), in: 1 ... p2cTop)
            spaces.append(AbsSpace(space: ModelSpace(thread: space.threadId.map { UInt64(bitPattern: $0) } ?? 0, tag: UInt64(space.regularTag), custom: UInt64(max(0, space.tag)) + 1), holes: toPairs(covered)))
        }
        var marks: [AbsMark] = []
        for threadId in threadIds.union([thread, farThread]).sorted() {
            if let mark = impl.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: p2cNamespace), mark < Int32.max {
                marks.append(AbsMark(thread: ThreadKey(thread: UInt64(bitPattern: threadId), custom: 0), mark: UInt64(max(0, mark))))
            }
        }
        return AbsStore(msgs: msgs, anchor: anchor, main: initialized ? holes(nil, .everywhere) : full, spaces: spaces, marks: marks)
    }

    final class Runner {
        let fixture: P2CPostboxFixture
        private let holder: Atomic<[SyncIndexStoreView]>
        var nextPeer: Int64 = 1
        var mismatches: [String] = []
        var compared = 0

        init(name: String) {
            let cfg = p2cMakeSeed(
                anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2cNamespace]],
                holeTags: Set(tagBits.map { MessageTags(rawValue: $0) }),
                threadHoles: true
            )
            let holder = Atomic<[SyncIndexStoreView]>(value: [])
            self.holder = holder
            self.fixture = P2CPostboxFixture(name: name, seedConfiguration: cfg, indexRules: .lean, indexDecisionObserver: { d in
                if d.rule == .random || d.rule == .inOrder, case let .store(v) = d.view {
                    let _ = holder.modify { $0 + [v] }
                }
            })
        }

        func takeViews() -> [SyncIndexStoreView] { holder.swap([]) }
        func close() { fixture.close() }
        func newPeer() -> PeerId { nextPeer += 1; return p2cPeerId(nextPeer) }

        func expect(_ postbox: String, _ model: String, _ what: @autoclosure () -> String) {
            compared += 1
            if postbox != model && mismatches.count < 8 {
                mismatches.append("\(what()) | Postbox \(postbox) | model \(model)")
            }
        }

        @discardableResult
        func build(_ chat: Chat, _ peerId: PeerId, _ tx: Transaction, _ impl: PostboxImpl) -> AbsStore {
            impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: p2cNamespace, anchor: .id(p2cTop))
            if !chat.messages.isEmpty {
                let _ = tx.addMessages(chat.messages.map { storeMsg(peerId, $0) }, location: .Random)
            }
            for name in chat.customIds {
                let _ = impl.messageCustomTagIdTable.get(tag: P2CCustomTagsAttribute.tag(name))
            }
            if let main = chat.main {
                impl.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop, operations: &impl.currentPeerHoleOperations)
                for r in main {
                    impl.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: p2cNamespace, space: .everywhere, range: r, includeTags: false, operations: &impl.currentPeerHoleOperations)
                }
                for bit in tagBits {
                    for r in chat.tagOverrides[bit] ?? chat.tagHoles {
                        impl.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: p2cNamespace, space: .tag(MessageTags(rawValue: bit)), range: r, operations: &impl.currentPeerHoleOperations)
                    }
                }
            }
            for (threadId, own) in chat.threads {
                impl.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: .everywhere, range: 1 ... p2cTop, includeTags: false, operations: &impl.currentPeerHoleOperations)
                for r in own {
                    impl.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: .everywhere, range: r, includeTags: false, operations: &impl.currentPeerHoleOperations)
                }
            }
            for (threadId, tags) in chat.threadTags {
                for (bit, holes) in tags {
                    let sp: MessageHistoryHoleSpace = .tag(MessageTags(rawValue: bit))
                    let _ = impl.messageHistoryThreadHoleIndexTable.existingNamespaces(peerId: peerId, threadId: threadId, holeSpace: sp)
                    impl.messageHistoryThreadHoleIndexTable.remove(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: sp, range: 1 ... p2cTop, includeTags: false, operations: &impl.currentPeerHoleOperations)
                    for r in holes {
                        impl.messageHistoryThreadHoleIndexTable.add(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: sp, range: r, includeTags: false, operations: &impl.currentPeerHoleOperations)
                    }
                }
            }
            for (space, holes) in chat.customs {
                let tag = P2CCustomTagsAttribute.tag(space.name)
                if let bit = space.tag {
                    impl.messageCustomTagWithTagHoleIndexTable.remove(peerId: peerId, threadId: space.thread, tag: tag, regularTag: bit, namespace: p2cNamespace, range: 1 ... p2cTop, operations: &impl.currentPeerHoleOperations)
                    for r in holes {
                        impl.messageCustomTagWithTagHoleIndexTable.add(peerId: peerId, threadId: space.thread, tag: tag, regularTag: bit, namespace: p2cNamespace, range: r, operations: &impl.currentPeerHoleOperations)
                    }
                } else {
                    impl.messageCustomTagHoleIndexTable.remove(peerId: peerId, threadId: space.thread, tag: tag, namespace: p2cNamespace, range: 1 ... p2cTop, operations: &impl.currentPeerHoleOperations)
                    for r in holes {
                        impl.messageCustomTagHoleIndexTable.add(peerId: peerId, threadId: space.thread, tag: tag, namespace: p2cNamespace, range: r, operations: &impl.currentPeerHoleOperations)
                    }
                }
            }
            impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: p2cNamespace, anchor: chat.anchor.map { .id($0) } ?? .none)
            for (threadId, mark) in chat.marks {
                impl.messageHistoryMetadataTable.setThreadFillMark(peerId: peerId, threadId: threadId, namespace: p2cNamespace, id: mark)
            }
            let _ = takeViews()
            let built = abs(tx, impl, peerId)
            var wrong: [String] = []
            let t1 = absStoreText(built)
            let t2 = absStoreText(designed(chat, impl))
            if t1 != t2 { wrong.append("built \(t1) vs designed \(t2)") }
            let metadata = impl.messageHistoryMetadataTable
            if metadata.isInitialized(peerId) != (chat.main != nil) { wrong.append("main init") }
            let thSet = Set(metadata.threadIdsWithInitializedHoleIndex(peerId: peerId))
            if thSet != Set(chat.threads.keys).union(chat.threadTags.keys) { wrong.append("threads init") }
            for threadId in thSet {
                let seeded = metadata.threadTagHoleIndexSeededTags(peerId: peerId, threadId: threadId)
                if seeded.rawValue != (chat.threadTags[threadId] ?? [:]).keys.reduce(0, |) { wrong.append("seeded \(threadId)") }
            }
            let customs = Set(metadata.initializedCustomTagSpaces(peerId: peerId).map { "\($0.threadId ?? 0)/\($0.tag)/-" } + metadata.initializedCustomTagWithTagSpaces(peerId: peerId).map { "\($0.threadId ?? 0)/\($0.tag)/\($0.regularTag)" })
            let designedCustoms = Set(chat.customs.keys.map { space in
                "\(space.thread ?? 0)/\(impl.messageCustomTagIdTable.existingId(tag: P2CCustomTagsAttribute.tag(space.name)) ?? -1)/\(space.tag.map { "\($0)" } ?? "-")"
            })
            if customs != designedCustoms { wrong.append("customs init") }
            if !wrong.isEmpty && mismatches.count < 8 {
                mismatches.append("build \(peerId): " + wrong.joined(separator: "; "))
            }
            return built
        }

        func run<Case>(_ cases: [Case], perTransaction: Int = 500, _ body: @escaping (Transaction, PostboxImpl, Case) -> Void) {
            var start = 0
            while start < cases.count {
                let chunk = Array(cases[start ..< min(cases.count, start + perTransaction)])
                fixture.transaction { tx in
                    guard let impl = tx.postboxImpl else { fatalError("no postboxImpl") }
                    for item in chunk { body(tx, impl, item) }
                }
                start += perTransaction
            }
        }
    }

    enum Target {
        case main, tag, threadOwn, threadTag, custom, customTag, customInThread, everyWritten, none
    }

    struct PrimitiveCase {
        var target: Target
        var holes: [ClosedRange<Int32>]
        var make: (UInt64, UInt64) -> SyncIndexPrim
        var rows: ((Transaction, PostboxImpl, PeerId) -> Void)? = nil
    }

    static func primitiveChat(_ target: Target, _ holes: [ClosedRange<Int32>]) -> Chat {
        let background: [ClosedRange<Int32>] = [8 ... 8]
        let targeted = holes + background
        var chat = Chat()
        chat.messages = [Msg(id: 9, tags: 4), Msg(id: 10, thread: thread, tags: 4, customs: [customA])]
        let every = target == .everyWritten
        chat.main = target == .main || every ? targeted : background
        chat.tagHoles = every ? targeted : background
        if target == .tag { chat.tagOverrides[4] = targeted }
        chat.threads[thread] = target == .threadOwn || every ? targeted : background
        chat.threadTags[thread] = [4: target == .threadTag || every ? targeted : background]
        chat.customs = [
            CustomSpace(thread: nil, name: customA, tag: nil): target == .custom || every ? targeted : background,
            CustomSpace(thread: nil, name: customA, tag: 4): target == .customTag || every ? targeted : background,
            CustomSpace(thread: thread, name: customA, tag: nil): target == .customInThread || every ? targeted : background
        ]
        chat.customIds = [customA, customB]
        chat.marks = [thread: 5]
        chat.anchor = 3
        return chat
    }

    static func sweep(_ target: Target, n: Int32, _ make: @escaping (UInt64, UInt64, UInt64, UInt64) -> SyncIndexPrim) -> [PrimitiveCase] {
        var cases: [PrimitiveCase] = []
        for holes in target == .none ? [[]] : subsets(n: n) {
            for (lo, hi) in ranges(n: UInt64(n) + 1) {
                cases.append(PrimitiveCase(target: target, holes: holes, make: { a, b in make(a, b, lo, hi) }))
            }
        }
        return cases
    }

    static func sp(_ thread: Int64, _ tag: UInt64, _ custom: UInt64) -> SyncIndexSpace {
        SyncIndexSpace(thread: UInt64(bitPattern: thread), tag: tag, custom: custom)
    }

    static func comparePrimitives(_ runner: Runner, _ cases: [PrimitiveCase]) -> [Any] {
        runner.run(cases) { tx, impl, item in
            let peerId = runner.newPeer()
            let before = runner.build(primitiveChat(item.target, item.holes), peerId, tx, impl)
            let a = UInt64(impl.messageCustomTagIdTable.get(tag: P2CCustomTagsAttribute.tag(customA))) + 1
            let b = UInt64(impl.messageCustomTagIdTable.get(tag: P2CCustomTagsAttribute.tag(customB))) + 1
            let prim = item.make(a, b)
            item.rows?(tx, impl, peerId)
            var predicted = impl.indexSnapshot(peerId: peerId, namespace: p2cNamespace)
            predicted.apply(prim)
            impl.apply([prim], peerId: peerId, namespace: p2cNamespace)
            let after = abs(tx, impl, peerId)
            runner.expect(absStoreText(after), absApplyText(before, prim), "\(prim) on \(item.target)")
            runner.expect(predicted.differences(from: impl.indexSnapshot(peerId: peerId, namespace: p2cNamespace)).joined(separator: "; "), "", "snapshot \(prim)")
        }
        return [runner.compared, runner.mismatches]
    }

    static func sweepSlice(_ target: Target, n: Int32, start: Int, end: Int, _ make: @escaping (UInt64, UInt64, UInt64, UInt64) -> SyncIndexPrim) -> [PrimitiveCase] {
        let allHoles = target == .none ? [[]] : subsets(n: n)
        var cases: [PrimitiveCase] = []
        for holes in allHoles[start ..< end] {
            for (lo, hi) in ranges(n: UInt64(n) + 1) {
                cases.append(PrimitiveCase(target: target, holes: holes, make: { a, b in make(a, b, lo, hi) }))
            }
        }
        return cases
    }

    static func handle(_ name: String, _ op: [Any]) -> [Any] {
        switch name {
        case "pitr-harness-counts":
            return [holeSets(n: 12, runs: 3).count, subsets(n: 6).count, ranges(n: 7).count]
        case "pitr-hole-reads":
            let runner = Runner(name: "p2c-pitr-hole-reads")
            defer { runner.close() }
            var allCases: [(Int, [ClosedRange<Int32>])] = []
            for holes in holeSets(n: 12, runs: 3) {
                allCases.append((allCases.count, holes))
                allCases.append((allCases.count, holes + [13 ... p2cTop]))
            }
            let start = op.count > 2 ? (op[2] as! NSNumber).intValue : 0
            let end = op.count > 3 ? (op[3] as! NSNumber).intValue : allCases.count
            let cases = Array(allCases[start ..< end])
            runner.run(cases) { tx, impl, item in
                let (index, holes) = item
                let covered = indexSet(holes)
                let peerId = runner.newPeer()
                var chat = Chat()
                chat.main = holes
                chat.messages = (Int32(1) ... 12).filter { !covered.contains(Int($0)) && ($0 + Int32(index)) % 3 != 0 }.map { Msg(id: $0) }
                chat.anchor = index % 4 == 0 ? nil : Int32((index / 4) % 13)
                let built = runner.build(chat, peerId, tx, impl)
                var tableAnchor: Int32?
                if case let .id(id)? = impl.messageHistoryAnchorTable.get(peerId: peerId, namespace: p2cNamespace) { tableAnchor = id }
                runner.expect(anchorViewText(impl.anchorView(peerId: peerId, namespace: p2cNamespace, above: tableAnchor)), absRaiseViewText(built), "raise \(index)")
                for x in Int32(0) ... 13 {
                    runner.expect(anchorViewText(impl.anchorView(peerId: peerId, namespace: p2cNamespace, above: x)), absAnchorViewText(built, UInt64(x)), "anchor \(x) \(index)")
                }
                let batch = Msg(id: Int32(1 + index % 13))
                let inOrder = (index / 13) % 2 == 1
                let _ = tx.addMessages([storeMsg(peerId, batch)], location: inOrder ? .InOrder : .Random)
                let asked = runner.takeViews()
                guard asked.count == 1 else {
                    runner.mismatches.append("store \(batch.id): \(asked.count) views")
                    return
                }
                runner.expect(storeViewText(asked[0], anchorFacts: true, batchFacts: inOrder), absStoreViewText(built, [holeMsg(batch, impl)], anchorFacts: true, batchFacts: inOrder), "store \(index)")
            }
            return [runner.compared, runner.mismatches]
        case "pitr-mark-read":
            let runner = Runner(name: "p2c-pitr-mark-read")
            defer { runner.close() }
            var cases: [(Int, [ClosedRange<Int32>]?)] = holeSets(n: 12, runs: 3).enumerated().map { ($0.offset, $0.element) }
            for index in 0 ..< 26 { cases.append((index, nil)) }
            runner.run(cases) { tx, impl, item in
                let (index, holes) = item
                let peerId = runner.newPeer()
                var chat = Chat()
                chat.main = []
                if let holes {
                    chat.threads[thread] = holes
                } else if index % 2 == 0 {
                    chat.messages = [Msg(id: 4, thread: thread)]
                }
                if index % 3 != 0 { chat.marks[thread] = Int32((index / 3) % 13) }
                chat.anchor = index % 5 == 0 ? nil : Int32((index / 5) % 13)
                let built = runner.build(chat, peerId, tx, impl)
                var closed = IndexSet()
                if index % 7 != 0 {
                    let lo = 1 + index % 12
                    closed.insert(integersIn: lo ... min(12, lo + (index / 12) % 4))
                }
                let read = impl.markRead(peerId: peerId, threadId: thread, namespace: p2cNamespace, closed: closed)
                runner.expect(markReadText(read), absMarkViewText(built, UInt64(thread), toPairs(closed)), "mark \(index)")
            }
            return [runner.compared, runner.mismatches]
        case "pitr-fill-read":
            let runner = Runner(name: "p2c-pitr-fill-read")
            defer { runner.close() }
            let tagged = MessageTags(rawValue: 4)
            let spaces: [(threadId: Int64?, space: MessageHistoryHoleOperationSpace)] = [
                (nil, .everywhere), (nil, .tag(tagged)), (thread, .everywhere), (thread, .tag(tagged)),
                (nil, .customTag(P2CCustomTagsAttribute.tag(customA), nil)), (nil, .customTag(P2CCustomTagsAttribute.tag(customA), tagged)),
                (thread, .customTag(P2CCustomTagsAttribute.tag(customA), nil))
            ]
            let mains: [[ClosedRange<Int32>]] = [[], [5 ... 6], [11 ... p2cTop], [2 ... 3, 9 ... 9]]
            var cases: [(Int, Int, Int)] = []
            let onlySpace = op.count > 2 ? (op[2] as! NSNumber).intValue : -1
            for spaceIndex in 0 ..< spaces.count {
                for mask in 0 ..< 256 {
                    let idx = spaceIndex * 256 + mask
                    if onlySpace < 0 || spaceIndex == onlySpace {
                        cases.append((idx, spaceIndex, mask))
                    }
                }
            }
            runner.run(cases) { tx, impl, item in
                let (index, spaceIndex, mask) = item
                let (threadId, space) = spaces[spaceIndex]
                func inSpace(_ id: Int32) -> Msg {
                    var m = Msg(id: id, thread: threadId)
                    switch space {
                    case .everywhere: break
                    case .tag: m.tags = tagged.rawValue
                    case let .customTag(_, regularTag):
                        m.customs = [customA]
                        m.tags = regularTag?.rawValue ?? 0
                    }
                    return m
                }
                let peerId = runner.newPeer()
                var chat = Chat()
                chat.main = mains[index % mains.count]
                chat.customIds = [customA]
                for id in Int32(1) ... 10 {
                    if id <= 8, mask & (1 << Int(id - 1)) != 0 {
                        chat.messages.append(inSpace(id))
                    } else if (id + Int32(index)) % 2 == 0 {
                        chat.messages.append(Msg(id: id))
                    }
                }
                chat.anchor = index % 3 == 0 ? nil : Int32((index / 3) % 11)
                if index % 5 != 0 { chat.marks[thread] = Int32((index / 5) % 9) }
                runner.build(chat, peerId, tx, impl)
                switch space {
                case let .customTag(tag, regularTag):
                    let _ = tx.getCustomTagHoles(peerId: peerId, threadId: threadId, namespace: p2cNamespace, tag: tag, regularTag: regularTag, in: 1 ... 12)
                case .everywhere:
                    let _ = tx.getHoles(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: .everywhere, in: 1 ... 12)
                case let .tag(tag):
                    let _ = tx.getHoles(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: .tag(tag), in: 1 ... 12)
                }
                let built = abs(tx, impl, peerId)
                let anchor = impl.messageHistoryAnchor(transaction: tx, peerId: peerId, namespace: p2cNamespace) ?? .none
                let newest = impl.getTopPeerMessageIndex(peerId: peerId, namespace: p2cNamespace)?.id.id
                var floor: Int32 = 0
                if case let .id(id) = anchor { floor = id }
                if let threadId, case .everywhere = space, let mark = impl.messageHistoryMetadataTable.threadFillMark(peerId: peerId, threadId: threadId, namespace: p2cNamespace), mark < Int32.max {
                    floor = max(floor, mark)
                }
                let spaceNewest = tx.getMessageHistorySpaceNewestId(peerId: peerId, threadId: threadId, namespace: p2cNamespace, space: space, floor: floor)
                let first = Int32(3 + index % 8)
                let page = [first, first + 1].map { id in chat.messages.first(where: { $0.id == id }) ?? inSpace(id) }
                let range = (first - 1) ... (first + 2)
                var preexisting = Set<MessageId>()
                for m in page where tx.messageExists(id: MessageId(peerId: peerId, namespace: p2cNamespace, id: m.id)) {
                    preexisting.insert(MessageId(peerId: peerId, namespace: p2cNamespace, id: m.id))
                }
                let read = impl.fillRead(peerId: peerId, namespace: p2cNamespace, anchor: anchor, newest: newest, space: space, threadId: threadId, spaceNewest: spaceNewest, range: range, messages: page.map { storeMsg(peerId, $0) }, preexisting: preexisting)
                runner.expect(fillReadText(read), absFillViewText(built, read.space, page.map { holeMsg($0, impl) }, (UInt64(range.lowerBound), UInt64(range.upperBound))), "fill \(index)")
            }
            return [runner.compared, runner.mismatches]
        case "pitr-space-reads":
            let runner = Runner(name: "p2c-pitr-space-reads")
            defer { runner.close() }
            let topics: [([Msg], [ClosedRange<Int32>]?, [UInt32: [ClosedRange<Int32>]])] = [
                ([], nil, [:]),
                ([Msg(id: 5, thread: thread, tags: 4)], nil, [:]),
                ([], [2 ... 3], [:]),
                ([], [2 ... 3], [4: [1 ... 2]]),
                ([], [2 ... 3], [4: [], 16: [7 ... 8]]),
                ([Msg(id: 5, thread: thread, tags: 4, customs: [customA])], [2 ... 3], [:]),
                ([Msg(id: 5, thread: thread, tags: 4), Msg(id: 7, thread: thread)], [2 ... 3], [4: [1 ... 2]]),
                ([Msg(id: 5, thread: thread)], [], [4: [], 16: [7 ... 8]])
            ]
            let sublists: [([Msg], [ClosedRange<Int32>]?)] = [([], nil), ([], []), ([Msg(id: 6, thread: farThread, customs: [customB])], nil)]
            let customs: [[CustomSpace: [ClosedRange<Int32>]]] = [
                [:],
                [CustomSpace(thread: nil, name: customA, tag: nil): [1 ... 4]],
                [CustomSpace(thread: nil, name: customA, tag: nil): [], CustomSpace(thread: thread, name: customA, tag: 4): [3 ... 3]],
                [CustomSpace(thread: farThread, name: customB, tag: nil): [2 ... 9]]
            ]
            let marks: [[Int64: Int32]] = [[:], [thread: 5], [thread: 5, farThread: 2]]
            var cases: [(Bool, Int, Int, Int, Int, Int32?)] = []
            for initialized in [false, true] {
                for topic in 0 ..< topics.count where initialized || topics[topic].0.isEmpty {
                    for sublist in 0 ..< sublists.count where initialized || sublists[sublist].0.isEmpty {
                        for custom in 0 ..< customs.count {
                            for mark in 0 ..< marks.count {
                                for anchor in [nil, Int32(4)] as [Int32?] {
                                    cases.append((initialized, topic, sublist, custom, mark, anchor))
                                }
                            }
                        }
                    }
                }
            }
            runner.run(cases) { tx, impl, item in
                let (initialized, topic, sublist, custom, mark, anchor) = item
                let peerId = runner.newPeer()
                var chat = Chat()
                chat.main = initialized ? [3 ... 4] : nil
                chat.tagHoles = initialized ? [8 ... 9] : []
                chat.messages = (topics[topic].0 + sublists[sublist].0 + (initialized ? [Msg(id: 9, tags: 4)] : [])).sorted(by: { $0.id < $1.id })
                if let own = topics[topic].1 { chat.threads[thread] = own }
                chat.threadTags[thread] = topics[topic].2.isEmpty ? nil : topics[topic].2
                if let own = sublists[sublist].1 { chat.threads[farThread] = own }
                chat.customs = customs[custom]
                chat.customIds = [customA, customB]
                chat.marks = marks[mark]
                chat.anchor = anchor
                let built = runner.build(chat, peerId, tx, impl)
                runner.expect(startViewText(impl.startView(peerId: peerId, namespace: p2cNamespace)), absStartViewText(built), "start")
                runner.expect(threadsText(impl.leanThreadMarks(peerId: peerId, namespace: p2cNamespace)), absThreadsText(built), "threads")
                runner.expect(clearViewText(impl.clearView(transaction: tx, peerId: peerId, namespace: p2cNamespace, threadId: nil, indices: [])), absClearViewText(built, 0), "clear")
                for threadId in [thread, farThread] {
                    let indices = tx.messageIdsInRange(peerId: peerId, namespace: p2cNamespace, range: 1 ... 12, limit: 100).compactMap { tx.getMessage($0) }.filter { $0.threadId == threadId }.map { $0.index }
                    runner.expect(clearViewText(impl.clearView(transaction: tx, peerId: peerId, namespace: p2cNamespace, threadId: threadId, indices: indices)), absClearViewText(built, UInt64(bitPattern: threadId)), "clear \(threadId)")
                }
            }
            return [runner.compared, runner.mismatches]
        case "pitr-one-space":
            let runner = Runner(name: "p2c-pitr-one-space")
            defer { runner.close() }
            let makeName = op[2] as! String
            let groupName = op[3] as! String
            let make: (SyncIndexSpace, UInt64, UInt64) -> SyncIndexPrim
            switch makeName {
            case "add": make = { .add(sp: $0, lo: $1, hi: $2) }
            case "addIn": make = { .addIn(sp: $0, lo: $1, hi: $2) }
            case "removeIn": make = { .removeIn(sp: $0, lo: $1, hi: $2) }
            default: fatalError("unknown make \(makeName)")
            }
            var cases: [PrimitiveCase] = []
            switch groupName {
            case "main":
                let s = (op[4] as! NSNumber).intValue
                let e = (op[5] as! NSNumber).intValue
                cases += sweepSlice(.main, n: 6, start: s, end: e) { _, _, lo, hi in make(sp(0, 0, 0), lo, hi) }
            case "threadOwn":
                let s = (op[4] as! NSNumber).intValue
                let e = (op[5] as! NSNumber).intValue
                cases += sweepSlice(.threadOwn, n: 6, start: s, end: e) { _, _, lo, hi in make(sp(thread, 0, 0), lo, hi) }
            case "custom":
                let s = (op[4] as! NSNumber).intValue
                let e = (op[5] as! NSNumber).intValue
                cases += sweepSlice(.custom, n: 6, start: s, end: e) { a, _, lo, hi in make(sp(0, 0, a), lo, hi) }
            case "other1":
                cases += sweep(.tag, n: 4) { _, _, lo, hi in make(sp(0, 4, 0), lo, hi) }
                cases += sweep(.threadTag, n: 4) { _, _, lo, hi in make(sp(thread, 4, 0), lo, hi) }
            case "other2":
                cases += sweep(.customTag, n: 4) { a, _, lo, hi in make(sp(0, 4, a), lo, hi) }
                cases += sweep(.customInThread, n: 4) { a, _, lo, hi in make(sp(thread, 0, a), lo, hi) }
            case "other3":
                for (lo, hi) in ranges(n: 7) {
                    cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in make(sp(farThread, 0, 0), lo, hi) }))
                    cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in make(sp(thread, 16, 0), lo, hi) }))
                    cases.append(PrimitiveCase(target: .none, holes: [], make: { _, b in make(sp(0, 0, b), lo, hi) }))
                    cases.append(PrimitiveCase(target: .none, holes: [], make: { a, _ in make(sp(0, 16, a), lo, hi) }))
                }
            default:
                fatalError("unknown one-space group \(groupName)")
            }
            return comparePrimitives(runner, cases)
        case "pitr-many-space":
            let runner = Runner(name: "p2c-pitr-many-space")
            defer { runner.close() }
            let group = (op[2] as! NSNumber).intValue
            let th = UInt64(bitPattern: thread)
            let far = UInt64(bitPattern: farThread)
            var cases: [PrimitiveCase] = []
            switch group {
            case 0:
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .addEverywhere(lo: lo, hi: hi) }
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .removeEverywhere(lo: lo, hi: hi) }
            case 1:
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .removeWritten(lo: lo, hi: hi) }
                cases += sweep(.none, n: 4) { _, _, lo, hi in .addThreadEverywhere(thread: far, custom: 0, lo: lo, hi: hi) }
                cases += sweep(.none, n: 4) { _, _, lo, hi in .addThreadTags(thread: far, custom: 0, lo: lo, hi: hi) }
                cases += sweep(.none, n: 4) { _, _, lo, hi in .removeThreadEverywhere(thread: far, custom: 0, lo: lo, hi: hi) }
            case 2:
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .addThreadEverywhere(thread: th, custom: 0, lo: lo, hi: hi) }
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .addThreadTags(thread: th, custom: 0, lo: lo, hi: hi) }
            case 3:
                cases += sweep(.everyWritten, n: 4) { _, _, lo, hi in .removeThreadEverywhere(thread: th, custom: 0, lo: lo, hi: hi) }
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .addThreadEverywhere(thread: 0, custom: a, lo: lo, hi: hi) }
            case 4:
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .addThreadTags(thread: 0, custom: a, lo: lo, hi: hi) }
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .removeThreadEverywhere(thread: 0, custom: a, lo: lo, hi: hi) }
            case 5:
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .addThreadEverywhere(thread: th, custom: a, lo: lo, hi: hi) }
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .addThreadTags(thread: th, custom: a, lo: lo, hi: hi) }
            case 6:
                cases += sweep(.everyWritten, n: 4) { a, _, lo, hi in .removeThreadEverywhere(thread: th, custom: a, lo: lo, hi: hi) }
            default:
                fatalError("unknown many-space group \(group)")
            }
            return comparePrimitives(runner, cases)
        case "pitr-anchor-mark-row-primitives":
            let runner = Runner(name: "p2c-pitr-anchor-mark-row")
            defer { runner.close() }
            var cases: [PrimitiveCase] = []
            for x in UInt64(0) ... 13 {
                cases.append(PrimitiveCase(target: .main, holes: [5 ... 6], make: { _, _ in .setAnchor(a: x) }))
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .setMark(thread: UInt64(bitPattern: thread), mark: x) }))
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .setMark(thread: UInt64(bitPattern: farThread), mark: x) }))
            }
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .dropMarks(thread: UInt64(bitPattern: thread)) }))
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .dropMarks(thread: 0) }))
            func storeRow(_ m: Msg) -> (Transaction, PostboxImpl, PeerId) -> Void {
                return { tx, impl, peerId in
                    let anchor = impl.messageHistoryAnchorTable.get(peerId: peerId, namespace: p2cNamespace)
                    impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: p2cNamespace, anchor: .id(p2cTop))
                    let _ = tx.addMessages([storeMsg(peerId, m)], location: .Random)
                    impl.messageHistoryAnchorTable.set(peerId: peerId, namespace: p2cNamespace, anchor: anchor ?? .none)
                    let _ = runner.takeViews()
                }
            }
            for id in Int32(1) ... 7 {
                let m = id % 2 == 1 ? Msg(id: id, thread: farThread, tags: 4) : Msg(id: id, tags: 4)
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteStored(id: UInt64(id)) }, rows: storeRow(m)))
            }
            for id in [Int32(9), 10, 4] {
                cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteDeleted(id: UInt64(id)) }, rows: { tx, _, peerId in
                    tx.deleteMessages([MessageId(peerId: peerId, namespace: p2cNamespace, id: id)], forEachMedia: nil)
                }))
            }
            cases.append(PrimitiveCase(target: .none, holes: [], make: { _, _ in .noteCleared }, rows: { tx, _, peerId in
                tx.deleteMessages(tx.messageIdsInRange(peerId: peerId, namespace: p2cNamespace, range: 1 ... p2cTop, limit: 100), forEachMedia: nil)
            }))
            return comparePrimitives(runner, cases)
        default:
            fatalError("unknown pitr op \(name)")
        }
    }
}

// MARK: - Dispatch

func phase2IndexCountersCProbe(_ op: [Any]) -> [Any] {
    let name = op[1] as! String
    if name.hasPrefix("im-") { return P2CIndexMoves.handle(name) }
    if name.hasPrefix("sbs-") { return P2CProvedIndex.handleSideBySide(name) }
    if name.hasPrefix("mcc-") { return P2CCounterConversion.handle(name) }
    if name.hasPrefix("mcsv-") { return P2CCounterStatsView.handle(name) }
    if name.hasPrefix("mci-") { return P2CCountersIndex.handle(name) }
    if name.hasPrefix("mcr-") { return P2CCountersReference.handle(name) }
    if name.hasPrefix("rst-") { return P2CReadStateTable.handle(name) }
    if name.hasPrefix("nmc-") { return P2CNonMemberChannel.handle(name) }
    if name.hasPrefix("pir-") { return P2CProvedIndex.handleRules(name) }
    if name.hasPrefix("pitr-") { return P2CTrustedRows.handle(name, op) }
    if name.hasPrefix("tths-") { return P2CThreadTagHoles.handle(name) }
    fatalError("unknown phase2IndexCountersCProbe op: \(op)")
}

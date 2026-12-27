import Foundation
@testable import Postbox
import SwiftSignalKit

private final class P2DMedia: Media {
    static let register: Void = {
        declareEncodable(P2DMedia.self, f: { P2DMedia(decoder: $0) })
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

    var peerIds: [PeerId] { [] }
    var indexableText: String? { nil }
    func isLikelyToBeUpdated() -> Bool { false }
    func preventsAutomaticMessageSendingFailure() -> Bool { false }
    func isEqual(to other: Media) -> Bool {
        guard let other = other as? P2DMedia else { return false }
        return other.id == self.id && other.label == self.label
    }
    func isSemanticallyEqual(to other: Media) -> Bool { self.isEqual(to: other) }
}

private final class P2DEmbeddedMedia: Media {
    static let register: Void = {
        declareEncodable(P2DEmbeddedMedia.self, f: { P2DEmbeddedMedia(decoder: $0) })
    }()

    let label: String

    init(label: String) {
        self.label = label
    }

    init(decoder: PostboxDecoder) {
        self.label = decoder.decodeStringForKey("l", orElse: "")
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeString(self.label, forKey: "l")
    }

    var id: MediaId? { nil }
    var peerIds: [PeerId] { [] }
    var indexableText: String? { nil }
    func isLikelyToBeUpdated() -> Bool { false }
    func preventsAutomaticMessageSendingFailure() -> Bool { false }
    func isEqual(to other: Media) -> Bool {
        guard let other = other as? P2DEmbeddedMedia else { return false }
        return other.label == self.label
    }
    func isSemanticallyEqual(to other: Media) -> Bool { self.isEqual(to: other) }
}

private final class P2DCustomTagsAttribute: MessageAttribute {
    static let register: Void = {
        declareEncodable(P2DCustomTagsAttribute.self, f: { P2DCustomTagsAttribute(decoder: $0) })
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
        MemoryBuffer(data: name.data(using: .utf8)!)
    }
}

private final class P2DReplyAttribute: MessageAttribute {
    static let register: Void = {
        declareEncodable(P2DReplyAttribute.self, f: { P2DReplyAttribute(decoder: $0) })
    }()

    let targetId: MessageId

    init(targetId: MessageId) {
        self.targetId = targetId
    }

    init(decoder: PostboxDecoder) {
        self.targetId = MessageId(
            peerId: PeerId(decoder.decodeInt64ForKey("p", orElse: 0)),
            namespace: decoder.decodeInt32ForKey("n", orElse: 0),
            id: decoder.decodeInt32ForKey("i", orElse: 0)
        )
    }

    func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.targetId.peerId.toInt64(), forKey: "p")
        encoder.encodeInt32(self.targetId.namespace, forKey: "n")
        encoder.encodeInt32(self.targetId.id, forKey: "i")
    }

    var associatedMessageIds: [MessageId] { [self.targetId] }
}

private final class P2DCountingValueBox: ValueBox {
    let base: SqliteValueBox
    var keysVisited = 0

    init(base: SqliteValueBox) {
        self.base = base
    }

    func begin() { self.base.begin() }
    func commit() { self.base.commit() }
    func checkpoint() { self.base.checkpoint() }
    func beginStats() { self.base.beginStats() }
    func endStats() { self.base.endStats() }
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int) {
        self.base.range(table, start: start, end: end, values: { key, value in
            self.keysVisited += 1
            return values(key, value)
        }, limit: limit)
    }
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> ValueBoxFilterResult, limit: Int) {
        self.base.filteredRange(table, start: start, end: end, values: values, limit: limit)
    }
    func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> ValueBoxFilterResult, limit: Int) {
        self.base.filteredRange(table, start: start, end: end, keys: keys, limit: limit)
    }
    func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> Bool, limit: Int) {
        self.base.range(table, start: start, end: end, keys: { key in
            self.keysVisited += 1
            return keys(key)
        }, limit: limit)
    }
    func scan(_ table: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool) { self.base.scan(table, values: values) }
    func scan(_ table: ValueBoxTable, keys: (ValueBoxKey) -> Bool) { self.base.scan(table, keys: keys) }
    func scanInt64(_ table: ValueBoxTable, values: (Int64, ReadBuffer) -> Bool) { self.base.scanInt64(table, values: values) }
    func scanInt64(_ table: ValueBoxTable, keys: (Int64) -> Bool) { self.base.scanInt64(table, keys: keys) }
    func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { self.base.get(table, key: key) }
    func read(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void) -> Void) { self.base.read(table, key: key, process) }
    func readWrite(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void, (UnsafeRawPointer, Int, Int) -> Void) -> Void) { self.base.readWrite(table, key: key, process) }
    func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool { self.base.exists(table, key: key) }
    func set(_ table: ValueBoxTable, key: ValueBoxKey, value: MemoryBuffer) { self.base.set(table, key: key, value: value) }
    func remove(_ table: ValueBoxTable, key: ValueBoxKey, secure: Bool) { self.base.remove(table, key: key, secure: secure) }
    func copy(fromTable: ValueBoxTable, fromKey: ValueBoxKey, toTable: ValueBoxTable, toKey: ValueBoxKey) { self.base.copy(fromTable: fromTable, fromKey: fromKey, toTable: toTable, toKey: toKey) }
    func removeRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) { self.base.removeRange(table, start: start, end: end) }
    func fullTextSet(_ table: ValueBoxFullTextTable, collectionId: String, itemId: String, contents: String, tags: String) { self.base.fullTextSet(table, collectionId: collectionId, itemId: itemId, contents: contents, tags: tags) }
    func fullTextMatch(_ table: ValueBoxFullTextTable, collectionId: String?, query: String, tags: String?, values: (String, String) -> Bool) { self.base.fullTextMatch(table, collectionId: collectionId, query: query, tags: tags, values: values) }
    func fullTextRemove(_ table: ValueBoxFullTextTable, itemId: String, secure: Bool) { self.base.fullTextRemove(table, itemId: itemId, secure: secure) }
    func removeAllFromTable(_ table: ValueBoxTable) { self.base.removeAllFromTable(table) }
    func removeTable(_ table: ValueBoxTable) { self.base.removeTable(table) }
    func renameTable(_ table: ValueBoxTable, to toTable: ValueBoxTable) { self.base.renameTable(table, to: toTable) }
    func drop() { self.base.drop() }
    func count(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int { self.base.count(table, start: start, end: end) }
    func count(_ table: ValueBoxTable) -> Int { self.base.count(table) }
    func exportEncrypted(to exportBasePath: String, encryptionParameters: ValueBoxEncryptionParameters) { self.base.exportEncrypted(to: exportBasePath, encryptionParameters: encryptionParameters) }
}

private final class P2DClock {
    var time: Double = 1000.0
}

private final class P2DEventLog {
    private let lock = NSLock()
    private var events: [String] = []

    func append(_ event: String) {
        self.lock.lock()
        self.events.append(event)
        self.lock.unlock()
    }

    var all: [String] {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.events
    }
}

private struct P2DCodingItem: Codable, Equatable {
    var id: Int32
    var name: String
}

private struct P2DCodingOuter: Codable {
    var items: [P2DCodingItem]
}

private let p2dMessageNamespace: MessageId.Namespace = 0
private let p2dPeerUpgradeText = "[upgrade]"

private func p2dPeerId(_ id: Int64, namespace: Int32 = 0) -> PeerId {
    PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
}

private func p2dMessageId(peer: Int64, namespace: MessageId.Namespace = p2dMessageNamespace, id: Int32) -> MessageId {
    MessageId(peerId: p2dPeerId(peer), namespace: namespace, id: id)
}

private func p2dStoreMessage(
    id: MessageId,
    timestamp: Int32,
    text: String = "",
    media: [Media] = [],
    flags: StoreMessageFlags = [],
    tags: MessageTags = [],
    globalTags: GlobalMessageTags = [],
    threadId: Int64? = nil,
    groupingKey: Int64? = nil,
    authorId: PeerId? = nil,
    attributes: [MessageAttribute] = []
) -> StoreMessage {
    StoreMessage(
        id: id,
        customStableId: nil,
        globallyUniqueId: nil,
        groupingKey: groupingKey,
        threadId: threadId,
        timestamp: timestamp,
        flags: flags,
        tags: tags,
        globalTags: globalTags,
        localTags: [],
        forwardInfo: nil,
        authorId: authorId,
        text: text,
        attributes: attributes,
        media: media
    )
}

private func p2dSeedConfiguration(
    anchoredNamespaces: [PeerId.Namespace: Set<MessageId.Namespace>] = [:],
    holeTags: Set<MessageTags> = [],
    threadHoles: Bool = false,
    holePeerNamespaces: [Int32] = [0]
) -> SeedConfiguration {
    _ = P2DCustomTagsAttribute.register
    var messageHoles: [PeerId.Namespace: [MessageId.Namespace: Set<MessageTags>]] = [:]
    for peerNamespace in holePeerNamespaces {
        messageHoles[PeerId.Namespace._internalFromInt32Value(peerNamespace)] = [p2dMessageNamespace: holeTags]
    }
    return SeedConfiguration(
        globalMessageIdsPeerIdNamespaces: [],
        initializeChatListWithHole: (topLevel: nil, groups: nil),
        messageHoles: messageHoles,
        upgradedMessageHoles: [:],
        messageThreadHoles: { _, _ in threadHoles ? [p2dMessageNamespace] : nil },
        existingMessageTags: [],
        messageTagsWithSummary: [],
        existingGlobalMessageTags: [],
        peerNamespacesRequiringMessageTextIndex: [],
        peerSummaryCounterTags: { _, _ in PeerSummaryCounterTags() },
        peerSummaryIsThreadBased: { peer, _ in ((peer as? FixturePeer)?.isForum ?? false, false) },
        additionalChatListIndexNamespace: nil,
        messageNamespacesRequiringGroupStatsValidation: [],
        defaultMessageNamespaceReadStates: [:],
        chatMessagesNamespaces: [p2dMessageNamespace],
        getGlobalNotificationSettings: { _ in nil },
        defaultGlobalNotificationSettings: PostboxGlobalNotificationSettings(defaultIncludePeer: { _ in true }),
        mergeMessageAttributes: { _, _, _, _ in },
        decodeMessageThreadInfo: { _ in nil },
        decodeAutoremoveTimeout: { _ in nil },
        decodeDisplayPeerAsRegularChat: { _ in false },
        isPeerUpgradeMessage: { $0.text == p2dPeerUpgradeText },
        automaticThreadIndexInfo: { _, _ in nil },
        customTagsFromAttributes: { attributes in
            attributes.compactMap { $0 as? P2DCustomTagsAttribute }.flatMap { $0.names.map(P2DCustomTagsAttribute.tag) }
        },
        displaySavedMessagesAsTopicListPreferencesKey: ValueBoxKey(length: 0),
        messageCounterKinds: { _, _, media in
            var kinds: MessageCounterKind = []
            for item in media {
                switch (item as? P2DMedia)?.label {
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
                guard let fixture = item as? P2DMedia else { return item }
                for (kind, name) in [(MessageCounterKind.mention, "mention"), (.reaction, "reaction"), (.pollVote, "pollVote")] where kinds.contains(kind) && fixture.label == "counter:" + name {
                    return P2DMedia(id: fixture.id!, label: "kept:" + name)
                }
                return fixture
            }
            return (attributes, seen)
        },
        messageHistoryAnchoredNamespaces: anchoredNamespaces,
        initialMessageHistoryAnchor: { _, _, _ in .none },
        storedMessageHistoryAnchor: { _, _, _, anchor in anchor }
    )
}

private final class P2DFixture {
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

    init(name: String, seedConfiguration: SeedConfiguration = p2dSeedConfiguration()) {
        _ = P2DMedia.register
        _ = P2DEmbeddedMedia.register
        _ = P2DCustomTagsAttribute.register
        _ = P2DReplyAttribute.register
        _ = FixturePeer.register
        self.queue = Queue(name: "P2D.\(name)")
        self.basePath = directory + "/P2D-\(name)-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        self.seedConfiguration = seedConfiguration
        let queue = self.queue
        let basePath = self.basePath
        var valueBox: SqliteValueBox?
        queue.sync {
            valueBox = SqliteValueBox(
                basePath: basePath + "/db",
                queue: queue,
                isTemporary: true,
                isReadOnly: false,
                useCaches: true,
                removeDatabaseOnError: true,
                encryptionParameters: nil,
                upgradeProgress: { _ in },
                inMemory: true
            )
        }
        self.storage = Storage(valueBox: valueBox!)
        self.postbox = self.makePostbox(valueBox: valueBox!)
    }

    private func makePostbox(valueBox: SqliteValueBox) -> Postbox {
        Postbox(
            queue: self.queue,
            basePath: self.basePath,
            seedConfiguration: self.seedConfiguration,
            valueBox: valueBox,
            timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970),
            isMainProcess: true,
            isTemporary: true,
            tempDir: nil,
            useCaches: true,
            indexRules: .swift,
            indexDecisionObserver: nil,
            indexCheckHooks: PostboxIndexCheckHooks()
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
        for d in self.disposables { d.dispose() }
        self.disposables = []
        let ready = DispatchSemaphore(value: 0)
        let d = self.postbox.mediaBox.storageBox.totalSize().start(next: { _ in ready.signal() })
        _ = ready.wait(timeout: .now() + 10.0)
        d.dispose()
        self.postbox = nil
        self.queue.sync {}
    }

    func close() {
        self.releasePostbox()
        self.queue.sync { self.storage = nil }
        _ = try? FileManager.default.removeItem(atPath: self.basePath)
    }

    @discardableResult
    func transaction<T>(_ f: @escaping (Transaction) -> T) -> T {
        let sem = DispatchSemaphore(value: 0)
        var result: T?
        let d = self.postbox.transaction(f).start(next: { value in
            result = value
            sem.signal()
        })
        guard sem.wait(timeout: .now() + 15.0) == .success, let value = result else {
            fatalError("P2DFixture transaction timeout")
        }
        d.dispose()
        return value
    }

    final class Recorder<Value> {
        private let lock = NSLock()
        private var recorded: [Value] = []
        private let sem = DispatchSemaphore(value: 0)

        fileprivate func record(_ value: Value) {
            self.lock.lock()
            self.recorded.append(value)
            self.lock.unlock()
            self.sem.signal()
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
                if self.sem.wait(timeout: deadline) == .timedOut {
                    fatalError("P2DFixture recorder timeout: expected \(count), got \(self.values.count)")
                }
            }
            return self.values
        }
    }

    func observe<Value>(_ signal: Signal<Value, NoError>) -> Recorder<Value> {
        let recorder = Recorder<Value>()
        self.disposables.append(signal.start(next: { value in recorder.record(value) }))
        return recorder
    }

    func observe<View: PostboxView>(_ key: PostboxViewKey, as type: View.Type) -> Recorder<View> {
        self.observe(self.postbox.combinedView(keys: [key]) |> mapToSignal { combined -> Signal<View, NoError> in
            guard let view = combined.views[key] as? View else {
                fatalError("combined view missing \(View.self)")
            }
            return .single(view)
        })
    }

    func observeHistory(peerId: PeerId, additionalData: [AdditionalMessageHistoryViewData]) -> Recorder<MessageHistoryView> {
        self.observe(self.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: peerId, threadId: nil),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 10,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: [],
            additionalData: additionalData
        ) |> map { $0.0 })
    }
}

private final class P2DTableFixture {
    final class Tables {
        let valueBox: SqliteValueBox
        let messageHistoryMetadataTable: MessageHistoryMetadataTable
        let messageHistoryHoleIndexTable: MessageHistoryHoleIndexTable
        let globalMessageIdsTable: GlobalMessageIdsTable
        let messageHistoryIndexTable: MessageHistoryIndexTable
        let mediaTable: MessageMediaTable
        let readStateTable: MessageHistoryReadStateTable
        let synchronizeReadStateTable: MessageHistorySynchronizeReadStateTable
        let messageHistoryTagsSummaryTable: MessageHistoryTagsSummaryTable
        let invalidatedMessageHistoryTagsSummaryTable: InvalidatedMessageHistoryTagsSummaryTable
        let globalMessageHistoryTagsTable: GlobalMessageHistoryTagsTable
        let messageHistoryTable: MessageHistoryTable
        let allTables: [Table]

        init(valueBox: SqliteValueBox, seedConfiguration: SeedConfiguration) {
            self.valueBox = valueBox
            let useCaches = false
            let messageHistoryMetadataTable = MessageHistoryMetadataTable(valueBox: valueBox, table: MessageHistoryMetadataTable.tableSpec(10), useCaches: useCaches)
            self.messageHistoryMetadataTable = messageHistoryMetadataTable
            let messageHistoryHoleIndexTable = MessageHistoryHoleIndexTable(valueBox: valueBox, table: MessageHistoryHoleIndexTable.tableSpec(56), useCaches: useCaches, metadataTable: messageHistoryMetadataTable, seedConfiguration: seedConfiguration)
            self.messageHistoryHoleIndexTable = messageHistoryHoleIndexTable
            let globalMessageIdsTable = GlobalMessageIdsTable(valueBox: valueBox, table: GlobalMessageIdsTable.tableSpec(3), useCaches: useCaches, seedConfiguration: seedConfiguration)
            self.globalMessageIdsTable = globalMessageIdsTable
            let globallyUniqueMessageIdsTable = MessageGloballyUniqueIdTable(valueBox: valueBox, table: MessageGloballyUniqueIdTable.tableSpec(32), useCaches: useCaches)
            let messageCustomTagIdTable = MessageCustomTagIdTable(valueBox: valueBox, table: MessageCustomTagIdTable.tableSpec(81), useCaches: useCaches, metadataTable: messageHistoryMetadataTable)
            let messageCustomTagTable = MessageCustomTagTable(valueBox: valueBox, table: MessageCustomTagTable.tableSpec(83), useCaches: useCaches, messageCustomTagIdTable: messageCustomTagIdTable)
            let unsentTable = MessageHistoryUnsentTable(valueBox: valueBox, table: MessageHistoryUnsentTable.tableSpec(11), useCaches: useCaches)
            let failedTable = MessageHistoryFailedTable(valueBox: valueBox, table: MessageHistoryFailedTable.tableSpec(49), useCaches: useCaches)
            let invalidatedMessageHistoryTagsSummaryTable = InvalidatedMessageHistoryTagsSummaryTable(valueBox: valueBox, table: InvalidatedMessageHistoryTagsSummaryTable.tableSpec(47), useCaches: useCaches)
            self.invalidatedMessageHistoryTagsSummaryTable = invalidatedMessageHistoryTagsSummaryTable
            let messageHistoryTagsSummaryTable = MessageHistoryTagsSummaryTable(valueBox: valueBox, table: MessageHistoryTagsSummaryTable.tableSpec(44), useCaches: useCaches, invalidateTable: invalidatedMessageHistoryTagsSummaryTable)
            self.messageHistoryTagsSummaryTable = messageHistoryTagsSummaryTable
            let messageCustomTagWithTagTable = MessageCustomTagWithTagTable(valueBox: valueBox, table: MessageCustomTagWithTagTable.tableSpec(85), useCaches: useCaches, messageCustomTagIdTable: messageCustomTagIdTable, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let pendingMessageActionsMetadataTable = PendingMessageActionsMetadataTable(valueBox: valueBox, table: PendingMessageActionsMetadataTable.tableSpec(45), useCaches: useCaches)
            let pendingMessageActionsTable = PendingMessageActionsTable(valueBox: valueBox, table: PendingMessageActionsTable.tableSpec(46), useCaches: useCaches, metadataTable: pendingMessageActionsMetadataTable)
            let tagsTable = MessageHistoryTagsTable(valueBox: valueBox, table: MessageHistoryTagsTable.tableSpec(12), useCaches: useCaches, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let threadsTable = MessageHistoryThreadsTable(valueBox: valueBox, table: MessageHistoryThreadsTable.tableSpec(62), useCaches: useCaches)
            let threadTagsTable = MessageHistoryThreadTagsTable(valueBox: valueBox, table: MessageHistoryThreadTagsTable.tableSpec(71), useCaches: useCaches, seedConfiguration: seedConfiguration, summaryTable: messageHistoryTagsSummaryTable)
            let globalMessageHistoryTagsTable = GlobalMessageHistoryTagsTable(valueBox: valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(39), useCaches: useCaches)
            self.globalMessageHistoryTagsTable = globalMessageHistoryTagsTable
            let localMessageHistoryTagsTable = LocalMessageHistoryTagsTable(valueBox: valueBox, table: GlobalMessageHistoryTagsTable.tableSpec(52), useCaches: useCaches)
            let messageHistoryIndexTable = MessageHistoryIndexTable(valueBox: valueBox, table: MessageHistoryIndexTable.tableSpec(4), useCaches: useCaches, messageHistoryHoleIndexTable: messageHistoryHoleIndexTable, globalMessageIdsTable: globalMessageIdsTable, metadataTable: messageHistoryMetadataTable, seedConfiguration: seedConfiguration)
            self.messageHistoryIndexTable = messageHistoryIndexTable
            let mediaTable = MessageMediaTable(valueBox: valueBox, table: MessageMediaTable.tableSpec(6), useCaches: useCaches)
            self.mediaTable = mediaTable
            let readStateTable = MessageHistoryReadStateTable(valueBox: valueBox, table: MessageHistoryReadStateTable.tableSpec(14), useCaches: useCaches, seedConfiguration: seedConfiguration)
            self.readStateTable = readStateTable
            let synchronizeReadStateTable = MessageHistorySynchronizeReadStateTable(valueBox: valueBox, table: MessageHistorySynchronizeReadStateTable.tableSpec(15), useCaches: useCaches)
            self.synchronizeReadStateTable = synchronizeReadStateTable
            let timestampBasedMessageAttributesIndexTable = TimestampBasedMessageAttributesIndexTable(valueBox: valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(33), useCaches: useCaches)
            let timestampBasedMessageAttributesTable = TimestampBasedMessageAttributesTable(valueBox: valueBox, table: TimestampBasedMessageAttributesTable.tableSpec(34), useCaches: useCaches, indexTable: timestampBasedMessageAttributesIndexTable)
            let textIndexTable = MessageHistoryTextIndexTable(valueBox: valueBox, table: MessageHistoryTextIndexTable.tableSpec(41))

            self.messageHistoryTable = MessageHistoryTable(
                valueBox: valueBox,
                table: MessageHistoryTable.tableSpec(7),
                useCaches: useCaches,
                seedConfiguration: seedConfiguration,
                messageHistoryIndexTable: messageHistoryIndexTable,
                messageHistoryHoleIndexTable: messageHistoryHoleIndexTable,
                messageMediaTable: mediaTable,
                historyMetadataTable: messageHistoryMetadataTable,
                globallyUniqueMessageIdsTable: globallyUniqueMessageIdsTable,
                unsentTable: unsentTable,
                failedTable: failedTable,
                tagsTable: tagsTable,
                threadsTable: threadsTable,
                threadTagsTable: threadTagsTable,
                customTagTable: messageCustomTagTable,
                customTagWithTagTable: messageCustomTagWithTagTable,
                globalTagsTable: globalMessageHistoryTagsTable,
                localTagsTable: localMessageHistoryTagsTable,
                timeBasedAttributesTable: timestampBasedMessageAttributesTable,
                readStateTable: readStateTable,
                synchronizeReadStateTable: synchronizeReadStateTable,
                textIndexTable: textIndexTable,
                summaryTable: messageHistoryTagsSummaryTable,
                pendingActionsTable: pendingMessageActionsTable
            )
            self.allTables = [
                messageHistoryMetadataTable, messageHistoryHoleIndexTable, globalMessageIdsTable,
                globallyUniqueMessageIdsTable, messageCustomTagIdTable, messageCustomTagTable,
                unsentTable, failedTable, invalidatedMessageHistoryTagsSummaryTable,
                messageHistoryTagsSummaryTable, messageCustomTagWithTagTable,
                pendingMessageActionsMetadataTable, pendingMessageActionsTable, tagsTable,
                threadsTable, threadTagsTable, globalMessageHistoryTagsTable,
                localMessageHistoryTagsTable, messageHistoryIndexTable, mediaTable,
                readStateTable, synchronizeReadStateTable, timestampBasedMessageAttributesIndexTable,
                timestampBasedMessageAttributesTable, self.messageHistoryTable
            ]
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

    var valueBox: SqliteValueBox { self.tables!.valueBox }
    var messageHistoryTable: MessageHistoryTable { self.tables!.messageHistoryTable }
    var mediaTable: MessageMediaTable { self.tables!.mediaTable }
    var globalMessageHistoryTagsTable: GlobalMessageHistoryTagsTable { self.tables!.globalMessageHistoryTagsTable }
    var messageHistoryIndexTable: MessageHistoryIndexTable { self.tables!.messageHistoryIndexTable }

    init(name: String) {
        _ = P2DMedia.register
        _ = P2DEmbeddedMedia.register
        self.queue = Queue(name: "P2DTable.\(name)")
        self.basePath = directory + "/P2DTable-\(name)-" + UUID().uuidString
        let queue = self.queue
        let basePath = self.basePath
        var valueBox: SqliteValueBox?
        queue.sync {
            valueBox = SqliteValueBox(
                basePath: basePath,
                queue: queue,
                isTemporary: true,
                isReadOnly: false,
                useCaches: false,
                removeDatabaseOnError: true,
                encryptionParameters: nil,
                upgradeProgress: { _ in },
                inMemory: true
            )
        }
        self.tables = Tables(valueBox: valueBox!, seedConfiguration: p2dSeedConfiguration())
    }

    func close() {
        self.queue.sync {
            self.tables?.valueBox.internalClose()
            self.tables = nil
        }
        _ = try? FileManager.default.removeItem(atPath: self.basePath)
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

    @discardableResult
    func addMessages(_ messages: [StoreMessage]) -> Operations {
        self.transaction { table, ops in
            _ = table.addMessages(
                messages: messages,
                operationsByPeerId: &ops.operationsByPeerId,
                updatedMedia: &ops.updatedMedia,
                unsentMessageOperations: &ops.unsentMessageOperations,
                updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations,
                globalTagsOperations: &ops.globalTagsOperations,
                pendingActionsOperations: &ops.pendingActionsOperations,
                updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries,
                updatedMessageTagSummaries: &ops.updatedMessageTagSummaries,
                invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries,
                localTagsOperations: &ops.localTagsOperations,
                timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations,
                processMessages: nil
            )
            return ops
        }
    }

    @discardableResult
    func updateMessage(_ id: MessageId, message: StoreMessage) -> Operations {
        self.transaction { table, ops in
            table.updateMessage(
                id,
                message: message,
                operationsByPeerId: &ops.operationsByPeerId,
                updatedMedia: &ops.updatedMedia,
                unsentMessageOperations: &ops.unsentMessageOperations,
                updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations,
                globalTagsOperations: &ops.globalTagsOperations,
                pendingActionsOperations: &ops.pendingActionsOperations,
                updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries,
                updatedMessageTagSummaries: &ops.updatedMessageTagSummaries,
                invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries,
                localTagsOperations: &ops.localTagsOperations,
                timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations
            )
            return ops
        }
    }

    @discardableResult
    func updateMessageTimestamp(_ id: MessageId, timestamp: Int32) -> Operations {
        self.transaction { table, ops in
            table.updateMessageTimestamp(
                id,
                timestamp: timestamp,
                operationsByPeerId: &ops.operationsByPeerId,
                updatedMedia: &ops.updatedMedia,
                unsentMessageOperations: &ops.unsentMessageOperations,
                updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations,
                globalTagsOperations: &ops.globalTagsOperations,
                pendingActionsOperations: &ops.pendingActionsOperations,
                updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries,
                updatedMessageTagSummaries: &ops.updatedMessageTagSummaries,
                invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries,
                localTagsOperations: &ops.localTagsOperations,
                timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations
            )
            return ops
        }
    }

    @discardableResult
    func removeMessages(_ ids: [MessageId]) -> Operations {
        self.transaction { table, ops in
            table.removeMessages(
                ids,
                operationsByPeerId: &ops.operationsByPeerId,
                updatedMedia: &ops.updatedMedia,
                unsentMessageOperations: &ops.unsentMessageOperations,
                updatedPeerReadStateOperations: &ops.updatedPeerReadStateOperations,
                globalTagsOperations: &ops.globalTagsOperations,
                pendingActionsOperations: &ops.pendingActionsOperations,
                updatedMessageActionsSummaries: &ops.updatedMessageActionsSummaries,
                updatedMessageTagSummaries: &ops.updatedMessageTagSummaries,
                invalidateMessageTagSummaries: &ops.invalidateMessageTagSummaries,
                localTagsOperations: &ops.localTagsOperations,
                timestampBasedMessageAttributesOperations: &ops.timestampBasedMessageAttributesOperations,
                forEachMedia: nil
            )
            return ops
        }
    }

    func fillGlobalTagHole(_ tag: GlobalMessageTags) {
        self.transaction { _, _ in
            self.globalMessageHistoryTagsTable.ensureInitialized(tag)
            self.globalMessageHistoryTagsTable.remove(tag, index: MessageIndex.absoluteUpperBound())
            self.globalMessageHistoryTagsTable.addHole(tag, index: MessageIndex.absoluteLowerBound())
        }
    }

    func addGlobalTagHole(_ tag: GlobalMessageTags, index: MessageIndex) {
        self.transaction { _, _ in
            self.globalMessageHistoryTagsTable.addHole(tag, index: index)
        }
    }

    func globalTagIndices(_ tag: GlobalMessageTags) -> [MessageIndex] {
        var indices: [MessageIndex] = []
        self.queue.sync {
            for entry in self.globalMessageHistoryTagsTable.laterEntries(tag, index: MessageIndex.absoluteLowerBound(), count: 1000) {
                if case let .message(index) = entry {
                    indices.append(index)
                }
            }
        }
        return indices
    }

    func mediaEntryDesc(_ id: MediaId) -> Any {
        var entry: DebugMediaEntry?
        var exists = false
        self.queue.sync {
            exists = self.mediaTable.exists(id: id)
            for candidate in self.mediaTable.debugList() {
                switch candidate {
                case let .Direct(media, _):
                    if media.id == id {
                        entry = candidate
                    }
                case let .MessageReference(index):
                    if let message = self.messageHistoryTable.getMessage(index) {
                        let ids = self.messageHistoryTable.renderMessageMedia(referencedMedia: [], embeddedMediaData: message.embeddedMediaData).compactMap { $0.id }
                        if ids.contains(id) {
                            entry = candidate
                        }
                    }
                }
            }
        }
        if let entry {
            switch entry {
            case let .Direct(_, count):
                return "direct:\(count)"
            case let .MessageReference(index):
                return "ref:\(index.id.peerId.id._internalGetInt64Value()):\(index.id.namespace):\(index.id.id)"
            }
        }
        return exists ? "dangling" : NSNull()
    }

    func referenceCount(_ id: MediaId) -> Any {
        if let s = self.mediaEntryDesc(id) as? String, s.hasPrefix("direct:"), let n = Int(s.dropFirst(7)) {
            return n
        }
        return NSNull()
    }
}

private func p2dWaitForReportedHole(peerId: PeerId, containing id: Int32, in holes: P2DFixture.Recorder<MessageHistoryHolesView>) -> Bool {
    let target = MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: id)
    let deadline = Date().addingTimeInterval(5.0)
    while Date() < deadline {
        let reported = holes.values.last?.entries.contains(where: { entry in
            guard case let .peer(hole) = entry.hole, hole.peerId == peerId, case .everywhere = entry.space else {
                return false
            }
            switch entry.direction {
            case let .aroundId(anchor):
                return anchor == target
            case let .range(start, end):
                return min(start.id, end.id) <= id && id <= max(start.id, end.id)
            }
        }) ?? false
        if reported { return true }
        Thread.sleep(forTimeInterval: 0.05)
    }
    return false
}

private func p2dSerializeHoleMap(_ map: [MessageHistoryHoleSpace: ClosedRange<MessageId.Id>]) -> [String: [Int32]] {
    var out: [String: [Int32]] = [:]
    for (space, range) in map {
        let key: String
        switch space {
        case .everywhere: key = "everywhere"
        case let .tag(tag): key = "tag:\(tag.rawValue)"
        }
        out[key] = [range.lowerBound, range.upperBound]
    }
    return out
}

private func p2dRunChatListForumTopic(_ kind: String) -> [Any] {
    let fixture = P2DFixture(name: "ChatListForumTopic.\(kind)")
    defer { fixture.close() }
    let forumId = p2dPeerId(900)
    let chatId = p2dPeerId(901)

    func threadInfo(_ title: String, maxOutgoingReadId: Int32 = 0) -> StoredMessageHistoryThreadInfo {
        StoredMessageHistoryThreadInfo(
            data: CodableEntry(data: title.data(using: .utf8)!),
            summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: maxOutgoingReadId)
        )
    }
    func title(_ data: ChatListForumTopicData?) -> Any {
        data.flatMap { String(data: $0.info.data.data, encoding: .utf8) } ?? NSNull()
    }
    func msg(_ peerId: PeerId, _ id: Int32, threadId: Int64?) -> StoreMessage {
        p2dStoreMessage(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: id), timestamp: 1000 + id, text: "m\(id)", flags: [.Incoming], threadId: threadId)
    }
    func forumRow(_ view: ChatListView?) -> ChatListEntry.MessageEntryData? {
        for entry in view?.entries ?? [] {
            if case let .MessageEntry(data) = entry, data.index.messageIndex.id.peerId == forumId {
                return data
            }
        }
        return nil
    }

    fixture.transaction { tx in
        tx.updatePeersInternal([FixturePeer(id: forumId, title: "Forum", isForum: true), FixturePeer(id: chatId, title: "Chat")], update: { _, u in u })
        for p in [forumId, chatId] {
            tx.updatePeerChatListInclusion(p, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
        }
        _ = tx.addMessages([msg(forumId, 1, threadId: 1), msg(forumId, 2, threadId: 2), msg(chatId, 1, threadId: nil)], location: .Random)
        tx.setMessageHistoryThreadInfo(peerId: forumId, threadId: 1, info: threadInfo("General"))
        tx.setMessageHistoryThreadInfo(peerId: forumId, threadId: 2, info: threadInfo("Old"))
    }
    let recorder = fixture.observe(fixture.postbox.tailChatListView(groupId: .root, filterPredicate: nil, count: 10, summaryComponents: ChatListEntrySummaryComponents()) |> map { $0.0 })
    let initial = forumRow(recorder.waitForValues(count: 1).last)

    if kind == "rename-top" {
        fixture.transaction { tx in
            tx.setMessageHistoryThreadInfo(peerId: forumId, threadId: 2, info: threadInfo("New"))
        }
        let updated = forumRow(recorder.waitForValues(count: 2).last)
        return [
            title(initial?.forumTopicData),
            initial?.topForumTopics.map { title($0) } ?? [],
            title(updated?.forumTopicData),
            updated?.topForumTopics.map { title($0) } ?? []
        ]
    } else {
        fixture.transaction { tx in
            tx.setMessageHistoryThreadInfo(peerId: forumId, threadId: 2, info: threadInfo("Old", maxOutgoingReadId: 2))
        }
        let updated = forumRow(recorder.waitForValues(count: 2).last)
        return [
            updated?.forumTopicData?.info.summary.maxOutgoingReadId as Any,
            title(updated?.forumTopicData)
        ]
    }
}

private func p2dRunGlobalTags(_ kind: String) -> [Any] {
    let fixture = P2DTableFixture(name: "GlobalTags.\(kind)")
    defer { fixture.close() }
    let peer: Int64 = 300
    let calls = GlobalMessageTags(rawValue: 1 << 0)
    let missedCalls = GlobalMessageTags(rawValue: 1 << 1)
    fixture.fillGlobalTagHole(calls)
    fixture.fillGlobalTagHole(missedCalls)

    func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: peer, id: id) }
    func msg(_ id: Int32, ts: Int32? = nil, text: String, gt: GlobalMessageTags) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: ts ?? (1000 + id), text: text, globalTags: gt)
    }
    func removeFirst(_ ops: [GlobalMessageHistoryTagsOperation]) -> Bool {
        if case .remove? = ops.first { return true }
        return false
    }
    func removed(_ ops: [GlobalMessageHistoryTagsOperation]) -> [(GlobalMessageTags, MessageIndex)] {
        ops.flatMap { op -> [(GlobalMessageTags, MessageIndex)] in
            if case let .remove(entries) = op { return entries }
            return []
        }
    }
    func inserted(_ ops: [GlobalMessageHistoryTagsOperation]) -> [(GlobalMessageTags, IntermediateMessage)] {
        ops.compactMap { op in
            if case let .insertMessage(tag, m) = op { return (tag, m) }
            return nil
        }
    }

    switch kind {
    case "edit-in-place":
        let added = fixture.addMessages([msg(1, text: "call", gt: calls)])
        let edited = fixture.updateMessage(mid(1), message: msg(1, text: "missed call", gt: [calls, missedCalls]))
        let rem = removed(edited.globalTagsOperations)
        let ins = inserted(edited.globalTagsOperations)
        return [
            inserted(added.globalTagsOperations).map { $0.0.rawValue },
            removeFirst(edited.globalTagsOperations),
            rem.map { [$0.0.rawValue, $0.1.id.id] as [Any] },
            ins.map { $0.0.rawValue }.sorted(),
            Array(Set(ins.map { $0.1.text })).sorted(),
            fixture.globalTagIndices(calls).map { $0.id.id },
            fixture.globalTagIndices(missedCalls).map { $0.id.id }
        ]
    case "readd-changed":
        _ = fixture.addMessages([msg(2, text: "call", gt: calls)])
        let readded = fixture.addMessages([msg(2, text: "call", gt: [calls, missedCalls])])
        return [
            removeFirst(readded.globalTagsOperations),
            removed(readded.globalTagsOperations).map { $0.1.id.id },
            inserted(readded.globalTagsOperations).map { $0.0.rawValue }.sorted()
        ]
    case "drop-all":
        _ = fixture.addMessages([msg(3, text: "call", gt: calls)])
        let edited = fixture.updateMessage(mid(3), message: msg(3, text: "not a call", gt: []))
        return [
            removed(edited.globalTagsOperations).map { $0.1.id.id },
            inserted(edited.globalTagsOperations).count,
            fixture.globalTagIndices(calls).count
        ]
    case "edit-new-timestamp":
        _ = fixture.addMessages([msg(6, text: "call", gt: calls)])
        let edited = fixture.updateMessage(mid(6), message: msg(6, ts: 5000, text: "missed call", gt: [calls, missedCalls]))
        return [
            removeFirst(edited.globalTagsOperations),
            removed(edited.globalTagsOperations).map { $0.1.timestamp },
            Array(Set(inserted(edited.globalTagsOperations).map { $0.1.timestamp })).sorted(),
            fixture.globalTagIndices(calls).map { $0.timestamp }
        ]
    case "update-untagged":
        _ = fixture.addMessages([msg(4, text: "hello", gt: [])])
        let edited = fixture.updateMessage(mid(4), message: msg(4, text: "hello again", gt: []))
        return [edited.globalTagsOperations.count]
    case "change-timestamp":
        _ = fixture.addMessages([msg(5, text: "call", gt: calls)])
        let moved = fixture.updateMessageTimestamp(mid(5), timestamp: 5000)
        var opInfo: [Any] = ["other"]
        if case let .updateTimestamp(tags, index, timestamp)? = moved.globalTagsOperations.first {
            opInfo = ["updateTimestamp", tags.rawValue, index.id.id, timestamp]
        }
        return [
            moved.globalTagsOperations.count,
            opInfo,
            fixture.globalTagIndices(calls).map { $0.timestamp }
        ]
    case "move-below-hole":
        _ = fixture.addMessages([msg(7, text: "call", gt: calls)])
        fixture.addGlobalTagHole(calls, index: MessageIndex(id: mid(0), timestamp: 500))
        let moved = fixture.updateMessageTimestamp(mid(7), timestamp: 400)
        return [
            moved.globalTagsOperations.count,
            removed(moved.globalTagsOperations).map { $0.1.timestamp },
            inserted(moved.globalTagsOperations).count,
            fixture.globalTagIndices(calls).count
        ]
    default:
        fatalError("unknown global tags kind \(kind)")
    }
}

private func p2dRunMediaRef(_ kind: String) -> [Any] {
    let fixture = P2DTableFixture(name: "MediaRef.\(kind)")
    defer { fixture.close() }
    let peer: Int64 = 100
    let sharedId = MediaId(namespace: 0, id: 555)
    func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: peer, id: id) }
    func msg(_ id: Int32, text: String = "", media: [Media]) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: 1000 + id, text: text, media: media)
    }
    func shared() -> P2DMedia { P2DMedia(id: sharedId, label: "sticker") }
    func addTwo() -> Any {
        fixture.addMessages([msg(1, media: [shared()]), msg(2, media: [shared()])])
        return fixture.referenceCount(sharedId)
    }

    switch kind {
    case "readd-unchanged":
        let c0 = addTwo()
        fixture.addMessages([msg(1, media: [shared()])])
        return [c0, fixture.referenceCount(sharedId)]
    case "edit-in-place":
        let c0 = addTwo()
        fixture.updateMessage(mid(1), message: msg(1, text: "edited", media: [shared()]))
        return [c0, fixture.referenceCount(sharedId)]
    case "freed-all-gone":
        let c0 = addTwo()
        fixture.addMessages([msg(1, media: [shared()])])
        fixture.updateMessage(mid(2), message: msg(2, text: "edited", media: [shared()]))
        fixture.removeMessages([mid(1), mid(2)])
        return [c0, fixture.mediaEntryDesc(sharedId)]
    case "multiplicity":
        let c0 = addTwo()
        fixture.addMessages([msg(1, media: [shared(), shared()])])
        let c1 = fixture.referenceCount(sharedId)
        fixture.addMessages([msg(1, media: [shared()])])
        let c2 = fixture.referenceCount(sharedId)
        fixture.addMessages([msg(1, media: [shared(), shared()])])
        fixture.removeMessages([mid(1)])
        let c3 = fixture.referenceCount(sharedId)
        return [c0, c1, c2, c3]
    case "change-timestamp":
        let c0 = addTwo()
        fixture.updateMessageTimestamp(mid(1), timestamp: 5000)
        let c1 = fixture.referenceCount(sharedId)
        fixture.removeMessages([mid(1)])
        let c2 = fixture.referenceCount(sharedId)
        return [c0, c1, c2]
    case "replace-media":
        let c0 = addTwo()
        let other = P2DMedia(id: MediaId(namespace: 0, id: 777), label: "photo")
        fixture.updateMessage(mid(1), message: msg(1, media: [other]))
        return [c0, fixture.referenceCount(sharedId), fixture.mediaEntryDesc(other.id!)]
    case "readd-embedded":
        let only = P2DMedia(id: MediaId(namespace: 0, id: 888), label: "photo")
        fixture.addMessages([msg(3, media: [only])])
        fixture.addMessages([msg(3, media: [only])])
        let before = fixture.mediaEntryDesc(only.id!)
        fixture.removeMessages([mid(3)])
        let after = fixture.mediaEntryDesc(only.id!)
        return [before, after]
    case "promote-embedded":
        let only = P2DMedia(id: MediaId(namespace: 0, id: 999), label: "gif")
        fixture.addMessages([msg(4, media: [only])])
        fixture.addMessages([msg(5, media: [only])])
        let c1 = fixture.referenceCount(only.id!)
        fixture.removeMessages([mid(4)])
        let c2 = fixture.referenceCount(only.id!)
        return [c1, c2]
    default:
        fatalError("unknown media ref kind \(kind)")
    }
}

private func p2dRunUnembed(_ kind: String) -> [Any] {
    let fixture = P2DTableFixture(name: "Unembed.\(kind)")
    defer { fixture.close() }
    let sharedId = MediaId(namespace: 1, id: 777)
    func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: 500, id: id) }
    func store(_ id: Int32, media: [Media]) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: 1000 + id, text: "m\(id)", media: media)
    }
    func shared() -> P2DMedia { P2DMedia(id: sharedId, label: "shared") }
    func labels(_ id: Int32) -> [String] {
        fixture.transaction { table, _ in
            guard let index = table.messageHistoryIndexTable.getIndex(mid(id)), let m = table.getMessage(index) else {
                fatalError("message \(id) missing")
            }
            return table.renderMessageMedia(referencedMedia: m.referencedMedia, embeddedMediaData: m.embeddedMediaData).map { item in
                if let e = item as? P2DEmbeddedMedia { return e.label }
                if let r = item as? P2DMedia { return r.label }
                return "?"
            }
        }
    }
    func embeddedCount(_ id: Int32) -> Int {
        fixture.transaction { table, _ in
            guard let index = table.messageHistoryIndexTable.getIndex(mid(id)), let m = table.getMessage(index) else {
                fatalError("message \(id) missing")
            }
            return table.renderMessageMedia(referencedMedia: [], embeddedMediaData: m.embeddedMediaData).count
        }
    }

    switch kind {
    case "last":
        fixture.addMessages([store(1, media: [P2DEmbeddedMedia(label: "first"), P2DEmbeddedMedia(label: "second"), shared()])])
        let before = labels(1)
        fixture.addMessages([store(2, media: [shared()])])
        return [before, labels(1), labels(2), fixture.referenceCount(sharedId)]
    case "first":
        fixture.addMessages([store(1, media: [shared(), P2DEmbeddedMedia(label: "after")])])
        let before = labels(1)
        fixture.addMessages([store(2, media: [shared()])])
        return [before, labels(1), labels(2), fixture.referenceCount(sharedId)]
    case "middle":
        let other = P2DMedia(id: MediaId(namespace: 1, id: 778), label: "other")
        fixture.addMessages([store(1, media: [P2DEmbeddedMedia(label: "before"), shared(), other])])
        fixture.addMessages([store(2, media: [shared()])])
        return [labels(1), fixture.referenceCount(sharedId), fixture.mediaEntryDesc(other.id!)]
    case "only":
        fixture.addMessages([store(1, media: [shared()])])
        fixture.addMessages([store(2, media: [shared()])])
        return [labels(1), labels(2), fixture.referenceCount(sharedId), embeddedCount(1), embeddedCount(2)]
    default:
        fatalError("unknown unembed kind \(kind)")
    }
}

private func p2dRunAnchorWhileLoading(_ kind: String) -> [Any] {
    let fixture = P2DFixture(name: "AnchorLoading.\(kind)")
    defer { fixture.close() }
    let chat = FixturePeer(id: p2dPeerId(700), title: "chat")
    fixture.transaction { tx in
        tx.updatePeersInternal([chat], update: { _, u in u })
    }
    func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: 700, id: id) }
    func msg(_ id: Int32, ts: Int32, text: String, group: Int64? = nil) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: ts, text: text, flags: [.Incoming], groupingKey: group)
    }
    func store(_ messages: [StoreMessage]) {
        fixture.transaction { tx in _ = tx.addMessages(messages, location: .Random) }
    }
    func observeAround(_ id: Int32, includeAnchor: Bool) -> P2DFixture.Recorder<MessageHistoryView> {
        fixture.observe(fixture.postbox.aroundIdMessageHistoryViewForLocation(
            .peer(peerId: chat.id, threadId: nil),
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 10,
            trackHoles: true,
            clipHoles: true,
            ignoreRelatedChats: false,
            messageId: mid(id),
            topTaggedMessageIdNamespaces: [],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: [],
            additionalData: [],
            useRootInterfaceStateForThread: false,
            includeAnchorWhileLoading: includeAnchor
        ) |> map { $0.0 })
    }
    func anchorId(_ anchor: MessageHistoryAnchorIndex) -> Any {
        if case let .message(index) = anchor { return index.id.id }
        return NSNull()
    }
    func storeJoinedChannel(albumAt group: Int64? = nil) {
        store([
            msg(3, ts: 30, text: "older"),
            msg(5, ts: 50, text: "a", group: group),
            msg(6, ts: 60, text: "b", group: group),
            msg(7, ts: 70, text: "c")
        ])
        fixture.transaction { tx in
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 5 ... (Int32.max - 1))
        }
    }

    switch kind {
    case "inside-hole":
        store([msg(5, ts: 50, text: "post")])
        let view = observeAround(5, includeAnchor: true).waitForValues(count: 1).last!
        return [view.isLoading, view.isAnchorOnlyWhileLoading, view.isLoadingEarlier, view.holeEarlier, view.holeLater, view.entries.map { $0.message.text }, anchorId(view.anchorIndex)]
    case "album-siblings":
        store([msg(5, ts: 50, text: "a", group: 1), msg(6, ts: 50, text: "b", group: 1)])
        let view = observeAround(6, includeAnchor: true).waitForValues(count: 1).last!
        return [view.isAnchorOnlyWhileLoading, view.entries.map { $0.message.id.id }, view.entries.map { $0.message.text }]
    case "no-read-claim":
        fixture.transaction { tx in
            tx.resetIncomingReadStates([chat.id: [p2dMessageNamespace: .idBased(maxIncomingReadId: 3, maxOutgoingReadId: 0, maxKnownId: 10, count: 2, markedUnread: false)]])
        }
        store([msg(5, ts: 50, text: "post")])
        let view = observeAround(5, includeAnchor: true).waitForValues(count: 1).last!
        return [view.isLoading, view.isAnchorOnlyWhileLoading, view.entries.map { $0.message.text }, view.maxReadIndex?.id.id as Any]
    case "edit-updates":
        store([msg(5, ts: 50, text: "post")])
        let rec = observeAround(5, includeAnchor: true)
        _ = rec.waitForValues(count: 1)
        let edited = msg(5, ts: 50, text: "edited")
        fixture.transaction { tx in tx.updateMessage(mid(5), update: { _ in .update(edited) }) }
        let view = rec.waitForValues(count: 2).last!
        return [view.isLoading, view.entries.map { $0.message.text }]
    case "remove-hole":
        store([msg(5, ts: 50, text: "post")])
        let rec = observeAround(5, includeAnchor: true)
        _ = rec.waitForValues(count: 1)
        fixture.transaction { tx in
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let view = rec.waitForValues(count: 2).last!
        return [view.isLoading, view.isAnchorOnlyWhileLoading, view.entries.map { $0.message.text }, view.entries.map { $0.message.id.id }, anchorId(view.anchorIndex)]
    case "loaded-hole-below":
        storeJoinedChannel()
        let view = observeAround(6, includeAnchor: true).waitForValues(count: 1).last!
        return [view.isLoading, view.isAnchorOnlyWhileLoading, view.holeEarlier, view.entries.map { $0.message.text }, anchorId(view.anchorIndex)]
    case "copy-anchor":
        storeJoinedChannel()
        let view = observeAround(6, includeAnchor: true).waitForValues(count: 1).last!
        let copy = view.anchorOnlyWhileLoading()!
        return [copy.entries.map { $0.message.text }, copy.isLoading, copy.isLoadingEarlier, copy.isAnchorOnlyWhileLoading, copy.holeEarlier, copy.holeLater, anchorId(copy.anchorIndex)]
    case "copy-album":
        storeJoinedChannel(albumAt: 1)
        let view = observeAround(6, includeAnchor: true).waitForValues(count: 1).last!
        let copy = view.anchorOnlyWhileLoading()
        return [copy?.entries.map { $0.message.id.id } as Any, copy?.entries.map { $0.message.text } as Any]
    default:
        fatalError("unknown anchor loading kind \(kind)")
    }
}

private func p2dRunCombinedLocation(_ kind: String) -> [Any] {
    let fixture = P2DFixture(name: "CombinedLocation.\(kind)")
    defer { fixture.close() }
    let tag = MessageTags(rawValue: 1 << 0)
    let channel = FixturePeer(id: p2dPeerId(600), title: "channel")
    let group = FixturePeer(id: p2dPeerId(601), title: "group")
    fixture.transaction { tx in
        tx.updatePeersInternal([channel, group], update: { _, u in u })
    }
    func store(_ peer: FixturePeer, namespace: MessageId.Namespace = p2dMessageNamespace, ids: [Int32], timestamps: [Int32]) {
        fixture.transaction { tx in
            let msgs = zip(ids, timestamps).map { id, ts in
                p2dStoreMessage(id: MessageId(peerId: peer.id, namespace: namespace, id: id), timestamp: ts, tags: tag)
            }
            _ = tx.addMessages(msgs, location: .Random)
        }
    }
    func locations() -> [String] {
        let sig = fixture.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: channel.id, threadId: nil),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 20,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [],
            tag: .tag(tag),
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: .combinedLocation
        ) |> map { $0.0 }
        let view = fixture.observe(sig).waitForValues(count: 1).last!
        return view.entries.map { entry in
            let p = entry.message.id.peerId == channel.id ? "channel" : "group"
            let loc = entry.location.map { "\($0.index) of \($0.count)" } ?? "none"
            return "\(p) \(entry.message.id.namespace):\(entry.message.id.id) \(loc)"
        }
    }

    if kind == "hole-clips-group" {
        store(group, ids: [1, 2, 3], timestamps: [100, 200, 300])
        store(channel, ids: [10, 11], timestamps: [1000, 1100])
        fixture.transaction { tx in
            tx.addHole(peerId: channel.id, threadId: nil, namespace: p2dMessageNamespace, space: .tag(tag), range: 1 ... 9)
            tx.updatePeerCachedData(peerIds: [channel.id], update: { _, _ in
                FixtureCachedPeerData(peerIds: [], associatedHistoryMessageId: MessageId(peerId: group.id, namespace: p2dMessageNamespace, id: 3))
            })
        }
        return [locations().map { $0.components(separatedBy: " ").prefix(2).joined(separator: " ") }]
    } else {
        store(channel, ids: [1, 2], timestamps: [1000, 2000])
        store(channel, namespace: 1, ids: [1], timestamps: [1500])
        return [locations()]
    }
}

private func p2dRunHoldBack(_ kind: String) -> [Any] {
    let fixture = P2DFixture(name: "HoldBack.\(kind)")
    defer { fixture.close() }
    let chat = FixturePeer(id: p2dPeerId(730), title: "channel")
    fixture.transaction { tx in
        tx.updatePeersInternal([chat], update: { _, u in u })
    }
    func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: 730, id: id) }
    func msg(_ id: Int32) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: id * 10, text: "post \(id)", flags: [.Incoming])
    }
    func storeFilled() {
        fixture.transaction { tx in
            _ = tx.addMessages((1 ... 5).map(msg), location: .Random)
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
    }
    func store(_ ids: [Int32], hole: ClosedRange<Int32>? = nil) {
        fixture.transaction { tx in
            if let hole {
                tx.addHole(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: hole)
            }
            _ = tx.addMessages(ids.map(msg), location: .Random)
        }
    }
    func fill(_ ids: [Int32], closing hole: ClosedRange<Int32>) {
        fixture.transaction { tx in
            _ = tx.addMessages(ids.map(msg), location: .Random)
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: hole)
        }
    }
    func observeBottom(keeping keptIds: [Int32] = []) -> P2DFixture.Recorder<(MessageHistoryView, ViewUpdateType)> {
        fixture.observe(fixture.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: chat.id, threadId: nil),
            anchor: .upperBound,
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 20,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: [],
            keepingMessageIdsUnderHoles: Set(keptIds.map(mid))
        ) |> map { ($0.0, $0.1) })
    }
    func ids(_ view: MessageHistoryView) -> [Int32] { view.entries.map { $0.message.id.id } }

    switch kind {
    case "new-view-reports-hole":
        storeFilled()
        store([9], hole: 6 ... 8)
        fill([8], closing: 8 ... 8)
        let holes = fixture.observe(fixture.postbox.messageHistoryHolesView())
        let rec = observeBottom(keeping: Array(1 ... 5))
        let view = rec.waitForValues(count: 1).last!.0
        let reported = p2dWaitForReportedHole(peerId: chat.id, containing: 7, in: holes)
        return [ids(view), reported]
    case "clipped-holds-newer":
        storeFilled()
        store([7], hole: 1 ... 6)
        let rec = observeBottom(keeping: Array(1 ... 5))
        let v1 = ids(rec.waitForValues(count: 1).last!.0)
        store([6])
        let v2 = ids(rec.waitForValues(count: 2).last!.0)
        fill([], closing: 1 ... 6)
        let v3 = ids(rec.waitForValues(count: 3).last!.0)
        return [v1, v2, v3]
    case "below-added-hole":
        fixture.transaction { tx in
            _ = tx.addMessages([2, 4].map(msg), location: .Random)
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 5 ... (Int32.max - 1))
        }
        let rec = observeBottom()
        let v1 = ids(rec.waitForValues(count: 1).last!.0)
        store([14], hole: 7 ... 13)
        let v2 = ids(rec.waitForValues(count: 2).last!.0)
        store([7])
        let v3 = ids(rec.waitForValues(count: 3).last!.0)
        fill(Array(8 ... 13), closing: 7 ... 13)
        let v4 = ids(rec.waitForValues(count: 4).last!.0)
        return [v1, v2, v3, v4]
    default:
        fatalError("unknown holdback kind \(kind)")
    }
}

private enum P2DInterestContent {
    case none
    case embedded(Int)
    case referenced(Int)
    case both
    case shared
}

private func p2dRunInterestMedia(_ kind: String, seedString: String? = nil) -> [Any] {
    let peer = p2dPeerId(410)
    let sharedMediaId = MediaId(namespace: 1, id: 9_999_999)
    func mid(_ id: Int32) -> MessageId { MessageId(peerId: peer, namespace: p2dMessageNamespace, id: id) }
    func media(for id: Int32, content: P2DInterestContent, version: Int = 0) -> [Media] {
        switch content {
        case .none: return []
        case let .embedded(c): return (0 ..< c).map { P2DEmbeddedMedia(label: "e\(id).\($0).\(version)") }
        case let .referenced(c): return (0 ..< c).map { P2DMedia(id: MediaId(namespace: 1, id: Int64(id) * 100 + Int64($0)), label: "r\(id).\($0).\(version)") }
        case .both: return [P2DEmbeddedMedia(label: "e\(id).\(version)"), P2DMedia(id: MediaId(namespace: 1, id: Int64(id) * 100 + 50), label: "r\(id).\(version)")]
        case .shared: return [P2DMedia(id: sharedMediaId, label: "s.\(version)")]
        }
    }
    func msg(_ id: Int32, content: P2DInterestContent, version: Int = 0) -> StoreMessage {
        p2dStoreMessage(id: mid(id), timestamp: 1000 + id, text: "m\(id)", media: media(for: id, content: content, version: version), flags: [.Incoming])
    }

    if kind == "raw-predicate" {
        let fixture = P2DTableFixture(name: "InterestMedia.Raw")
        defer { fixture.close() }
        let contents: [(Int32, P2DInterestContent)] = [(1, .none), (2, .embedded(1)), (3, .referenced(1)), (4, .both), (5, .embedded(3))]
        fixture.addMessages(contents.map { msg($0.0, content: $0.1) })
        let initial: [Bool] = fixture.transaction { table, _ in
            contents.map { id, _ in
                let index = table.messageHistoryIndexTable.getIndex(mid(id))!
                let inter = table.getMessage(index)!
                return MutableMessageOfInterestHolesView.mightCarryMedia(.IntermediateMessageEntry(inter, nil, nil))
            }
        }
        fixture.updateMessage(mid(5), message: msg(5, content: .none))
        let after5: Bool = fixture.transaction { table, _ in
            let index = table.messageHistoryIndexTable.getIndex(mid(5))!
            let inter = table.getMessage(index)!
            return MutableMessageOfInterestHolesView.mightCarryMedia(.IntermediateMessageEntry(inter, nil, nil))
        }
        return [initial, after5]
    }

    let fixture = P2DFixture(name: "InterestMedia.\(kind)")
    defer { fixture.close() }

    func seed(_ messages: [StoreMessage], readUpTo maxReadId: Int32, unread: Int32) {
        fixture.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: peer, title: "Chat")], update: { _, u in u })
            _ = tx.addMessages(messages, location: .Random)
            tx.closeHistoryRange(peerId: peer, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            tx.resetIncomingReadStates([peer: [p2dMessageNamespace: .idBased(maxIncomingReadId: maxReadId, maxOutgoingReadId: maxReadId, maxKnownId: 1000, count: unread, markedUnread: false)]])
        }
    }
    func observe() -> P2DFixture.Recorder<MessageOfInterestHolesView> {
        let rec = fixture.observe(.messageOfInterestHole(location: .peer(peerId: peer, threadId: nil), namespace: p2dMessageNamespace, count: 20), as: MessageOfInterestHolesView.self)
        rec.waitForValues(count: 1)
        return rec
    }
    func labels(_ items: [HolesViewMedia]) -> [String] {
        items.map { item in
            if let e = item.media as? P2DEmbeddedMedia { return "\(item.index.id.id):\(e.label)" }
            if let r = item.media as? P2DMedia { return "\(item.index.id.id):\(r.label)" }
            return "\(item.index.id.id):?"
        }
    }
    func current(_ rec: P2DFixture.Recorder<MessageOfInterestHolesView>) -> [String] {
        labels(rec.values.last?.closestLaterMedia ?? [])
    }
    func expectedLabels(maxReadId: Int32) -> [String] {
        let (stored, unreadCount): ([Message], Int32) = fixture.transaction { tx in
            ((1 ... 60).compactMap { tx.getMessage(mid($0)) }, tx.getCombinedPeerReadState(peer)?.count ?? 0)
        }
        if unreadCount == 0 { return [] }
        let sorted = stored.sorted(by: { $0.index < $1.index })
        var start = -1
        for (pos, m) in sorted.enumerated() where m.id.id <= maxReadId { start = pos }
        var result: [String] = []
        for m in sorted[max(0, start)...] {
            for item in m.media {
                if let e = item as? P2DEmbeddedMedia { result.append("\(m.id.id):\(e.label)") }
                else if let r = item as? P2DMedia { result.append("\(m.id.id):\(r.label)") }
            }
            if result.count >= 3 { break }
        }
        return result
    }

    switch kind {
    case "after-anchor":
        seed([
            msg(1, content: .embedded(1)),
            msg(2, content: .none),
            msg(3, content: .none),
            msg(4, content: .referenced(1)),
            msg(5, content: .none),
            msg(6, content: .embedded(2)),
            msg(7, content: .referenced(1))
        ], readUpTo: 3, unread: 4)
        let rec = observe()
        return [current(rec)]
    case "in-anchor":
        seed([
            msg(1, content: .none),
            msg(2, content: .both),
            msg(3, content: .none)
        ], readUpTo: 2, unread: 1)
        let rec = observe()
        return [current(rec)]
    case "edit-remove-replace":
        seed([
            msg(1, content: .none),
            msg(2, content: .embedded(1)),
            msg(3, content: .referenced(1))
        ], readUpTo: 1, unread: 2)
        let rec = observe()
        let v1 = current(rec)
        fixture.transaction { tx in
            tx.updateMessage(mid(2), update: { _ in .update(msg(2, content: .none)) })
        }
        rec.waitForValues(count: 2)
        let v2 = current(rec)
        fixture.transaction { tx in
            tx.updateMessage(mid(3), update: { _ in .update(msg(3, content: .embedded(1), version: 1)) })
        }
        rec.waitForValues(count: 3)
        let v3 = current(rec)
        return [v1, v2, v3]
    case "rename-chat":
        seed([
            msg(1, content: .none),
            msg(2, content: .embedded(1))
        ], readUpTo: 1, unread: 1)
        let rec = observe()
        let t1 = (rec.values.last?.closestLaterMedia.first?.peer as? FixturePeer)?.title ?? ""
        fixture.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: peer, title: "Renamed")], update: { _, u in u })
        }
        rec.waitForValues(count: 2)
        let t2 = (rec.values.last?.closestLaterMedia.first?.peer as? FixturePeer)?.title ?? ""
        return [t1, t2]
    case "random":
        var rng = UInt64(seedString!)!
        func next(_ bound: Int) -> Int {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Int((rng >> 33) % UInt64(bound))
        }
        let contents: [P2DInterestContent] = [.none, .none, .embedded(1), .embedded(2), .referenced(1), .referenced(2), .both, .shared]
        var present: [Int32: Int] = [:]
        var initial: [StoreMessage] = []
        for id in Int32(1) ... 10 where next(3) != 0 || id == 5 {
            let c = next(contents.count)
            present[id] = c
            initial.append(msg(id, content: contents[c]))
        }
        var maxReadId: Int32 = 5
        seed(initial, readUpTo: maxReadId, unread: 3)
        let rec = observe()
        var mismatches = 0
        var nonNilHoles = 0
        let initialLabels = current(rec)
        if initialLabels != expectedLabels(maxReadId: maxReadId) { mismatches += 1 }
        for step in 0 ..< 300 {
            let op = next(6)
            fixture.transaction { tx in
                switch op {
                case 0:
                    let id = Int32(1 + next(10))
                    if present[id] == nil {
                        let c = next(contents.count)
                        present[id] = c
                        _ = tx.addMessages([msg(id, content: contents[c], version: step)], location: .Random)
                    }
                case 1:
                    let candidates = present.keys.filter { $0 != maxReadId }.sorted()
                    if !candidates.isEmpty {
                        let id = candidates[next(candidates.count)]
                        present[id] = nil
                        tx.deleteMessages([mid(id)], forEachMedia: nil)
                    }
                case 2, 3:
                    let candidates = present.keys.sorted()
                    if !candidates.isEmpty {
                        let id = candidates[next(candidates.count)]
                        let c = next(contents.count)
                        present[id] = c
                        tx.updateMessage(mid(id), update: { _ in .update(msg(id, content: contents[c], version: step)) })
                    }
                case 4:
                    _ = tx.updateMedia(sharedMediaId, update: P2DMedia(id: sharedMediaId, label: "s.u\(step)"))
                default:
                    let candidates = present.keys.sorted()
                    if !candidates.isEmpty {
                        maxReadId = candidates[next(candidates.count)]
                        let unread = Int32(present.keys.filter { $0 > maxReadId }.count)
                        tx.resetIncomingReadStates([peer: [p2dMessageNamespace: .idBased(maxIncomingReadId: maxReadId, maxOutgoingReadId: maxReadId, maxKnownId: 1000, count: max(1, unread), markedUnread: false)]])
                    }
                }
            }
            if current(rec) != expectedLabels(maxReadId: maxReadId) { mismatches += 1 }
            if rec.values.last?.closestHole != nil { nonNilHoles += 1 }
        }
        return [mismatches, nonNilHoles, 300, initialLabels, current(rec)]
    default:
        fatalError("unknown interest media kind \(kind)")
    }
}

private func p2dRunRecentlyDeleted(_ kind: String) -> [Any] {
    let peer: Int64 = 900
    let peerId = p2dPeerId(peer)
    func mid(_ id: Int32, p: Int64? = nil) -> MessageId { p2dMessageId(peer: p ?? peer, id: id) }
    func makeRecord(_ clock: P2DClock, capacity: Int = 100, rangeCapacity: Int = 10) -> RecentlyDeletedMessages {
        RecentlyDeletedMessages(lifetime: 300.0, capacity: capacity, rangeCapacity: rangeCapacity, now: { clock.time })
    }

    switch kind {
    case "records":
        let record = makeRecord(P2DClock())
        record.add(ids: [mid(5)])
        record.add(globalIds: [7])
        record.add(peerId: peerId, namespace: p2dMessageNamespace, range: 20 ... 30)
        return [
            record.contains(mid(5), matchesGlobalId: false),
            record.contains(mid(6), matchesGlobalId: false),
            record.contains(mid(5, p: 901), matchesGlobalId: false),
            record.contains(mid(7, p: 901), matchesGlobalId: true),
            record.contains(mid(7), matchesGlobalId: false),
            record.contains(mid(20), matchesGlobalId: false),
            record.contains(mid(25), matchesGlobalId: false),
            record.contains(mid(30), matchesGlobalId: false),
            record.contains(mid(19), matchesGlobalId: false),
            record.contains(mid(31), matchesGlobalId: false),
            record.contains(mid(25, p: 901), matchesGlobalId: false),
            record.contains(MessageId(peerId: peerId, namespace: p2dMessageNamespace + 1, id: 25), matchesGlobalId: false)
        ]
    case "expire":
        let clock = P2DClock()
        let record = makeRecord(clock)
        record.add(ids: [mid(5)])
        record.add(globalIds: [7])
        record.add(peerId: peerId, namespace: p2dMessageNamespace, range: 20 ... 30)
        clock.time += 299.0
        let at299 = [
            record.contains(mid(5), matchesGlobalId: false),
            record.contains(mid(7), matchesGlobalId: true),
            record.contains(mid(25), matchesGlobalId: false)
        ]
        clock.time += 1.0
        let at300 = [
            record.contains(mid(5), matchesGlobalId: false),
            record.contains(mid(7), matchesGlobalId: true),
            record.contains(mid(25), matchesGlobalId: false)
        ]
        record.add(ids: [mid(6)])
        let afterFresh = [
            record.contains(mid(6), matchesGlobalId: false),
            record.contains(mid(5), matchesGlobalId: false)
        ]
        return [at299, at300, afterFresh]
    case "capacity":
        let record = makeRecord(P2DClock(), capacity: 3)
        record.add(ids: [mid(1), mid(2), mid(3)])
        record.add(ids: [mid(4)])
        let after4 = [
            record.contains(mid(1), matchesGlobalId: false),
            record.contains(mid(2), matchesGlobalId: false),
            record.contains(mid(4), matchesGlobalId: false)
        ]
        record.add(globalIds: [9])
        let afterGlobal = [
            record.contains(mid(2), matchesGlobalId: false),
            record.contains(mid(3), matchesGlobalId: false),
            record.contains(mid(9), matchesGlobalId: true)
        ]
        return [after4, afterGlobal]
    case "rerecord":
        let record = makeRecord(P2DClock(), capacity: 2)
        record.add(ids: [mid(1)])
        record.add(ids: [mid(2)])
        record.add(ids: [mid(1)])
        let p1 = [record.contains(mid(1), matchesGlobalId: false), record.contains(mid(2), matchesGlobalId: false)]
        record.add(ids: [mid(3)])
        let p2 = [
            record.contains(mid(2), matchesGlobalId: false),
            record.contains(mid(1), matchesGlobalId: false),
            record.contains(mid(3), matchesGlobalId: false)
        ]
        let ageClock = P2DClock()
        let aged = makeRecord(ageClock)
        aged.add(ids: [mid(1)])
        ageClock.time = 1200.0
        aged.add(ids: [mid(1)])
        ageClock.time = 1301.0
        aged.add(ids: [mid(2)])
        let at1301 = aged.contains(mid(1), matchesGlobalId: false)
        ageClock.time = 1500.0
        let at1500 = aged.contains(mid(1), matchesGlobalId: false)
        return [p1, p2, at1301, at1500]
    case "delete-messages":
        let fixture = P2DFixture(name: "RecentDel.DeleteMessages")
        defer { fixture.close() }
        fixture.transaction { tx in
            _ = tx.addMessages([1, 2, 3].map { p2dStoreMessage(id: mid($0), timestamp: 1000 + $0, text: "m\($0)") }, location: .Random)
        }
        fixture.transaction { tx in
            tx.deleteMessages([mid(2), mid(50)], forEachMedia: nil)
        }
        let deleted: [Int32] = fixture.transaction { tx in
            [1, 2, 3, 50, 51].filter { tx.wasMessageDeletedRecently(mid($0)) }
        }
        return [deleted]
    case "forget-chat":
        let record = makeRecord(P2DClock())
        record.add(ids: [mid(5), mid(5, p: 901)])
        record.add(globalIds: [7])
        record.add(peerId: peerId, namespace: p2dMessageNamespace, range: 20 ... 30)
        record.add(peerId: p2dPeerId(901), namespace: p2dMessageNamespace, range: 20 ... 30)
        record.forget(peerId: peerId)
        let afterForget = [
            record.contains(mid(5), matchesGlobalId: false),
            record.contains(mid(25), matchesGlobalId: false),
            record.contains(mid(5, p: 901), matchesGlobalId: false),
            record.contains(mid(25, p: 901), matchesGlobalId: false),
            record.contains(mid(7), matchesGlobalId: true)
        ]
        record.add(ids: [mid(5)])
        return [afterForget, record.contains(mid(5), matchesGlobalId: false)]
    case "forgotten-capacity":
        let record = makeRecord(P2DClock(), capacity: 3)
        record.add(ids: [mid(1)])
        record.add(ids: [mid(1, p: 901), mid(2, p: 901)])
        record.forget(peerId: p2dPeerId(901))
        record.add(ids: [mid(2), mid(3)])
        return [
            record.contains(mid(1), matchesGlobalId: false),
            record.contains(mid(2), matchesGlobalId: false),
            record.contains(mid(3), matchesGlobalId: false),
            record.contains(mid(1, p: 901), matchesGlobalId: false)
        ]
    case "tx-forget":
        let fixture = P2DFixture(name: "RecentDel.TxForget")
        defer { fixture.close() }
        fixture.transaction { tx in
            _ = tx.addMessages([1, 2].map { p2dStoreMessage(id: mid($0), timestamp: 1000 + $0, text: "m\($0)") }, location: .Random)
        }
        fixture.transaction { tx in
            tx.clearHistory(peerId, threadId: nil, minTimestamp: nil, maxTimestamp: nil, namespaces: .all, forEachMedia: nil)
            tx.forgetRecentlyDeletedMessages(peerId: peerId)
        }
        let deleted: [Int32] = fixture.transaction { tx in
            [1, 2].filter { tx.wasMessageDeletedRecently(mid($0)) }
        }
        return [deleted]
    default:
        fatalError("unknown recently deleted kind \(kind)")
    }
}

private func p2dRunRecentlyEdited(_ kind: String) -> [Any] {
    let peer: Int64 = 900
    func mid(_ id: Int32, p: Int64? = nil) -> MessageId { p2dMessageId(peer: p ?? peer, id: id) }
    func edit(_ id: Int32, _ text: String, p: Int64? = nil) -> StoreMessage {
        p2dStoreMessage(id: mid(id, p: p), timestamp: 1000 + id, text: text)
    }
    func makeRecord(_ clock: P2DClock) -> RecentlyEditedMessages {
        RecentlyEditedMessages(lifetime: 300.0, capacity: 100, now: { clock.time })
    }

    switch kind {
    case "latest":
        let record = makeRecord(P2DClock())
        record.add(edit(5, "first"))
        record.add(edit(5, "second"))
        return [
            record.edit(of: mid(5), since: 0.0)?.text as Any,
            record.edit(of: mid(6), since: 0.0)?.text as Any,
            record.edit(of: mid(5, p: 901), since: 0.0)?.text as Any
        ]
    case "parts":
        let clock = P2DClock()
        let record = makeRecord(clock)
        record.addPart("a", part: 0, of: mid(5))
        record.addPart("poll", part: 1, of: mid(5))
        let initial: [Any] = [
            (record.part(0, of: mid(5), since: 1000.0) as? String) as Any,
            (record.part(1, of: mid(5), since: 0.0) as? String) as Any,
            (record.part(0, of: mid(6), since: 0.0) as? String) as Any,
            (record.part(0, of: mid(5), since: 1000.5) as? String) as Any,
            record.edit(of: mid(5), since: 0.0)?.text as Any
        ]
        clock.time += 1.0
        record.add(edit(5, "edited"))
        let afterEdit: [Any] = [
            (record.part(0, of: mid(5), since: 0.0) as? String) as Any,
            (record.part(1, of: mid(5), since: 0.0) as? String) as Any
        ]
        clock.time += 1.0
        record.addPart("b", part: 0, of: mid(5))
        let afterNewPart: Any = (record.part(0, of: mid(5), since: 0.0) as? String) as Any
        clock.time += 300.0
        let afterExpire: Any = (record.part(0, of: mid(5), since: 0.0) as? String) as Any
        return [initial, afterEdit, afterNewPart, afterExpire]
    case "tx":
        let fixture = P2DFixture(name: "RecentEdit.Tx")
        defer { fixture.close() }
        let fetchWentOutAt = ProcessInfo.processInfo.systemUptime
        let e = edit(5, "edited")
        let id = mid(5)
        fixture.transaction { tx in
            tx.recordMessageEdit(e)
        }
        let after = ProcessInfo.processInfo.systemUptime + 1.0
        let found: [Any] = fixture.transaction { tx in
            [tx.recentMessageEdit(id, since: fetchWentOutAt)?.text as Any, tx.recentMessageEdit(id, since: after)?.text as Any]
        }
        return found
    default:
        fatalError("unknown recently edited kind \(kind)")
    }
}

private func p2dRunSecretChatReadPush(_ kind: String) -> [Any] {
    let fixture = P2DFixture(name: "SecretReadPush.\(kind)")
    defer { fixture.close() }
    let peerId = p2dPeerId(900)
    let messageTimestamp: Int32 = 1_700_000_000

    func msg(_ id: Int32) -> StoreMessage {
        p2dStoreMessage(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: id), timestamp: messageTimestamp + id, text: "m\(id)", flags: [.Incoming])
    }
    func seedNeverRead(unreadCount: Int32, messages: [StoreMessage]) {
        fixture.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: peerId, title: "Secret")], update: { _, u in u })
            if !messages.isEmpty {
                _ = tx.addMessages(messages, location: .Random)
            }
            tx.resetIncomingReadStates([peerId: [p2dMessageNamespace: .indexBased(
                maxIncomingReadIndex: MessageIndex.lowerBound(peerId: peerId),
                maxOutgoingReadIndex: MessageIndex.lowerBound(peerId: peerId),
                count: unreadCount,
                markedUnread: false
            )]])
        }
    }
    func pushedMaxDate() -> Any {
        fixture.transaction { tx -> Any in
            guard let states = tx.getPeerReadStates(peerId) else { return NSNull() }
            for (ns, state) in states where ns == p2dMessageNamespace {
                if case let .indexBased(maxIn, _, _, _) = state {
                    return maxIn.timestamp
                }
            }
            return NSNull()
        }
    }
    func unreadCount() -> Any {
        fixture.transaction { tx -> Any in
            tx.getCombinedPeerReadState(peerId)?.count as Any
        }
    }
    func opKind(_ ops: [PeerId: PeerReadStateSynchronizationOperation]?) -> Any {
        guard let op = ops?[peerId] else { return NSNull() }
        switch op {
        case .Push: return "push"
        case .Validate: return "validate"
        }
    }

    switch kind {
    case "id-only":
        seedNeverRead(unreadCount: 1, messages: [msg(1)])
        let ops = fixture.observe(fixture.postbox.synchronizePeerReadStatesView() |> map { $0.operations })
        let initial = opKind(ops.waitForValues(count: 1).last)
        fixture.transaction { tx in
            _ = tx.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: 1), timestamp: 0))
        }
        let after = opKind(ops.waitForValues(count: 2).last)
        return [initial, after, pushedMaxDate()]
    case "full-index":
        seedNeverRead(unreadCount: 1, messages: [msg(1)])
        let ops = fixture.observe(fixture.postbox.synchronizePeerReadStatesView() |> map { $0.operations })
        let initial = opKind(ops.waitForValues(count: 1).last)
        fixture.transaction { tx in
            _ = tx.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: 1), timestamp: messageTimestamp + 1))
        }
        let after = opKind(ops.waitForValues(count: 2).last)
        return [initial, after, pushedMaxDate()]
    case "unknown-ns":
        seedNeverRead(unreadCount: 1, messages: [msg(1)])
        let ops = fixture.observe(fixture.postbox.synchronizePeerReadStatesView() |> map { $0.operations })
        let initial = opKind(ops.waitForValues(count: 1).last)
        fixture.transaction { tx in
            _ = tx.applyInteractiveReadMaxIndex(MessageIndex(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace + 1, id: 1), timestamp: 0))
        }
        let after = opKind(ops.waitForValues(count: 2).last)
        return [initial, after, pushedMaxDate(), unreadCount()]
    case "mark-unread":
        seedNeverRead(unreadCount: 0, messages: [])
        let ops = fixture.observe(fixture.postbox.synchronizePeerReadStatesView() |> map { $0.operations })
        let initial = opKind(ops.waitForValues(count: 1).last)
        fixture.transaction { tx in
            tx.applyMarkUnread(peerId: peerId, namespace: p2dMessageNamespace, value: true, interactive: true)
        }
        let after = opKind(ops.waitForValues(count: 2).last)
        return [initial, after, pushedMaxDate()]
    default:
        fatalError("unknown secret read push kind \(kind)")
    }
}

private func p2dRunBenchSpaceNewestId() -> [Any] {
    let peer = p2dPeerId(1)
    let tag = MessageTags(rawValue: 4)
    let stored: Int32 = 400
    func date(_ id: Int32) -> Int32 { 1_000_000 + id * 10 }

    func runWorkload(name: String, tagged: ClosedRange<Int32>, imported: Int32, anchor: MessageHistoryAnchor, page: ClosedRange<Int32>, floor: Int32) -> [Any] {
        let fixture = P2DFixture(name: name, seedConfiguration: p2dSeedConfiguration(holeTags: [tag]))
        defer { fixture.close() }
        let messages: [StoreMessage] = (1 ... stored).map { id in
            p2dStoreMessage(id: MessageId(peerId: peer, namespace: p2dMessageNamespace, id: id), timestamp: date(id), tags: tagged.contains(id) ? tag : [])
        } + (0 ..< imported).map { i in
            p2dStoreMessage(id: MessageId(peerId: peer, namespace: p2dMessageNamespace, id: stored + 1 + i), timestamp: date(tagged.upperBound) - 1 - i % 5)
        }
        fixture.transaction { tx in
            _ = tx.addMessages(messages, location: .Random)
        }
        fixture.reopen(seedConfiguration: p2dSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2dMessageNamespace]],
            holeTags: [tag]
        ))
        if case .id = anchor {
            fixture.transaction { tx in
                tx.setMessageHistoryAnchor(peerId: peer, namespace: p2dMessageNamespace, anchor: anchor)
            }
        }
        let pageMessages = page.map { id in
            p2dStoreMessage(id: MessageId(peerId: peer, namespace: p2dMessageNamespace, id: id), timestamp: date(id), tags: tag)
        }
        var beforeResults: [Any] = []
        var afterResults: [Any] = []
        for _ in 0 ..< 3 {
            let b: Int32? = fixture.transaction { tx in
                tx.getMessageHistorySpaceNewestId(peerId: peer, threadId: nil, namespace: p2dMessageNamespace, space: .tag(tag), floor: floor)
            }
            let a: Int32? = fixture.transaction { tx in
                _ = tx.addMessages(pageMessages, location: .Fill(.tag(tag), threadId: nil, range: page))
                return tx.getMessageHistorySpaceNewestId(peerId: peer, threadId: nil, namespace: p2dMessageNamespace, space: .tag(tag), floor: floor)
            }
            beforeResults.append(b as Any)
            afterResults.append(a as Any)
        }
        return [beforeResults, afterResults]
    }

    let a = runWorkload(name: "bench-newest-a", tagged: 1 ... 300, imported: 0, anchor: .id(stored), page: 251 ... 300, floor: stored)
    let b = runWorkload(name: "bench-newest-b", tagged: 1 ... 10, imported: 0, anchor: .none, page: 1 ... 10, floor: 0)
    let c = runWorkload(name: "bench-newest-c", tagged: 1 ... 10, imported: 100, anchor: .none, page: 1 ... 10, floor: 0)
    let d = runWorkload(name: "bench-newest-d", tagged: 1 ... 200, imported: 0, anchor: .none, page: 151 ... 200, floor: 0)
    return [a, b, c, d]
}

private func p2dRunBenchThreadTagSpaces() -> [Any] {
    let holeTags: Set<MessageTags> = Set([1, 2, 4, 8, 16, 64, 128, 256, 512, 1024, 4096, 8192, 16384].map { MessageTags(rawValue: $0) })
    let peer = p2dPeerId(1)
    let topics = 30
    func makeSeed(_ tags: Set<MessageTags>) -> SeedConfiguration {
        p2dSeedConfiguration(
            anchoredNamespaces: [PeerId.Namespace._internalFromInt32Value(0): [p2dMessageNamespace]],
            holeTags: tags,
            threadHoles: true
        )
    }
    func makeForum(name: String, tags: Set<MessageTags>) -> P2DFixture {
        let fixture = P2DFixture(name: name, seedConfiguration: makeSeed(tags))
        fixture.transaction { tx in
            tx.setMessageHistoryAnchor(peerId: peer, namespace: p2dMessageNamespace, anchor: .id(1))
            for topic in 1 ... topics {
                let id = MessageId(peerId: peer, namespace: p2dMessageNamespace, id: Int32(1 + topic))
                _ = tx.addMessages([p2dStoreMessage(id: id, timestamp: Int32(1 + topic), threadId: Int64(topic))], location: .Random)
                _ = tx.getHoles(peerId: peer, threadId: Int64(topic), namespace: p2dMessageNamespace, space: .everywhere, in: 1 ... 10)
            }
        }
        return fixture
    }

    let warm = makeForum(name: "bench-gap", tags: holeTags)
    for i in 0 ..< 3 {
        let lo = Int32(10_000 + i * 100)
        warm.transaction { tx in
            tx.addHoleInEverySpace(peerId: peer, namespace: p2dMessageNamespace, range: lo ... (lo + 50))
        }
    }
    let warmVerified: Bool = warm.transaction { tx in
        for topic in [1, 15, topics] {
            let ev = tx.getHoles(peerId: peer, threadId: Int64(topic), namespace: p2dMessageNamespace, space: .everywhere, in: 10_000 ... 10_050)
            if ev != IndexSet(integersIn: 10_000 ... 10_050) { return false }
            for tag in holeTags {
                let th = tx.getHoles(peerId: peer, threadId: Int64(topic), namespace: p2dMessageNamespace, space: .tag(tag), in: 10_200 ... 10_250)
                if th != IndexSet(integersIn: 10_200 ... 10_250) { return false }
            }
        }
        return true
    }
    warm.close()

    let upgrade = makeForum(name: "bench-upgrade", tags: [])
    upgrade.reopen(seedConfiguration: makeSeed(holeTags))
    upgrade.transaction { tx in
        tx.addHoleInEverySpace(peerId: peer, namespace: p2dMessageNamespace, range: 10_000 ... 10_050)
    }
    let upgradeVerified: Bool = upgrade.transaction { tx in
        for topic in [1, 15, topics] {
            let ev = tx.getHoles(peerId: peer, threadId: Int64(topic), namespace: p2dMessageNamespace, space: .everywhere, in: 10_000 ... 10_050)
            if ev != IndexSet(integersIn: 10_000 ... 10_050) { return false }
            for tag in holeTags {
                let th = tx.getHoles(peerId: peer, threadId: Int64(topic), namespace: p2dMessageNamespace, space: .tag(tag), in: 10_000 ... 10_050)
                if th != IndexSet(integersIn: 10_000 ... 10_050) { return false }
            }
        }
        return true
    }
    upgrade.close()

    let channel = P2DFixture(name: "bench-in-order", seedConfiguration: makeSeed(holeTags))
    channel.transaction { tx in
        tx.setMessageHistoryAnchor(peerId: peer, namespace: p2dMessageNamespace, anchor: .id(1))
    }
    for i in 0 ..< 20 {
        let id = MessageId(peerId: peer, namespace: p2dMessageNamespace, id: Int32(2 + i))
        channel.transaction { tx in
            _ = tx.addMessages([p2dStoreMessage(id: id, timestamp: Int32(2 + i), tags: MessageTags(rawValue: 1), threadId: 1)], location: .InOrder)
        }
    }
    let inOrderVerified: [Any] = channel.transaction { tx in
        let storedCount = (2 ... 21).filter { tx.getMessage(MessageId(peerId: peer, namespace: p2dMessageNamespace, id: Int32($0))) != nil }.count
        let evHoles = tx.getHoles(peerId: peer, threadId: 1, namespace: p2dMessageNamespace, space: .everywhere, in: 2 ... 21).count
        let tagHoles = tx.getHoles(peerId: peer, threadId: 1, namespace: p2dMessageNamespace, space: .tag(MessageTags(rawValue: 1)), in: 2 ... 21).count
        return [storedCount, evHoles, tagHoles]
    }
    channel.close()

    return [warmVerified, upgradeVerified, inOrderVerified]
}

func phase2HistoryMiscDProbe(_ op: [Any]) -> [Any] {
    let cmd = op[1] as! String
    switch cmd {
    case "chatlist-rename-top-topic":
        return p2dRunChatListForumTopic("rename-top")
    case "chatlist-outgoing-topic-read":
        return p2dRunChatListForumTopic("outgoing-read")
    case "thread-index-topic-counters":
        let fixture = P2DFixture(name: "ThreadIndexCounters")
        defer { fixture.close() }
        let forumId = p2dPeerId(951)
        func msg(_ id: Int32, threadId: Int64) -> StoreMessage {
            p2dStoreMessage(id: MessageId(peerId: forumId, namespace: p2dMessageNamespace, id: id), timestamp: 1000 + id, text: "m\(id)", flags: [.Incoming], threadId: threadId)
        }
        fixture.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: forumId, title: "Forum", isForum: true)], update: { _, u in u })
            tx.updatePeerChatListInclusion(forumId, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            _ = tx.addMessages([msg(1, threadId: 1), msg(2, threadId: 2)], location: .Random)
            for tid: Int64 in [1, 2] {
                tx.setMessageHistoryThreadInfo(peerId: forumId, threadId: tid, info: StoredMessageHistoryThreadInfo(
                    data: CodableEntry(data: Data("t\(tid)".utf8)),
                    summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)
                ))
            }
            tx.setPeerThreadCombinedState(peerId: forumId, state: StoredPeerThreadCombinedState(
                data: CodableEntry(data: Data()),
                validIndexBoundary: StoredPeerThreadCombinedState.Index(timestamp: 0, threadId: 1, messageId: 1)
            ))
            tx.resetMessageCounter(MessageCounterKey(peerId: forumId, threadId: nil, kind: .mention), holeUpperBound: 2, count: 9, confirmed: true, answerMessageIds: [])
            tx.resetMessageCounter(MessageCounterKey(peerId: forumId, threadId: 1, kind: .mention), holeUpperBound: 2, count: 4, confirmed: true, answerMessageIds: [])
        }
        let viewKey = PostboxViewKey.messageHistoryThreadIndex(id: forumId, summaryComponents: ChatListEntrySummaryComponents(counterKinds: [.mention]))
        let rec = fixture.observe(viewKey, as: MessageHistoryThreadIndexView.self)
        func count(_ view: MessageHistoryThreadIndexView?, _ tid: Int64) -> Any {
            view?.items.first(where: { $0.id == tid })?.messageCounters[.mention]?.count as Any
        }
        let firstView = rec.waitForValues(count: 1).last
        let c1 = count(firstView, 1)
        let c2 = count(firstView, 2)
        fixture.transaction { tx in
            tx.setUnstoredMessageCounterMembership(MessageCounterKey(peerId: forumId, threadId: 1, kind: .mention), id: 20, isMember: true)
        }
        let secondView = rec.waitForValues(count: 2).last
        return [c1, c2, count(secondView, 1)]
    case "forum-regular-chat-read-state":
        let fixture = P2DFixture(name: "ForumRegularChatReadState")
        defer { fixture.close() }
        let chatId = p2dPeerId(701)
        fixture.transaction { tx in
            tx.updatePeersInternal([FixturePeer(id: chatId, title: "Chat")], update: { _, u in u })
            tx.resetIncomingReadStates([chatId: [p2dMessageNamespace: .idBased(maxIncomingReadId: 1, maxOutgoingReadId: 1, maxKnownId: 5, count: 4, markedUnread: false)]])
        }
        let rec = fixture.observe(.combinedReadState(peerId: chatId, handleThreads: true), as: CombinedReadStateView.self)
        let c1 = rec.waitForValues(count: 1).last?.state?.count as Any
        fixture.transaction { tx in
            tx.resetIncomingReadStates([chatId: [p2dMessageNamespace: .idBased(maxIncomingReadId: 5, maxOutgoingReadId: 1, maxKnownId: 5, count: 0, markedUnread: false)]])
        }
        let c2 = rec.waitForValues(count: 2).last?.state?.count as Any
        return [c1, c2]
    case "hole-containing-strictly-above":
        let peerId = p2dPeerId(900)
        let tableFixture = P2DTableFixture(name: "HoleContaining.Index")
        defer { tableFixture.close() }
        let indexAnswers: [[String: [Int32]]] = tableFixture.transaction { table, _ in
            var ops: [MessageHistoryIndexHoleOperationKey: [MessageHistoryIndexHoleOperation]] = [:]
            table.messageHistoryHoleIndexTable.remove(peerId: peerId, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1), operations: &ops)
            table.messageHistoryHoleIndexTable.add(peerId: peerId, namespace: p2dMessageNamespace, space: .everywhere, range: 50 ... 100, operations: &ops)
            return [
                p2dSerializeHoleMap(table.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: 10))),
                p2dSerializeHoleMap(table.messageHistoryHoleIndexTable.containing(id: MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: 100)))
            ]
        }
        let fixture = P2DFixture(name: "HoleContaining.Thread")
        defer { fixture.close() }
        fixture.transaction { tx in
            tx.addHole(peerId: peerId, threadId: 7, namespace: p2dMessageNamespace, space: .everywhere, range: 50 ... 100)
        }
        let threadAnswers: [[String: [Int32]]] = fixture.transaction { tx in
            [
                p2dSerializeHoleMap(tx.getThreadIndexHole(peerId: peerId, threadId: 7, namespace: p2dMessageNamespace, containing: 10)),
                p2dSerializeHoleMap(tx.getThreadIndexHole(peerId: peerId, threadId: 7, namespace: p2dMessageNamespace, containing: 100))
            ]
        }
        return [indexAnswers, threadAnswers]
    case "bom-message-keeps-leading":
        let fixture = P2DFixture(name: "BomKeepsLeading")
        defer { fixture.close() }
        let raw = bytes(op[2] as! String)
        let text = String(decoding: raw, as: UTF8.self)
        let id = p2dMessageId(peer: 260, id: 1)
        let stored: String = fixture.transaction { tx in
            _ = tx.addMessages([p2dStoreMessage(id: id, timestamp: 1001, text: text, flags: [.Incoming])], location: .Random)
            return tx.getMessage(id)!.text
        }
        return [Array(stored.utf16).map { Int($0) }, hex(Data(stored.utf8))]
    case "bom-message-otherwise-unchanged":
        let fixture = P2DFixture(name: "BomOtherwiseUnchanged")
        defer { fixture.close() }
        let hexInputs = op[2] as! [String]
        var results: [Any] = []
        for (idx, h) in hexInputs.enumerated() {
            let text = String(decoding: bytes(h), as: UTF8.self)
            let id = p2dMessageId(peer: 260, id: Int32(10 + idx))
            let stored: String = fixture.transaction { tx in
                _ = tx.addMessages([p2dStoreMessage(id: id, timestamp: 1010 + Int32(idx), text: text, flags: [.Incoming])], location: .Random)
                return tx.getMessage(id)!.text
            }
            results.append([Array(stored.utf16).map { Int($0) }, hex(Data(stored.utf8))])
        }
        return results
    case "bom-restore-only-when-dropped":
        let oneMark = Data([0xEF, 0xBB, 0xBF, 0x78])
        let twoMarks = Data([0xEF, 0xBB, 0xBF, 0xEF, 0xBB, 0xBF, 0x78])
        let r1 = restoringDroppedLeadingByteOrderMark("x", decodedFrom: oneMark)
        let r2 = restoringDroppedLeadingByteOrderMark("\u{FEFF}x", decodedFrom: oneMark)
        let r3 = restoringDroppedLeadingByteOrderMark("\u{FEFF}x", decodedFrom: twoMarks)
        let r4 = restoringDroppedLeadingByteOrderMark("\u{FEFF}\u{FEFF}x", decodedFrom: twoMarks)
        let r5 = restoringDroppedLeadingByteOrderMark("x", decodedFrom: Data([0x78]))
        return [
            Array(r1.utf16).map { Int($0) },
            Array(r2.utf16).map { Int($0) },
            Array(r3.utf16).map { Int($0) },
            Array(r4.utf16).map { Int($0) },
            Array(r5.utf16).map { Int($0) }
        ]
    case "failed-table-get-all":
        let queue = Queue(name: "P2D.FailedTable")
        let basePath = directory + "/P2D-FailedTable-" + UUID().uuidString
        defer { _ = try? FileManager.default.removeItem(atPath: basePath) }
        let user = p2dPeerId(123456, namespace: 0)
        let channel = p2dPeerId(9876543210, namespace: 1)
        var expected = Set<MessageId>()
        for i in 0 ..< 150 { expected.insert(MessageId(peerId: user, namespace: 1, id: Int32(i + 1))) }
        expected.insert(MessageId(peerId: channel, namespace: 1, id: 7))
        expected.insert(MessageId(peerId: channel, namespace: 3, id: 9))
        let removed = MessageId(peerId: channel, namespace: 1, id: 8)
        var all: [MessageId] = []
        queue.sync {
            let vb = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
            defer { vb.internalClose() }
            let table = MessageHistoryFailedTable(valueBox: vb, table: MessageHistoryFailedTable.tableSpec(15), useCaches: true)
            vb.begin()
            for id in expected { table.add(id) }
            table.add(removed)
            table.remove(removed)
            table.beforeCommit()
            vb.commit()
            all = table.getAll()
        }
        let channelIds = all.filter { $0.peerId == channel }.sorted { ($0.namespace, $0.id) < ($1.namespace, $1.id) }.map { [$0.namespace, $0.id] }
        return [all.count, Set(all) == expected, all.contains(removed), channelIds]
    case "sync-read-state-fresh-table":
        let queue = Queue(name: "P2D.SyncReadState")
        let basePath = directory + "/P2D-SyncReadState-" + UUID().uuidString
        defer { _ = try? FileManager.default.removeItem(atPath: basePath) }
        let user = p2dPeerId(123456, namespace: 0)
        let channel = p2dPeerId(9876543210, namespace: 1)
        let secret = p2dPeerId(-42, namespace: 3)
        var readBack: [PeerId: PeerReadStateSynchronizationOperation] = [:]
        queue.sync {
            let vb = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
            defer { vb.internalClose() }
            func makeTable() -> MessageHistorySynchronizeReadStateTable {
                MessageHistorySynchronizeReadStateTable(valueBox: vb, table: MessageHistorySynchronizeReadStateTable.tableSpec(15), useCaches: true)
            }
            vb.begin()
            let writer = makeTable()
            var ops: [PeerId: PeerReadStateSynchronizationOperation?] = [:]
            writer.set(user, operation: .Validate, operations: &ops)
            writer.set(channel, operation: .Push(state: nil, thenSync: true), operations: &ops)
            writer.set(secret, operation: .Push(state: nil, thenSync: false), operations: &ops)
            writer.beforeCommit()
            vb.commit()
            readBack = makeTable().get(getCombinedPeerReadState: { _ in nil })
        }
        func desc(_ op: PeerReadStateSynchronizationOperation?) -> Any {
            guard let op else { return NSNull() }
            switch op {
            case .Validate: return "validate"
            case let .Push(state, thenSync): return "push:\(state == nil ? "nil" : "some"):\(thenSync)"
            }
        }
        return [readBack.count, desc(readBack[user]), desc(readBack[channel]), desc(readBack[secret])]
    case "global-tags-edit-in-place":
        return p2dRunGlobalTags("edit-in-place")
    case "global-tags-readd-changed":
        return p2dRunGlobalTags("readd-changed")
    case "global-tags-drop-all":
        return p2dRunGlobalTags("drop-all")
    case "global-tags-edit-new-timestamp":
        return p2dRunGlobalTags("edit-new-timestamp")
    case "global-tags-update-untagged":
        return p2dRunGlobalTags("update-untagged")
    case "global-tags-change-timestamp":
        return p2dRunGlobalTags("change-timestamp")
    case "global-tags-move-below-hole":
        return p2dRunGlobalTags("move-below-hole")
    case "media-ref-readd-unchanged":
        return p2dRunMediaRef("readd-unchanged")
    case "media-ref-edit-in-place":
        return p2dRunMediaRef("edit-in-place")
    case "media-ref-freed-all-gone":
        return p2dRunMediaRef("freed-all-gone")
    case "media-ref-multiplicity":
        return p2dRunMediaRef("multiplicity")
    case "media-ref-change-timestamp":
        return p2dRunMediaRef("change-timestamp")
    case "media-ref-replace-media":
        return p2dRunMediaRef("replace-media")
    case "media-ref-readd-embedded":
        return p2dRunMediaRef("readd-embedded")
    case "media-ref-promote-embedded":
        return p2dRunMediaRef("promote-embedded")
    case "unembed-last":
        return p2dRunUnembed("last")
    case "unembed-first":
        return p2dRunUnembed("first")
    case "unembed-middle":
        return p2dRunUnembed("middle")
    case "unembed-only":
        return p2dRunUnembed("only")
    case "thread-holes-view-follows":
        let fixture = P2DFixture(name: "ThreadHolesView.Follows", seedConfiguration: p2dSeedConfiguration(threadHoles: true))
        defer { fixture.close() }
        let peer = p2dPeerId(1)
        func store(_ id: Int32, threadId: Int64) {
            fixture.transaction { tx in
                _ = tx.addMessages([p2dStoreMessage(id: MessageId(peerId: peer, namespace: p2dMessageNamespace, id: id), timestamp: id, threadId: threadId)], location: .Random)
            }
        }
        func ranges(_ set: IndexSet?) -> Any {
            set.map { $0.rangeView.map { [$0.lowerBound, $0.upperBound - 1] } } ?? NSNull()
        }
        fixture.transaction { tx in
            tx.closeHistoryRange(peerId: peer, threadId: 5, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let views = fixture.observe(.messageHistoryThreadHoles(peerId: peer, threadId: 5, namespace: p2dMessageNamespace), as: MessageHistoryThreadHolesView.self)
        let v1 = views.waitForValues(count: 1).last!
        store(7, threadId: 5)
        let v2 = views.waitForValues(count: 2).last!
        fixture.transaction { tx in
            tx.addHole(peerId: peer, threadId: 5, namespace: p2dMessageNamespace, space: .everywhere, range: 3 ... 6)
        }
        let v3 = views.waitForValues(count: 3).last!
        store(9, threadId: 6)
        fixture.transaction { tx in
            tx.addHole(peerId: peer, threadId: 6, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... 8)
        }
        store(8, threadId: 5)
        let v4 = views.waitForValues(count: 4).last!
        return [
            ranges(v1.holes), v1.newestId as Any,
            v2.newestId as Any,
            ranges(v3.holes),
            v4.newestId as Any, ranges(v4.holes)
        ]
    case "thread-holes-view-lazy-init":
        let fixture = P2DFixture(name: "ThreadHolesView.LazyInit", seedConfiguration: p2dSeedConfiguration(threadHoles: true))
        defer { fixture.close() }
        let peer = p2dPeerId(1)
        let views = fixture.observe(.messageHistoryThreadHoles(peerId: peer, threadId: 5, namespace: p2dMessageNamespace), as: MessageHistoryThreadHolesView.self)
        let v1HolesNil = views.waitForValues(count: 1).last?.holes == nil
        let holes: [[Int]] = fixture.transaction { tx in
            tx.getThreadIndexHoles(peerId: peer, threadId: 5, namespace: p2dMessageNamespace).rangeView.map { [$0.lowerBound, $0.upperBound - 1] }
        }
        return [v1HolesNil, holes]
    case "threads-table-thread-ids-bound":
        let queue = Queue(name: "P2D.ThreadsTable")
        let basePath = directory + "/P2D-ThreadsTable-" + UUID().uuidString
        defer { _ = try? FileManager.default.removeItem(atPath: basePath) }
        let chat = p2dPeerId(10, namespace: 2)
        let other = p2dPeerId(11, namespace: 2)
        var t0: [Int64] = []
        var t1: [Int64] = []
        var t2: [Int64] = []
        var visited = 0
        queue.sync {
            let vb = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
            defer { vb.internalClose() }
            let counting = P2DCountingValueBox(base: vb)
            let table = MessageHistoryThreadsTable(valueBox: counting, table: MessageHistoryThreadsTable.tableSpec(62), useCaches: true)
            counting.begin()
            func add(_ p: PeerId, _ th: Int64, _ ns: MessageId.Namespace, _ id: Int32) {
                table.add(threadId: th, index: MessageIndex(id: MessageId(peerId: p, namespace: ns, id: id), timestamp: id))
            }
            for id: Int32 in 1 ... 300 { add(chat, 1, 0, id) }
            add(chat, 2, 0, 301)
            add(chat, 3, 1, 302)
            add(chat, 7, 1, 303)
            add(chat, 7, 0, 304)
            add(chat, -5, 0, 305)
            add(other, 9, 0, 1)
            counting.commit()
            counting.keysVisited = 0
            t0 = table.threadIds(peerId: chat, namespace: 0).sorted()
            visited = counting.keysVisited
            t1 = table.threadIds(peerId: chat, namespace: 1).sorted()
            t2 = table.threadIds(peerId: other, namespace: 0).sorted()
        }
        return [t0, t1, t2, visited <= 15]
    case "additional-data-initial-cached-peers", "additional-data-updated-cached-peers":
        let fixture = P2DFixture(name: "AdditionalData.\(cmd)")
        defer { fixture.close() }
        let container = FixturePeer(id: p2dPeerId(499), title: "container")
        let chat = FixturePeer(id: p2dPeerId(500), title: "chat", containerPeerId: container.id)
        let bot = FixturePeer(id: p2dPeerId(501), title: "bot")
        let user = FixturePeer(id: p2dPeerId(502), title: "user")
        fixture.transaction { tx in
            tx.updatePeersInternal([container, chat, bot, user], update: { _, u in u })
            tx.updatePeerCachedData(peerIds: [chat.id], update: { _, _ in FixtureCachedPeerData(peerIds: [bot.id]) })
        }
        func pairs(_ view: MessageHistoryView?) -> [[Int64]] {
            for entry in view?.additionalData ?? [] {
                if case let .cachedPeerDataPeers(pid, map) = entry, pid == chat.id {
                    return map.map { [$0.key.id._internalGetInt64Value(), $0.value.id.id._internalGetInt64Value()] }
                        .sorted { $0[0] < $1[0] }
                }
            }
            return []
        }
        let rec = fixture.observeHistory(peerId: chat.id, additionalData: [.cachedPeerDataPeers(chat.id)])
        let initial = pairs(rec.waitForValues(count: 1).last)
        if cmd == "additional-data-initial-cached-peers" {
            return [initial]
        }
        fixture.transaction { tx in
            tx.updatePeerCachedData(peerIds: [chat.id], update: { _, _ in FixtureCachedPeerData(peerIds: [user.id]) })
        }
        let updated = pairs(rec.waitForValues(count: 2).last)
        return [initial, updated]
    case "anchor-loading-inside-hole":
        return p2dRunAnchorWhileLoading("inside-hole")
    case "anchor-loading-album-siblings":
        return p2dRunAnchorWhileLoading("album-siblings")
    case "anchor-loading-no-read-claim":
        return p2dRunAnchorWhileLoading("no-read-claim")
    case "anchor-loading-edit-updates":
        return p2dRunAnchorWhileLoading("edit-updates")
    case "anchor-loading-remove-hole":
        return p2dRunAnchorWhileLoading("remove-hole")
    case "anchor-loading-loaded-hole-below":
        return p2dRunAnchorWhileLoading("loaded-hole-below")
    case "anchor-loading-copy-anchor":
        return p2dRunAnchorWhileLoading("copy-anchor")
    case "anchor-loading-copy-album":
        return p2dRunAnchorWhileLoading("copy-album")
    case "combined-location-hole-clips-group":
        return p2dRunCombinedLocation("hole-clips-group")
    case "combined-location-namespaces":
        return p2dRunCombinedLocation("namespaces")
    case "holdback-new-view-reports-hole":
        return p2dRunHoldBack("new-view-reports-hole")
    case "holdback-clipped-holds-newer":
        return p2dRunHoldBack("clipped-holds-newer")
    case "holdback-below-added-hole":
        return p2dRunHoldBack("below-added-hole")
    case "kept-messages-report-hole":
        let fixture = P2DFixture(name: "KeptMessagesReportHole")
        defer { fixture.close() }
        let chat = FixturePeer(id: p2dPeerId(720), title: "channel")
        func mid(_ id: Int32) -> MessageId { p2dMessageId(peer: 720, id: id) }
        func msg(_ id: Int32) -> StoreMessage { p2dStoreMessage(id: mid(id), timestamp: id * 10, text: "post \(id)", flags: [.Incoming]) }
        fixture.transaction { tx in
            tx.updatePeersInternal([chat], update: { _, u in u })
            _ = tx.addMessages((1 ... 9).map(msg), location: .Random)
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            tx.addHole(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... 8)
        }
        let holes = fixture.observe(fixture.postbox.messageHistoryHolesView())
        let anchor = MessageIndex(id: mid(5), timestamp: 50)
        let rec = fixture.observe(fixture.postbox.aroundMessageHistoryViewForLocation(
            .peer(peerId: chat.id, threadId: nil),
            anchor: .index(anchor),
            ignoreMessagesInTimestampRange: nil,
            ignoreMessageIds: [],
            count: 20,
            fixedCombinedReadStates: nil,
            topTaggedMessageIdNamespaces: [],
            tag: nil,
            appendMessagesFromTheSameGroup: false,
            namespaces: .all,
            orderStatistics: [],
            keepingMessageIdsUnderHoles: Set((1 ... 9).map(mid))
        ) |> map { ($0.0, $0.1) })
        let view = rec.waitForValues(count: 1).last!.0
        let reported = p2dWaitForReportedHole(peerId: chat.id, containing: 5, in: holes)
        return [view.isLoading, view.entries.map { $0.message.id.id }, reported]
    case "late-associated-cross-peer-readd":
        let fixture = P2DFixture(name: "LateAssociatedCrossPeer")
        defer { fixture.close() }
        let chat = FixturePeer(id: p2dPeerId(600), title: "chat")
        let other = FixturePeer(id: p2dPeerId(601), title: "other")
        fixture.transaction { tx in
            tx.updatePeersInternal([chat, other], update: { _, u in u })
            tx.closeHistoryRange(peerId: chat.id, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
        }
        let targetId = p2dMessageId(peer: 601, id: 7)
        let history = fixture.observeHistory(peerId: chat.id, additionalData: [])
        _ = history.waitForValues(count: 1)
        let replyMsg = p2dStoreMessage(id: p2dMessageId(peer: 600, id: 2), timestamp: 20, text: "m2", flags: [.Incoming], attributes: [P2DReplyAttribute(targetId: targetId)])
        fixture.transaction { tx in
            _ = tx.addMessages([replyMsg], location: .Random)
        }
        let afterReply = history.waitForValues(count: 2).last!
        let beforeText = afterReply.entries.first(where: { $0.message.id.id == 2 })?.message.associatedMessages[targetId]?.text as Any
        fixture.transaction { tx in
            _ = tx.addMessages([p2dStoreMessage(id: targetId, timestamp: 5, text: "m7", flags: [.Incoming])], location: .Random)
            _ = tx.addMessages([replyMsg], location: .Random)
        }
        let afterReAdd = history.waitForValues(count: 3).last!
        let afterText = afterReAdd.entries.first(where: { $0.message.id.id == 2 })?.message.associatedMessages[targetId]?.text as Any
        return [beforeText, afterText]
    case "interest-media-after-anchor":
        return p2dRunInterestMedia("after-anchor")
    case "interest-media-in-anchor":
        return p2dRunInterestMedia("in-anchor")
    case "interest-media-edit-remove-replace":
        return p2dRunInterestMedia("edit-remove-replace")
    case "interest-media-rename-chat":
        return p2dRunInterestMedia("rename-chat")
    case "interest-media-raw-predicate":
        return p2dRunInterestMedia("raw-predicate")
    case "interest-media-random":
        return p2dRunInterestMedia("random", seedString: op[2] as? String)
    case "coding-decode-array-codable":
        let items = [P2DCodingItem(id: 10, name: "ten"), P2DCodingItem(id: 20, name: "twenty")]
        let encoder = PostboxEncoder()
        encoder.encode(P2DCodingOuter(items: items), forKey: "outer")
        let outerDecoder = PostboxDecoder(buffer: encoder.memoryBuffer())
        guard let (outerData, _) = outerDecoder.decodeObjectDataForKey("outer") else {
            return [NSNull()]
        }
        let decoder = PostboxDecoder(buffer: MemoryBuffer(data: outerData))
        let decoded = decoder.decodeArray([P2DCodingItem].self, forKey: "items")
        return [decoded?.map { [$0.id, $0.name] as [Any] } as Any]
    case "view-key-hash-apart":
        let keys = (Int32(1) ... 100).map { PostboxViewKey.messages(Set([p2dMessageId(peer: 700, id: $0)])) }
        return [Set(keys.map(\.hashValue)).count, keys.count]
    case "view-key-hash-equal":
        var forward = Set<MessageId>()
        var backward = Set<MessageId>()
        for id in Int32(1) ... 50 {
            forward.insert(p2dMessageId(peer: 700, id: id))
            backward.insert(p2dMessageId(peer: 700, id: 51 - id))
        }
        let lhs = PostboxViewKey.messages(forward)
        let rhs = PostboxViewKey.messages(backward)
        return [lhs == rhs, lhs.hashValue == rhs.hashValue]
    case "recent-del-records":
        return p2dRunRecentlyDeleted("records")
    case "recent-del-expire":
        return p2dRunRecentlyDeleted("expire")
    case "recent-del-capacity":
        return p2dRunRecentlyDeleted("capacity")
    case "recent-del-rerecord":
        return p2dRunRecentlyDeleted("rerecord")
    case "recent-del-delete-messages":
        return p2dRunRecentlyDeleted("delete-messages")
    case "recent-del-forget-chat":
        return p2dRunRecentlyDeleted("forget-chat")
    case "recent-del-forgotten-capacity":
        return p2dRunRecentlyDeleted("forgotten-capacity")
    case "recent-del-tx-forget":
        return p2dRunRecentlyDeleted("tx-forget")
    case "recent-edit-latest":
        return p2dRunRecentlyEdited("latest")
    case "recent-edit-parts":
        return p2dRunRecentlyEdited("parts")
    case "recent-edit-tx":
        return p2dRunRecentlyEdited("tx")
    case "secret-read-id-only":
        return p2dRunSecretChatReadPush("id-only")
    case "secret-read-full-index":
        return p2dRunSecretChatReadPush("full-index")
    case "secret-read-unknown-ns":
        return p2dRunSecretChatReadPush("unknown-ns")
    case "secret-read-mark-unread":
        return p2dRunSecretChatReadPush("mark-unread")
    case "simple-dict-keeps-non-excluded":
        var d = SimpleDictionary<Int, String>()
        for (k, v) in [(1, "a"), (2, "b"), (3, "c"), (4, "d")] { d[k] = v }
        let f = d.filteredOut(keysIn: [1])
        return [f != nil, f?.count as Any, f.map { Array($0).map { $0.0 } } as Any, f.map { Array($0).map { $0.1 } } as Any]
    case "simple-dict-removes-preserves-order":
        var d = SimpleDictionary<Int, String>()
        for (k, v) in [(1, "a"), (2, "b"), (3, "c"), (4, "d"), (5, "e")] { d[k] = v }
        let f = d.filteredOut(keysIn: [2, 4])
        return [f.map { Array($0).map { $0.0 } } as Any, f.map { Array($0).map { $0.1 } } as Any]
    case "simple-dict-no-match-nil":
        var d = SimpleDictionary<Int, String>()
        for (k, v) in [(1, "a"), (2, "b")] { d[k] = v }
        return [d.filteredOut(keysIn: [7, 8]) == nil, d.filteredOut(keysIn: []) == nil]
    case "bench-space-newest-id":
        return p2dRunBenchSpaceNewestId()
    case "bench-thread-tag-spaces":
        return p2dRunBenchThreadTagSpaces()
    case "tx-after-commit-order":
        let fixture = P2DFixture(name: "TxAfterCommit")
        defer { fixture.close() }
        let log = P2DEventLog()
        fixture.transaction { tx in
            tx.afterCommit {
                log.append(tx.disposed ? "first action, transaction closed" : "first action, transaction open")
            }
            tx.afterCommit {
                log.append("second action")
            }
            log.append("body")
        }
        log.append("result")
        fixture.transaction { _ in
            log.append("next transaction")
        }
        return log.all
    case "tx-view-state-no-hole":
        let fixture = P2DFixture(name: "TxViewStateNoHole")
        defer { fixture.close() }
        let peerId = p2dPeerId(910)
        fixture.transaction { tx in
            tx.closeHistoryRange(peerId: peerId, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... (Int32.max - 1))
            tx.addHole(peerId: peerId, threadId: nil, namespace: p2dMessageNamespace, space: .everywhere, range: 1 ... 100)
        }
        let holes = fixture.observe(fixture.postbox.messageHistoryHolesView())
        holes.waitForValues(count: 1)
        let isLoading: Bool = fixture.transaction { tx in
            let view = tx.getMessagesHistoryViewState(
                input: .single(peerId: peerId, threadId: nil),
                ignoreMessagesInTimestampRange: nil,
                ignoreMessageIds: Set(),
                count: 40,
                clipHoles: true,
                anchor: .message(MessageId(peerId: peerId, namespace: p2dMessageNamespace, id: 50)),
                namespaces: .all
            )
            return view.isLoading
        }
        fixture.transaction { _ in }
        Thread.sleep(forTimeInterval: 0.3)
        let shownCount = holes.values.flatMap { $0.entries }.filter { entry in
            if case let .peer(hole) = entry.hole { return hole.peerId == peerId }
            return false
        }.count
        return [isLoading, shownCount]
    default:
        fatalError("unknown phase2HistoryMiscDProbe: \(op)")
    }
}

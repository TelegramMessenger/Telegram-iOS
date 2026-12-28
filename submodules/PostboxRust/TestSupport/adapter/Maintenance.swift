import Foundation
@testable import Postbox
import sqlcipher
import SwiftSignalKit

private func maintenancePeer(_ value: Any) -> PeerId {
    return PeerId(value as! Int64)
}

private func maintenanceMessage(_ value: Int32) -> MessageId {
    return MessageId(peerId: PeerId(10), namespace: 0, id: value)
}

private func maintenanceOptional<T>(_ value: T?) -> Any {
    return value.map { $0 as Any } ?? NSNull()
}

private func maintenanceKey(_ descriptor: [Any]) -> PostboxViewKey {
    let value = descriptor[1] as! Int32
    let peer = PeerId(Int64(value))
    let message = maintenanceMessage(value)
    let tag = MessageTags(rawValue: 8)
    let group = PeerGroupId(rawValue: value)
    let stablePeer = PeerId(10)
    let index = MessageIndex(id: maintenanceMessage(1), timestamp: 100)
    switch descriptor[0] as! String {
    case "itemInfos": return .itemCollectionInfos(namespaces: [0, value])
    case "itemIds": return .itemCollectionIds(namespaces: [0, value])
    case "itemInfo": return .itemCollectionInfo(id: ItemCollectionId(namespace: 0, id: Int64(value)))
    case "chatState": return .peerChatState(peerId: peer)
    case "ordered": return .orderedItemList(id: value)
    case "preferences": return .preferences(keys: [ValueBoxKey("pref-\(value)")])
    case "prefix": return .preferencesPrefix(keyPrefix: ValueBoxKey("prefix-\(value)"))
    case "global": return .globalMessageTags(globalTag: GlobalMessageTags(rawValue: 1), position: index, count: Int(value), groupingPredicate: nil)
    case "peer": return .peer(peerId: stablePeer, components: PeerViewComponents(rawValue: value))
    case "pendingAction": return .pendingMessageActions(type: PendingMessageActionType(rawValue: UInt32(value)))
    case "invalidated": return .invalidatedMessageHistoryTagSummaries(peerId: stablePeer, threadId: Int64(value), tagMask: tag, namespace: 0)
    case "actionSummary": return .pendingMessageActionsSummary(type: PendingMessageActionType(rawValue: 0), peerId: peer, namespace: 0)
    case "tagSummary": return .historyTagSummaryView(tag: tag, peerId: stablePeer, threadId: nil, namespace: 0, customTag: MemoryBuffer(data: Data([UInt8(value)])))
    case "counter": return .messageCounterStats(keys: [MessageCounterKey(peerId: peer, threadId: nil, kind: .mention)])
    case "customSummary": return .historyCustomTagSummariesView(peerId: stablePeer, threadId: Int64(value), namespace: 0)
    case "cachedPeer": return .cachedPeerData(peerId: peer)
    case "cachedMessages": return .cachedPeerDataWithMessages(peerId: peer)
    case "unread": return .unreadCounts(items: [.totalInGroup(group)])
    case "combined": return .combinedReadState(peerId: stablePeer, handleThreads: value == 1)
    case "settings": return .peerNotificationSettings(peerIds: [peer])
    case "pendingSettings": return .pendingPeerNotificationSettings
    case "interest": return .messageOfInterestHole(location: .peer(peerId: stablePeer, threadId: nil), namespace: 0, count: Int(value))
    case "local": return .localMessageTag(LocalMessageTags(rawValue: UInt32(value)))
    case "messages": return .messages([message])
    case "additional": return .additionalChatListItems
    case "cachedItem": return .cachedItem(ItemCacheEntryId(collectionId: 0, key: ValueBoxKey("item-\(value)")))
    case "presences": return .peerPresences(peerIds: [peer])
    case "syncGroup": return .synchronizeGroupMessageStats
    case "behavior": return .peerNotificationSettingsBehaviorTimestampView
    case "inclusion": return .peerChatInclusion(peer)
    case "basic": return .basicPeer(peer)
    case "allChatHoles": return .allChatListHoles(group)
    case "tagInfo": return .historyTagInfo(peerId: peer, tag: tag)
    case "topChat": return .topChatMessage(peerIds: [peer])
    case "contacts": return .contacts(accountPeerId: stablePeer, includePresences: value == 1)
    case "deleted": return .deletedMessages(peerId: peer)
    case "notice": return .notice(key: NoticeEntryKey(namespace: ValueBoxKey("notice"), key: ValueBoxKey("key-\(value)")))
    case "messageGroup": return .messageGroup(id: message)
    case "isContact": return .isContact(id: peer)
    case "associated": return .associatedPeerIds(peerIds: [peer])
    case "chatIndex": return .chatListIndex(id: peer)
    case "timeout": return .peerTimeoutAttributes
    case "threadIndex": return .messageHistoryThreadIndex(id: stablePeer, summaryComponents: .init(counterKinds: MessageCounterKind(rawValue: value)))
    case "threadInfo": return .messageHistoryThreadInfo(peerId: stablePeer, threadId: Int64(value))
    case "threadHoles": return .messageHistoryThreadHoles(peerId: stablePeer, threadId: Int64(value), namespace: 0)
    case "storySubscriptions": return .storySubscriptions(key: value == 1 ? .hidden : .filtered)
    case "storiesState": return .storiesState(key: .peer(peer))
    case "storyItems": return .storyItems(peerId: peer)
    case "storyExpiry": return .storyExpirationTimeItems
    case "storyStats": return .peerStoryStats(peerIds: [peer])
    case "story": return .story(id: StoryId(peerId: stablePeer, id: value))
    case "savedIndex": return .savedMessagesIndex(peerId: peer)
    case "savedStats": return .savedMessagesStats(peerId: peer)
    case "interface": return .chatInterfaceState(peerId: peer)
    case "history":
        return .historyView(.init(peerId: stablePeer, threadId: nil, clipHoles: true,
                                  trackHoles: true, anchor: .upperBound, appendMessagesFromTheSameGroup: false,
                                  namespaces: .just([0]), count: Int(value)))
    case "draft": return .typingDrafts(PeerAndThreadId(peerId: stablePeer, threadId: Int64(value)))
    case "allDrafts": return .allTypingDrafts
    default: fatalError("unknown maintenance view key")
    }
}

private final class MaintenanceCacheTable: Table {
    var entries: Int
    let limit: Int
    var ages = 0
    var clears = 0

    init(valueBox: ValueBox, entries: Int, limit: Int) {
        self.entries = entries
        self.limit = limit
        super.init(valueBox: valueBox, table: ValueBoxTable(id: 1001, keyType: .int64, compactValuesOnCreation: false), useCaches: true)
    }

    override var memoryCacheEntryCount: Int { self.entries }
    override var memoryCacheEntryLimit: Int { self.limit }
    override func ageMemoryCache() { self.ages += 1 }
    override func clearMemoryCache() {
        self.clears += 1
        self.entries = 0
    }
}

private func maintenanceTrim(_ arguments: [Any]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        let valueBox = tx.postboxImpl!.valueBox
        let tables = (arguments[0] as! [[Int]]).map { pair in
            MaintenanceCacheTable(valueBox: valueBox, entries: pair[0], limit: pair[1])
        }
        var trimmer = MemoryCacheTrim(interval: arguments[1] as! Double)
        return (arguments[2] as! [[Any]]).map { check -> Any in
            if let entries = check[1] as? [Int] {
                for (table, count) in zip(tables, entries) {
                    table.entries = count
                }
            }
            let trimmed = trimmer.run(tables: tables, timestamp: check[0] as! Double)
            return [
                tables.enumerated().compactMap { index, table in trimmed.contains(where: { $0 === table }) ? index : nil },
                tables.map { [$0.entries, $0.ages, $0.clears] }
            ] as [Any]
        }
    })
}

private final class MaintenanceRecord: PostboxCoding {
    let label: String

    init(_ label: String) { self.label = label }
    init(decoder: PostboxDecoder) { self.label = decoder.decodeStringForKey("l", orElse: "") }
    func encode(_ encoder: PostboxEncoder) { encoder.encodeString(self.label, forKey: "l") }
}

private let registerMaintenanceRecord: Void = {
    declareEncodable(MaintenanceRecord.self, f: { MaintenanceRecord(decoder: $0) })
}()

private func maintenanceTx(_ actions: [[Any]]) -> [Any] {
    return first(box.transaction { tx -> [Any] in
        var output: [Any] = []
        for action in actions {
            let name = action[0] as! String
            switch name {
            case "peer":
                let peer = FixturePeer(id: maintenancePeer(action[1]), title: action[2] as! String)
                tx.updatePeersInternal([peer]) { _, updated in updated }
            case "readPeer":
                output.append(maintenanceOptional((tx.getPeer(maintenancePeer(action[1])) as? FixturePeer)?.title))
            case "peerCacheCount":
                output.append(tx.postboxImpl!.peerTable.memoryCacheEntryCount)
            case "contacts":
                tx.replaceContactPeerIds(Set(action.dropFirst().map(maintenancePeer)))
            case "setRecent":
                tx.replaceRecentPeerIds(action.dropFirst().map(maintenancePeer))
            case "recent":
                output.append(tx.getRecentPeerIds().map { $0.toInt64() })
            case "setState":
                tx.setState(MaintenanceRecord(action[1] as! String))
            case "state":
                output.append(maintenanceOptional((tx.getState() as? MaintenanceRecord)?.label))
            case "setImport":
                let record = (action[2] as? String).map(MaintenanceRecord.init)
                tx.setDeviceContactImportInfo(key(action[1] as! String), value: record)
            case "import":
                let record = tx.getDeviceContactImportInfo(key(action[1] as! String)) as? MaintenanceRecord
                output.append(maintenanceOptional(record?.label))
            case "importIds":
                output.append(tx.getDeviceContactImportInfoIdentifiers().map { hex($0.getData(0, length: $0.length)) }.sorted())
            case "importVersion":
                output.append(tx.getDeviceContactImportInfoVersion())
            case "imports":
                var records: [[String]] = []
                let limit = action[1] as! Int
                tx.enumerateDeviceContactImportInfoItems { id, value in
                    records.append([hex(id.getData(0, length: id.length)), (value as! MaintenanceRecord).label])
                    return records.count < limit
                }
                output.append(records)
            case "clearImports":
                tx.clearDeviceContactImportInfoIdentifiers()
            case "preferences":
                let target = key(action[1] as! String)
                let entry = (action[2] as? String).map { PreferencesEntry(data: bytes($0)) }
                tx.setPreferencesEntry(key: target, value: entry)
            case "readPreferences":
                output.append(observed(tx.getPreferencesEntry(key: key(action[1] as! String))))
            case "includeDefault":
                let peer = tx.getPeer(maintenancePeer(action[1]))!
                output.append(tx.getGlobalNotificationSettings().defaultIncludePeer(peer))
            case "reindexUnread":
                tx.globalNotificationSettingsUpdated()
            default:
                fatalError("unknown maintenance action")
            }
        }
        return output
    })
}

private func maintenanceDebugSnapshot(_ operations: [Any]) throws -> [Any] {
    let scratch = URL(fileURLWithPath: directory).appendingPathComponent("maintenance-fixture-\(UUID().uuidString)")
    let original = scratch.appendingPathComponent("source", isDirectory: true)
    let row = original.appendingPathComponent("row")
    try FileManager.default.createDirectory(at: original, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    var results: [Any] = []
    for operation in operations {
        let action = operation as! [String]
        switch action[0] {
        case "put": try bytes(action[1]).write(to: row)
        case "get": results.append(maintenanceOptional((try? Data(contentsOf: row)).map(hex)))
        case "save": debugSaveState(basePath: original.path, name: "-copy")
        case "restore": debugRestoreState(basePath: original.path, name: "-copy")
        default: fatalError("unknown snapshot action")
        }
    }
    return results
}

private func maintenanceWait(_ operation: (@escaping () -> Void) -> Disposable?) {
    let done = DispatchSemaphore(value: 0)
    let subscription = operation { done.signal() }
    defer { subscription?.dispose() }
    guard done.wait(timeout: .now() + 10) == .success else {
        fatalError("maintenance callback timeout")
    }
}

private func maintenancePause() -> [Any] {
    let values = Atomic<[String]>(value: [])
    maintenanceWait { completed in box.setCanBeginTransactions(false, afterTransactionIfRunning: completed); return nil }
    let pending = (box.transaction { _ in "queued" }).start(next: { value in _ = values.modify { $0 + [value] } })
    defer { pending.dispose() }
    first(box.transaction(userInteractive: true, ignoreDisabled: true) { _ in
        _ = values.modify { $0 + ["bypass"] }
    })
    let paused = values.with { $0 }
    maintenanceWait { completed in box.setCanBeginTransactions(true, afterTransactionIfRunning: completed); return nil }
    barrier()
    return [paused, values.with { $0 }]
}

private func maintenanceStoreMessage(_ row: [Any]) -> StoreMessage {
    let id = MessageId(peerId: maintenancePeer(row[0]), namespace: 0, id: row[1] as! Int32)
    return StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil,
                        threadId: nil, timestamp: row[2] as! Int32, flags: [], tags: [], globalTags: [],
                        localTags: [], forwardInfo: nil, authorId: nil, text: row[3] as! String, attributes: [], media: [])
}

private func maintenanceHookMessages(_ source: String, _ messages: [StoreMessage], _ tx: Transaction) -> [Any] {
    return [source, messages.map { message -> [Any] in
        guard case let .Id(id) = message.id else {
            fatalError("expected a complete message id")
        }
        return [id.id, message.text, maintenanceOptional(tx.getMessage(id)?.text)]
    }]
}

private final class MaintenanceUpdateHook: StoreOrUpdateMessageAction {
    let observations: Atomic<[[Any]]>

    init(observations: Atomic<[[Any]]>) {
        self.observations = observations
    }

    func addOrUpdate(messages: [StoreMessage], transaction: Transaction) {
        let event = maintenanceHookMessages("storeOrUpdate", messages, transaction)
        _ = self.observations.modify { $0 + [event] }
    }
}

private func maintenanceMessageHooks(_ op: [Any]) -> [Any] {
    let peer = maintenancePeer(op[0])
    let observations = Atomic<[[Any]]>(value: [])
    let store = box.installStoreMessageAction(peerId: peer) { messages, transaction in
        let event = maintenanceHookMessages("store", messages, transaction)
        _ = observations.modify { $0 + [event] }
    }
    let update = box.installStoreOrUpdateMessageAction(peerId: peer, action: MaintenanceUpdateHook(observations: observations))
    defer { store.dispose(); update.dispose() }
    barrier()
    var snapshots: [Any] = []
    for group in op.dropFirst() {
        for value in group as! [[Any]] {
            switch value[0] as! String {
            case "store":
                let messages = (value[1] as! [[Any]]).map(maintenanceStoreMessage)
                first(box.transaction { tx in _ = tx.addMessages(messages, location: .Random) })
            case "update":
                let message = maintenanceStoreMessage(Array(value.dropFirst()))
                guard case let .Id(id) = message.id else { fatalError("expected a complete message id") }
                first(box.transaction { tx in tx.updateMessage(id) { _ in .update(message) } })
            case "unwatchStore": store.dispose()
            case "unwatchUpdate": update.dispose()
            default: fatalError("unknown message hook action")
            }
            barrier()
        }
        snapshots.append(observations.swap([]))
    }
    return snapshots
}

private func maintenancePagerCacheBytes(_ store: SqliteValueBox) -> Int32 {
    guard let database = Mirror(reflecting: store).descendant("database", "some") as? Database,
          let handle = database.handle else {
        fatalError("missing live ValueBox connection")
    }
    var current: Int32 = 0
    var highWater: Int32 = 0
    precondition(sqlite3_db_status(handle, SQLITE_DBSTATUS_CACHE_USED, &current, &highWater, 0) == SQLITE_OK)
    return current
}

private protocol MaintenanceStorageObservation {
    func pagerCacheBytes() -> Int32
}

extension QueueLocalObject: MaintenanceStorageObservation {
    fileprivate func pagerCacheBytes() -> Int32 {
        self.syncWith { implementation in
            let valueBox = Mirror(reflecting: implementation).descendant("valueBox") as! SqliteValueBox
            return maintenancePagerCacheBytes(valueBox)
        }
    }
}

private func maintenancePagerCacheBytes(_ store: StorageBox) -> Int32 {
    let observation = Mirror(reflecting: store).descendant("impl") as! MaintenanceStorageObservation
    return observation.pagerCacheBytes()
}

private func maintenanceObserveRelease(
    sample: () -> [Int32], release: () -> Void, read: () -> Any
) -> [Any] {
    let before = read()
    let warm = sample()
    release()
    let cold = sample()
    let contents = read()
    let reloaded = sample()
    return [warm, cold, reloaded, before, contents]
}

private func maintenanceValueBoxRelease(_ rawKey: String, _ payload: String) -> [Any] {
    let root = directory + "/maintenance-valuebox-release"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let queue = Queue(name: "PostboxConformance.MaintenanceRelease")
    var reads: [Any] = []
    queue.sync {
        let store = SqliteValueBox(basePath: root, queue: queue, isTemporary: false, isReadOnly: false,
            useCaches: true, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })!
        let table = ValueBoxTable(id: 1, keyType: .binary, compactValuesOnCreation: true)
        store.begin()
        store.set(table, key: key(rawKey), value: MemoryBuffer(data: bytes(payload)))
        store.commit()
        reads = maintenanceObserveRelease(sample: { [maintenancePagerCacheBytes(store)] }, release: store.releaseMemory) {
            maintenanceOptional(store.get(table, key: key(rawKey)).map { hex($0.makeData()) })
        }
    }
    return reads
}

private func maintenanceStorageFixture(_ store: StorageBox, _ rows: [[Any]]) -> () -> [[Any]] {
    let items = rows.map { row in
        (reference: StorageBox.Reference(peerId: row[1] as! Int64, messageNamespace: row[2] as! UInt8,
             messageId: row[3] as! Int32), id: Data((row[0] as! String).utf8),
         contentType: row[4] as! UInt8, size: row[5] as! Int64)
    }
    store.batchAdd(items: items)
    return {
        let entries = first(store.get(ids: items.map { $0.id }))
        return entries.map { entry in
            [String(decoding: entry.id, as: UTF8.self), entry.references.map { [$0.peerId, Int64($0.messageNamespace), Int64($0.messageId)] }]
        }
    }
}

private func maintenanceStorageRelease(_ rows: [[Any]]) -> [Any] {
    let store = box.mediaBox.storageBox
    let read = maintenanceStorageFixture(store, rows)
    return maintenanceObserveRelease(sample: { [maintenancePagerCacheBytes(store)] }, release: store.releaseMemory, read: read)
}

private func maintenancePostboxRelease(_ op: [Any]) -> [Any] {
    let store = first(box.transaction { transaction in
        transaction.setPreferencesEntry(key: key(op[2] as! String), value: PreferencesEntry(data: bytes(op[3] as! String)))
        return transaction.postboxImpl!.valueBox
    })
    let media = box.mediaBox.storageBox
    let cache = box.mediaBox.cacheStorageBox
    let readMedia = maintenanceStorageFixture(media, op[4] as! [[Any]])
    let readCache = maintenanceStorageFixture(cache, op[5] as! [[Any]])
    func sample() -> [Int32] {
        var primary: Int32 = 0
        box.queue.sync { primary = maintenancePagerCacheBytes(store) }
        return [primary, maintenancePagerCacheBytes(media), maintenancePagerCacheBytes(cache)]
    }
    return maintenanceObserveRelease(sample: sample, release: box.releaseMemory) {
        let preferences = first(box.transaction { transaction in
            var entries: [String] = []
            transaction.enumeratePreferencesEntries { entry in
                entries.append(hex(entry.data))
                return true
            }
            return entries
        })
        return [preferences, readMedia(), readCache()] as [Any]
    }
}

private func maintenanceOpenFiles(_ actions: [[String]]) -> [[String]] {
    let root = URL(fileURLWithPath: directory).resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString)
    try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    let parent = root.lastPathComponent
    let paths = Atomic<Set<String>>(value: [])
    setPostboxLogger({ message in
        guard message.hasPrefix("f: /") else { return }
        let path = URL(fileURLWithPath: String(message.dropFirst(3)))
        if path.deletingLastPathComponent().lastPathComponent == parent {
            _ = paths.modify { $0.union([path.lastPathComponent]) }
        }
    }, sync: {})
    var handles: [String: FileHandle] = [:]
    defer {
        setPostboxLogger({ _ in }, sync: {})
        for handle in handles.values { handle.closeFile() }
    }
    var snapshots: [[String]] = []
    for action in actions {
        switch action[0] {
        case "open":
            let name = action[1]
            let url = root.appendingPathComponent(name)
            try! Data().write(to: url)
            handles[name] = try! FileHandle(forReadingFrom: url)
        case "close":
            handles.removeValue(forKey: action[1])!.closeFile()
        case "snapshot":
            printOpenFiles()
            snapshots.append(paths.swap([]).sorted())
        default:
            fatalError("unknown open files action")
        }
    }
    return snapshots
}

private func maintenanceReleasedOwner(_ op: [Any], path: String) -> [Any] {
    let peer = PeerId((op[2] as! NSNumber).int64Value)
    let draftId = (op[3] as! NSNumber).int64Value
    let timestamp = (op[4] as! NSNumber).int32Value
    let text = op[5] as! String
    let location = PeerAndThreadId(peerId: peer, threadId: nil)
    let queue = Queue(name: "postbox.fault.typing-draft")
    var owner: PostboxImpl?
    var draftText: String?
    queue.sync {
        let store = SqliteValueBox(basePath: path, queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        owner = PostboxImpl(queue: queue, basePath: path, seedConfiguration: seed, valueBox: store,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: false, isTemporary: true, tempDir: nil,
            useCaches: false, isInTransaction: Atomic(value: false))
        _ = owner!.transaction { transaction in
            transaction.combineTypingDrafts(locations: [location]) { _, _ in
                (draftId, 0, nil, peer, timestamp, text, [], false)
            }
            draftText = transaction.getCurrentTypingDraft(location: location)?.text
        }.startStandalone()
    }

    var observations: [Any] = []
    queue.sync {
        guard let timer = Mirror(reflecting: owner!).descendant("nextTypingDraftExpirationTimer", "some") as? SwiftSignalKit.Timer,
              let completion = Mirror(reflecting: timer).descendant("completion") as? (SwiftSignalKit.Timer) -> Void else {
            fatalError("Typing draft timer completion was not captured")
        }
        weak var weakOwner = owner
        observations.append(draftText.map { $0 as Any } ?? NSNull())
        observations.append(weakOwner != nil)
        owner = nil
        observations.append(weakOwner != nil)
        completion(timer)
        observations.append(weakOwner != nil)
    }
    return observations
}

func maintenanceProbe(_ op: [Any]) -> [Any] {
    _ = registerMaintenanceRecord
    switch op[1] as! String {
    case "keys":
        return op.dropFirst(2).map { row in
            let descriptors = row as! [[Any]]
            let lhs = maintenanceKey(descriptors[0])
            let rhs = maintenanceKey(descriptors[1])
            var dictionary = [lhs: "first"]
            dictionary[rhs] = "second"
            return [lhs == rhs, rhs == lhs, Set([lhs, rhs]).count, dictionary[lhs]!] as [Any]
        }
    case "tx":
        return maintenanceTx(op.dropFirst(2).map { $0 as! [Any] })
    case "trim":
        return maintenanceTrim(Array(op.dropFirst(2)))
    case "clear":
        box.clearCaches()
        barrier()
        return []
    case "release":
        box.releaseMemory()
        barrier()
        return []
    case "released-owner":
        return maintenanceReleasedOwner(op, path: directory + "/draft-owner")
    case "mapping-sync":
        let file = MappedFile(path: directory + "/mapped-sync")
        return op.dropFirst(2).map { value -> [Any] in
            file.size = value as! Int
            errno = 0
            file.synchronize()
            let result = errno
            return [file.size, result == EINVAL ? "EINVAL" : String(result)]
        }
    case "valuebox-release":
        return maintenanceValueBoxRelease(op[2] as! String, op[3] as! String)
    case "storage-release":
        return maintenanceStorageRelease(op[2] as! [[Any]])
    case "postbox-release":
        return maintenancePostboxRelease(op)
    case "open-files":
        return maintenanceOpenFiles(op[2] as! [[String]])
    case "vacuum":
        maintenanceWait { box.optimizeStorage().start(completed: $0) }
        return []
    case "pause":
        return maintenancePause()
    case "master":
        box.becomeMasterClient()
        barrier()
        return [first(box.isMasterClient())]
    case "snapshot":
        return try! maintenanceDebugSnapshot(Array(op.dropFirst(2)))
    case "recent":
        return [first(box.recentPeers()).map { $0.id.toInt64() }]
    case "loaded":
        let peer = first(box.loadedPeerWithId(maintenancePeer(op[2])))
        return [maintenanceOptional((peer as? FixturePeer)?.title)]
    case "search":
        let predicate = (op[3] as? [Int64]).map { include in
            ChatListFilterPredicate(includePeerIds: Set(include.map(PeerId.init)), excludePeerIds: [], pinnedPeerIds: [],
                                    messageCounterKind: nil, includeAdditionalPeerGroupIds: [], include: { _, _, _, _, _ in false })
        }
        return [first(box.searchPeers(query: op[2] as! String, predicate: predicate)).map { $0.peerId.toInt64() }]
    case "state":
        let record = first(box.stateView()).state as? MaintenanceRecord
        return [maintenanceOptional(record?.label)]
    case "hooks":
        return maintenanceMessageHooks(Array(op.dropFirst(2)))
    case "message":
        let id = maintenanceMessage(op[2] as! Int32)
        let message = first(box.messageAtId(id))
        let index = first(box.messageIndexAtId(id))
        return [maintenanceOptional(message?.text), maintenanceOptional(index?.timestamp)]
    case "messages":
        let ids = op.dropFirst(2).map { maintenanceMessage($0 as! Int32) }
        return [first(box.messagesAtIds(ids)).map { [$0.id.id, $0.text, $0.timestamp] as [Any] }]
    default:
        fatalError("unknown maintenance operation")
    }
}

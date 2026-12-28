import Foundation
import SwiftSignalKit
@testable import Postbox

private final class AuditResource: MediaResource {
    let id = MediaResourceId("file-audit")
    let size: Int64? = nil
    func isEqual(to other: MediaResource) -> Bool { id == other.id }
}

private final class AuditAttachment: Media {
    let id: MediaId?
    var peerIds: [PeerId] { [] }
    init(id: MediaId?) { self.id = id }
    init(decoder: PostboxDecoder) {
        self.id = decoder.decodeOptionalInt64ForKey("id").map { MediaId(namespace: 16, id: $0) }
    }
    func isEqual(to other: Media) -> Bool { id == other.id }
    func isSemanticallyEqual(to other: Media) -> Bool { isEqual(to: other) }
    func encode(_ encoder: PostboxEncoder) {
        if let id { encoder.encodeInt64(id.id, forKey: "id") }
    }
}

private func fileAuditReader(_ root: String) -> [Any] {
    let encryption = MediaBoxEncryption()
    guard case let .reader(reader) = encryption.openReader(path: root) else { return [] }
    let resource: MediaResource = AuditResource()
    return [mediaBoxFileHasHeader(path: root + "/missing"), hex(reader.readData(offset: 0, count: 3)),
        resource.streamable, resource.headerSize]
}

private func fileAuditLifetime(_ root: String) -> [Any] {
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    func run(_ name: String, populated: Bool) -> [Any] {
        let path = root + "/" + name
        var media: MediaBox? = MediaBox(basePath: path, isMainProcess: false)
        media!.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 7, key: Data(repeating: 19, count: 32)) }
        media!.encryptWrites = true
        _ = first(media!.storageBox.get(ids: []))
        _ = first(media!.cacheStorageBox.get(ids: []))
        let file = path + "/fixture"
        if populated { try! bytes("abc0").write(to: URL(fileURLWithPath: file)) }

        let started = DispatchSemaphore(value: 0)
        let wall = Int64(Date().timeIntervalSince1970) * 1_000_000_000
        var environment = saved
        environment.isLocalVolume = { _ in false }
        environment.clock = {
            if media != nil {
                guard started.wait(timeout: .now() + 3) == .success else { fatalError("migration did not start") }
                media = nil
            }
            return (wall, 0)
        }
        MediaBox.migrationEnvironment = environment
        let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
            media!.migrateExistingFilesToEncryption { result in
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            started.signal()
            return EmptyDisposable
        })
        return [media == nil, result.encrypted, result.failed, result.watermarkLag as Any,
            FileManager.default.contents(atPath: file).map { hex($0) as Any } ?? NSNull()]
    }
    return [run("populated", populated: true), run("empty", populated: false)]
}

private func fileAuditRecursion(_ root: String) -> [Any] {
    let scan = root + "/scan"
    try! FileManager.default.createDirectory(atPath: scan + "/nested", withIntermediateDirectories: true)
    try! bytes("000102").write(to: URL(fileURLWithPath: scan + "/nested/value"))
    let queue = Queue(name: "file-audit.scan")
    var reads: [Any] = []
    queue.sync {
        let database = TempScanDatabase(queue: queue, basePath: root + "/db")!
        defer { database.dispose() }
        var memoryBudget = 100
        var seen = Set<FileIdentity>()
        var checks = 0
        database.begin()
        let cancelled = scanFiles(at: scan, olderThan: 0, includeSubdirectories: true, performSizeMapping: false,
            tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &memoryBudget,
            seenLinkedInodes: &seen, isCancelled: { checks += 1; return checks >= 5 })
        let finished = scanFiles(at: scan, olderThan: 0, includeSubdirectories: true, performSizeMapping: false,
            tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &memoryBudget,
            seenLinkedInodes: &seen)
        database.commit()
        reads = [cancelled.totalSize, cancelled.unlinkedCount, finished.totalSize, finished.unlinkedCount,
            FileManager.default.fileExists(atPath: scan + "/nested/value")]
    }
    return reads
}

private func fileAuditStats(_ root: String) -> [Any] {
    let store = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root, isMainProcess: false)
    let peer: Int64 = 65
    let zero = StorageBox.Reference(peerId: peer, messageNamespace: 0, messageId: 21)
    let typed = StorageBox.Reference(peerId: peer, messageNamespace: 0, messageId: 22)
    store.batchAdd(items: [(zero, Data("generic".utf8), 0, 13), (typed, Data("typed".utf8), 2, 7)])
    let stats = first(store.getAllStats())
    guard let generic = stats.total.contentTypes[0], let other = stats.total.contentTypes[2],
          let peerGeneric = stats.peers[PeerId(peer)]?.contentTypes[0],
          let peerOther = stats.peers[PeerId(peer)]?.contentTypes[2] else { return [] }
    return [generic.size, generic.messages.count, peerGeneric.size, peerGeneric.messages.count,
        other.size, other.messages.values.sorted(), peerOther.size, peerOther.messages.values.sorted()]
}

private func fileAuditAccess() -> [Any] {
    let access = MediaBoxResourceAccess()
    let id = "resource"
    let track = [access.track(id), access.track(id)]
    let lease = access.lease(id)
    let valid = access.isValid(lease)

    func blocked(_ operation: @escaping (@escaping () -> Void) -> Void, waiter: @escaping () -> Void) -> [Any] {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let willWait = DispatchSemaphore(value: 0)
        let done = DispatchSemaphore(value: 0)
        let exited = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            operation {
                entered.signal()
                _ = release.wait(timeout: .now() + 3)
            }
            exited.signal()
        }
        guard entered.wait(timeout: .now() + 3) == .success else { return [NSNull(), NSNull()] }
        DispatchQueue.global(qos: .userInitiated).async {
            willWait.signal()
            waiter()
            done.signal()
        }
        _ = willWait.wait(timeout: .now() + 3)
        let finishedEarly = done.wait(timeout: .now() + .milliseconds(40)) == .success
        release.signal()
        let finishedAfterRelease: Bool? = finishedEarly ? nil : done.wait(timeout: .now() + 3) == .success
        _ = exited.wait(timeout: .now() + 3)
        return [finishedEarly, finishedAfterRelease as Any]
    }

    let generation = Atomic<[String: UInt64]>(value: [:])
    let writer = blocked({ hold in
        _ = access.perform(lease, recording: "partial", and: "complete") { hold() }
    }, waiter: {
        _ = generation.swap(access.invalidate([id]))
        access.waitForWriters(generation.with { $0 })
    })
    let afterInvalidation = access.isValid(lease)
    let paths = Atomic<[String]>(value: [])
    let purge = blocked({ hold in
        _ = access.purge(id, generation: generation.with { $0[id]! }) { recorded in
            _ = paths.swap(recorded.sorted())
            hold()
        }
    }, waiter: { access.resume(id) })
    let newLease = access.lease(id)
    let current = access.isValid(newLease)
    let crossInstance = MediaBoxResourceAccess().perform(newLease) {}
    return [track, valid, writer, afterInvalidation, purge, paths.swap([]), current, crossInstance]
}

private func fileAuditManager(_ root: String) -> [Any] {
    let manager = MediaBoxFileManager(queue: nil)
    var items: [MediaBoxFileManager.Item] = []
    var observed: [String] = []
    for index in 0..<19 {
        let path = root + "/" + String(index)
        try! Data([UInt8(index)]).write(to: URL(fileURLWithPath: path))
        let item = manager.open(path: path, mode: .read)!
        try! item.access { observed.append(hex($0.readData(count: 1))) }
        items.append(item)
    }
    defer { items.forEach { $0.closeFile() } }
    let first = items[0]
    try! bytes("ff").write(to: URL(fileURLWithPath: first.path), options: .atomic)
    var reopened = ""
    try! first.access { reopened = hex($0.readData(count: 1)) }

    var owner: MediaBoxFileManager? = MediaBoxFileManager(queue: nil)
    let orphan = owner!.open(path: first.path, mode: .read)!
    owner = nil
    let orphanRead = (try? orphan.access { _ in }) != nil
    return [observed, reopened, orphanRead]
}

private func fileAuditMedia(_ root: String) -> [Any] {
    let queue = Queue(name: "file-audit.media")
    var reads: [Any] = []
    queue.sync {
        let valueBox = SqliteValueBox(basePath: root, queue: queue, isTemporary: true, isReadOnly: false,
            useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)!
        let db = PostboxImpl(queue: queue, basePath: root, seedConfiguration: seed, valueBox: valueBox,
            timestampForAbsoluteTimeBasedOperations: 0, isMainProcess: true, isTemporary: true, tempDir: nil,
            useCaches: false, isInTransaction: Atomic(value: false))
        let table = db.mediaTable
        let id = MediaId(namespace: 16, id: 65)
        let messageId = MessageId(peerId: PeerId(36), namespace: 0, id: 1)
        let index = MessageIndex(id: messageId, timestamp: 20)
        func label(_ result: InsertMediaResult) -> String {
            if case .Embed = result { return "embed" }
            return "reference"
        }
        valueBox.begin()
        let first = label(table.set(AuditAttachment(id: id), index: index, messageHistoryTable: db.messageHistoryTable))
        let same = label(table.set(AuditAttachment(id: id), index: index, messageHistoryTable: db.messageHistoryTable))
        valueBox.set(table.table, key: table.key(id), value: MemoryBuffer(data: bytes("ff")))
        let unknown = label(table.set(AuditAttachment(id: id), index: index, messageHistoryTable: db.messageHistoryTable))
        let noId = label(table.set(AuditAttachment(id: nil), index: index, messageHistoryTable: db.messageHistoryTable))
        let missing = table.removeReference(MediaId(namespace: 16, id: 66))
        if case .Reference = missing { reads = [first, same, unknown, noId, "reference"] }
        valueBox.commit()
    }
    return reads
}

private func fileAuditJournal(_ root: String) -> [Any] {
    let fm = FileManager.default
    let pending = root + "/journal"
    let journal = MediaBoxPurgeJournal(directory: pending)
    journal.add([])
    let empty = fm.fileExists(atPath: pending)
    guard let started = MediaBoxPurgeJournal.startTime(of: getppid()) else { return [] }
    try! fm.createDirectory(atPath: pending, withIntermediateDirectories: true)
    let line = try! JSONSerialization.data(withJSONObject: ["parent-resource", getppid(), started, "parent-fixture"] as [Any])
    try! line.write(to: URL(fileURLWithPath: pending + "/pending"))
    let abandoned = journal.abandoned().sorted()

    let launches = root + "/temp/audit"
    let prior = launches + "/temp-1"
    try! fm.createDirectory(atPath: prior, withIntermediateDirectories: true)
    TempBox.initializeShared(basePath: root, processType: "audit", launchSpecificId: 2)
    let tempBox = TempBox.shared
    let current = tempBox.tempDirectory()
    tempBox.dispose(current)
    tempBox.dispose(current)
    let deadline = Date(timeIntervalSinceNow: 1)
    while (fm.fileExists(atPath: prior) || fm.fileExists(atPath: current.path)) && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.005)
    }
    return [empty, abandoned, fm.fileExists(atPath: pending + "/pending"),
        fm.fileExists(atPath: prior), fm.fileExists(atPath: current.path)]
}

private func fileAuditLegacyIO(_ root: String) -> [Any] {
    let media = box.mediaBox
    let queue = media.dataQueue
    let fm = FileManager.default
    var result: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let removed = root + "/removed"
        try! fm.createDirectory(atPath: removed, withIntermediateDirectories: true)
        let oldPath = removed + "/partial"
        let oldMeta = oldPath + ".meta"
        try! bytes("12").write(to: URL(fileURLWithPath: oldPath))
        let map = MediaBoxFileMap()
        map.fill(0..<1)
        map.serialize(manager: manager, to: oldMeta)
        let missing = MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
            resourceId: Data("legacy-gone".utf8), path: oldPath, metaPath: oldMeta,
            completePath: removed + "/complete", completed: { _ in })!
        try! fm.removeItem(atPath: removed)
        let missingRead: Any = missing.read(range: 0..<1).map { hex($0) as Any } ?? NSNull()
        missing.write(offset: 1, data: bytes("ab"), dataRange: 0..<1)

        let partial = root + "/partial"
        let complete = root + "/complete"
        try! bytes("fe").write(to: URL(fileURLWithPath: complete))
        var completed: [Int64] = []
        let legacy = MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
            resourceId: Data("legacy-link".utf8), path: partial, metaPath: partial + ".meta",
            completePath: complete, completed: { completed.append($0) })!
        var stream: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        let fetch = legacy.fetchedFullRange(fetch: { _ in
            Signal { subscriber in stream = subscriber; return EmptyDisposable }
        }, error: { _ in }, completed: {})
        var lastProgress: Float?
        let status = legacy.status(next: { value in
            if case let .Fetching(_, progress) = value { lastProgress = progress }
        }, completed: {}, size: nil)
        stream?.putNext(.progressUpdated(0.25))
        let explicitProgress = lastProgress
        legacy.write(offset: 0, data: bytes("ba"), dataRange: 0..<1)
        legacy.truncate(1)
        status.dispose()
        fetch.dispose()
        result = [missingRead, fm.fileExists(atPath: oldPath), explicitProgress as Any,
            completed, hex(fm.contents(atPath: complete)!), hex(fm.contents(atPath: partial)!)]
    }
    return result
}

private func fileAuditPartialIO(_ root: String) -> [Any] {
    let fm = FileManager.default
    let queue = Queue(name: "file-audit.partial")
    var result: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let encryption = MediaBoxEncryption()
        encryption.keyProvider = { MediaBoxEncryptionKey(id: 8, key: Data(repeating: 20, count: 32)) }
        encryption.encryptsWrites = true
        let destination = root + "/missing/complete"
        func make(_ path: String, protected: Bool) -> MediaBoxFileContextV2Impl {
            MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
                resourceId: Data("file-audit".utf8), path: destination, partialPath: path,
                metaPath: path + ".meta", encryption: protected ? encryption : MediaBoxEncryption())!
        }
        func ranges(_ context: MediaBoxFileContextV2Impl) -> [[Int64]] {
            var state: [[Int64]] = []
            context.rangeStatus(next: { state = $0.ranges.map { [$0.lowerBound, $0.upperBound] } }, completed: {}).dispose()
            return state
        }
        let legacy = make(root + "/plain", protected: false)
        var stream: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        let fetch = legacy.fetchedFullRange(fetch: { _ in
            Signal { subscriber in stream = subscriber; return EmptyDisposable }
        }, error: { _ in }, completed: {})
        stream?.putNext(.dataPart(resourceOffset: 0, data: bytes("1122"), range: 0..<2, complete: true))
        legacy.internalStore(data: bytes("ff"), range: 0..<1)
        fetch.dispose()

        let absent = root + "/missing/partial"
        let firstWrite = make(absent, protected: true)
        firstWrite.internalStore(data: bytes("aa"), range: 0..<1)

        let removed = root + "/removed"
        try! fm.createDirectory(atPath: removed, withIntermediateDirectories: true)
        let securePath = removed + "/secure"
        let encrypted = encryption.writeEncrypted(data: bytes("abcd"), to: securePath, cipher: encryption.writeCipher()!, atomic: true)
        let map = MediaBoxFileMap()
        map.fill(0..<2)
        map.serialize(manager: manager, to: securePath + ".meta")
        let secure = make(securePath, protected: true)
        let before = ranges(secure)
        try! fm.removeItem(atPath: removed)
        secure.internalStore(data: bytes("be"), range: 2..<3)
        result = [fm.fileExists(atPath: destination), hex(fm.contents(atPath: root + "/plain")!), ranges(legacy),
            fm.fileExists(atPath: absent), ranges(firstWrite), encrypted, before, ranges(secure), fm.fileExists(atPath: securePath)]
    }
    return result
}

func fileauditProbe(_ op: [Any]) -> [Any] {
    if op[1] as! String == "access" { return fileAuditAccess() }
    let root = directory + "/file-audit-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    switch op[1] as! String {
    case "reader": return fileAuditReader(root)
    case "lifetime": return fileAuditLifetime(root)
    case "recursion": return fileAuditRecursion(root)
    case "stats": return fileAuditStats(root)
    case "manager": return fileAuditManager(root)
    case "media": return fileAuditMedia(root)
    case "stale": return fileAuditStaleReference()
    case "journal": return fileAuditJournal(root)
    case "legacy-io": return fileAuditLegacyIO(root)
    case "partial-io": return fileAuditPartialIO(root)
    default: fatalError("unknown file audit operation")
    }
}

private func fileAuditStaleReference() -> [Any] {
    declareEncodable(AuditAttachment.self, f: AuditAttachment.init(decoder:))
    let mediaId = MediaId(namespace: 16, id: 83)
    let peer = PeerId(92)
    func id(_ n: Int32) -> MessageId { MessageId(peerId: peer, namespace: 0, id: n) }
    func add(_ n: Int32) -> Data {
        first(box.transaction { tx -> Data in
            let message = StoreMessage(id: id(n), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                timestamp: 100 + n, flags: [.Unsent], tags: [], globalTags: [], localTags: [], forwardInfo: nil,
                authorId: nil, text: "attachment", attributes: [], media: [AuditAttachment(id: mediaId)])
            _ = tx.addMessages([message], location: .Random)
            let table = tx.postboxImpl!.mediaTable
            return table.valueBox.get(table.table, key: table.key(mediaId))!.makeData()
        })
    }
    let embedded = add(1)
    let shared = add(2)
    return first(box.transaction { tx -> [Any] in
        let db = tx.postboxImpl!
        let history = db.messageHistoryTable
        let table = db.mediaTable
        func snapshot() -> [Int] {
            let parsed = history.renderMessageMedia(referencedMedia: [mediaId], embeddedMediaData: ReadBuffer(data: Data()))
            let peers = history.enumerateMedia(lowerBound: nil, upperBound: nil, limit: 10)
            let messages = history.enumerateMediaMessages(lowerBound: nil, upperBound: nil, limit: 10)
            return [parsed.count, tx.getMessage(id(2))!.media.count, peers.1.count, messages.mediaMap.count]
        }
        let before = snapshot()
        table.valueBox.set(table.table, key: table.key(mediaId), value: MemoryBuffer(data: embedded))
        let stale = snapshot()
        tx.offsetPendingMessagesTimestamps(lowerBound: id(1), excludeIds: [], timestamp: 133)
        let updated = tx.getMessage(id(2))!
        table.valueBox.set(table.table, key: table.key(mediaId), value: MemoryBuffer(data: shared))
        return [before, stale, updated.timestamp, updated.media.count, snapshot()]
    })
}

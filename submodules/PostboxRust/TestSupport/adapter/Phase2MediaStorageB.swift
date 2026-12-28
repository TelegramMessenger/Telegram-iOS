import Foundation
@testable import Postbox
import SwiftSignalKit

private let p2mbSqliteOk: Int32 = 0
private let p2mbSqliteError: Int32 = 1
private let p2mbSqliteBusy: Int32 = 5
private let p2mbSqliteLocked: Int32 = 6
private let p2mbSqliteNomem: Int32 = 7
private let p2mbSqliteReadonly: Int32 = 8
private let p2mbSqliteInterrupt: Int32 = 9
private let p2mbSqliteIoerr: Int32 = 10
private let p2mbSqliteCorrupt: Int32 = 11
private let p2mbSqliteFull: Int32 = 13
private let p2mbSqliteCantopen: Int32 = 14
private let p2mbSqliteProtocol: Int32 = 15
private let p2mbSqliteNotadb: Int32 = 26
private let p2mbSqliteRow: Int32 = 100
private let p2mbSqliteDone: Int32 = 101

private func p2mbTempDir(_ suffix: String) -> String {
    let path = directory + "/p2mb-\(suffix)-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

private func p2mbPeerId(_ value: Int64) -> PeerId {
    return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(value))
}

private func p2mbWithInMemoryBox<T>(_ name: String, _ body: (SqliteValueBox) -> T) -> T {
    let queue = Queue(name: "p2mb.\(name)")
    let basePath = p2mbTempDir(name)
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    var result: T!
    queue.sync {
        let valueBox = SqliteValueBox(
            basePath: basePath,
            queue: queue,
            isTemporary: true,
            isReadOnly: false,
            useCaches: true,
            removeDatabaseOnError: true,
            encryptionParameters: nil,
            upgradeProgress: { _ in },
            inMemory: true
        )!
        result = body(valueBox)
        valueBox.internalClose()
    }
    return result
}

private func p2mbPrefKey(_ value: Int32) -> ValueBoxKey {
    let key = ValueBoxKey(length: 4)
    key.setInt32(0, value: value)
    return key
}

private func p2mbPrefEntry(_ value: UInt8, count: Int = 16) -> PreferencesEntry {
    return PreferencesEntry(data: Data(repeating: value, count: count))
}

private func p2mbEncParams(_ seed: UInt8, previous: UInt8? = nil, force: Bool = true) -> ValueBoxEncryptionParameters {
    var prev: ValueBoxEncryptionParameters.Previous?
    if let previous = previous {
        prev = ValueBoxEncryptionParameters.Previous(
            key: ValueBoxEncryptionParameters.Key(data: Data(repeating: previous, count: 32))!,
            salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: previous &+ 1, count: 16))!
        )
    }
    return ValueBoxEncryptionParameters(
        forceEncryptionIfNoSet: force,
        key: ValueBoxEncryptionParameters.Key(data: Data(repeating: seed, count: 32))!,
        salt: ValueBoxEncryptionParameters.Salt(data: Data(repeating: seed &+ 1, count: 16))!,
        previous: prev
    )
}

private func p2mbKeyState(_ state: ValueBoxDatabaseKeyState) -> [Any] {
    switch state {
    case .missing: return ["missing"]
    case .plaintext: return ["plaintext"]
    case .current: return ["current"]
    case .previous: return ["previous"]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", Int(code)]
    }
}

private func p2mbKeyCodes(_ probe: ValueBoxDatabaseKeyProbe) -> [Any] {
    return [p2mbKeyState(probe.state), p2mbOptional(probe.plaintextCode), p2mbOptional(probe.currentKeyCode), p2mbOptional(probe.previousKeyCode)]
}

private func p2mbRotationSnapshot(_ path: String, _ name: String) -> Any {
    guard let bytes = FileManager.default.contents(atPath: path) else { return NSNull() }
    try! bytes.write(to: URL(fileURLWithPath: directory + "/" + name))
    return name
}

private func p2mbMigResult(_ result: ValueBoxDatabaseMigrationResult) -> [Any] {
    switch result {
    case .missing: return ["missing"]
    case .alreadyCurrent: return ["alreadyCurrent"]
    case .plaintextKept: return ["plaintextKept"]
    case let .migrated(from): return ["migrated", p2mbKeyState(from)]
    case .unreadable: return ["unreadable"]
    case let .unavailable(code): return ["unavailable", Int(code)]
    case let .failed(from, reason): return ["failed", p2mbKeyState(from), reason]
    }
}

private func p2mbMediaKey(_ id: UInt32, _ seed: UInt8) -> MediaBoxEncryptionKey {
    return MediaBoxEncryptionKey(id: id, key: Data((0 ..< 32).map { UInt8(truncatingIfNeeded: Int($0) * 11 + Int(seed)) }))!
}

private func p2mbPayload(_ count: Int, seed: UInt32 = 7) -> Data {
    var state = seed
    var result = Data(count: count)
    result.withUnsafeMutableBytes { bytes in
        let pointer = bytes.bindMemory(to: UInt8.self)
        for i in 0 ..< count {
            state = state &* 1664525 &+ 1013904223
            pointer[i] = UInt8(truncatingIfNeeded: state >> 24)
        }
    }
    return result
}

private func p2mbOptional<T>(_ value: T?) -> Any { value.map { $0 as Any } ?? NSNull() }

private func p2mbHeaderBytes(_ path: String) -> Any {
    return p2mbOptional(FileManager.default.contents(atPath: path).map { hex($0.prefix(8)) })
}

private func p2mbCopyError(from source: String, to destination: String) -> Any {
    do {
        try MediaBoxContent.copyItem(atPath: source, toPath: destination)
        return NSNull()
    } catch {
        let nsError = error as NSError
        return [nsError.domain, nsError.code] as [Any]
    }
}

private func p2mbHasHeader(_ path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path), data.count >= 8 else {
        return false
    }
    return data.prefix(8) == Data("TGMBENC1".utf8)
}

private func p2mbPerms(_ path: String) -> Int {
    var value = stat()
    precondition(lstat(path, &value) == 0)
    return Int(value.st_mode & 0o777)
}

private func p2mbDrainMediaBoxes(_ boxes: inout [MediaBox]) {
    for mediaBox in boxes {
        mediaBox.dataQueue.sync {}
        for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
            let sem = DispatchSemaphore(value: 0)
            let d = storageBox.get(ids: []).start(completed: { sem.signal() })
            _ = sem.wait(timeout: .now() + 10.0)
            d.dispose()
        }
    }
    boxes.removeAll()
}

private func p2mbCompleteResourceData(_ mediaBox: MediaBox, _ id: String) -> MediaResourceData? {
    var result: MediaResourceData?
    let sem = DispatchSemaphore(value: 0)
    let d = mediaBox.resourceData(id: MediaResourceId(id)).start(next: { value in
        if value.complete {
            result = value
            sem.signal()
        }
    })
    _ = sem.wait(timeout: .now() + 5.0)
    d.dispose()
    return result
}

private final class P2mbTestResource: MediaResource {
    let id: MediaResourceId
    init(_ id: String) { self.id = MediaResourceId(id) }
    var size: Int64? { return nil }
    func isEqual(to: MediaResource) -> Bool { return (to as? P2mbTestResource)?.id == self.id }
}

private func p2mbCachedPeerMissPrev() -> [Any] {
    return p2mbWithInMemoryBox("cached-miss-prev") { valueBox in
        let table = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1200), useCaches: true)
        let peerId = p2mbPeerId(1)
        let beforeNil = table.get(peerId) == nil
        table.set(id: peerId, data: FixtureCachedPeerData(peerIds: [p2mbPeerId(3)]))
        let update = table.transactionUpdatedPeers()[peerId]
        let hasUpdate = update != nil
        let prevNil = update?.0 == nil
        let nextIds = ((update?.1 as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        return [beforeNil, hasUpdate, prevNil, nextIds]
    }
}

private func p2mbCachedPeerClearMiss() -> [Any] {
    return p2mbWithInMemoryBox("cached-clear-miss") { valueBox in
        let reader = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1200), useCaches: true)
        let writer = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1200), useCaches: true)
        let peerId = p2mbPeerId(1)
        let beforeNil = reader.get(peerId) == nil
        writer.set(id: peerId, data: FixtureCachedPeerData(peerIds: [p2mbPeerId(4)]))
        valueBox.begin()
        writer.beforeCommit()
        valueBox.commit()
        reader.clearMemoryCache()
        let afterIds = ((reader.get(peerId) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        return [beforeNil, afterIds]
    }
}

private func p2mbCachedPeerNoCacheMiss() -> [Any] {
    return p2mbWithInMemoryBox("cached-nocache-miss") { valueBox in
        let reader = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1200), useCaches: false)
        let writer = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1200), useCaches: true)
        let peerId = p2mbPeerId(1)
        let beforeNil = reader.get(peerId) == nil
        valueBox.begin()
        reader.beforeCommit()
        valueBox.commit()
        writer.set(id: peerId, data: FixtureCachedPeerData(peerIds: [p2mbPeerId(5)]))
        valueBox.begin()
        writer.beforeCommit()
        valueBox.commit()
        let afterIds = ((reader.get(peerId) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        return [beforeNil, afterIds]
    }
}

private func p2mbGenCacheAbsence() -> [Any] {
    let cache = GenerationalCache<Int, String?>()
    let missing: String? = nil
    cache[1] = missing
    let c1 = cache.count
    var found1 = false
    var innerNil1 = false
    if let cached = cache[1] {
        found1 = true
        innerNil1 = cached == nil
    }
    cache.age()
    var found2 = false
    var innerNil2 = false
    if let cached = cache[1] {
        found2 = true
        innerNil2 = cached == nil
    }
    cache.age()
    cache.age()
    let evicted = (cache[1] as String??) == nil
    return [c1, found1, innerNil1, found2, innerNil2, evicted]
}

private func p2mbGenTableUnusedReload() -> [Any] {
    return p2mbWithInMemoryBox("gen-unused-reload") { valueBox in
        let table = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1400), useCaches: true)
        valueBox.begin()
        for index in Int64(1) ... 3 {
            table.set(id: p2mbPeerId(index), data: FixtureCachedPeerData(peerIds: [p2mbPeerId(index + 100)]))
        }
        table.beforeCommit()
        valueBox.commit()
        let count0 = table.memoryCacheEntryCount
        var trim = MemoryCacheTrim(interval: 300)
        let e1 = trim.run(tables: [table], timestamp: 1000).map { $0.table.id }
        let r1 = ((table.get(p2mbPeerId(1)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        let e2 = trim.run(tables: [table], timestamp: 1200).map { $0.table.id }
        let count1 = table.memoryCacheEntryCount
        let e3 = trim.run(tables: [table], timestamp: 1300).map { $0.table.id }
        let count2 = table.memoryCacheEntryCount
        let r2 = ((table.get(p2mbPeerId(2)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        let r3 = ((table.get(p2mbPeerId(3)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        let count3 = table.memoryCacheEntryCount
        return [count0, e1, r1, e2, count1, e3, count2, r2, r3, count3]
    }
}

private func p2mbGenTablePostCommitAge() -> [Any] {
    return p2mbWithInMemoryBox("gen-postcommit-age") { valueBox in
        let table = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1401), useCaches: true)
        valueBox.begin()
        table.set(id: p2mbPeerId(7), data: FixtureCachedPeerData(peerIds: [p2mbPeerId(70)]))
        table.beforeCommit()
        valueBox.commit()
        table.ageMemoryCache()
        table.ageMemoryCache()
        let countAfterAge = table.memoryCacheEntryCount
        let ids = ((table.get(p2mbPeerId(7)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        return [countAfterAge, ids]
    }
}

private func p2mbGenTableMissAge() -> [Any] {
    return p2mbWithInMemoryBox("gen-miss-age") { valueBox in
        let table = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1402), useCaches: true)
        let firstNil = table.get(p2mbPeerId(9)) == nil
        let other = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1402), useCaches: true)
        valueBox.begin()
        other.set(id: p2mbPeerId(9), data: FixtureCachedPeerData(peerIds: [p2mbPeerId(90)]))
        other.beforeCommit()
        valueBox.commit()
        let secondNil = table.get(p2mbPeerId(9)) == nil
        table.ageMemoryCache()
        let ids = ((table.get(p2mbPeerId(9)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        return [firstNil, secondNil, ids]
    }
}

private func p2mbFilledCachedPeerTable(_ valueBox: SqliteValueBox, count: Int) -> CachedPeerDataTable {
    let table = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1300), useCaches: true)
    valueBox.begin()
    for index in 0 ..< count {
        table.set(id: p2mbPeerId(Int64(index + 1)), data: FixtureCachedPeerData(peerIds: [p2mbPeerId(Int64(index + 100_000))]))
    }
    table.beforeCommit()
    valueBox.commit()
    return table
}

private func p2mbTrimPeerLimit() -> [Any] {
    return p2mbWithInMemoryBox("trim-peer-limit") { valueBox in
        return [CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1301), useCaches: true).memoryCacheEntryLimit]
    }
}

private func p2mbTrimOverLimit() -> [Any] {
    return p2mbWithInMemoryBox("trim-over-limit") { valueBox in
        let limit = CachedPeerDataTable(valueBox: valueBox, table: CachedPeerDataTable.tableSpec(1301), useCaches: true).memoryCacheEntryLimit
        let table = p2mbFilledCachedPeerTable(valueBox, count: limit + 10)
        let before = table.memoryCacheEntryCount
        var trim = MemoryCacheTrim(interval: 300)
        let cleared = trim.run(tables: [table], timestamp: 1000).count
        let afterClear = table.memoryCacheEntryCount
        let ids = ((table.get(p2mbPeerId(7)) as? FixtureCachedPeerData)?.peerIds.map { $0.id._internalGetInt64Value() }.sorted()) ?? []
        let afterRead = table.memoryCacheEntryCount
        return [before, cleared, afterClear, ids, afterRead]
    }
}

private func p2mbTrimWithinLimit() -> [Any] {
    return p2mbWithInMemoryBox("trim-within-limit") { valueBox in
        let table = p2mbFilledCachedPeerTable(valueBox, count: 50)
        var trim = MemoryCacheTrim(interval: 300)
        let empty = trim.run(tables: [table], timestamp: 1000).isEmpty
        return [empty, table.memoryCacheEntryCount]
    }
}

private func bearlyBytes(_ data: Data?) -> Any {
    return p2mbOptional(data.map(hex))
}

private func p2mbTrimPrefsClear() -> [Any] {
    return p2mbWithInMemoryBox("trim-prefs-clear") { valueBox in
        let table = PreferencesTable(valueBox: valueBox, table: PreferencesTable.tableSpec(1310), useCaches: true)
        var operations: [PreferencesOperation] = []
        valueBox.begin()
        table.set(key: p2mbPrefKey(1), value: p2mbPrefEntry(1), operations: &operations)
        table.set(key: p2mbPrefKey(2), value: p2mbPrefEntry(2), operations: &operations)
        table.beforeCommit()
        valueBox.commit()
        let missBefore = table.get(key: p2mbPrefKey(3))
        let countBefore = table.memoryCacheEntryCount
        table.clearMemoryCache()
        let countCleared = table.memoryCacheEntryCount
        let r1 = table.get(key: p2mbPrefKey(1))
        let r2 = table.get(key: p2mbPrefKey(2))
        let r3 = table.get(key: p2mbPrefKey(3))
        let countAfter = table.memoryCacheEntryCount
        return [bearlyBytes(missBefore?.data), countBefore, countCleared, bearlyBytes(r1?.data), bearlyBytes(r2?.data), bearlyBytes(r3?.data), countAfter]
    }
}

private func p2mbTrimPrefsPending() -> [Any] {
    return p2mbWithInMemoryBox("trim-prefs-pending") { valueBox in
        let table = PreferencesTable(valueBox: valueBox, table: PreferencesTable.tableSpec(1311), useCaches: true)
        var operations: [PreferencesOperation] = []
        valueBox.begin()
        table.set(key: p2mbPrefKey(1), value: p2mbPrefEntry(1), operations: &operations)
        table.beforeCommit()
        valueBox.commit()

        valueBox.begin()
        table.set(key: p2mbPrefKey(1), value: nil, operations: &operations)
        table.set(key: p2mbPrefKey(2), value: p2mbPrefEntry(2), operations: &operations)
        table.clearMemoryCache()
        table.ageMemoryCache()
        table.ageMemoryCache()
        let pending1 = table.get(key: p2mbPrefKey(1))
        let pending2 = table.get(key: p2mbPrefKey(2))
        table.beforeCommit()
        valueBox.commit()

        table.clearMemoryCache()
        let after1 = table.get(key: p2mbPrefKey(1))
        let after2 = table.get(key: p2mbPrefKey(2))
        return [bearlyBytes(pending1?.data), bearlyBytes(pending2?.data), bearlyBytes(after1?.data), bearlyBytes(after2?.data), operations.count]
    }
}

private func p2mbTrimPrefsAgedClear() -> [Any] {
    return p2mbWithInMemoryBox("trim-prefs-aged-clear") { valueBox in
        let table = PreferencesTable(valueBox: valueBox, table: PreferencesTable.tableSpec(1313), useCaches: true)
        var operations: [PreferencesOperation] = []
        valueBox.begin()
        table.set(key: p2mbPrefKey(1), value: p2mbPrefEntry(1), operations: &operations)
        table.beforeCommit()
        valueBox.commit()
        let init1 = table.get(key: p2mbPrefKey(1))
        let init2 = table.get(key: p2mbPrefKey(2))

        table.ageMemoryCache()
        table.clearMemoryCache()
        let countCleared = table.memoryCacheEntryCount
        valueBox.begin()
        valueBox.set(PreferencesTable.tableSpec(1313), key: p2mbPrefKey(1), value: ReadBuffer(data: p2mbPrefEntry(7).data))
        valueBox.set(PreferencesTable.tableSpec(1313), key: p2mbPrefKey(2), value: ReadBuffer(data: p2mbPrefEntry(8).data))
        valueBox.commit()
        let after1 = table.get(key: p2mbPrefKey(1))
        let after2 = table.get(key: p2mbPrefKey(2))
        return [bearlyBytes(init1?.data), bearlyBytes(init2?.data), countCleared, bearlyBytes(after1?.data), bearlyBytes(after2?.data)]
    }
}

private func p2mbTrimPrefsTwoTrims() -> [Any] {
    return p2mbWithInMemoryBox("trim-prefs-two-trims") { valueBox in
        let table = PreferencesTable(valueBox: valueBox, table: PreferencesTable.tableSpec(1312), useCaches: true)
        var operations: [PreferencesOperation] = []
        valueBox.begin()
        for index in 1 ... 4 {
            table.set(key: p2mbPrefKey(Int32(index)), value: p2mbPrefEntry(UInt8(index)), operations: &operations)
        }
        table.beforeCommit()
        valueBox.commit()
        let count0 = table.memoryCacheEntryCount
        var trim = MemoryCacheTrim(interval: 300)
        let e1 = trim.run(tables: [table], timestamp: 1000).map { $0.table.id }
        let count1 = table.memoryCacheEntryCount
        let r1 = table.get(key: p2mbPrefKey(1))
        let e2 = trim.run(tables: [table], timestamp: 1300).map { $0.table.id }
        let count2 = table.memoryCacheEntryCount
        let r1b = table.get(key: p2mbPrefKey(1))
        let r4 = table.get(key: p2mbPrefKey(4))
        let count3 = table.memoryCacheEntryCount
        return [count0, e1, count1, bearlyBytes(r1?.data), e2, count2, bearlyBytes(r1b?.data), bearlyBytes(r4?.data), count3]
    }
}

private func p2mbExistsKey(_ table: ValueBoxTable, _ value: Int64) -> ValueBoxKey {
    switch table.keyType {
    case .int64:
        let k = ValueBoxKey(length: 8)
        k.setInt64(0, value: value)
        return k
    case .binary:
        let k = ValueBoxKey(length: 12)
        k.setInt64(0, value: value)
        k.setInt32(8, value: 7)
        return k
    }
}

private func p2mbExistsValue(_ length: Int) -> WriteBuffer {
    let buffer = WriteBuffer()
    if length > 0 {
        let raw = [UInt8](repeating: 0x5a, count: length)
        raw.withUnsafeBytes { buffer.write($0.baseAddress!, offset: 0, length: length) }
    }
    return buffer
}

private func bearlyExistsRead(_ valueBox: SqliteValueBox, _ table: ValueBoxTable, _ id: Int64) -> [Any] {
    let key = p2mbExistsKey(table, id)
    return [valueBox.exists(table, key: key), bearlyBytes(valueBox.get(table, key: key)?.makeData())]
}

private func p2mbSqlExistsLayouts() -> [Any] {
    let tables: [ValueBoxTable] = [
        ValueBoxTable(id: 1100, keyType: .binary, compactValuesOnCreation: false),
        ValueBoxTable(id: 1101, keyType: .binary, compactValuesOnCreation: true),
        ValueBoxTable(id: 1102, keyType: .int64, compactValuesOnCreation: false),
        ValueBoxTable(id: 1103, keyType: .int64, compactValuesOnCreation: true),
    ]
    return p2mbWithInMemoryBox("sql-exists-layouts") { valueBox in
        var out: [Any] = []
        for table in tables {
            let beforeCreate = valueBox.exists(table, key: p2mbExistsKey(table, 1))
            valueBox.begin()
            valueBox.set(table, key: p2mbExistsKey(table, 1), value: p2mbExistsValue(64))
            valueBox.set(table, key: p2mbExistsKey(table, 2), value: p2mbExistsValue(0))
            valueBox.set(table, key: p2mbExistsKey(table, 3), value: p2mbExistsValue(20_000))
            valueBox.commit()
            let reads = (Int64(0) ... 4).map { bearlyExistsRead(valueBox, table, $0) }
            let checks: [Bool] = [
                valueBox.exists(table, key: p2mbExistsKey(table, 1)),
                valueBox.exists(table, key: p2mbExistsKey(table, 2)),
                valueBox.exists(table, key: p2mbExistsKey(table, 3)),
                valueBox.exists(table, key: p2mbExistsKey(table, 4)),
            ]
            valueBox.begin()
            valueBox.remove(table, key: p2mbExistsKey(table, 1), secure: false)
            valueBox.commit()
            let after1 = valueBox.exists(table, key: p2mbExistsKey(table, 1))
            let after2 = valueBox.exists(table, key: p2mbExistsKey(table, 2))
            out.append([beforeCreate, reads, checks, after1, after2] as [Any])
        }
        return out
    }
}

private func p2mbSqlExistsInterleaved() -> [Any] {
    let table = ValueBoxTable(id: 1101, keyType: .binary, compactValuesOnCreation: true)
    return p2mbWithInMemoryBox("sql-exists-interleaved") { valueBox in
        valueBox.begin()
        for id in Int64(0) ..< 50 where id % 2 == 0 {
            valueBox.set(table, key: p2mbExistsKey(table, id), value: p2mbExistsValue(16))
        }
        valueBox.commit()
        return (0 ..< 3).map { _ in
            (Int64(0) ..< 50).map { bearlyExistsRead(valueBox, table, $0) }
        }
    }
}

private func p2mbRecTransientCodes() -> [Any] {
    let transient: [Int32] = [
        p2mbSqliteBusy,
        p2mbSqliteLocked,
        p2mbSqliteIoerr,
        p2mbSqliteIoerr | (2 << 8),
        p2mbSqliteCantopen,
        p2mbSqliteProtocol,
        p2mbSqliteNomem,
        p2mbSqliteFull,
        p2mbSqliteInterrupt,
    ]
    let verdicts: [Int32] = [
        p2mbSqliteOk,
        p2mbSqliteRow,
        p2mbSqliteDone,
        p2mbSqliteError,
        p2mbSqliteCorrupt,
        p2mbSqliteNotadb,
    ]
    return [transient.map { isTransientSqliteResultCode($0) }, verdicts.map { isTransientSqliteResultCode($0) }]
}

private func p2mbRecRemoveSet() -> [Any] {
    let basePath = p2mbTempDir("rec-remove-set")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let databasePath = basePath + "/db_sqlite"
    let other = basePath + "/other"
    let fm = FileManager.default
    for path in [other, other + "-wal", other + "-shm", databasePath] {
        precondition(fm.createFile(atPath: path, contents: Data([0]), attributes: nil))
    }
    precondition(fm.createFile(atPath: other + "-open-failures", contents: Data("2".utf8), attributes: nil))
    SqliteValueBox.removeDatabaseFiles(databasePath: other)
    return [
        fm.fileExists(atPath: other),
        fm.fileExists(atPath: other + "-wal"),
        fm.fileExists(atPath: other + "-shm"),
        fm.fileExists(atPath: other + "-open-failures"),
        fm.fileExists(atPath: databasePath),
    ]
}

private func p2mbRecOpenErrno() -> [Any] {
    let basePath = p2mbTempDir("rec-open-errno")
    let databasePath = basePath + "/db_sqlite"
    try! FileManager.default.createDirectory(atPath: databasePath, withIntermediateDirectories: true)
    defer {
        try? FileManager.default.removeItem(atPath: databasePath + "-guard")
        try? FileManager.default.removeItem(atPath: basePath)
    }
    switch Database.open(databasePath, readOnly: false) {
    case .success:
        return ["success"]
    case let .failure(error):
        return ["failure", Int(error.code), Int(error.systemErrno)]
    }
}

private func p2mbRecNonOwnerPlaintext() -> [Any] {
    let basePath = p2mbTempDir("rec-non-owner-plain")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.rec-non-owner")
    let table = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
    func rowKey(_ v: Int64) -> ValueBoxKey {
        let k = ValueBoxKey(length: 8)
        k.setInt64(0, value: v)
        return k
    }
    var ownerOpened = false
    var migratorNil = false
    var readerOpened = false
    var readBytes: [Int] = []
    queue.sync {
        let owner = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })
        ownerOpened = owner != nil
        if let owner = owner {
            owner.begin()
            owner.set(table, key: rowKey(5), value: MemoryBuffer(data: Data([5, 5])))
            owner.commit()
            owner.internalClose()
        }
        let migrator = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: p2mbEncParams(3), upgradeProgress: { _ in })
        migratorNil = migrator == nil
        migrator?.internalClose()
        let reader = SqliteValueBox(basePath: basePath, queue: queue, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: false, encryptionParameters: nil, upgradeProgress: { _ in })
        readerOpened = reader != nil
        if let reader = reader {
            reader.begin()
            if let buf = reader.get(table, key: rowKey(5)) {
                readBytes = Data(bytes: buf.memory, count: buf.length).map { Int($0) }
            }
            reader.commit()
            reader.internalClose()
        }
    }
    return [ownerOpened, migratorNil, readerOpened, readBytes]
}

private func p2mbV2ReopenConsistent() -> [Any] {
    let basePath = p2mbTempDir("v2-reopen-consistent")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.v2-reopen")
    let manager = MediaBoxFileManager(queue: queue)
    let fullPath = basePath + "/resource"
    let partialPath = basePath + "/resource_partial"
    let metaPath = basePath + "/resource_partial.meta"
    let created = FileManager.default.createFile(atPath: partialPath, contents: Data(repeating: 0x7A, count: 100))
    var ranges: [[Int64]] = []
    queue.sync {
        let map = MediaBoxFileMap()
        map.fill(0 ..< 40)
        map.serialize(manager: manager, to: metaPath)
        let context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: fullPath,
            partialPath: partialPath,
            metaPath: metaPath
        )!
        let d = context.rangeStatus(next: { set in
            ranges = set.ranges.map { [$0.lowerBound, $0.upperBound] }
        }, completed: {})
        d.dispose()
    }
    return [created, ranges]
}

private func p2mbEncodeStatus(_ status: MediaResourceStatus) -> [Any] {
    switch status {
    case .Local: return ["local"]
    case let .Remote(progress): return ["remote", Double(progress)]
    case let .Fetching(isActive, progress): return ["fetching", isActive, Double(progress)]
    case let .Paused(progress): return ["paused", Double(progress)]
    }
}

private func p2mbV2RetryStatusLive() -> [Any] {
    let basePath = p2mbTempDir("v2-retry-live")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.v2-retry-live")
    let manager = MediaBoxFileManager(queue: queue)
    var context: MediaBoxFileContextV2Impl?
    var statuses: [MediaResourceStatus] = []
    var fetchError: MediaResourceDataFetchError?
    let errored = DispatchSemaphore(value: 0)
    var statusDisp: Disposable?
    var fetchDisp: Disposable?
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: basePath + "/resource_partial",
            metaPath: basePath + "/resource_partial.meta"
        )!
        statusDisp = context!.status(next: { statuses.append($0) }, completed: {}, size: 10)
        fetchDisp = context!.fetchedFullRange(fetch: { _ in
            Signal { subscriber in
                DispatchQueue.global().async {
                    subscriber.putError(.generic)
                }
                return EmptyDisposable
            }
        }, error: {
            fetchError = $0
            errored.signal()
        }, completed: {})
    }
    let gotError = errored.wait(timeout: .now() + 5.0) == .success
    queue.sync {
        statusDisp?.dispose()
        fetchDisp?.dispose()
        context = nil
    }
    return [gotError, p2mbOptional(fetchError.map { error in
        switch error { case .generic: return "generic" }
    }), statuses.map(p2mbEncodeStatus)]
}

private func p2mbV2RetryStatusLate() -> [Any] {
    let basePath = p2mbTempDir("v2-retry-late")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.v2-retry-late")
    let manager = MediaBoxFileManager(queue: queue)
    var context: MediaBoxFileContextV2Impl?
    let errored = DispatchSemaphore(value: 0)
    var fetchDisp: Disposable?
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: basePath + "/resource_partial",
            metaPath: basePath + "/resource_partial.meta"
        )!
        fetchDisp = context!.fetchedFullRange(fetch: { _ in
            Signal { subscriber in
                subscriber.putError(.generic)
                return EmptyDisposable
            }
        }, error: { _ in
            errored.signal()
        }, completed: {})
    }
    let gotError = errored.wait(timeout: .now() + 5.0) == .success
    var statuses: [[Any]] = []
    queue.sync {
        let d = context!.status(next: { statuses.append(p2mbEncodeStatus($0)) }, completed: {}, size: 10)
        d.dispose()
        fetchDisp?.dispose()
        context = nil
    }
    return [gotError, statuses]
}

private func p2mbFileMapOverflowCount() -> [Any] {
    let basePath = p2mbTempDir("filemap-overflow")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.filemap-overflow")
    let manager = MediaBoxFileManager(queue: queue)
    let metaPath = basePath + "/resource_partial.meta"
    var data = Data()
    var magic: UInt32 = 0x7bac1487
    var crc: UInt32 = 0
    var count: Int32 = 1 << 27
    withUnsafeBytes(of: &magic) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: &crc) { data.append(contentsOf: $0) }
    withUnsafeBytes(of: &count) { data.append(contentsOf: $0) }
    data.append(Data(count: 8))
    let created = FileManager.default.createFile(atPath: metaPath, contents: data)
    var failure: String?
    queue.sync {
        do {
            _ = try MediaBoxFileMap.read(manager: manager, path: metaPath)
        } catch {
            failure = String(describing: error)
        }
    }
    return [created, p2mbOptional(failure)]
}

private func p2mbIncFiniteRange() -> [Any] {
    let basePath = p2mbTempDir("inc-finite-range")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.inc-finite")
    let manager = MediaBoxFileManager(queue: queue)
    let pipe = ValuePipe<MediaResourceDataFetchResult>()
    var context: MediaBoxFileContextV2Impl?
    var values: [MediaResourceData] = []
    var sub: Disposable?
    var fetch: Disposable?
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: basePath + "/resource_partial",
            metaPath: basePath + "/resource_partial.meta"
        )!
        sub = context!.data(range: 4 ..< 12, incremental: false, waitUntilAfterInitialFetch: false, next: { values.append($0) })
        fetch = context!.fetchedFullRange(fetch: { _ in pipe.signal() |> castError(MediaResourceDataFetchError.self) }, error: { _ in }, completed: {})
    }
    pipe.putNext(.dataPart(resourceOffset: 4, data: Data([5, 6, 7, 8]), range: 0 ..< 4, complete: false))
    var afterFirst: [Int64] = []
    queue.sync { afterFirst = values.map(\.size) }
    pipe.putNext(.dataPart(resourceOffset: 8, data: Data([9, 10, 11, 12]), range: 0 ..< 4, complete: false))
    var afterSecond: [Int64] = []
    var lastOffset: Int64 = -1
    var lastComplete = false
    queue.sync {
        afterSecond = values.map(\.size)
        lastOffset = values.last?.offset ?? -1
        lastComplete = values.last?.complete ?? false
        sub?.dispose()
        fetch?.dispose()
        context = nil
    }
    return [afterFirst, afterSecond, lastOffset, lastComplete]
}

private func p2mbIncFinalCompletesBoth() -> [Any] {
    let basePath = p2mbTempDir("inc-final-both")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.inc-final-both")
    let manager = MediaBoxFileManager(queue: queue)
    let pipe = ValuePipe<MediaResourceDataFetchResult>()
    var context: MediaBoxFileContextV2Impl?
    var incremental: [MediaResourceData] = []
    var complete: [MediaResourceData] = []
    var s1: Disposable?
    var s2: Disposable?
    var fetch: Disposable?
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: basePath + "/resource_partial",
            metaPath: basePath + "/resource_partial.meta"
        )!
        s1 = context!.data(range: 0 ..< Int64.max, incremental: true, waitUntilAfterInitialFetch: false, next: { incremental.append($0) })
        s2 = context!.data(range: 0 ..< Int64.max, incremental: false, waitUntilAfterInitialFetch: false, next: { complete.append($0) })
        fetch = context!.fetchedFullRange(fetch: { _ in pipe.signal() |> castError(MediaResourceDataFetchError.self) }, error: { _ in }, completed: {})
    }
    pipe.putNext(.dataPart(resourceOffset: 0, data: Data([1, 2]), range: 0 ..< 2, complete: false))
    queue.sync {}
    pipe.putNext(.dataPart(resourceOffset: 2, data: Data([3, 4]), range: 0 ..< 2, complete: true))
    var out: [Any] = []
    queue.sync {
        out = [
            incremental.last?.size ?? -1,
            incremental.last?.complete ?? false,
            complete.map(\.size),
            complete.last?.complete ?? false,
        ]
        s1?.dispose()
        s2?.dispose()
        fetch?.dispose()
        context = nil
    }
    return out
}

private func p2mbIncWaitSuppressesEmpty() -> [Any] {
    let basePath = p2mbTempDir("inc-wait-empty")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.inc-wait")
    let manager = MediaBoxFileManager(queue: queue)
    let pipe = ValuePipe<MediaResourceDataFetchResult>()
    var context: MediaBoxFileContextV2Impl?
    var values: [MediaResourceData] = []
    var sub: Disposable?
    var fetch: Disposable?
    var before: [MediaResourceData] = []
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: basePath + "/resource_partial",
            metaPath: basePath + "/resource_partial.meta"
        )!
        sub = context!.data(range: 0 ..< Int64.max, incremental: true, waitUntilAfterInitialFetch: true, next: { values.append($0) })
        before = values
        fetch = context!.fetchedFullRange(fetch: { _ in pipe.signal() |> castError(MediaResourceDataFetchError.self) }, error: { _ in }, completed: {})
    }
    pipe.putNext(.dataPart(resourceOffset: 0, data: Data([1, 2, 3]), range: 0 ..< 3, complete: false))
    var out: [Any] = []
    queue.sync {
        out = [before, values].map { deliveries in
            deliveries.map { [$0.offset, $0.size, $0.complete, bearlyBytes($0.read())] as [Any] }
        }
        sub?.dispose()
        fetch?.dispose()
        context = nil
    }
    return out
}

private func p2mbReentry3000() -> [Any] {
    let base = p2mbTempDir("reentry-3000")
    defer { try? FileManager.default.removeItem(atPath: base) }
    let queue = Queue(name: "p2mb.reentry")
    let manager = MediaBoxFileManager(queue: queue)
    let pipe = ValuePipe<MediaResourceDataFetchResult>()
    var context: MediaBoxFileContextV2Impl?
    var disposables: [Int: Disposable] = [:]
    var seedDisposable: Disposable?
    var completed = 0
    let count = 3000
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("r".utf8),
            path: base + "/r",
            partialPath: base + "/r_partial",
            metaPath: base + "/r_partial.meta"
        )!
        seedDisposable = context!.fetched(range: 0 ..< 1, priority: .default, fetch: { _ in
            pipe.signal() |> castError(MediaResourceDataFetchError.self)
        }, error: { _ in }, completed: {
            for index in 0 ..< count {
                disposables[index] = context!.fetched(range: Int64(index + 1) ..< Int64(index + 2), priority: .default, fetch: { _ in
                    pipe.signal() |> castError(MediaResourceDataFetchError.self)
                }, error: { _ in }, completed: {
                    completed += 1
                    disposables[index]?.dispose()
                })
            }
        })
    }
    pipe.putNext(.dataPart(resourceOffset: 0, data: Data([0]), range: 0 ..< 1, complete: false))
    queue.sync {}
    pipe.putNext(.dataPart(resourceOffset: 1, data: Data(count: count), range: 0 ..< Int64(count), complete: false))
    queue.sync {}
    queue.sync {}
    queue.sync {
        seedDisposable?.dispose()
        context = nil
    }
    return [completed]
}

private func p2mbReleasedV2StopsWrites() -> [Any] {
    let basePath = p2mbTempDir("released-v2")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.released-v2")
    let manager = MediaBoxFileManager(queue: queue)
    let partialPath = basePath + "/resource_partial"
    var context: MediaBoxFileContextV2Impl?
    var fetchSubscriber: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
    let started = DispatchSemaphore(value: 0)
    let disposed = DispatchSemaphore(value: 0)
    var request: Disposable?
    queue.sync {
        context = MediaBoxFileContextV2Impl(
            queue: queue,
            manager: manager,
            storageBox: nil,
            resourceId: Data("resource".utf8),
            path: basePath + "/resource",
            partialPath: partialPath,
            metaPath: partialPath + ".meta"
        )
        request = context?.fetched(range: 0 ..< 8, priority: .default, fetch: { _ in
            Signal { subscriber in
                fetchSubscriber = subscriber
                started.signal()
                return ActionDisposable { disposed.signal() }
            }
        }, error: { _ in }, completed: {})
    }
    let gotStart = started.wait(timeout: .now() + 5) == .success
    fetchSubscriber?.putNext(.dataPart(resourceOffset: 0, data: Data("earl".utf8), range: 0 ..< 4, complete: false))
    queue.sync {}
    let sizeBefore = fileSize(partialPath) ?? -1
    weak var released: MediaBoxFileContextV2Impl?
    queue.sync {
        released = context
        context = nil
    }
    let isNil = released == nil
    let gotDispose = disposed.wait(timeout: .now() + 5) == .success
    fetchSubscriber?.putNext(.dataPart(resourceOffset: 4, data: Data("late".utf8), range: 0 ..< 4, complete: false))
    queue.sync {}
    let sizeAfter = fileSize(partialPath) ?? -1
    request?.dispose()
    queue.sync {}
    return [gotStart, sizeBefore, isNil, gotDispose, sizeAfter]
}

private func p2mbScanEvictionLimit() -> [Any] {
    let basePath = p2mbTempDir("scan-evict-limit")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.scan-limit")
    var unlinked: [String] = []
    var remaining: Int64 = 1_200
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: basePath + "/db")!
        defer { db.dispose() }
        db.begin()
        for entry in [("/oldest", Int64(300), Int32(1_000)), ("/older", 300, 2_000), ("/newer", 300, 3_000), ("/newest", 300, 4_000)] {
            entry.0.withCString { cString in
                db.add(pathBuffer: UnsafeMutablePointer(mutating: cString), pathSize: strlen(cString), size: entry.1, timestamp: entry.2)
            }
        }
        db.commit()
        let limit: Int64 = 700
        db.topByAccessTime { size, paths in
            remaining -= size
            unlinked.append(contentsOf: paths)
            return remaining > limit
        }
    }
    return [unlinked, remaining]
}

private func p2mbScan1300Pages() -> [Any] {
    let basePath = p2mbTempDir("scan-1300")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.scan-1300")
    let count = 1_300
    var entries: [(path: String, size: Int64, timestamp: Int32)] = []
    for i in 0 ..< count {
        entries.append(("/file-\(String(format: "%05d", i))", 1, Int32(10_000 + i)))
    }
    var visited: [[String]] = []
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: basePath + "/db")!
        defer { db.dispose() }
        db.begin()
        for entry in entries.shuffled() {
            entry.path.withCString { cString in
                db.add(pathBuffer: UnsafeMutablePointer(mutating: cString), pathSize: strlen(cString), size: entry.size, timestamp: entry.timestamp)
            }
        }
        db.commit()
        db.topByAccessTime { _, paths in
            visited.append(paths)
            return true
        }
    }
    return [visited]
}

private func p2mbScanEqualTs() -> [Any] {
    let basePath = p2mbTempDir("scan-equal-ts")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let queue = Queue(name: "p2mb.scan-equal-ts")
    var sortedPaths: [String] = []
    var count = 0
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: basePath + "/db")!
        defer { db.dispose() }
        db.begin()
        for p in ["/x", "/y", "/z"] {
            p.withCString { cString in
                db.add(pathBuffer: UnsafeMutablePointer(mutating: cString), pathSize: strlen(cString), size: 10, timestamp: 5_000)
            }
        }
        db.commit()
        var visited: [[String]] = []
        db.topByAccessTime { _, paths in
            visited.append(paths)
            return true
        }
        sortedPaths = Set(visited.flatMap { $0 }).sorted()
        count = visited.count
    }
    return [sortedPaths, count]
}

private func p2mbScanDistinctEqualSize() -> [Any] {
    let basePath = p2mbTempDir("scan-equal-size")
    defer { try? FileManager.default.removeItem(atPath: basePath) }
    let mediaDir = basePath + "/media"
    try! FileManager.default.createDirectory(atPath: mediaDir, withIntermediateDirectories: true)
    precondition(FileManager.default.createFile(atPath: mediaDir + "/one", contents: Data(repeating: 0x5A, count: 250)))
    precondition(FileManager.default.createFile(atPath: mediaDir + "/two", contents: Data(repeating: 0x5A, count: 250)))
    let queue = Queue(name: "p2mb.scan-equal-size")
    var totalSize: UInt64 = 0
    var visitsCount = 0
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: basePath + "/db")!
        defer { db.dispose() }
        db.begin()
        var remaining = 100
        var seen = Set<FileIdentity>()
        let res = scanFiles(at: mediaDir, olderThan: 0, includeSubdirectories: false, performSizeMapping: true, tempDatabase: db, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
        db.commit()
        totalSize = res.totalSize
        db.topByAccessTime { _, _ in
            visitsCount += 1
            return true
        }
    }
    return [Int64(totalSize), visitsCount]
}

private final class P2mbCleanupHarness {
    let basePath: String
    let mediaPath: String
    let logLines = Atomic<[String]>(value: [])
    let scanStarted = DispatchSemaphore(value: 0)
    static let megabyte: Int64 = 1024 * 1024

    let opened = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
    let hold: String?
    var sizes: (() -> [Int64])?
    init(_ suffix: String, hold: String? = nil) {
        self.hold = hold
        self.basePath = p2mbTempDir(suffix)
        self.mediaPath = self.basePath + "/media"
        for dir in [self.mediaPath, self.mediaPath + "/cache", self.mediaPath + "/animation-cache", self.mediaPath + "/short-cache"] {
            try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        }
        TempBox.initializeShared(basePath: self.basePath + "/tempbox", processType: "test", launchSpecificId: 1)
        let lines = self.logLines, started = self.scanStarted
        let paused = hold.map { self.basePath + "/" + $0 + "/db/db_sqlite" }
        let opened = self.opened, resume = self.resume, finished = self.finished
        setPostboxLogger({ line in
            _ = lines.modify { $0 + [line] }
            if line.contains("TimeBasedCleanup: reset scan id: ") { started.signal() }
            if line.contains("TimeBasedCleanup: scan id: "), line.contains(" finished") { finished.signal() }
            if let paused, line.hasSuffix(" opening sqlite at " + paused) {
                opened.signal()
                precondition(resume.wait(timeout: .now() + 25) == .success)
                _ = lines.modify { $0 + ["storage resumed"] }
            }
        }, sync: {})
    }
    func tearDown() {
        setPostboxLogger({ _ in }, sync: {})
        try? FileManager.default.removeItem(atPath: self.basePath)
    }
    func path(_ name: String) -> String { return self.mediaPath + "/" + name }
    @discardableResult
    func writeFile(_ name: String, bytes: Int) -> String {
        let p = self.path(name)
        precondition(FileManager.default.createFile(atPath: p, contents: Data(repeating: 0x5A, count: bytes)))
        return p
    }
    @discardableResult
    func writeSparseFile(_ name: String, megabytes: Int64) -> String {
        let p = self.path(name)
        let fd = open(p, O_CREAT | O_WRONLY | O_TRUNC, 0o644)
        precondition(fd >= 0)
        precondition(ftruncate(fd, off_t(megabytes * P2mbCleanupHarness.megabyte)) == 0)
        close(fd)
        return p
    }
    func setModificationTime(_ p: String, secondsSince1970: Int) {
        var times = [timeval(tv_sec: secondsSince1970, tv_usec: 0), timeval(tv_sec: secondsSince1970, tv_usec: 0)]
        precondition(lutimes(p, &times) == 0)
    }
    func setAge(_ p: String, seconds: Int) {
        self.setModificationTime(p, secondsSince1970: Int(Date().timeIntervalSince1970) - seconds)
    }
    func modificationTime(_ p: String) -> Int? {
        var v = stat()
        guard stat(p, &v) == 0 else { return nil }
        return v.st_mtimespec.tv_sec
    }
    func exists(_ p: String) -> Bool {
        var v = stat()
        return lstat(p, &v) == 0
    }
    func makeCleanup(scanDelay: Double = 0.0) -> TimeBasedCleanup {
        let sb = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: self.basePath + "/storage", isMainProcess: true)
        let csb = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: self.basePath + "/cache-storage", isMainProcess: true)
        let sizes = { let pair = first(combineLatest(sb.totalSize(), csb.totalSize())); return [pair.0, pair.1] }
        if self.hold != nil {
            self.sizes = sizes
            precondition(opened.wait(timeout: .now() + 15) == .success)
        } else { _ = sizes() }
        return TimeBasedCleanup(
            storageBox: sb,
            cacheStorageBox: csb,
            generalPaths: [self.mediaPath + "/cache", self.mediaPath + "/animation-cache"],
            totalSizeBasedPath: self.mediaPath,
            shortLivedPaths: [self.mediaPath + "/short-cache"],
            scanDelay: scanDelay
        )
    }
    func scanEvents() -> [(id: String, finished: Bool)] {
        return self.logLines.with { lines in
            lines.compactMap { line -> (id: String, finished: Bool)? in
                if let r = line.range(of: "TimeBasedCleanup: reset scan id: ") {
                    return (String(line[r.upperBound...]), false)
                }
                if let r = line.range(of: "TimeBasedCleanup: scan id: "), let end = line.range(of: " finished") {
                    return (String(line[r.upperBound ..< end.lowerBound]), true)
                }
                return nil
            }
        }
    }
    func waitForScan(count: Int = 1, timeout: Double = 25.0) -> Bool {
        return self.finishedScanCount(count: count, timeout: timeout) >= count
    }
    func finishedScanCount(count: Int = 1, timeout: Double = 25.0) -> Int {
        let deadline = DispatchTime.now() + timeout
        while true {
            let total = self.scanEvents().filter { $0.finished }.count
            if total >= count || finished.wait(timeout: deadline) != .success { return total }
        }
    }
    func writeManyCacheFiles(_ count: Int) {
        let dir = self.mediaPath + "/cache/many"
        try! FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for i in 0 ..< count {
            let fd = open(dir + "/f\(i)", O_CREAT | O_WRONLY, 0o644)
            if fd >= 0 { close(fd) }
        }
    }
}

private func p2mbCleanupDeviceSymlink() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-dev-link")
    defer { h.tearDown() }
    let link = h.path("disabled-cache")
    precondition(symlink("/dev/null", link) == 0)
    let normal = h.writeFile("normal", bytes: 10)
    let queue = Queue(name: "p2mb.cleanup-dev")
    var totalSize: UInt64 = 0
    var visitedNames: [String] = []
    queue.sync {
        let db = TempScanDatabase(queue: queue, basePath: h.basePath + "/scan-db")!
        defer { db.dispose() }
        db.begin()
        var remaining = 100
        var seen = Set<FileIdentity>()
        let res = scanFiles(at: h.mediaPath, olderThan: 0, includeSubdirectories: false, performSizeMapping: true, tempDatabase: db, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
        db.commit()
        totalSize = res.totalSize
        var visited: [String] = []
        db.topByAccessTime { _, paths in
            visited.append(contentsOf: paths)
            return true
        }
        visitedNames = Set(visited.map { ($0 as NSString).lastPathComponent }).sorted()
    }
    _ = normal
    return [Int64(totalSize), visitedNames]
}

private func p2mbCleanupTouchBatch() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-touch-batch")
    defer { h.tearDown() }
    let file = h.writeFile("touched", bytes: 10)
    h.setAge(file, seconds: 5 * 86_400)
    let untouched = h.writeFile("untouched", bytes: 10)
    h.setAge(untouched, seconds: 5 * 86_400)
    let before = h.modificationTime(untouched)

    let cleanup = h.makeCleanup(scanDelay: 10.0)
    cleanup.touch(paths: [file, h.path("missing")])

    let deadline = Date().addingTimeInterval(20.0)
    let now = Int(Date().timeIntervalSince1970)
    while Date() < deadline, (h.modificationTime(file) ?? 0) < now - 60 {
        Thread.sleep(forTimeInterval: 0.1)
    }
    let refreshed = h.modificationTime(file)
    let untouchedAfter = h.modificationTime(untouched)
    let missingExists = h.exists(h.path("missing"))
    withExtendedLifetime(cleanup) {}
    return [now, p2mbOptional(refreshed), p2mbOptional(before), p2mbOptional(untouchedAfter), missingExists]
}

private func p2mbCleanupTouch30k() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-touch-30k")
    defer { h.tearDown() }
    let count = 30_000
    var paths: [String] = []
    paths.reserveCapacity(count)
    for i in 0 ..< count {
        paths.append(h.path("resource-\(i)"))
    }
    let marker = h.writeFile("marker", bytes: 1)
    h.setAge(marker, seconds: 5 * 86_400)

    let cleanup = h.makeCleanup(scanDelay: 10.0)
    let start = Date()
    for p in paths {
        cleanup.touch(paths: [p])
    }
    cleanup.touch(paths: [marker])

    let now = Int(start.timeIntervalSince1970)
    while Date().timeIntervalSince(start) < 25.0, (h.modificationTime(marker) ?? 0) < now - 60 {
        Thread.sleep(forTimeInterval: 0.1)
    }
    let elapsed = Date().timeIntervalSince(start)
    let refreshed = h.modificationTime(marker)
    withExtendedLifetime(cleanup) {}
    return [now, p2mbOptional(refreshed), elapsed]
}

private func p2mbCleanupSymlinkUnderLimit() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-sym-under")
    defer { h.tearDown() }
    let target = h.writeSparseFile("big", megabytes: 600)
    h.setAge(target, seconds: 3 * 86_400)
    precondition(symlink(target, h.path("big.mp4")) == 0)
    let newer = h.writeSparseFile("newer", megabytes: 300)
    h.setAge(newer, seconds: 86_400)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    let out: [Any] = [h.finishedScanCount(), h.exists(target), h.exists(h.path("big.mp4")), h.exists(newer)]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupPreEpochEviction() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-pre-epoch")
    defer { h.tearDown() }
    let ancient = h.writeSparseFile("ancient", megabytes: 700)
    h.setModificationTime(ancient, secondsSince1970: -86_400)
    let recent = h.writeSparseFile("recent", megabytes: 500)
    h.setAge(recent, seconds: 86_400)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    let out: [Any] = [h.finishedScanCount(), h.exists(ancient), h.exists(recent)]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupShortLivedLimit() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-short-limit")
    defer { h.tearDown() }
    let shortLived = h.writeSparseFile("short-cache/stream", megabytes: 600)
    h.setAge(shortLived, seconds: 30 * 60)
    let older = h.writeSparseFile("resource-a", megabytes: 700)
    h.setAge(older, seconds: 20 * 60)
    let newer = h.writeSparseFile("resource-b", megabytes: 500)
    h.setAge(newer, seconds: 10 * 60)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    let out: [Any] = [h.finishedScanCount(), h.exists(shortLived), h.exists(older), h.exists(newer)]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupForeverOldKept() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-forever-kept")
    defer { h.tearDown() }
    let ancientCache = h.writeFile("cache/ancient-representation", bytes: 10)
    h.setAge(ancientCache, seconds: 400 * 86_400)
    let ancientAnimation = h.writeFile("animation-cache/ancient-frames", bytes: 10)
    h.setAge(ancientAnimation, seconds: 400 * 86_400)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    let out: [Any] = [h.finishedScanCount(), h.exists(ancientCache), h.exists(ancientAnimation)]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupNoSizeLimit() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-no-size")
    defer { h.tearDown() }
    let oldCache = h.writeSparseFile("cache/old-representation", megabytes: 700)
    h.setAge(oldCache, seconds: 3 * 86_400)
    let resource = h.writeSparseFile("resource", megabytes: 900)
    h.setAge(resource, seconds: 86_400)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: 7 * 86_400, shortLived: 60 * 60, gigabytesLimit: Int32.max)
    let out: [Any] = [h.finishedScanCount(), h.exists(oldCache), h.exists(resource)]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupSettingsCancel() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-settings-cancel")
    defer { h.tearDown() }
    h.writeManyCacheFiles(8_000)
    let oldest = h.writeSparseFile("oldest", megabytes: 700)
    h.setAge(oldest, seconds: 3 * 86_400)
    let newest = h.writeSparseFile("newest", megabytes: 500)
    h.setAge(newest, seconds: 86_400)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    let deadline = Date().addingTimeInterval(20.0)
    while h.scanEvents().isEmpty, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.001)
    }
    let startedCount = h.scanEvents().count
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 100)
    let finished1 = h.finishedScanCount(count: 1)
    try? FileManager.default.removeItem(atPath: h.mediaPath + "/cache/many")
    let finished2 = h.finishedScanCount(count: 2)
    let out: [Any] = [startedCount, finished1, finished2, h.exists(oldest), h.exists(newest), h.logLines.with { $0 }]
    withExtendedLifetime(cleanup) {}
    return out
}

private func p2mbCleanupNoOverlap() -> [Any] {
    let h = P2mbCleanupHarness("cleanup-no-overlap")
    defer { h.tearDown() }
    h.writeManyCacheFiles(6_000)

    let cleanup = h.makeCleanup(scanDelay: 0.0)
    cleanup.setMaxStoreTimes(general: 30 * 86_400, shortLived: 60 * 60, gigabytesLimit: 1)
    let deadline = Date().addingTimeInterval(20.0)
    while h.scanEvents().isEmpty, Date() < deadline {
        Thread.sleep(forTimeInterval: 0.001)
    }
    cleanup.setMaxStoreTimes(general: 31 * 86_400, shortLived: 60 * 60, gigabytesLimit: 1)
    cleanup.setMaxStoreTimes(general: 32 * 86_400, shortLived: 60 * 60, gigabytesLimit: 2)
    let finished1 = h.finishedScanCount(count: 1)
    try? FileManager.default.removeItem(atPath: h.mediaPath + "/cache/many")
    let finished2 = h.finishedScanCount(count: 2)
    Thread.sleep(forTimeInterval: 0.5)

    let events = h.scanEvents().map { [$0.id, $0.finished] as [Any] }
    withExtendedLifetime(cleanup) {}
    return [finished1, finished2, events]
}

private func p2mbCleanupReleaseCancel(_ hold: String?) -> [Any] {
    let h = P2mbCleanupHarness("cleanup-release-cancel", hold: hold)
    defer { h.tearDown() }
    h.writeManyCacheFiles(8_000)
    let oldest = h.writeSparseFile("oldest", megabytes: 700)
    h.setAge(oldest, seconds: 3 * 86_400)
    let newest = h.writeSparseFile("newest", megabytes: 500)
    h.setAge(newest, seconds: 86_400)

    var cleanup: TimeBasedCleanup? = h.makeCleanup(scanDelay: 0.0)
    cleanup?.setMaxStoreTimes(general: Int32.max, shortLived: 60 * 60, gigabytesLimit: 1)
    precondition(h.scanStarted.wait(timeout: .now() + 20) == .success)
    cleanup = nil
    let finished = h.finishedScanCount()
    h.resume.signal()
    let sizes = h.sizes?()
    let logs = h.logLines.with { $0 }
    return [finished, h.exists(oldest), logs] + (sizes.map { [$0 as Any] } ?? [])
}

private final class P2mbContentHarness {
    let basePath: String
    var mediaBoxes: [MediaBox] = []
    let savedDefault: Bool

    init(_ suffix: String) {
        self.basePath = p2mbTempDir(suffix)
        TempBox.initializeShared(basePath: self.basePath + "/tempbox", processType: "tests", launchSpecificId: 1)
        self.savedDefault = MediaBox.encryptsNewMediaByDefault
        MediaBox.migrationEnvironment.ignoresUnreadableScanWatermark = { false }
    }

    func tearDown() {
        p2mbDrainMediaBoxes(&self.mediaBoxes)
        MediaBox.encryptsNewMediaByDefault = self.savedDefault
        MediaBox.migrationEnvironment = MediaBoxEncryptionMigrationEnvironment()
        try? FileManager.default.removeItem(atPath: self.basePath)
    }

    func makeMediaBox(name: String = "media", key: MediaBoxEncryptionKey?, encryptWrites: Bool) -> MediaBox {
        let mb = MediaBox(basePath: self.basePath + "/" + name, isMainProcess: false)
        if let key = key {
            mb.encryptionKeyProvider = { key }
        }
        mb.encryptWrites = encryptWrites
        self.mediaBoxes.append(mb)
        return mb
    }

    func storeEncrypted(_ data: Data, id: String = "resource") -> (MediaBox, String) {
        let mb = self.makeMediaBox(key: p2mbMediaKey(1, 1), encryptWrites: true)
        mb.storeResourceData(MediaResourceId(id), data: data, synchronous: true)
        let path = mb.completedResourceStoragePath(id: MediaResourceId(id))!
        precondition(p2mbHasHeader(path))
        return (mb, path)
    }
}

private func p2mbContentReadsDecrypt() -> [Any] {
    let h = P2mbContentHarness("content-reads-decrypt")
    defer { h.tearDown() }
    let data = p2mbPayload(200_000)
    let (mb, path) = h.storeEncrypted(data)
    let rawTail = FileManager.default.contents(atPath: path)?.suffix(data.count)
    let readAll = MediaBoxContent.read(path: path)
    let isEnc = MediaBoxContent.isEncrypted(path: path)
    let isProt = MediaBoxContent.isProtected(path: path)
    let size = MediaBoxContent.contentSize(path: path)
    let sliceMid = MediaBoxContent.read(path: path, offset: 70_001, count: 333)
    let sliceTail = MediaBoxContent.read(path: path, offset: 199_990, count: 100)
    let rd = p2mbCompleteResourceData(mb, "resource")
    let rdRead = rd?.read()
    let rdEnc = rd?.isEncrypted

    let plainPath = h.basePath + "/plain.bin"
    precondition(FileManager.default.createFile(atPath: plainPath, contents: data.prefix(1000)))
    let plainRead = MediaBoxContent.read(path: plainPath)
    let plainEnc = MediaBoxContent.isEncrypted(path: plainPath)
    let plainProt = MediaBoxContent.isProtected(path: plainPath)
    let missing = MediaBoxContent.read(path: h.basePath + "/missing")
    return [bearlyBytes(rawTail), bearlyBytes(readAll), isEnc, isProt, p2mbOptional(size), bearlyBytes(sliceMid), bearlyBytes(sliceTail), bearlyBytes(rdRead), p2mbOptional(rdEnc), bearlyBytes(plainRead), plainEnc, plainProt, bearlyBytes(missing)]
}

private func p2mbContentKeylessRefuses() -> [Any] {
    let h = P2mbContentHarness("content-keyless")
    defer { h.tearDown() }
    let data = p2mbPayload(5000)
    let (_, path) = h.storeEncrypted(data)
    p2mbDrainMediaBoxes(&h.mediaBoxes)
    let other = h.basePath + "/other"
    try! FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
    let copied = other + "/copied"
    try! FileManager.default.copyItem(atPath: path, toPath: copied)
    let keyless = h.makeMediaBox(name: "other", key: nil, encryptWrites: false)
    keyless.encryptWrites = true
    keyless.encryptWrites = false
    let read = MediaBoxContent.read(path: copied)
    let isProt = MediaBoxContent.isProtected(path: copied)
    let copyError = p2mbCopyError(from: copied, to: h.basePath + "/out")
    let leasePath = MediaBoxContent.lease(path: copied, fileName: "x")?.path
    return [p2mbOptional(read.map(hex)), isProt, copyError, p2mbOptional(leasePath)]
}

private func p2mbContentPartialRange() -> [Any] {
    let h = P2mbContentHarness("content-partial-range")
    defer { h.tearDown() }
    let data = p2mbPayload(10_000)
    let mb = h.makeMediaBox(key: p2mbMediaKey(1, 1), encryptWrites: true)
    mb.storeResourceData(MediaResourceId("partial"), range: 0 ..< 4096, data: data.prefix(4096))
    mb.dataQueue.sync {}
    let partialPath = mb.storePathsForId(MediaResourceId("partial")).partial
    let partial = MediaResourceData(path: partialPath, offset: 0, size: 4096, complete: false)
    let window = MediaResourceData(path: partialPath, offset: 100, size: 50, complete: false)
    return [p2mbHeaderBytes(partialPath), p2mbOptional(partial.read().map(hex)), p2mbOptional(window.read().map(hex))]
}

private func p2mbContentCopySemantics() -> [Any] {
    let h = P2mbContentHarness("content-copy-sem")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(50_000)
    let (_, path) = h.storeEncrypted(data)
    let dest = h.basePath + "/copy.bin"
    try! MediaBoxContent.copyItem(atPath: path, toPath: dest)
    let encCopied = fm.contents(atPath: dest)
    let encExistsErr = p2mbCopyError(from: path, to: dest)
    let encAfter = fm.contents(atPath: dest)
    let missingError = p2mbCopyError(from: h.basePath + "/missing", to: h.basePath + "/never")
    let neverExists = fm.fileExists(atPath: h.basePath + "/never")

    let dir = h.basePath + "/folder"
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    precondition(fm.createFile(atPath: dir + "/inner", contents: Data([1, 2, 3])))
    try! MediaBoxContent.copyItem(atPath: dir, toPath: h.basePath + "/folder-copy")
    let dirCopied = fm.contents(atPath: h.basePath + "/folder-copy/inner")

    let plain = h.basePath + "/plain"
    precondition(fm.createFile(atPath: plain, contents: data.prefix(10)))
    try! MediaBoxContent.copyItem(atPath: plain, toPath: h.basePath + "/plain-copy")
    let plainCopied = fm.contents(atPath: h.basePath + "/plain-copy")
    let plainExistsErr = p2mbCopyError(from: plain, to: h.basePath + "/plain-copy")

    let replaced = h.basePath + "/replaced"
    precondition(fm.createFile(atPath: replaced, contents: data.prefix(20)))
    let openedBeforeRename = MediaBoxContent.reader(path: replaced)!
    let renameStatus = Int(rename(path, replaced))
    let copyPlainStatus = Int(openedBeforeRename.copyPlainFile(to: h.basePath + "/replaced-copy"))
    let replacedCopy = fm.contents(atPath: h.basePath + "/replaced-copy")
    return [bearlyBytes(encCopied), encExistsErr, bearlyBytes(encAfter), missingError, neverExists, bearlyBytes(dirCopied), bearlyBytes(plainCopied), plainExistsErr, renameStatus, copyPlainStatus, bearlyBytes(replacedCopy)]
}

private func p2mbContentExportAtomic() -> [Any] {
    let h = P2mbContentHarness("content-export-atomic")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(30_000)
    let (_, path) = h.storeEncrypted(data)
    let dir = h.basePath + "/exports"
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let dest = dir + "/photo.jpg"
    precondition(fm.createFile(atPath: dest, contents: Data("old".utf8)))
    let exported = MediaBoxContent.export(path: path, to: dest)
    let exportedBytes = fm.contents(atPath: dest)
    let listing1 = (try! fm.contentsOfDirectory(atPath: dir)).sorted()
    let missingExport = MediaBoxContent.export(path: h.basePath + "/missing", to: dir + "/other")
    let listing2 = (try! fm.contentsOfDirectory(atPath: dir)).sorted()
    return [exported, bearlyBytes(exportedBytes), listing1, missingExport, listing2]
}

private func bearlyLeasePath(_ path: String, under root: String) -> String {
    let prefix = root + "/"
    return path.hasPrefix(prefix) ? String(path.dropFirst(prefix.count)) : path
}

private func p2mbContentLeasesPrivate() -> [Any] {
    let h = P2mbContentHarness("content-leases-priv")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(40_000)
    let (_, path) = h.storeEncrypted(data)
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 0
    let first = store.lease(sourcePath: path, fileName: "photo.jpg")!
    let second = store.lease(sourcePath: path, fileName: "photo.jpg")!
    let isDecrypted = first.isDecryptedCopy
    let content = fm.contents(atPath: first.path)
    let filePerm = p2mbPerms(first.path)
    let parentPerm = p2mbPerms((first.path as NSString).deletingLastPathComponent)
    let procPerm = p2mbPerms(store.processDirectory)
    let other = store.lease(sourcePath: path, fileName: "other.png")!
    let paths = [first.path, second.path, store.processDirectory, other.path].map { bearlyLeasePath($0, under: h.basePath) }
    first.release()
    let existsAfterFirst = fm.fileExists(atPath: second.path)
    first.release()
    let existsAfterRepeat = fm.fileExists(atPath: second.path)
    second.release()
    let existsAfterSecond = fm.fileExists(atPath: second.path)
    let parentExistsAfterSecond = fm.fileExists(atPath: (second.path as NSString).deletingLastPathComponent)
    let otherPath = other.path
    other.release()
    let otherExistsAfter = fm.fileExists(atPath: otherPath)
    let active = store.activeLeasePaths.map { bearlyLeasePath($0, under: h.basePath) }
    return [isDecrypted, paths, bearlyBytes(content), filePerm, parentPerm, procPerm, existsAfterFirst, existsAfterRepeat, existsAfterSecond, parentExistsAfterSecond, otherExistsAfter, active]
}

private func p2mbContentLeaseDrop() -> [Any] {
    let h = P2mbContentHarness("content-lease-drop")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(1000)
    let (_, path) = h.storeEncrypted(data)
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 0
    var leasePath: String?
    var existedInside = false
    do {
        let lease = store.lease(sourcePath: path, fileName: "a.bin")
        leasePath = lease?.path
        existedInside = fm.fileExists(atPath: leasePath ?? "")
    }
    let existsAfter = fm.fileExists(atPath: leasePath ?? "/")
    return [existedInside, p2mbOptional(leasePath), existsAfter]
}

private func p2mbContentPlainLeaseSanitize() -> [Any] {
    let h = P2mbContentHarness("content-plain-lease")
    defer { h.tearDown() }
    let fm = FileManager.default
    let plain = h.basePath + "/plain.mp4"
    precondition(fm.createFile(atPath: plain, contents: Data([9, 8, 7])))
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 0
    let lease = store.lease(sourcePath: plain, fileName: "../../escape/../video.mp4")!
    let isDec = lease.isDecryptedCopy
    var info = stat()
    let statStatus = Int(lstat(lease.path, &info))
    let fileType = Int(info.st_mode & S_IFMT)
    let nlink = Int(info.st_nlink)
    let perm = p2mbPerms(lease.path)
    let initial = fm.contents(atPath: lease.path)
    precondition(fm.createFile(atPath: plain, contents: Data([1])))
    let isolated = fm.contents(atPath: lease.path)
    let hidden = store.lease(sourcePath: plain, fileName: ".hidden")
    let empty = store.lease(sourcePath: plain, fileName: "  ")
    let paths = [lease.path, store.processDirectory, hidden?.path, empty?.path].map { path in
        p2mbOptional(path.map { bearlyLeasePath($0, under: h.basePath) })
    }
    lease.release()
    hidden?.release()
    empty?.release()
    let sourceStillExists = fm.fileExists(atPath: plain)
    let directoryLeasePath = store.lease(sourcePath: h.basePath, fileName: "dir")?.path
    return [isDec, statStatus, fileType, nlink, perm, bearlyBytes(initial), bearlyBytes(isolated), paths, sourceStillExists, p2mbOptional(directoryLeasePath)]
}

private func p2mbContentLeaseGrace() -> [Any] {
    let h = P2mbContentHarness("content-lease-grace")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(2000)
    let (_, path) = h.storeEncrypted(data)
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 0.3
    let first = store.lease(sourcePath: path, fileName: "a.jpg")!
    let leasePath = first.path
    first.release()
    let existsOnRelease = fm.fileExists(atPath: leasePath)
    let again = store.lease(sourcePath: path, fileName: "a.jpg")!
    Thread.sleep(forTimeInterval: 0.5)
    let existsAfterReuseWait = fm.fileExists(atPath: leasePath)
    again.release()
    let existsAfterSecondRelease = fm.fileExists(atPath: leasePath)
    Thread.sleep(forTimeInterval: 0.5)
    let existsAfterExpire = fm.fileExists(atPath: leasePath)
    return [leasePath, again.path, existsOnRelease, existsAfterReuseWait, existsAfterSecondRelease, existsAfterExpire]
}

private func p2mbContentLeasePurge() -> [Any] {
    let h = P2mbContentHarness("content-lease-purge")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(3000)
    let (mb, path) = h.storeEncrypted(data)
    mb.storeResourceData(MediaResourceId("second"), data: data.prefix(100), synchronous: true)
    let secondPath = mb.completedResourceStoragePath(id: MediaResourceId("second"))!
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 60
    let held = store.lease(sourcePath: path, fileName: "held.jpg")!
    let retained = store.lease(sourcePath: secondPath, fileName: "retained.jpg")!
    store.retain(retained, for: 60)
    let retainedPath = retained.path
    let bySource = store.lease(sourcePath: secondPath, fileName: "by-source.jpg")!
    store.purge(sourcePaths: [path])
    let heldAfterSourcePurge = fm.fileExists(atPath: held.path)
    let bySourceAfterSourcePurge = fm.fileExists(atPath: bySource.path)
    store.purgeAll()
    let retainedAfterAll = fm.fileExists(atPath: retainedPath)
    let bySourceAfterAll = fm.fileExists(atPath: bySource.path)
    let procDirAfterAll = fm.fileExists(atPath: store.processDirectory)
    let activeCount = store.activeLeasePaths.count
    let fresh = store.lease(sourcePath: path, fileName: "fresh.jpg")
    let freshData = fresh.flatMap { fm.contents(atPath: $0.path) }
    fresh?.release()
    return [heldAfterSourcePurge, bySourceAfterSourcePurge, retainedAfterAll, bySourceAfterAll, procDirAfterAll, activeCount, p2mbOptional(freshData.map(hex))]
}

private func p2mbContentLeaseRetain() -> [Any] {
    let h = P2mbContentHarness("content-lease-retain")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(500)
    let (_, path) = h.storeEncrypted(data)
    let store = MediaBoxPlaintextLeaseStore(rootPath: h.basePath + "/leases")
    store.releaseGracePeriod = 0
    var leasePath = ""
    do {
        let lease = store.lease(sourcePath: path, fileName: "t.jpg")!
        leasePath = lease.path
        store.retain(lease, for: 0.3)
    }
    let existsImmediately = fm.fileExists(atPath: leasePath)
    Thread.sleep(forTimeInterval: 0.6)
    let existsAfter = fm.fileExists(atPath: leasePath)
    return [existsImmediately, existsAfter]
}

private func p2mbContentAbandonedDirs() -> [Any] {
    let h = P2mbContentHarness("content-abandoned")
    defer { h.tearDown() }
    let fm = FileManager.default
    let root = h.basePath + "/leases"
    let store = MediaBoxPlaintextLeaseStore(rootPath: root)
    try! fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    let parent = getppid()
    let parentStart = MediaBoxPurgeJournal.startTime(of: parent) ?? 0
    let live = root + "/\(parent)-\(parentStart)"
    let reusedPid = root + "/\(parent)-\(parentStart + 1)"
    let dead = root + "/999999-1"
    let garbage = root + "/garbage"
    for dir in [live, reusedPid, dead, garbage, store.processDirectory] {
        try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        precondition(fm.createFile(atPath: dir + "/copy", contents: Data([1])))
    }
    let removed = store.removeAbandonedProcessDirectories()
    return [
        removed,
        fm.fileExists(atPath: live),
        fm.fileExists(atPath: store.processDirectory),
        fm.fileExists(atPath: reusedPid),
        fm.fileExists(atPath: dead),
        fm.fileExists(atPath: garbage),
    ]
}

private func bearlyKey(_ key: MediaBoxEncryptionKey?) -> Any {
    return p2mbOptional(key.map { [$0.id, hex($0.key)] as [Any] })
}

private func p2mbContentMediaKeyCreation() -> [Any] {
    let h = P2mbContentHarness("content-media-key")
    defer { h.tearDown() }
    let queue = Queue(name: "p2mb.media-key")
    let dbPath = h.basePath + "/db"
    let otherPath = h.basePath + "/db2"
    var out: [Any] = []
    queue.sync {
        let vb = SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
        let md = MetadataTable(valueBox: vb, table: MetadataTable.tableSpec(0), useCaches: false)
        MediaBox.encryptsNewMediaByDefault = false
        let disabled = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: true)
        MediaBox.encryptsNewMediaByDefault = true
        let noCreate = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: false)
        let first = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: true)
        let repeated = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: true)
        MediaBox.encryptsNewMediaByDefault = false
        let whenDisabled = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: false)
        vb.internalClose()
        out.append(contentsOf: [disabled, noCreate, first, repeated, whenDisabled].map(bearlyKey))
    }
    queue.sync {
        let vb = SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
        let md = MetadataTable(valueBox: vb, table: MetadataTable.tableSpec(0), useCaches: false)
        let persisted = md.mediaEncryptionKey()
        vb.internalClose()
        out.append(bearlyKey(persisted))
    }
    queue.sync {
        let vb = SqliteValueBox(basePath: otherPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
        let md = MetadataTable(valueBox: vb, table: MetadataTable.tableSpec(0), useCaches: false)
        MediaBox.encryptsNewMediaByDefault = true
        let second = postboxMediaEncryptionKey(metadataTable: md, valueBox: vb, canCreate: true)
        vb.internalClose()
        out.append(bearlyKey(second))
    }
    return out
}

private func p2mbContentOutsideBox() -> [Any] {
    let h = P2mbContentHarness("content-outside")
    defer { h.tearDown() }
    let fm = FileManager.default
    let data = p2mbPayload(3000)
    let (_, path) = h.storeEncrypted(data)
    let elsewhere = h.basePath + "/elsewhere"
    try! fm.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
    let copied = elsewhere + "/copied"
    try! fm.copyItem(atPath: path, toPath: copied)
    let plain = elsewhere + "/plain"
    precondition(fm.createFile(atPath: plain, contents: data))
    let read = MediaBoxContent.read(path: copied)
    let size = MediaBoxContent.contentSize(path: copied)
    let isProt = MediaBoxContent.isProtected(path: copied)
    let copyError = p2mbCopyError(from: copied, to: elsewhere + "/out")
    let leasePath = MediaBoxContent.lease(path: copied, fileName: "x")?.path
    let plainRead = MediaBoxContent.read(path: plain)
    let plainProt = MediaBoxContent.isProtected(path: plain)
    return [p2mbOptional(read.map(hex)), p2mbOptional(size), isProt, copyError, p2mbOptional(leasePath), p2mbOptional(plainRead.map(hex)), plainProt]
}

private func p2mbContentOwnerMarkerKeyId() -> [Any] {
    let h = P2mbContentHarness("content-owner-marker")
    defer { h.tearDown() }
    MediaBox.encryptsNewMediaByDefault = false
    let markerPath = h.basePath + "/owner/.encryption-configured"
    let first = MediaBox(basePath: h.basePath + "/owner", isMainProcess: true)
    h.mediaBoxes.append(first)
    first.configureEncryption(key: p2mbMediaKey(2, 3))
    let id1 = Int(MediaBox.recordedEncryptionKeyId(markerPath: markerPath) ?? 0)
    let reader = MediaBox(basePath: h.basePath + "/owner", isMainProcess: false)
    h.mediaBoxes.append(reader)
    reader.configureEncryption(key: p2mbMediaKey(9, 3))
    let id2 = Int(MediaBox.recordedEncryptionKeyId(markerPath: markerPath) ?? 0)
    let second = MediaBox(basePath: h.basePath + "/owner", isMainProcess: true)
    h.mediaBoxes.append(second)
    second.configureEncryption(key: p2mbMediaKey(5, 3))
    let id3 = Int(MediaBox.recordedEncryptionKeyId(markerPath: markerPath) ?? 0)
    return [id1, id2, id3]
}

private func p2mbContentConfigureEnabled() -> [Any] {
    let h = P2mbContentHarness("content-config-enabled")
    defer { h.tearDown() }
    let data = p2mbPayload(9000)
    MediaBox.encryptsNewMediaByDefault = true
    let encrypted = h.makeMediaBox(name: "on", key: nil, encryptWrites: false)
    encrypted.configureEncryption(key: p2mbMediaKey(2, 3))
    let configured = encrypted.isEncryptionConfigured
    encrypted.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
    let encryptedPath = encrypted.completedResourceStoragePath(id: MediaResourceId("a"))!
    let encHeader = p2mbHeaderBytes(encryptedPath)
    let encRead = MediaBoxContent.read(path: encryptedPath)

    MediaBox.encryptsNewMediaByDefault = false
    let plain = h.makeMediaBox(name: "off", key: nil, encryptWrites: false)
    plain.configureEncryption(key: p2mbMediaKey(2, 3))
    plain.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
    let plainPath = plain.completedResourceStoragePath(id: MediaResourceId("a"))!
    let plainHeader = p2mbHeaderBytes(plainPath)
    let plainRead = MediaBoxContent.read(path: plainPath)
    let markerExists = FileManager.default.fileExists(atPath: h.basePath + "/off/.encryption-configured")
    return [configured, encHeader, p2mbOptional(encRead.map(hex)), plainHeader, p2mbOptional(plainRead.map(hex)), markerExists]
}

private func p2mbContentProtectedDirs() -> [Any] {
    let h = P2mbContentHarness("content-prot-dirs")
    defer { h.tearDown() }
    let fm = FileManager.default
    let mb = h.makeMediaBox(key: p2mbMediaKey(3, 4), encryptWrites: true)
    let dir = h.basePath + "/Wallpapers"
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    let legacy = p2mbPayload(20_000)
    precondition(fm.createFile(atPath: dir + "/legacy.png", contents: legacy))
    precondition(fm.createFile(atPath: dir + "/.hidden", contents: Data([1])))
    let wroteOutside = MediaBoxContent.write(legacy, to: h.basePath + "/outside.png")
    let outsideHeader = p2mbHeaderBytes(h.basePath + "/outside.png")
    let outsideRead = MediaBoxContent.read(path: h.basePath + "/outside.png")

    mb.protect(directory: dir)
    let fresh = p2mbPayload(5000, seed: 3)
    let wroteFresh = MediaBoxContent.write(fresh, to: dir + "/fresh.png")
    let freshHeader = p2mbHeaderBytes(dir + "/fresh.png")
    let freshRead = MediaBoxContent.read(path: dir + "/fresh.png")
    let legacyHeaderBefore = p2mbHeaderBytes(dir + "/legacy.png")
    let legacyReadBefore = MediaBoxContent.read(path: dir + "/legacy.png")

    let migrated1 = MediaBoxContent.encryptPlainFiles(inDirectory: dir)
    let legacyHeaderAfter = p2mbHeaderBytes(dir + "/legacy.png")
    let legacyReadAfter = MediaBoxContent.read(path: dir + "/legacy.png")
    let hidden = fm.contents(atPath: dir + "/.hidden")
    let migrated2 = MediaBoxContent.encryptPlainFiles(inDirectory: dir)
    let listing = try! fm.contentsOfDirectory(atPath: dir).sorted()

    let keyless = h.basePath + "/keyless"
    try! fm.createDirectory(atPath: keyless, withIntermediateDirectories: true)
    let plainBox = h.makeMediaBox(name: "plain", key: nil, encryptWrites: false)
    plainBox.protect(directory: keyless)
    let wroteKeyless = MediaBoxContent.write(fresh, to: keyless + "/a.png")
    let keylessHeader = p2mbHeaderBytes(keyless + "/a.png")
    let keylessEnc = MediaBoxContent.encryptPlainFiles(inDirectory: keyless)
    let keylessRem = MediaBoxContent.removeUnreadableFiles(inDirectory: keyless)
    let keylessExists = fm.fileExists(atPath: keyless + "/a.png")
    let keylessRead = MediaBoxContent.read(path: keyless + "/a.png")
    return [wroteOutside, outsideHeader, wroteFresh, freshHeader, bearlyBytes(freshRead), legacyHeaderBefore, bearlyBytes(legacyReadBefore), migrated1, legacyHeaderAfter, bearlyBytes(legacyReadAfter), bearlyBytes(hidden), migrated2, listing, wroteKeyless, keylessHeader, keylessEnc, keylessRem, keylessExists, bearlyBytes(outsideRead), bearlyBytes(keylessRead)]
}

private func p2mbContentAppendWriter() -> [Any] {
    let h = P2mbContentHarness("content-append")
    defer { h.tearDown() }
    let fm = FileManager.default
    let mb = h.makeMediaBox(key: p2mbMediaKey(6, 7), encryptWrites: true)
    let dir = h.basePath + "/frames"
    try! fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    mb.protect(directory: dir)
    let path = dir + "/animation-data"
    precondition(fm.createFile(atPath: path, contents: nil))
    let first = p2mbPayload(3000, seed: 11)
    let second = p2mbPayload(17, seed: 12)
    let third = p2mbPayload(70_000, seed: 13)
    var offsets: [Int64] = []
    var enc1 = false
    var enc2 = false
    do {
        let w = MediaBoxAppendWriter.open(path: path)!
        enc1 = w.isEncrypted
        offsets.append(w.append(first)!)
        offsets.append(w.append(second)!)
    }
    do {
        let w = MediaBoxAppendWriter.open(path: path)!
        enc2 = w.isEncrypted
        offsets.append(w.append(third)!)
    }
    let raw = fm.contents(atPath: path)
    let reader = MediaBoxContent.reader(path: path)!
    let contentSize = reader.contentSize
    let r2 = reader.readData(offset: 3000, count: 17)
    let r3 = reader.readData(offset: 3017, count: 70_000)
    let r1 = reader.readData(offset: 0, count: 3000)

    let plainPath = h.basePath + "/plain-data"
    let plainWriter = MediaBoxAppendWriter.open(path: plainPath)!
    let plainEnc = plainWriter.isEncrypted
    let plainOff = plainWriter.append(first)
    let plain = fm.contents(atPath: plainPath)

    p2mbDrainMediaBoxes(&h.mediaBoxes)
    let keylessDir = h.basePath + "/keyless-frames"
    try! fm.createDirectory(atPath: keylessDir, withIntermediateDirectories: true)
    try! fm.copyItem(atPath: path, toPath: keylessDir + "/animation-data")
    let keyless = h.makeMediaBox(name: "keyless-box", key: nil, encryptWrites: false)
    keyless.encryptWrites = true
    keyless.encryptWrites = false
    keyless.protect(directory: keylessDir)
    let keylessWriter = MediaBoxAppendWriter.open(path: keylessDir + "/animation-data")?.isEncrypted
    return [enc1, enc2, offsets, bearlyBytes(raw), contentSize, bearlyBytes(r2), bearlyBytes(r3), bearlyBytes(r1), plainEnc, p2mbOptional(plainOff), bearlyBytes(plain), p2mbOptional(keylessWriter)]
}

private func p2mbContentDeprecatedPaths() -> [Any] {
    let h = P2mbContentHarness("content-depr-paths")
    defer { h.tearDown() }
    let data = p2mbPayload(100)
    let (mb, path) = h.storeEncrypted(data)
    let resource = P2mbTestResource("resource")
    let storagePath = mb.resourceStoragePath(resource)
    let completedPath = mb.completedResourceStoragePath(resource)
    let missing = mb.completedResourceStoragePath(P2mbTestResource("missing"))
    let resourceData = MediaResourceData(path: path, offset: 0, size: 100, complete: true)
    return [path, storagePath, p2mbOptional(completedPath), p2mbOptional(missing), resourceData.storagePath]
}

private final class P2mbRotationHarness {
    let queue: Queue
    let rootPath: String
    var openedBoxes: [SqliteValueBox] = []
    var observedPaths: [String] = []
    let table = ValueBoxTable(id: 1000, keyType: .int64, compactValuesOnCreation: false)
    let fullTextTable = ValueBoxFullTextTable(id: 2000)
    let rowCount: Int64 = 300

    init(_ suffix: String) {
        self.queue = Queue(name: "p2mb.rot.\(suffix)")
        self.rootPath = p2mbTempDir(suffix)
    }

    func tearDown() {
        for p in self.observedPaths {
            SqliteValueBox.setReencryptionStepObserver(databasePath: p, nil)
            SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: p, nil)
        }
        self.observedPaths.removeAll()
        self.closeAll()
        try? FileManager.default.removeItem(atPath: self.rootPath)
    }

    func observe(_ basePath: String, _ observer: ((SqliteValueBoxReencryptionStep) -> Bool)?) {
        let dbPath = basePath + "/db_sqlite"
        self.observedPaths.append(dbPath)
        SqliteValueBox.setReencryptionStepObserver(databasePath: dbPath, observer)
    }

    func closeAll() {
        self.queue.sync {
            for b in self.openedBoxes { b.internalClose() }
            self.openedBoxes.removeAll()
        }
    }

    func newBasePath(_ name: String = UUID().uuidString) -> String {
        return self.rootPath + "/" + name
    }

    func open(_ basePath: String, isTemporary: Bool = false, isReadOnly: Bool = false, removeDatabaseOnError: Bool = true, encryptionParameters: ValueBoxEncryptionParameters?) -> SqliteValueBox? {
        var result: SqliteValueBox?
        self.queue.sync {
            result = SqliteValueBox(basePath: basePath, queue: self.queue, isTemporary: isTemporary, isReadOnly: isReadOnly, useCaches: false, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: encryptionParameters, upgradeProgress: { _ in })
            if let r = result { self.openedBoxes.append(r) }
        }
        return result
    }

    func close(_ box: SqliteValueBox?) {
        guard let box = box else { return }
        self.queue.sync { box.internalClose() }
    }

    func rowKey(_ value: Int64) -> ValueBoxKey {
        let k = ValueBoxKey(length: 8)
        k.setInt64(0, value: value)
        return k
    }

    func rowValue(_ index: Int64) -> Data {
        return Data((0 ..< 64).map { UInt8(truncatingIfNeeded: Int64($0) &* 31 &+ index) })
    }

    func populate(_ box: SqliteValueBox, from: Int64 = 1) {
        self.queue.sync {
            box.begin()
            for index in from ..< from + self.rowCount {
                box.set(self.table, key: self.rowKey(index), value: MemoryBuffer(data: self.rowValue(index)))
            }
            box.fullTextSet(self.fullTextTable, collectionId: "c", itemId: "item\(from)", contents: "rotation keeps search \(from)", tags: "")
            box.commit()
        }
    }

    func createDatabase(_ basePath: String, encryptionParameters: ValueBoxEncryptionParameters?) {
        let box = self.open(basePath, encryptionParameters: encryptionParameters)!
        self.populate(box)
        self.close(box)
    }

    func rowObservations(_ box: SqliteValueBox?, from: Int64 = 1) -> (rows: [Data?], matches: [String])? {
        guard let box = box else { return nil }
        var rows: [Data?] = []
        var matches: [String] = []
        self.queue.sync {
            box.begin()
            for index in from ..< from + self.rowCount {
                rows.append(box.get(self.table, key: self.rowKey(index)).map { Data(bytes: $0.memory, count: $0.length) })
            }
            box.fullTextMatch(self.fullTextTable, collectionId: "c", query: "rotation", tags: nil, values: { _, itemId in
                matches.append(itemId)
                return true
            })
            box.commit()
        }
        return (rows, matches)
    }

    func encodedRows(_ box: SqliteValueBox?) -> Any {
        return p2mbOptional(self.rowObservations(box).map { [$0.rows.map { p2mbOptional($0.map(hex)) }, $0.matches] as [Any] })
    }

    func state(_ basePath: String, _ params: ValueBoxEncryptionParameters) -> ValueBoxDatabaseKeyState {
        return SqliteValueBox.probeDatabaseKeyState(basePath: basePath, encryptionParameters: params)
    }

    func snapshot(_ basePath: String, into target: String) {
        try! FileManager.default.copyItem(atPath: basePath, toPath: target)
    }

    func countRows(_ box: SqliteValueBox?, queue: Queue) -> Int {
        guard let box = box else { return 0 }
        var rows = 0
        queue.sync {
            box.begin()
            for index in 1 ... self.rowCount {
                if box.get(self.table, key: self.rowKey(index)) != nil {
                    rows += 1
                }
            }
            box.commit()
            box.internalClose()
        }
        return rows
    }

    func countRowsRange(_ box: SqliteValueBox?, _ rows: Int64) -> Int {
        var count = 0
        self.queue.sync {
            box?.begin()
            for index in 1 ... rows {
                if box?.get(self.table, key: self.rowKey(index)) != nil {
                    count += 1
                }
            }
            box?.commit()
        }
        return count
    }

    func startOwnerOpen(_ basePath: String, queue: Queue, parameters: ValueBoxEncryptionParameters, done: DispatchSemaphore, result: @escaping (SqliteValueBox?) -> Void) {
        DispatchQueue.global().async {
            queue.sync {
                result(SqliteValueBox(basePath: basePath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: parameters, upgradeProgress: { _ in }))
            }
            done.signal()
        }
    }

    func raceOwnerOpen(againstMigrationHolding holdTime: Double) -> (rows: Int, result: ValueBoxDatabaseMigrationResult) {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: p2mbEncParams(0x11))
        let ownerQueue = Queue(name: "p2mb.rot.owner")
        var ownerBox: SqliteValueBox?
        let ownerDone = DispatchSemaphore(value: 0)
        var started = false
        self.observe(basePath) { step in
            if step == .exclusive && !started {
                started = true
                self.startOwnerOpen(basePath, queue: ownerQueue, parameters: p2mbEncParams(0x22, previous: 0x11), done: ownerDone, result: { ownerBox = $0 })
                Thread.sleep(forTimeInterval: holdTime)
            }
            return true
        }
        let result = SqliteValueBox.migrateDatabaseEncryption(basePath: basePath, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
        ownerDone.wait()
        let rows = self.countRows(ownerBox, queue: ownerQueue)
        ownerQueue.sync { ownerBox = nil }
        return (rows, result)
    }

    func rawConnection(_ basePath: String, _ params: ValueBoxEncryptionParameters) -> Database {
        guard case let .success(db) = SqliteValueBox.openCipherConnection(path: basePath + "/db_sqlite", readOnly: false, hexKey: SqliteValueBox.cipherHexKey(key: params.key, salt: params.salt)) else {
            preconditionFailure()
        }
        return db
    }

    func walLength(_ basePath: String) -> Int {
        return (try? FileManager.default.attributesOfItem(atPath: basePath + "/db_sqlite-wal")[.size] as? NSNumber)?.intValue ?? 0
    }

    func keyCodeObservations(_ basePath: String) -> [Any] {
        let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: p2mbEncParams(0x22, previous: 0x33))
        let wrongNoPrev = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: p2mbEncParams(0x22))
        let prev = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
        let cur = SqliteValueBox.probeDatabaseKeyCodes(basePath: basePath, encryptionParameters: p2mbEncParams(0x11))
        return [p2mbKeyCodes(wrong), p2mbKeyCodes(wrongNoPrev), p2mbKeyCodes(prev), p2mbKeyCodes(cur), p2mbOptional(wrong.currentKeyCode.map(SqliteValueBox.isKeyMismatchCode))]
    }

    func lastWalFrame(of page: UInt32, _ basePath: String) -> Data? {
        let wal = try! Data(contentsOf: URL(fileURLWithPath: basePath + "/db_sqlite-wal"))
        var offset = 32
        var found: Data?
        while offset + 24 + 4096 <= wal.count {
            let number = wal.subdata(in: offset ..< offset + 4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if number == page {
                found = wal.subdata(in: offset + 24 ..< offset + 24 + 4096)
            }
            offset += 24 + 4096
        }
        return found
    }

    func partiallyCheckpointedDatabase(encryptionParameters: ValueBoxEncryptionParameters?) -> (path: String, rows: Int64) {
        let basePath = self.newBasePath()
        self.createDatabase(basePath, encryptionParameters: encryptionParameters)
        let owner = self.open(basePath, encryptionParameters: encryptionParameters)!
        var next = self.rowCount + 1
        for tableIdx in 0 ..< 40 {
            self.queue.sync {
                owner.begin()
                owner.set(ValueBoxTable(id: Int32(3000 + tableIdx), keyType: .int64, compactValuesOnCreation: false), key: self.rowKey(1), value: MemoryBuffer(data: self.rowValue(Int64(tableIdx))))
                for _ in 0 ..< 40 {
                    owner.set(self.table, key: self.rowKey(next), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: next), count: 1000)))
                    next += 1
                }
                owner.commit()
            }
        }
        let crashed = self.newBasePath()
        self.snapshot(basePath, into: crashed)
        self.close(owner)
        precondition(self.walLength(crashed) > 0)
        let pageOne = self.lastWalFrame(of: 1, crashed)!
        let handle = FileHandle(forUpdatingAtPath: crashed + "/db_sqlite")!
        handle.seek(toFileOffset: 0)
        handle.write(pageOne)
        handle.synchronizeFile()
        handle.closeFile()
        return (crashed, next - 1)
    }
}

private func p2mbRotNonOwners() -> [Any] {
    let h = P2mbRotationHarness("rot-non-owners")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: p2mbEncParams(0x11))
    let url = URL(fileURLWithPath: bp + "/db_sqlite")
    let before = hex(try! Data(contentsOf: url).prefix(4096))

    let ro = h.open(bp, isTemporary: true, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, previous: 0x11, force: false))
    let roRows = h.encodedRows(ro)
    h.close(ro)

    let tmp = h.open(bp, isTemporary: true, isReadOnly: false, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
    let tmpRows = h.encodedRows(tmp)
    h.close(tmp)

    let nonOwner = h.open(bp, removeDatabaseOnError: false, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
    let nonOwnerRows = h.encodedRows(nonOwner)
    h.close(nonOwner)

    let st = p2mbKeyState(h.state(bp, p2mbEncParams(0x22, previous: 0x11)))
    let after = hex(try! Data(contentsOf: url).prefix(4096))
    return [roRows, tmpRows, nonOwnerRows, st, before, after]
}

private func p2mbRotFailureEveryStep() -> [Any] {
    let h = P2mbRotationHarness("rot-fail-steps")
    defer { h.tearDown() }
    var observations: [Any] = []
    let target = p2mbEncParams(0x22, previous: 0x11)
    for (index, failingStep) in SqliteValueBoxReencryptionStep.allCases.enumerated() {
        for source in [p2mbEncParams(0x11), nil] as [ValueBoxEncryptionParameters?] {
            let bp = h.newBasePath("f-\(index)-\(source == nil ? "p" : "k")")
            h.createDatabase(bp, encryptionParameters: source)
            var injectedStep: String?
            h.observe(bp) { step in
                guard step == failingStep else { return true }
                injectedStep = step.rawValue
                return false
            }
            let box = h.open(bp, encryptionParameters: target)
            h.observe(bp, nil)
            let initialRows = h.encodedRows(box)
            if let box = box { h.populate(box, from: 1000) }
            h.close(box)
            let state = p2mbKeyState(h.state(bp, target))
            let hasExportDir = FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: bp + "/db_sqlite"))
            let next = h.open(bp, encryptionParameters: target)
            let reopenedRows = h.encodedRows(next)
            let written = h.rowObservations(next, from: 1000)
            let writtenRows = p2mbOptional(written.map { [$0.rows.map { p2mbOptional($0.map(hex)) }, $0.matches] as [Any] })
            h.close(next)
            observations.append([source == nil ? "plaintext" : "previous", p2mbOptional(injectedStep), initialRows, state, hasExportDir, reopenedRows, writtenRows, p2mbKeyState(h.state(bp, target))] as [Any])
        }
    }
    return observations
}

private func p2mbRotBlockedByReader() -> [Any] {
    let h = P2mbRotationHarness("rot-blocked-reader")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: p2mbEncParams(0x11))
    let reader = h.open(bp, isTemporary: true, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, previous: 0x11, force: false))
    let readerBefore = h.encodedRows(reader)
    let res1 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: bp, encryptionParameters: p2mbEncParams(0x22, previous: 0x11)))
    let st1 = p2mbKeyState(h.state(bp, p2mbEncParams(0x22, previous: 0x11)))
    let readerAfter = h.encodedRows(reader)
    h.close(reader)
    let res2 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: bp, encryptionParameters: p2mbEncParams(0x22, previous: 0x11)))
    let reopenedRows = h.encodedRows(h.open(bp, encryptionParameters: p2mbEncParams(0x22)))
    return [readerBefore, res1, st1, readerAfter, res2, reopenedRows]
}

private func p2mbRotProbeMigrate() -> [Any] {
    let h = P2mbRotationHarness("rot-probe-mig")
    defer { h.tearDown() }
    let rot = p2mbEncParams(0x22, previous: 0x11)

    let missing = h.newBasePath()
    let m1 = p2mbKeyState(h.state(missing, rot))
    let m2 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: missing, encryptionParameters: rot))
    let m3 = FileManager.default.fileExists(atPath: missing + "/db_sqlite")

    let plain = h.newBasePath()
    h.createDatabase(plain, encryptionParameters: nil)
    let p1 = p2mbKeyState(h.state(plain, rot))
    let p2 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: plain, encryptionParameters: p2mbEncParams(0x22, previous: 0x11, force: false)))
    let p3 = p2mbKeyState(h.state(plain, rot))
    let p4 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: plain, encryptionParameters: rot))
    let p5 = p2mbKeyState(h.state(plain, rot))
    let p6 = h.encodedRows(h.open(plain, encryptionParameters: p2mbEncParams(0x22)))
    h.closeAll()

    let prev = h.newBasePath()
    h.createDatabase(prev, encryptionParameters: p2mbEncParams(0x11))
    let v1 = p2mbKeyState(h.state(prev, rot))
    let v2 = p2mbKeyState(h.state(prev, p2mbEncParams(0x11)))
    let v3 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: prev, encryptionParameters: rot))
    let v4 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: prev, encryptionParameters: rot))
    let v5 = h.encodedRows(h.open(prev, encryptionParameters: p2mbEncParams(0x22)))
    h.closeAll()

    let foreign = h.newBasePath()
    h.createDatabase(foreign, encryptionParameters: p2mbEncParams(0x33))
    let before = p2mbRotationSnapshot(foreign + "/db_sqlite", "p2mb67-foreign-before")
    let f1 = p2mbKeyState(h.state(foreign, rot))
    let f2 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: foreign, encryptionParameters: rot))
    let after = p2mbRotationSnapshot(foreign + "/db_sqlite", "p2mb67-foreign-after")
    let f4 = h.encodedRows(h.open(foreign, encryptionParameters: p2mbEncParams(0x33)))
    return [m1, m2, m3, p1, p2, p3, p4, p5, p6, v1, v2, v3, v4, v5, f1, f2, before, after, f4]
}

private func p2mbRotOwnerStraddle() -> [Any] {
    let h = P2mbRotationHarness("rot-straddle")
    defer { h.tearDown() }
    let (rows, result) = h.raceOwnerOpen(againstMigrationHolding: 0.3)
    return [p2mbMigResult(result), rows]
}

private func p2mbRotOwnerLongHold() -> [Any] {
    let h = P2mbRotationHarness("rot-long-hold")
    defer { h.tearDown() }
    let (rows, result) = h.raceOwnerOpen(againstMigrationHolding: 11.0)
    return [p2mbMigResult(result), rows]
}

private func p2mbRotOwnerReplacedHandle() -> [Any] {
    let h = P2mbRotationHarness("rot-replaced-handle")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: p2mbEncParams(0x11))
    var logLines: [String] = []
    let logLock = NSLock()
    setPostboxLogger({ line in
        logLock.lock()
        logLines.append(line)
        logLock.unlock()
    }, sync: {})
    defer { setPostboxLogger({ _ in }, sync: {}) }

    let ownerQueue = Queue(name: "p2mb.rot.owner-rep")
    var ownerBox: SqliteValueBox?
    let ownerDone = DispatchSemaphore(value: 0)
    var started = false
    h.observe(bp) { step in
        if step == .exclusive && !started {
            started = true
            h.startOwnerOpen(bp, queue: ownerQueue, parameters: p2mbEncParams(0x22, previous: 0x11), done: ownerDone, result: { ownerBox = $0 })
            Thread.sleep(forTimeInterval: 0.3)
        }
        return true
    }
    let target = p2mbEncParams(0x22, previous: 0x11)
    let outcome = SqliteValueBox.reencryptDatabaseFile(
        databasePath: bp + "/db_sqlite",
        sourceHexKey: SqliteValueBox.cipherHexKey(key: p2mbEncParams(0x11).key, salt: p2mbEncParams(0x11).salt),
        target: target
    )
    ownerDone.wait()
    let rows = h.countRows(ownerBox, queue: ownerQueue)
    ownerQueue.sync { ownerBox = nil }
    logLock.lock()
    let diagnostics = logLines
    logLock.unlock()
    let state = p2mbKeyState(h.state(bp, target))
    switch outcome {
    case .reencrypted: return [["reencrypted"], rows, diagnostics, state]
    case let .failed(step, reason): return [["failed", p2mbOptional(step?.rawValue), reason], rows, diagnostics, state]
    }
}

private func p2mbRotBinaryCompactTables() -> [Any] {
    let h = P2mbRotationHarness("rot-bin-compact")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    let binary = ValueBoxTable(id: 1001, keyType: .binary, compactValuesOnCreation: false)
    let compact = ValueBoxTable(id: 1002, keyType: .binary, compactValuesOnCreation: true)
    func bKey(_ index: Int) -> ValueBoxKey {
        let k = ValueBoxKey(length: 12)
        k.setInt64(0, value: Int64(index))
        k.setInt32(8, value: Int32(index))
        return k
    }
    let writer = h.open(bp, encryptionParameters: p2mbEncParams(0x11))!
    h.queue.sync {
        writer.begin()
        for index in 1 ... 200 {
            writer.set(binary, key: bKey(index), value: MemoryBuffer(data: Data(repeating: UInt8(index & 0xff), count: 100)))
            writer.set(compact, key: bKey(index), value: MemoryBuffer(data: Data(repeating: UInt8(index & 0xff), count: 100)))
        }
        writer.commit()
    }
    h.close(writer)
    let reader = h.open(bp, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))!
    var rows = 0
    h.queue.sync {
        reader.begin()
        for index in 1 ... 200 {
            if reader.get(binary, key: bKey(index)) != nil { rows += 1 }
            if reader.get(compact, key: bKey(index)) != nil { rows += 1 }
        }
        reader.commit()
    }
    h.close(reader)
    return [rows, p2mbKeyState(h.state(bp, p2mbEncParams(0x22, previous: 0x11)))]
}

private func p2mbRotEmptyDirect() -> [Any] {
    let h = P2mbRotationHarness("rot-empty-direct")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    var steps: [String] = []
    h.observe(bp) { step in
        steps.append(step.rawValue)
        return true
    }
    let box = h.open(bp, encryptionParameters: p2mbEncParams(0x22))!
    h.populate(box)
    h.close(box)
    let st = p2mbKeyState(h.state(bp, p2mbEncParams(0x22)))
    let header = try! FileHandle(forReadingFrom: URL(fileURLWithPath: bp + "/db_sqlite")).readData(ofLength: 16)
    return [steps, st, hex(header), h.encodedRows(h.open(bp, encryptionParameters: p2mbEncParams(0x22)))]
}

private func p2mbRotReadOnlyRollback() -> [Any] {
    let h = P2mbRotationHarness("rot-ro-rollback")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: p2mbEncParams(0x11))
    let db = h.rawConnection(bp, p2mbEncParams(0x11))
    let switched = db.execute("PRAGMA journal_mode=DELETE")
    let closed = SqliteValueBox.closeConnection(db)
    let rows = h.rowObservations(h.open(bp, isTemporary: true, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, previous: 0x11, force: false)))
    return [switched, closed, p2mbOptional(rows?.rows.map { p2mbOptional($0.map(hex)) }), p2mbOptional(rows?.matches)]
}

private func p2mbRotLowDiskSpace() -> [Any] {
    let h = P2mbRotationHarness("rot-low-space")
    defer { h.tearDown() }
    var out: [Any] = []
    for source in [p2mbEncParams(0x11), nil] as [ValueBoxEncryptionParameters?] {
        let bp = h.newBasePath()
        h.createDatabase(bp, encryptionParameters: source)
        let target = p2mbEncParams(0x22, previous: 0x11)
        let dbSize = (try! FileManager.default.attributesOfItem(atPath: bp + "/db_sqlite")[.size] as! NSNumber).int64Value
        var steps: [String] = []
        h.observe(bp) { step in
            steps.append(step.rawValue)
            return true
        }
        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: bp + "/db_sqlite", { dbSize + 32 * 1024 * 1024 })
        let box = h.open(bp, encryptionParameters: target)
        let initialRows = h.encodedRows(box)
        h.close(box)
        let lowRes = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: bp, encryptionParameters: target))
        let lowSteps = steps
        let stBefore = p2mbKeyState(h.state(bp, target))
        let hasExportDir = FileManager.default.fileExists(atPath: SqliteValueBox.reencryptionDirectoryPath(databasePath: bp + "/db_sqlite"))

        SqliteValueBox.setReencryptionFreeSpaceProvider(databasePath: bp + "/db_sqlite", { dbSize + 128 * 1024 * 1024 })
        let okRes = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: bp, encryptionParameters: target))
        let reopenedRows = h.encodedRows(h.open(bp, encryptionParameters: p2mbEncParams(0x22)))
        out.append([initialRows, lowRes, lowSteps, stBefore, hasExportDir, okRes, reopenedRows] as [Any])
    }
    return out
}

private func p2mbRotGarbageFile() -> [Any] {
    let h = P2mbRotationHarness("rot-garbage")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: bp, withIntermediateDirectories: true)
    let garbage = Data("not a databas".utf8)
    try! garbage.write(to: URL(fileURLWithPath: bp + "/db_sqlite"))
    let rot = p2mbEncParams(0x22, previous: 0x11)
    let s1 = p2mbKeyState(h.state(bp, rot))
    let m1 = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: bp, encryptionParameters: rot))
    let afterMigration = FileManager.default.contents(atPath: bp + "/db_sqlite")
    let reader = h.open(bp, isTemporary: true, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, previous: 0x11, force: false))
    let afterReader = FileManager.default.contents(atPath: bp + "/db_sqlite")
    let owner = h.open(bp, encryptionParameters: rot)
    if let owner = owner { h.populate(owner) }
    let rows = h.encodedRows(owner)
    h.close(owner)
    let s2 = p2mbKeyState(h.state(bp, rot))
    return [s1, m1, p2mbOptional(afterMigration.map(hex)), reader != nil, p2mbOptional(afterReader.map(hex)), rows, s2]
}

private func p2mbRotProbeCodes() -> [Any] {
    let h = P2mbRotationHarness("rot-probe-codes")
    defer { h.tearDown() }
    let rot = p2mbEncParams(0x22, previous: 0x11)
    let classifications = [p2mbSqliteNotadb, p2mbSqliteOk, p2mbSqliteCorrupt, p2mbSqliteReadonly, p2mbSqliteIoerr, p2mbSqliteIoerr | (2 << 8), p2mbSqliteBusy, p2mbSqliteCantopen, p2mbSqliteError].map { [$0, SqliteValueBox.isKeyMismatchCode($0)] as [Any] }

    let missing = h.newBasePath()
    let pMissing = SqliteValueBox.probeDatabaseKeyCodes(basePath: missing, encryptionParameters: rot)

    let garbagePath = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: garbagePath, withIntermediateDirectories: true)
    let garbage = Data("not a databas".utf8)
    try! garbage.write(to: URL(fileURLWithPath: garbagePath + "/db_sqlite"))
    let pGarbage = SqliteValueBox.probeDatabaseKeyCodes(basePath: garbagePath, encryptionParameters: rot)
    let garbageAfter = FileManager.default.contents(atPath: garbagePath + "/db_sqlite")

    let prevPath = h.newBasePath()
    h.createDatabase(prevPath, encryptionParameters: p2mbEncParams(0x11))
    let prevBefore = p2mbRotationSnapshot(prevPath + "/db_sqlite", "p2mb76-previous-before")
    let prev = SqliteValueBox.probeDatabaseKeyCodes(basePath: prevPath, encryptionParameters: rot)
    let prevReads: [Any] = [
        p2mbKeyCodes(prev), p2mbKeyState(h.state(prevPath, rot)),
        prevBefore, p2mbRotationSnapshot(prevPath + "/db_sqlite", "p2mb76-previous-after"),
        FileManager.default.fileExists(atPath: prevPath + "/db_sqlite-wal"),
        FileManager.default.fileExists(atPath: prevPath + "/db_sqlite-shm"),
    ]

    let corruptPath = h.newBasePath()
    h.createDatabase(corruptPath, encryptionParameters: p2mbEncParams(0x11))
    let corrupting = h.rawConnection(corruptPath, p2mbEncParams(0x11))
    for st in ["PRAGMA writable_schema=ON", "UPDATE sqlite_master SET sql='CREATE TABLE broken(' WHERE type='table'", "PRAGMA writable_schema=OFF"] {
        precondition(corrupting.execute(st))
    }
    precondition(SqliteValueBox.closeConnection(corrupting))
    let corruptBefore = p2mbRotationSnapshot(corruptPath + "/db_sqlite", "p2mb76-corrupt-before")
    let corrupt = SqliteValueBox.probeDatabaseKeyCodes(basePath: corruptPath, encryptionParameters: rot)
    let corruptReads: [Any] = [
        p2mbKeyCodes(corrupt), p2mbOptional(corrupt.previousKeyCode.map(SqliteValueBox.isKeyMismatchCode)),
        p2mbOptional(corrupt.previousKeyCode.map(SqliteValueBox.isTransientResultCode)),
        corruptBefore, p2mbRotationSnapshot(corruptPath + "/db_sqlite", "p2mb76-corrupt-after"),
    ]

    let busyPath = h.newBasePath()
    h.createDatabase(busyPath, encryptionParameters: p2mbEncParams(0x11))
    let holder = h.rawConnection(busyPath, p2mbEncParams(0x11))
    precondition(holder.execute("PRAGMA journal_mode=DELETE"))
    precondition(holder.execute("PRAGMA locking_mode=EXCLUSIVE"))
    precondition(holder.execute("BEGIN EXCLUSIVE"))
    let busyStart = CFAbsoluteTimeGetCurrent()
    let busy = SqliteValueBox.probeDatabaseKeyCodes(basePath: busyPath, encryptionParameters: rot)
    let busyElapsed = CFAbsoluteTimeGetCurrent() - busyStart
    let busyReads: [Any] = [busyElapsed, p2mbKeyCodes(busy), SqliteValueBox.isTransientResultCode(p2mbSqliteBusy)]
    precondition(holder.execute("COMMIT"))
    precondition(SqliteValueBox.closeConnection(holder))
    let afterCommit = SqliteValueBox.probeDatabaseKeyCodes(basePath: busyPath, encryptionParameters: rot)
    return [classifications, p2mbKeyCodes(pMissing), p2mbKeyCodes(pGarbage), p2mbOptional(garbageAfter.map(hex)), prevReads, corruptReads, busyReads, p2mbKeyCodes(afterCommit)]
}

private func p2mbRotProbeWalSizes() -> [Any] {
    let h = P2mbRotationHarness("rot-probe-wal")
    defer { h.tearDown() }
    var out: [Any] = []
    for target in [16 * 1024, 1024 * 1024] {
        let bp = h.newBasePath()
        let owner = h.open(bp, encryptionParameters: p2mbEncParams(0x11))!
        var next: Int64 = 1
        while h.walLength(bp) < target {
            h.queue.sync {
                owner.begin()
                for _ in 0 ..< 50 {
                    owner.set(h.table, key: h.rowKey(next), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: next), count: 512)))
                    next += 1
                }
                owner.commit()
            }
        }
        let live = h.keyCodeObservations(bp)

        let crashed = h.newBasePath()
        h.snapshot(bp, into: crashed)
        h.close(owner)
        func capture(_ stage: String) -> [Any] {
            return ["", "-wal"].map { p2mbRotationSnapshot(crashed + "/db_sqlite" + $0, "p2mb77-\(target)-db\($0)-\(stage)") }
        }
        let before = capture("before")
        let crashedReads = h.keyCodeObservations(crashed)
        let after = capture("after")

        let walOnly = h.newBasePath()
        try! FileManager.default.createDirectory(atPath: walOnly, withIntermediateDirectories: true)
        precondition(FileManager.default.createFile(atPath: walOnly + "/db_sqlite", contents: Data()))
        try! FileManager.default.copyItem(atPath: crashed + "/db_sqlite-wal", toPath: walOnly + "/db_sqlite-wal")
        let walOnlyProbe = SqliteValueBox.probeDatabaseKeyCodes(basePath: walOnly, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))

        let closedWalLength = h.walLength(bp)
        let closed = h.keyCodeObservations(bp)

        let reopened = h.open(crashed, encryptionParameters: p2mbEncParams(0x11))!
        let rowCount = h.countRowsRange(reopened, next - 1)
        h.close(reopened)
        out.append([live, before, crashedReads, after, p2mbKeyCodes(walOnlyProbe), closedWalLength, closed, rowCount, next - 1] as [Any])
    }
    return out
}

private func p2mbRotProbeQuietTiming() -> [Any] {
    let h = P2mbRotationHarness("rot-quiet-timing")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: p2mbEncParams(0x11))
    let garbagePath = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: garbagePath, withIntermediateDirectories: true)
    try! Data("not a databas".utf8).write(to: URL(fileURLWithPath: garbagePath + "/db_sqlite"))

    func fastest(_ path: String, _ params: ValueBoxEncryptionParameters) -> (ValueBoxDatabaseKeyProbe, Double) {
        var best = Double.greatestFiniteMagnitude
        var res = SqliteValueBox.probeDatabaseKeyCodes(basePath: path, encryptionParameters: params)
        for _ in 0 ..< 5 {
            let start = CFAbsoluteTimeGetCurrent()
            res = SqliteValueBox.probeDatabaseKeyCodes(basePath: path, encryptionParameters: params)
            best = min(best, CFAbsoluteTimeGetCurrent() - start)
        }
        return (res, best)
    }

    let (current, currentTime) = fastest(bp, p2mbEncParams(0x11))
    let (rotating, rotatingTime) = fastest(bp, p2mbEncParams(0x22, previous: 0x11))
    let (wrong, wrongTime) = fastest(bp, p2mbEncParams(0x22, previous: 0x33))
    let (garbage, garbageTime) = fastest(garbagePath, p2mbEncParams(0x22, previous: 0x33))
    return [(current, currentTime), (rotating, rotatingTime), (wrong, wrongTime), (garbage, garbageTime)].map { probe, elapsed in
        [p2mbKeyState(probe.state), p2mbOptional(probe.currentKeyCode), p2mbOptional(probe.previousKeyCode), elapsed] as [Any]
    }
}

private func p2mbRotTornPageOne() -> [Any] {
    let h = P2mbRotationHarness("rot-torn-p1")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    let owner = h.open(bp, encryptionParameters: p2mbEncParams(0x11))!
    func writeRows(from: Int64, count: Int64) {
        h.queue.sync {
            owner.begin()
            for index in from ..< from + count {
                owner.set(h.table, key: h.rowKey(index), value: MemoryBuffer(data: Data(repeating: UInt8(truncatingIfNeeded: index), count: 200)))
            }
            owner.commit()
        }
    }
    writeRows(from: 1, count: 1500)
    h.queue.sync { owner.checkpoint() }
    writeRows(from: 1501, count: 1500)
    let crashed = h.newBasePath()
    h.snapshot(bp, into: crashed)
    h.close(owner)
    let walLength = h.walLength(crashed)

    let handle = FileHandle(forUpdatingAtPath: crashed + "/db_sqlite")!
    handle.seek(toFileOffset: 2048)
    handle.write(Data(repeating: 0xa5, count: 2048))
    handle.synchronizeFile()
    handle.closeFile()

    let rotating = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
    let cur = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x11))
    let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x33))

    let noWal = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
    try! FileManager.default.copyItem(atPath: crashed + "/db_sqlite", toPath: noWal + "/db_sqlite")
    let withoutWal = SqliteValueBox.probeDatabaseKeyCodes(basePath: noWal, encryptionParameters: p2mbEncParams(0x11))

    let reader = h.open(crashed, isTemporary: true, isReadOnly: true, encryptionParameters: p2mbEncParams(0x11, force: false))
    let rows = h.countRowsRange(reader, 3000)
    return [walLength, p2mbKeyCodes(rotating), p2mbOptional(rotating.previousKeyCode.map(SqliteValueBox.isKeyMismatchCode)), p2mbKeyCodes(cur), p2mbKeyCodes(wrong), p2mbKeyCodes(withoutWal), rows]
}

private func p2mbRotPartialCkptEnc() -> [Any] {
    let h = P2mbRotationHarness("rot-part-ckpt-enc")
    defer { h.tearDown() }
    let (crashed, rows) = h.partiallyCheckpointedDatabase(encryptionParameters: p2mbEncParams(0x11))
    let dbPath = crashed + "/db_sqlite"
    let hex11 = SqliteValueBox.cipherHexKey(key: p2mbEncParams(0x11).key, salt: p2mbEncParams(0x11).salt)
    let mainCode = SqliteValueBox.probeMainFileCode(databasePath: dbPath, hexKey: hex11)
    let pageOneCode = SqliteValueBox.probePageOneCode(databasePath: dbPath, hexKey: hex11)
    func capture(_ stage: String) -> [Any] {
        return ["", "-wal"].map { p2mbRotationSnapshot(dbPath + $0, "p2mb80-db\($0)-\(stage)") }
    }
    let before = capture("before")

    let cur = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x11))
    let rot = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
    let wrong = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x33))
    let after = capture("after")

    let noWal = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
    try! FileManager.default.copyItem(atPath: dbPath, toPath: noWal + "/db_sqlite")
    let damaged = SqliteValueBox.probeDatabaseKeyCodes(basePath: noWal, encryptionParameters: p2mbEncParams(0x11))

    let mig = p2mbMigResult(SqliteValueBox.migrateDatabaseEncryption(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x11)))
    let stAfter = p2mbKeyState(h.state(crashed, p2mbEncParams(0x22)))
    let reopened = h.open(crashed, encryptionParameters: p2mbEncParams(0x22))
    let rowCount = h.countRowsRange(reopened, rows)
    h.close(reopened)
    return [mainCode, pageOneCode, p2mbKeyCodes(cur), p2mbKeyCodes(rot), p2mbKeyCodes(wrong), before, after, p2mbKeyCodes(damaged), p2mbOptional(damaged.currentKeyCode.map(SqliteValueBox.isKeyMismatchCode)), mig, stAfter, rowCount]
}

private func p2mbRotPartialCkptPlain() -> [Any] {
    let h = P2mbRotationHarness("rot-part-ckpt-plain")
    defer { h.tearDown() }
    let (crashed, rows) = h.partiallyCheckpointedDatabase(encryptionParameters: nil)
    let dbPath = crashed + "/db_sqlite"
    let mainCode = SqliteValueBox.probeMainFileCode(databasePath: dbPath, hexKey: nil)
    func snapshot(_ stage: String) -> [String] {
        return [dbPath, dbPath + "-wal"].enumerated().map { index, path in
            let name = "p2mb81-\(stage)-\(index)"
            try! Data(contentsOf: URL(fileURLWithPath: path)).write(to: URL(fileURLWithPath: directory + "/" + name))
            return name
        }
    }
    let before = snapshot("before")

    let probe = SqliteValueBox.probeDatabaseKeyCodes(basePath: crashed, encryptionParameters: p2mbEncParams(0x22, previous: 0x11))
    let after = snapshot("after")

    let noWal = h.newBasePath()
    try! FileManager.default.createDirectory(atPath: noWal, withIntermediateDirectories: true)
    try! FileManager.default.copyItem(atPath: dbPath, toPath: noWal + "/db_sqlite")
    let noWalState = h.state(noWal, p2mbEncParams(0x22))

    let encPath = h.newBasePath()
    h.createDatabase(encPath, encryptionParameters: p2mbEncParams(0x11))
    let writer = h.open(encPath, encryptionParameters: p2mbEncParams(0x11))!
    h.populate(writer, from: 1000)
    let encWalLength = h.walLength(encPath)
    let encWrongState = SqliteValueBox.probeDatabaseKeyCodes(basePath: encPath, encryptionParameters: p2mbEncParams(0x22, previous: 0x33)).state
    h.close(writer)

    let reopened = h.open(crashed, encryptionParameters: nil)
    let rowCount = h.countRowsRange(reopened, rows)
    h.close(reopened)
    return [mainCode, p2mbKeyState(probe.state), p2mbOptional(probe.plaintextCode), before, after, p2mbKeyState(noWalState), encWalLength, p2mbKeyState(encWrongState), rowCount, rows]
}

private func p2mbRotReadOnlyNonForcing() -> [Any] {
    let h = P2mbRotationHarness("rot-ro-non-forcing")
    defer { h.tearDown() }
    let plainPath = h.newBasePath()
    h.createDatabase(plainPath, encryptionParameters: nil)
    let plainRows = h.encodedRows(h.open(plainPath, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, force: false)))
    let forcedOpen = h.open(plainPath, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, force: true)) != nil
    let plainStill = p2mbKeyState(h.state(plainPath, p2mbEncParams(0x22)))

    let encPath = h.newBasePath()
    h.createDatabase(encPath, encryptionParameters: p2mbEncParams(0x22))
    let encryptedRows = h.encodedRows(h.open(encPath, isReadOnly: true, encryptionParameters: p2mbEncParams(0x22, force: false)))
    return [plainRows, forcedOpen, plainStill, encryptedRows]
}

private func p2mbRotProgressBeforeExport() -> [Any] {
    let h = P2mbRotationHarness("rot-progress-before")
    defer { h.tearDown() }
    let bp = h.newBasePath()
    h.createDatabase(bp, encryptionParameters: nil)
    let params = p2mbEncParams(0x22)
    let initState = p2mbKeyState(h.state(bp, params))

    var calls: [Double] = []
    var stateAtCall: ValueBoxDatabaseKeyState?
    var headerAtCall: Data?
    var box: SqliteValueBox?
    h.queue.sync {
        box = SqliteValueBox(basePath: bp, queue: h.queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: params, upgradeProgress: { progress in
            if calls.isEmpty {
                stateAtCall = h.state(bp, params)
                headerAtCall = try! FileHandle(forReadingFrom: URL(fileURLWithPath: bp + "/db_sqlite")).readData(ofLength: 92)
            }
            calls.append(Double(progress))
        })
        if let b = box { h.openedBoxes.append(b) }
    }
    let rows = h.encodedRows(box)
    h.close(box)
    box = nil
    return [initState, rows, calls, p2mbOptional(stateAtCall.map(p2mbKeyState)), p2mbOptional(headerAtCall.map(hex)), p2mbKeyState(h.state(bp, params))]
}

private func p2mbRotExtNoRewritePlain() -> [Any] {
    let h = P2mbRotationHarness("rot-ext-plain")
    defer { h.tearDown() }
    var out: [Any] = []
    for (isTemporary, removeDatabaseOnError) in [(false, false), (true, true)] {
        let bp = h.newBasePath()
        h.createDatabase(bp, encryptionParameters: nil)
        let snapshot = "p2mb84-\(out.count)-db"
        let before = p2mbRotationSnapshot(bp + "/db_sqlite", snapshot + "-before")
        let box = h.open(bp, isTemporary: isTemporary, isReadOnly: false, removeDatabaseOnError: removeDatabaseOnError, encryptionParameters: p2mbEncParams(0x22, force: false))
        let rows = h.encodedRows(box)
        h.close(box)
        let after = p2mbRotationSnapshot(bp + "/db_sqlite", snapshot + "-after")
        let st = p2mbKeyState(h.state(bp, p2mbEncParams(0x22)))
        out.append([rows, before, after, st] as [Any])
    }
    return out
}

func phase2MediaStorageBProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "cached_peer_miss_prev": return p2mbCachedPeerMissPrev()
    case "cached_peer_clear_miss": return p2mbCachedPeerClearMiss()
    case "cached_peer_nocache_miss": return p2mbCachedPeerNoCacheMiss()
    case "gen_cache_absence": return p2mbGenCacheAbsence()
    case "gen_table_unused_reload": return p2mbGenTableUnusedReload()
    case "gen_table_postcommit_age": return p2mbGenTablePostCommitAge()
    case "gen_table_miss_age": return p2mbGenTableMissAge()
    case "trim_peer_limit": return p2mbTrimPeerLimit()
    case "trim_over_limit": return p2mbTrimOverLimit()
    case "trim_within_limit": return p2mbTrimWithinLimit()
    case "trim_prefs_clear": return p2mbTrimPrefsClear()
    case "trim_prefs_pending": return p2mbTrimPrefsPending()
    case "trim_prefs_aged_clear": return p2mbTrimPrefsAgedClear()
    case "trim_prefs_two_trims": return p2mbTrimPrefsTwoTrims()
    case "sql_exists_layouts": return p2mbSqlExistsLayouts()
    case "sql_exists_interleaved": return p2mbSqlExistsInterleaved()
    case "rec_transient_codes": return p2mbRecTransientCodes()
    case "rec_remove_set": return p2mbRecRemoveSet()
    case "rec_open_errno": return p2mbRecOpenErrno()
    case "rec_non_owner_plaintext": return p2mbRecNonOwnerPlaintext()
    case "v2_reopen_consistent": return p2mbV2ReopenConsistent()
    case "v2_retry_status_live": return p2mbV2RetryStatusLive()
    case "v2_retry_status_late": return p2mbV2RetryStatusLate()
    case "filemap_overflow_count": return p2mbFileMapOverflowCount()
    case "inc_finite_range": return p2mbIncFiniteRange()
    case "inc_final_completes_both": return p2mbIncFinalCompletesBoth()
    case "inc_wait_suppresses_empty": return p2mbIncWaitSuppressesEmpty()
    case "reentry_3000": return p2mbReentry3000()
    case "released_v2_stops_writes": return p2mbReleasedV2StopsWrites()
    case "scan_eviction_limit": return p2mbScanEvictionLimit()
    case "scan_1300_pages": return p2mbScan1300Pages()
    case "scan_equal_ts": return p2mbScanEqualTs()
    case "scan_distinct_equal_size": return p2mbScanDistinctEqualSize()
    case "cleanup_device_symlink": return p2mbCleanupDeviceSymlink()
    case "cleanup_touch_batch": return p2mbCleanupTouchBatch()
    case "cleanup_touch_30k": return p2mbCleanupTouch30k()
    case "cleanup_symlink_under_limit": return p2mbCleanupSymlinkUnderLimit()
    case "cleanup_pre_epoch_eviction": return p2mbCleanupPreEpochEviction()
    case "cleanup_short_lived_limit": return p2mbCleanupShortLivedLimit()
    case "cleanup_forever_old_kept": return p2mbCleanupForeverOldKept()
    case "cleanup_no_size_limit": return p2mbCleanupNoSizeLimit()
    case "cleanup_settings_cancel": return p2mbCleanupSettingsCancel()
    case "cleanup_no_overlap": return p2mbCleanupNoOverlap()
    case "cleanup_release_cancel": return p2mbCleanupReleaseCancel(op.count == 3 ? op[2] as? String : nil)
    case "content_reads_decrypt": return p2mbContentReadsDecrypt()
    case "content_keyless_refuses": return p2mbContentKeylessRefuses()
    case "content_partial_range": return p2mbContentPartialRange()
    case "content_copy_semantics": return p2mbContentCopySemantics()
    case "content_export_atomic": return p2mbContentExportAtomic()
    case "content_leases_private": return p2mbContentLeasesPrivate()
    case "content_lease_drop": return p2mbContentLeaseDrop()
    case "content_plain_lease_sanitize": return p2mbContentPlainLeaseSanitize()
    case "content_lease_grace": return p2mbContentLeaseGrace()
    case "content_lease_purge": return p2mbContentLeasePurge()
    case "content_lease_retain": return p2mbContentLeaseRetain()
    case "content_abandoned_dirs": return p2mbContentAbandonedDirs()
    case "content_media_key_creation": return p2mbContentMediaKeyCreation()
    case "content_outside_box": return p2mbContentOutsideBox()
    case "content_owner_marker_key_id": return p2mbContentOwnerMarkerKeyId()
    case "content_configure_enabled": return p2mbContentConfigureEnabled()
    case "content_protected_dirs": return p2mbContentProtectedDirs()
    case "content_append_writer": return p2mbContentAppendWriter()
    case "content_deprecated_paths": return p2mbContentDeprecatedPaths()
    case "rot_non_owners": return p2mbRotNonOwners()
    case "rot_failure_every_step": return p2mbRotFailureEveryStep()
    case "rot_blocked_by_reader": return p2mbRotBlockedByReader()
    case "rot_probe_migrate": return p2mbRotProbeMigrate()
    case "rot_owner_straddle": return p2mbRotOwnerStraddle()
    case "rot_owner_long_hold": return p2mbRotOwnerLongHold()
    case "rot_owner_replaced_handle": return p2mbRotOwnerReplacedHandle()
    case "rot_binary_compact_tables": return p2mbRotBinaryCompactTables()
    case "rot_empty_direct": return p2mbRotEmptyDirect()
    case "rot_readonly_rollback": return p2mbRotReadOnlyRollback()
    case "rot_low_disk_space": return p2mbRotLowDiskSpace()
    case "rot_garbage_file": return p2mbRotGarbageFile()
    case "rot_probe_codes": return p2mbRotProbeCodes()
    case "rot_probe_wal_sizes": return p2mbRotProbeWalSizes()
    case "rot_probe_quiet_timing": return p2mbRotProbeQuietTiming()
    case "rot_torn_page_one": return p2mbRotTornPageOne()
    case "rot_partial_ckpt_enc": return p2mbRotPartialCkptEnc()
    case "rot_partial_ckpt_plain": return p2mbRotPartialCkptPlain()
    case "rot_readonly_non_forcing": return p2mbRotReadOnlyNonForcing()
    case "rot_progress_before_export": return p2mbRotProgressBeforeExport()
    case "rot_ext_no_rewrite_plain": return p2mbRotExtNoRewritePlain()
    default: fatalError("unknown phase2MediaStorageBProbe: \(op)")
    }
}

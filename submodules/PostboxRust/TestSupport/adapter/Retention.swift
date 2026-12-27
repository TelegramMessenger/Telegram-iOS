import Foundation
import SwiftSignalKit
@testable import Postbox

private let retentionStorePath = directory + "/retention-index"
private let retentionStore = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: retentionStorePath, isMainProcess: false)

private func retentionData(_ name: String) -> Data {
    Data(name.utf8)
}

private func retentionNames(_ ids: [Data]) -> [String] {
    ids.map { String(decoding: $0, as: UTF8.self) }.sorted()
}

private func retentionEntries(_ entries: [StorageBox.Entry]) -> [[Any]] {
    entries.sorted { $0.id.lexicographicallyPrecedes($1.id) }.map { entry in
        let refs = entry.references.map { [$0.peerId, Int64($0.messageNamespace), Int64($0.messageId)] }
        return [String(decoding: entry.id, as: UTF8.self), refs.sorted { $0.lexicographicallyPrecedes($1) }]
    }
}

private func retentionStorage(_ actions: ArraySlice<Any>) -> [Any] {
    let store = retentionStore
    let updates = Atomic<[Int64]>(value: [])
    let subscription = store.totalSize().start(next: { size in
        _ = updates.modify { $0 + [size] }
    })
    defer { subscription.dispose() }

    var results: [Any] = []
    for raw in actions {
        let a = raw as! [Any]
        switch a[0] as! String {
        case "batch":
            store.batchAdd(items: (a[1] as! [[Any]]).map { row in
                let reference = StorageBox.Reference(peerId: row[0] as! Int64, messageNamespace: row[1] as! UInt8, messageId: row[2] as! Int32)
                return (reference, retentionData(row[3] as! String), row[4] as! UInt8, row[5] as! Int64)
            })
        case "total":
            results.append(first(store.totalSize()))
        case "drain":
            _ = first(store.totalSize())
            results.append(updates.swap([]))
        case "get":
            results.append(retentionEntries(first(store.get(ids: (a[1] as! [String]).map(retentionData)))))
        case "all":
            results.append(retentionEntries(first(store.all())))
        case "peers":
            results.append(first(store.allPeerIds()).map { $0.toInt64() })
        case "stats":
            let stats = first(store.getAllStats())
            let types = a[1] as! [UInt8]
            let peers = a[2] as! [Int64]
            let total = types.map { stats.total.contentTypes[$0]?.size ?? 0 }
            let perPeer = peers.map { peer in types.map { stats.peers[PeerId(peer)]?.contentTypes[$0]?.size ?? 0 } }
            results.append([total, perPeer] as [Any])
        case "removePeers":
            let removed = first(Signal<[Data], NoError> { subscriber in
                store.remove(peerIds: Set((a[1] as! [Int64]).map(PeerId.init)),
                    includeIds: (a[2] as! [String]).map(retentionData), excludeIds: (a[3] as! [String]).map(retentionData)) {
                        subscriber.putNext($0)
                    }
                return EmptyDisposable
            })
            results.append(retentionNames(removed))
        case "gate":
            let open = a[1] as! Bool
            _ = first(Signal<Bool, NoError> { subscriber in
                store.setCanBeginTransactions(open, afterTransactionIfRunning: { subscriber.putNext(true) })
                return EmptyDisposable
            })
        case "reset":
            store.reset()
        default:
            fatalError("unknown retention store action")
        }
    }
    _ = first(store.totalSize())
    return results
}

private func retentionLegacyStats() -> [Any] {
    let queue = Queue(name: "retention-legacy")
    queue.sync {
        let db = SqliteValueBox(basePath: retentionStorePath + "/db", queue: queue,
            isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: false,
            encryptionParameters: nil, upgradeProgress: { _ in })!
        defer { db.internalClose() }
        let metadata = ValueBoxTable(id: 21, keyType: .binary, compactValuesOnCreation: true)
        let peerStats = ValueBoxTable(id: 19, keyType: .binary, compactValuesOnCreation: true)
        db.begin()
        db.set(metadata, key: key("0000"), value: MemoryBuffer(data: Data("{\"version\":1}".utf8)))
        db.removeAllFromTable(peerStats)
        db.commit()
    }
    return []
}

private func retentionEntryPath(_ name: String, root: String) -> String {
    precondition(!name.isEmpty && name.split(separator: "/", omittingEmptySubsequences: false).allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." })
    return root + "/" + name
}

private func retentionWrite(_ path: String, size: UInt64, timestamp: Int64?) {
    let fm = FileManager.default
    try! fm.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
    try! Data().write(to: URL(fileURLWithPath: path))
    let file = try! FileHandle(forWritingTo: URL(fileURLWithPath: path))
    try! file.truncate(atOffset: size)
    try! file.close()
    if let timestamp {
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(timestamp))], ofItemAtPath: path)
    }
}

private func retentionCleanup(_ op: [Any]) -> [Any] {
    let fm = FileManager.default
    let scope = directory + "/retention-" + UUID().uuidString
    let root = scope + "/media"
    let mainStore = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: scope + "/resources", isMainProcess: false)
    let cacheStore = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: scope + "/cache-index", isMainProcess: false)
    let general = [root + "/cache", root + "/animation-cache", root + "/absent"]
    let short = [root + "/short-cache"]
    for path in Array(general.dropLast()) + short {
        try! fm.createDirectory(atPath: path, withIntermediateDirectories: true)
    }

    let cleanup = TimeBasedCleanup(storageBox: mainStore, cacheStorageBox: cacheStore, generalPaths: general,
        totalSizeBasedPath: root, shortLivedPaths: short, scanDelay: 0.0)
    let entries = op[5] as! [[Any]]
    let links = op[6] as! [[String]]
    let indexedResources = op[7] as! [String]
    let indexedCache = op[8] as! [String]
    func fullPath(_ name: String) -> String { retentionEntryPath(name, root: root) }
    for row in entries {
        retentionWrite(fullPath(row[0] as! String), size: (row[1] as! NSNumber).uint64Value,
            timestamp: (row[2] as? NSNumber)?.int64Value)
    }
    for link in links {
        let path = fullPath(link[0])
        let target = fullPath(link[1])
        if link[2] == "hard" {
            try! fm.linkItem(atPath: target, toPath: path)
        } else {
            try! fm.createSymbolicLink(atPath: path, withDestinationPath: target)
        }
    }
    let reference = StorageBox.Reference(peerId: 1, messageNamespace: 0, messageId: 1)
    for name in indexedResources {
        mainStore.add(reference: reference, to: retentionData(name), contentType: 0)
    }
    for name in indexedCache {
        cacheStore.add(reference: reference, to: retentionData(fullPath(name)), contentType: 0)
    }
    _ = first(mainStore.totalSize())
    _ = first(cacheStore.totalSize())

    if op[1] as! String == "touch" {
        let watched = fullPath(entries[0][0] as! String)
        cleanup.touch(paths: [watched, fullPath("absent-file")])
        cleanup.touch(paths: [watched])
        func modification(_ path: String) -> Int? {
            let attrs = try? fm.attributesOfItem(atPath: path)
            return (attrs?[.modificationDate] as? Date).map { Int($0.timeIntervalSince1970) }
        }
        let deadline = DispatchTime.now() + .seconds(14)
        var touched = false
        while DispatchTime.now() < deadline {
            if let actual = modification(watched), actual > 100 {
                touched = true
                break
            }
            Thread.sleep(forTimeInterval: 0.025)
        }
        return [touched, modification(fullPath(entries[1][0] as! String)) as Any, fm.fileExists(atPath: fullPath("absent-file"))]
    }

    TempBox.initializeShared(basePath: scope + "/temp", processType: "probe", launchSpecificId: 1)
    let finished = DispatchSemaphore(value: 0)
    let summary = Atomic<String?>(value: nil)
    setPostboxLogger({ message in
        if message.hasPrefix("[TimeBasedCleanup]"), let range = message.range(of: " removed ") {
            _ = summary.swap(String(message[range.upperBound...]))
        }
        if message.hasPrefix("TimeBasedCleanup: scan id:"), message.hasSuffix(" finished") {
            finished.signal()
        }
    }, sync: {})
    cleanup.setMaxStoreTimes(general: Int32.max, shortLived: Int32.max, gigabytesLimit: Int32.max)
    cleanup.setMaxStoreTimes(general: op[2] as! Int32, shortLived: op[3] as! Int32, gigabytesLimit: op[4] as! Int32)
    guard finished.wait(timeout: .now() + 12) == .success else { fatalError("cleanup timeout") }
    setPostboxLogger({ _ in }, sync: {})

    let existing = (entries.map { $0[0] as! String } + links.map { $0[0] }).filter { name in
        var metadata = stat()
        return lstat(fullPath(name), &metadata) == 0
    }.sorted()
    let resources = first(mainStore.get(ids: indexedResources.map(retentionData)))
    let cache = first(cacheStore.get(ids: indexedCache.map { retentionData(fullPath($0)) }))
    return [existing, retentionNames(resources.map { $0.id }),
        retentionNames(cache.map { $0.id }).map { String($0.dropFirst(root.count + 1)) },
        summary.swap(nil) as Any]
}

private func retentionScan(_ op: [Any]) -> [Any] {
    let root = directory + "/retention-scan-" + UUID().uuidString
    let manager = FileManager.default
    defer { try? manager.removeItem(atPath: root) }
    func fullPath(_ name: String) -> String { retentionEntryPath(name, root: root) }
    for row in op[2] as! [[Any]] {
        retentionWrite(fullPath(row[0] as! String), size: (row[1] as! NSNumber).uint64Value,
            timestamp: (row[2] as! NSNumber).int64Value)
    }
    for row in op[3] as! [[String]] {
        let destination = fullPath(row[0])
        let target = fullPath(row[1])
        try! manager.createDirectory(atPath: (destination as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        if row[2] == "hard" {
            try! manager.linkItem(atPath: target, toPath: destination)
        } else {
            try! manager.createSymbolicLink(atPath: destination, withDestinationPath: target)
        }
    }
    let queue = Queue(name: "retention-scan")
    var results: [Any] = []
    queue.sync {
        let database = TempScanDatabase(queue: queue, basePath: root + "/db")!
        defer { database.dispose() }
        var seen = Set<FileIdentity>()
        var remaining = 1
        database.begin()
        for args in op[4] as! [[Any]] {
            let observed = scanFiles(at: fullPath(args[0] as! String), olderThan: args[1] as! Int32,
                includeSubdirectories: false, performSizeMapping: args[2] as! Bool, tempDatabase: database,
                reportMemoryUsageInterval: 1, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
            results.append([observed.totalSize, observed.unlinkedCount] as [Any])
        }
        database.commit()
        var entries: [[Any]] = []
        database.topByAccessTime { size, paths in
            entries.append([size, paths.map { String($0.dropFirst(root.count + 1)) }.sorted()])
            return true
        }
        results.append(entries)
    }
    return results
}

func retentionProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "store": return retentionStorage(op.dropFirst(2))
    case "legacy": return retentionLegacyStats()
    case "cleanup", "touch": return retentionCleanup(op)
    case "scan": return retentionScan(op)
    default: fatalError("unknown retention operation")
    }
}

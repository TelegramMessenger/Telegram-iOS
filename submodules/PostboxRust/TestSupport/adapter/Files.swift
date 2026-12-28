import Foundation
import SwiftSignalKit
@testable import Postbox

private let filesRoot: String = {
    let path = directory + "/files-probe"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}()

private let filesStore: StorageBox = {
    let path = filesRoot + "/storage"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: path, isMainProcess: true)
}()

private func filesStorage(_ actions: ArraySlice<Any>) -> [Any] {
    let store = filesStore
    var reads: [Any] = []
    func id(_ raw: Any) -> Data { Data((raw as! String).utf8) }
    func names(_ items: [Data]) -> [String] { items.map { String(decoding: $0, as: UTF8.self) }.sorted() }
    func reference(_ a: [Any]) -> StorageBox.Reference {
        StorageBox.Reference(peerId: a[1] as! Int64, messageNamespace: a[2] as! UInt8, messageId: a[3] as! Int32)
    }
    for raw in actions {
        let a = raw as! [Any]
        switch a[0] as! String {
        case "add": store.add(reference: reference(a), to: id(a[4]), contentType: a[5] as! UInt8)
        case "batch":
            store.batchAdd(items: (a[1] as! [[Any]]).map { row in
                (reference(["add"] + row), id(row[3]), row[4] as! UInt8, row[5] as! Int64)
            })
        case "size": store.update(id: id(a[1]), size: a[2] as! Int64)
        case "remove": store.remove(ids: a.dropFirst().map(id))
        case "prune":
            let peer = (a[1] as? Int64).map { PeerId($0) }
            let removed = first(Signal<[Data], NoError> { subscriber in
                store.remove(peerId: peer, contentTypes: a[2] as! [UInt8], includeIds: (a[3] as! [Any]).map(id),
                    excludeIds: (a[4] as! [Any]).map(id)) { subscriber.putNext($0) }
                return EmptyDisposable
            })
            reads.append(names(removed))
        case "refs":
            let entries = first(store.get(ids: a.dropFirst().map(id)))
            reads.append(entries.map { entry -> [Any] in
                let refs = entry.references.map { [$0.peerId, Int64($0.messageNamespace), Int64($0.messageId)] }
                return [String(decoding: entry.id, as: UTF8.self), refs.sorted { $0.lexicographicallyPrecedes($1) }]
            })
        case "filter":
            let peer = PeerId(a[1] as! Int64)
            let type = a[2] as! UInt8
            reads.append([names(first(store.all(peerId: peer, onlyType: type))), names(first(store.all(peerId: peer, excludeType: type)))])
        case "stats":
            let stats = first(store.getAllStats())
            let types = a[1] as! [UInt8]
            func sizes(_ stats: StorageBox.Stats?) -> [Int64] { types.map { stats?.contentTypes[$0]?.size ?? 0 } }
            reads.append([first(store.totalSize()), sizes(stats.total), (a[2] as! [Int64]).map { sizes(stats.peers[PeerId($0)]) }] as [Any])
        default: fatalError("unknown files storage action")
        }
    }
    _ = first(store.get(ids: []))
    return reads
}

private func filesMedia(_ actions: ArraySlice<Any>) -> [Any] {
    let media = MediaBox(basePath: filesRoot + "/media", isMainProcess: true)
    var holds: [String: Disposable] = [:]
    var reads: [Any] = []
    func resource(_ value: Any) -> MediaResourceId { MediaResourceId("test-\(value as! Int)") }
    for raw in actions {
        let a = raw as! [Any]
        switch a[0] as! String {
        case "keep": holds[a[2] as! String] = media.keepResource(id: resource(a[1])).start()
        case "release": holds.removeValue(forKey: a[1] as! String)?.dispose()
        case "suspend": media.suspendResourceStorage([resource(a[1])])
        case "resume": media.resumeResourceStorage(resource(a[1]))
        case "write": media.storeResourceData(resource(a[1]), data: bytes(a[2] as! String), synchronous: true)
        case "remove":
            let ids = a.dropFirst(2).map(resource)
            reads.append(first(media.removeCachedResourcesWithResult(ids, force: a[1] as! Bool)).map { $0.stringRepresentation })
        case "read":
            let id = resource(a[1])
            let data = media.completedResourceStoragePath(id: id).flatMap { FileManager.default.contents(atPath: $0) }
            reads.append([media.isResourceStorageSuspended(id), data.map { hex($0) as Any } ?? NSNull()] as [Any])
        default: fatalError("unknown files media action")
        }
    }
    for hold in holds.values { hold.dispose() }
    media.dataQueue.sync {}
    _ = first(media.storageBox.get(ids: []))
    _ = first(media.cacheStorageBox.get(ids: []))
    return reads
}

private func filesTemp(_ names: ArraySlice<Any>) -> [Any] {
    let path = filesRoot + "/temporary-" + UUID().uuidString
    TempBox.initializeShared(basePath: path, processType: "tests", launchSpecificId: 1)
    let temp = TempBox.shared
    let fm = FileManager.default
    let folder = temp.tempDirectory()
    let source = folder.path + "/source"
    try! Data([0, 1, 255]).write(to: URL(fileURLWithPath: source))
    defer { temp.dispose(folder) }
    let root = (path as NSString).standardizingPath + "/"
    let base = ((folder.path as NSString).deletingLastPathComponent as NSString).standardizingPath.replacingOccurrences(of: root, with: "", options: .anchored)
    return names.map { raw -> [Any] in
        let name = raw as! String
        let file = temp.tempFile(fileName: name)
        let extra = temp.tempFile(fileName: name)
        let link = temp.file(path: source, fileName: name)
        let other = temp.file(path: source, fileName: name)
        temp.dispose(link)
        defer { temp.dispose(file); temp.dispose(extra); temp.dispose(other) }
        let normalized = (file.path as NSString).standardizingPath.replacingOccurrences(of: root, with: "", options: .anchored)
        let paths = [file.path, extra.path, link.path, other.path].map { $0.replacingOccurrences(of: path + "/", with: "", options: .anchored) }
        return [normalized, base, paths, fm.contents(atPath: other.path).map(hex) as Any]
    }
}

private func filesScan(_ op: [Any]) -> [Any] {
    let fm = FileManager.default
    let root = filesRoot + "/scan-" + UUID().uuidString
    let cache = root + "/cache"
    try! fm.createDirectory(atPath: cache + "/sub", withIntermediateDirectories: true)
    try! fm.createDirectory(atPath: root + "/outside", withIntermediateDirectories: true)
    defer { try? fm.removeItem(atPath: root) }
    func seedFile(_ path: String, _ size: Int, _ timestamp: Int) {
        try! Data(repeating: 42, count: size).write(to: URL(fileURLWithPath: path))
        try! fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(timestamp))], ofItemAtPath: path)
    }
    seedFile(cache + "/old", 5, 100)
    seedFile(cache + "/item", 17, 200)
    try! fm.linkItem(atPath: cache + "/item", toPath: cache + "/item_partial")
    seedFile(cache + "/new", 23, 300)
    seedFile(cache + "/sub/child", 11, 150)
    seedFile(cache + "/.purge-journal", 7, 10)
    seedFile(cache + "/.encryption-configured", 8, 10)
    seedFile(root + "/outside/safe", 9, 10)
    try! fm.createSymbolicLink(atPath: cache + "/outside-link", withDestinationPath: root + "/outside")
    let queue = Queue(name: "files.scan")
    var reads: [Any] = []
    queue.sync {
        let database = TempScanDatabase(queue: queue, basePath: root + "/db")!
        defer { database.dispose() }
        var remaining = 100
        var seen = Set<FileIdentity>()
        var removed: [String] = []
        func relative(_ path: String) -> String { String(path.dropFirst(cache.count + 1)) }
        database.begin()
        let result = scanFiles(at: cache, olderThan: op[2] as! Int32, includeSubdirectories: op[3] as! Bool,
            performSizeMapping: true, tempDatabase: database, reportMemoryUsageInterval: 100,
            reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen, isCancelled: { op[5] as! Bool },
            didUnlink: { removed.append(relative($0)) })
        database.commit()
        var order: [[Any]] = []
        database.topByAccessTime { size, paths in
            order.append([size, paths.map(relative).sorted()])
            return order.count < (op[4] as! Int)
        }
        reads = [result.totalSize, result.unlinkedCount, removed.sorted(), order,
            ["outside/safe", "cache/.encryption-configured", "cache/.purge-journal"].map { fm.fileExists(atPath: root + "/" + $0) }]
    }
    return reads
}

func filesProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "storage": return filesStorage(op.dropFirst(2))
    case "media": return filesMedia(op.dropFirst(2))
    case "temp": return filesTemp(op.dropFirst(2))
    case "scan": return filesScan(op)
    case "timestamps": return op.dropFirst(2).map { scanTimestamp($0 as! Int) }
    default: fatalError("unknown files operation")
    }
}

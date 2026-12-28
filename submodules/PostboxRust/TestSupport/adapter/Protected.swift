import Foundation
import SwiftSignalKit
@testable import Postbox

private let retiredMediaKey = MediaBoxEncryptionKey(id: 11, key: Data(repeating: 31, count: 32))!
private let activeMediaKey = MediaBoxEncryptionKey(id: 12, key: Data(repeating: 32, count: 32))!

private func protectedHex(_ data: Data?) -> Any {
    data.map { hex($0) as Any } ?? NSNull()
}

private func protectedFixtureWrite(_ name: String, _ data: String) {
    try! bytes(data).write(to: URL(fileURLWithPath: name))
}

private struct ProtectedCopyItem: MediaResourceDataFetchCopyLocalItem {
    let data: Data?

    func copyTo(url: URL) -> Bool {
        guard let data else { return false }
        do {
            try data.write(to: url)
            return true
        } catch {
            return false
        }
    }
}

private func protectedLegacyTransfer(_ mode: String, root: String) -> [Any] {
    let media = box.mediaBox
    let queue = media.dataQueue
    let fm = FileManager.default
    let path = root + "/partial"
    let complete = root + "/complete"
    let meta = path + ".meta"
    let sourcePath = root + "/transfer"
    let payload = bytes("00ffaa55")
    var reads: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        var sizes: [Int64] = []
        let item = MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
            resourceId: Data("protected-legacy".utf8), path: path, metaPath: meta, completePath: complete,
            completed: { sizes.append($0) })!
        let seed = bytes("aabb")
        item.write(offset: 0, data: seed, dataRange: 0..<Int64(seed.count))
        var contentReads: [[Any]] = []
        let dataWatch = item.data(range: 1..<4, waitUntilAfterInitialFetch: true) { data in
            contentReads.append([data.complete, data.offset, data.size])
        }
        var statuses: [[Any]] = []
        let statusWatch = item.status(next: { status in
            switch status {
            case .Local: statuses.append(["local"])
            case let .Remote(progress): statuses.append(["remote", progress])
            case let .Fetching(active, progress): statuses.append(["fetching", active, progress])
            case let .Paused(progress): statuses.append(["paused", progress])
            }
        }, completed: {}, size: 4)
        var fetches = 0
        var completions = 0
        var errors = 0
        var transfer: Subscriber<MediaResourceDataFetchResult, MediaResourceDataFetchError>?
        let request = item.fetchedFullRange(fetch: { _ in
            Signal { subscriber in
                fetches += 1
                transfer = subscriber
                return EmptyDisposable
            }
        }, error: { _ in errors += 1 }, completed: { completions += 1 })
        defer {
            request.dispose()
            dataWatch.dispose()
            statusWatch.dispose()
        }
        var untouched: Any = NSNull()
        switch mode {
        case "copy":
            transfer?.putNext(.copyLocalItem(ProtectedCopyItem(data: nil)))
            untouched = [fm.fileExists(atPath: complete), fm.fileExists(atPath: path), completions] as [Any]
            transfer?.putNext(.copyLocalItem(ProtectedCopyItem(data: payload)))
        case "move":
            try! payload.write(to: URL(fileURLWithPath: sourcePath))
            transfer?.putNext(.moveLocalFile(path: sourcePath))
        case "fetch":
            transfer?.putNext(.reset)
            transfer?.putNext(.resourceSizeUpdated(Int64(payload.count)))
            transfer?.putNext(.progressUpdated(0.25))
            transfer?.putNext(.replaceHeader(data: payload.prefix(2), range: 0..<2))
            transfer?.putNext(.dataPart(resourceOffset: 2, data: payload.suffix(2), range: 0..<2, complete: false))
        case "cancel":
            item.cancelFullRangeFetches()
        case "error":
            transfer?.putError(.generic)
            item.cancelFullRangeFetches()
        default: fatalError("unknown legacy transfer")
        }
        reads = [fetches, completions, errors, sizes, contentReads.last as Any,
            statuses.first as Any, statuses.last as Any, untouched,
            protectedHex(fm.contents(atPath: complete)), fm.fileExists(atPath: sourcePath),
            fm.fileExists(atPath: path), fm.fileExists(atPath: meta)]
    }
    _ = first(media.storageBox.get(ids: []))
    return reads
}

private func protectedPartialRead(root: String) -> [Any] {
    let manager = MediaBoxFileManager(queue: nil)
    let path = root + "/partial"
    let meta = path + ".meta"
    let encryption = MediaBoxEncryption()
    encryption.keyProvider = { activeMediaKey }
    encryption.encryptsWrites = true
    func observe(_ range: Range<Int64>) -> [Any] {
        let legacy = MediaBoxPartialFile.internal_extractPartialData(manager: manager, path: path,
            metaPath: meta, range: range, isEncryptionConfigured: true)
        return [MediaBoxPartialFile.internal_isPartialDataCached(manager: manager, path: path, metaPath: meta, range: range),
            protectedHex(legacy.map { $0.file.readData(count: $0.length) }),
            protectedHex(MediaBoxPartialFile.extractPartialContent(manager: manager, path: path,
                metaPath: meta, range: range, encryption: encryption))]
    }
    let missing = observe(0..<2)
    let data = bytes("00ff112233445566")
    try! data.write(to: URL(fileURLWithPath: path))
    let noMap = observe(0..<2)
    let map = MediaBoxFileMap()
    map.fill(0..<2)
    map.fill(5..<8)
    map.serialize(manager: manager, to: meta)
    let plain = [observe(1..<2), observe(1..<7), observe(5..<8)]
    let encrypted = encryption.writeEncrypted(data: data, to: path, cipher: encryption.writeCipher()!, atomic: true)
    return [missing, noMap, plain, encrypted, [observe(1..<2), observe(1..<7), observe(5..<8)]]
}

private func protectedRecovery(root: String) -> [Any] {
    let fm = FileManager.default
    let storage = MediaBoxEncryption()
    storage.encryptsWrites = true
    MediaBoxEncryptionRegistry.register(basePath: root + "/", encryption: storage)
    let old = root + "/old"
    let current = root + "/current"
    let plain = root + "/plain"
    let alias = root + "/plain-link"
    let export = root + "/exported"
    storage.keyProvider = { retiredMediaKey }
    let oldWritten = MediaBoxContent.write(bytes("010203"), to: old)
    storage.keyProvider = { activeMediaKey }
    let currentWritten = MediaBoxContent.write(bytes("ffff0011"), to: current)
    protectedFixtureWrite(plain, "000102030405060708")
    try! fm.createSymbolicLink(atPath: alias, withDestinationPath: plain)

    storage.keyProvider = { nil }
    let before = [MediaBoxContent.isProtected(path: old), MediaBoxContent.isProtected(path: current), fm.fileExists(atPath: old)]
    let lockedRead = protectedHex(MediaBoxContent.read(path: current, offset: 1, count: 2))
    let lockedCleanup = MediaBoxContent.removeUnreadableFiles(inDirectory: root)
    let stillThere = fm.fileExists(atPath: old)

    storage.keyProvider = { activeMediaKey }
    let cleanup = MediaBoxContent.removeUnreadableFiles(inDirectory: root)
    let retry = MediaBoxContent.removeUnreadableFiles(inDirectory: root)
    let data = MediaResourceData(path: current, offset: 1, size: 2, complete: true)
    let currentRead = protectedHex(data.read())
    let exported = data.export(to: export)
    let badDestination = data.export(to: root + "/missing/file")
    let copiedFolder = root + "/copied-folder"
    let sourceFolder = root + "/source-folder"
    try! fm.createDirectory(atPath: sourceFolder, withIntermediateDirectories: true)
    protectedFixtureWrite(sourceFolder + "/item", "ddee")
    try! MediaBoxContent.copyItem(atPath: sourceFolder, toPath: copiedFolder)
    var missingCopy: Any = NSNull()
    do {
        try MediaBoxContent.copyItem(atPath: old, toPath: root + "/missing-copy")
    } catch let error as CocoaError {
        missingCopy = error.code.rawValue
    } catch {}
    withExtendedLifetime(storage) {}
    return [oldWritten, currentWritten, before, lockedRead, lockedCleanup, stillThere, cleanup, retry,
        fm.fileExists(atPath: old), currentRead, protectedHex(MediaBoxContent.read(path: alias)),
        exported, protectedHex(fm.contents(atPath: export)), badDestination,
        protectedHex(fm.contents(atPath: copiedFolder + "/item")), missingCopy]
}

private func protectedLeaseRecovery(root: String) -> [Any] {
    let fm = FileManager.default
    let source = root + "/source"
    protectedFixtureWrite(source, "001122")
    let store = MediaBoxPlaintextLeaseStore(rootPath: root + "/leases")
    let name = String(repeating: "x", count: 220) + ".mp4"
    guard let lease = store.lease(sourcePath: source, fileName: name) else { return [] }
    store.retain(lease, for: 60)
    let abandoned = store.rootPath + "/fixture-abandoned"
    try! fm.createDirectory(atPath: abandoned, withIntermediateDirectories: true)
    protectedFixtureWrite(abandoned + "/leftover", "01")
    let removed = store.removeAbandonedProcessDirectories()
    let before: [Any] = [lease.url.lastPathComponent, lease.isDecryptedCopy,
        protectedHex(fm.contents(atPath: lease.path)), fm.fileExists(atPath: abandoned), store.activeLeasePaths.count]
    store.purgeAll()
    let after: [Any] = [fm.fileExists(atPath: lease.path), fm.fileExists(atPath: store.processDirectory), store.activeLeasePaths.count]
    guard let recreated = store.lease(sourcePath: source, fileName: "restored.mp4") else { return [] }
    let available = protectedHex(fm.contents(atPath: recreated.path))
    store.purgeAll()
    return [removed, before, after, available]
}

private func protectedMigrationRecovery(root: String) -> [Any] {
    let media = MediaBox(basePath: root, isMainProcess: false)
    let fm = FileManager.default
    let retired = MediaResourceId("retired")
    let stale = MediaResourceId("stale")
    let retained = MediaResourceId("retained")
    let live = MediaResourceId("live")
    let retiredPath = media.storePathsForId(retired).complete
    let stalePath = media.storePathsForId(stale).partial
    let retainedPath = media.storePathsForId(retained).complete
    let livePath = media.storePathsForId(live).complete

    media.encryptionKeyProvider = { retiredMediaKey }
    media.encryptWrites = true
    media.storeResourceData(retired, data: bytes("ab01cd"), synchronous: true)
    media.storeCachedResourceRepresentation("retired", representationId: "preview", keepDuration: .general, data: bytes("abcd"))
    media.dataQueue.sync {}
    let alias = media.completedResourceStoragePath(id: retired, pathExtension: "jpg")!
    let cache = media.cachedRepresentationStoragePathForId("retired", representationId: "preview", keepDuration: .general)

    media.encryptionKeyProvider = { activeMediaKey }
    media.storeResourceData(live, data: bytes("88aa"), synchronous: true)
    media.encryptWrites = false
    media.storeResourceData(retained, data: bytes("01ff02"), synchronous: true)
    media.storeResourceData(stale, range: 0..<2, data: bytes("1234"))
    media.dataQueue.sync {}
    let age = Date(timeIntervalSinceNow: -8 * 24 * 60 * 60)
    try! fm.setAttributes([.modificationDate: age], ofItemAtPath: stalePath)
    media.encryptWrites = true
    let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
        media.migrateExistingFilesToEncryption { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    })
    _ = first(media.storageBox.get(ids: []))
    _ = first(media.cacheStorageBox.get(ids: []))
    let removedPaths = [retiredPath, alias, cache, stalePath, stalePath + ".meta"].map { fm.fileExists(atPath: $0) }
    let recovered = [retainedPath, livePath].map { path in
        [MediaBoxContent.isEncrypted(path: path) as Any, protectedHex(MediaBoxContent.read(path: path))]
    }
    return [[result.encrypted, [result.alreadyEncrypted, result.unchanged] as [Int], result.deferred, result.failed,
            result.removedStalePartials, result.removedUnreadable], removedPaths, recovered,
        media.isResourceStorageSuspended(retired)]
}

private func protectedMigrationGroups(root: String) -> [Any] {
    let fm = FileManager.default
    let scan = root + "/scan"
    try! fm.createDirectory(atPath: scan, withIntermediateDirectories: true)
    protectedFixtureWrite(scan + "/joined", "1234")
    try! fm.linkItem(atPath: scan + "/joined", toPath: scan + "/joined.jpg")
    protectedFixtureWrite(scan + "/external", "ef")
    try! fm.linkItem(atPath: scan + "/external", toPath: root + "/outside-link")
    protectedFixtureWrite(scan + "/solo", "010203")
    protectedFixtureWrite(scan + "/.hidden", "01")
    protectedFixtureWrite(scan + "/staged.mbcopy", "01")
    protectedFixtureWrite(scan + "/joined_partial.meta", "01")
    try! fm.createSymbolicLink(atPath: scan + "/symlink", withDestinationPath: scan + "/solo")
    let groups = MediaBox.migrationGroups(directory: scan, batchSize: 1).sorted { $0.primaryName < $1.primaryName }
    let inventory: [[Any]] = groups.map { [$0.primaryName, $0.names, $0.size, $0.resourceIds(isRepresentation: false).sorted()] }
    let environment = MediaBoxEncryptionMigrationEnvironment()
    var skipped = 0
    let quiet = MediaBox.scanMigrationGroups(directory: scan, changedSince: Int.max, unchanged: &skipped,
        environment: environment, batchSize: 1) { _ in true }
    var unchanged = 0
    var stoppedAt = 0
    let stopped = MediaBox.scanMigrationGroups(directory: scan, changedSince: nil, unchanged: &unchanged,
        environment: environment, batchSize: 1) { batch in
        stoppedAt += batch.count
        return false
    }
    return [inventory, String(describing: quiet), skipped, String(describing: stopped), stoppedAt,
        MediaBox.migrationGroups(directory: root + "/missing").count]
}

func protectedProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/protected-probe-" + UUID().uuidString
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(atPath: root) }
    switch op[1] as! String {
    case "legacy": return protectedLegacyTransfer(op[2] as! String, root: root)
    case "partial": return protectedPartialRead(root: root)
    case "content-recovery": return protectedRecovery(root: root)
    case "leases": return protectedLeaseRecovery(root: root)
    case "migration-recovery": return protectedMigrationRecovery(root: root)
    case "migration-groups": return protectedMigrationGroups(root: root)
    default: fatalError("unknown protected operation")
    }
}

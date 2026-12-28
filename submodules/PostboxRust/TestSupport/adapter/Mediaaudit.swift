import Foundation
import SwiftSignalKit
@testable import Postbox

private func auditMediaWait(_ gate: DispatchSemaphore) {
    guard gate.wait(timeout: .now() + 8) == .success else { fatalError("media audit timeout") }
}

private func auditPartial(_ root: String, _ data: Data, _ mode: String) -> [Any] {
    let queue = Queue(name: "audit.partial")
    let path = root + "/part", meta = root + "/map"
    let fm = FileManager.default
    var result: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let key = MediaBoxEncryption()
        key.keyProvider = { MediaBoxEncryptionKey(id: 51, key: Data(repeating: 51, count: 32)) }
        key.encryptsWrites = true
        var file: MediaBoxFileContextV2Impl? = MediaBoxFileContextV2Impl(queue: queue, manager: manager,
            storageBox: nil, resourceId: Data("audit".utf8), path: root + "/full",
            partialPath: path, metaPath: meta, encryption: key)
        let monitor = file!.rangeStatus(next: { ranges in
            result.append(ranges.ranges.map { [$0.lowerBound, $0.upperBound] })
        }, completed: { result.append("complete") })
        let size = Int64(data.count)
        file!.internalStore(data: data, range: 0..<size)
        switch mode {
        case "lost":
            try! fm.removeItem(atPath: path)
        case "short":
            let handle = FileHandle(forWritingAtPath: path)!
            handle.truncateFile(atOffset: 1)
            handle.closeFile()
        case "key":
            key.keyProvider = nil
        default: fatalError("unknown partial mode")
        }
        file!.internalStore(data: Data(repeating: 0xff, count: data.count + 1), range: 0..<(size + 1))
        result.append(try! MediaBoxFileMap.read(manager: manager, path: meta).sum)
        result.append(fm.fileExists(atPath: path + ".mbrotate"))
        let request = file!.fetched(range: size..<(size + 1), priority: .default, fetch: { _ in .never() },
            error: { _ in result.append("error") }, completed: { result.append("fetched") })
        file = nil
        monitor.dispose()
        request.dispose()
    }
    return result
}

private final class AuditCacheResource: MediaResource {
    let id = MediaResourceId("audit")
    var size: Int64? { nil }
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct AuditCacheVariant: CachedMediaResourceRepresentation {
    let uniqueId = "stream"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool { uniqueId == to.uniqueId }
}

private func auditCacheAppend(_ media: MediaBox, _ data: Data, encrypted: Bool) -> [Any] {
    var reads: [Any] = []
    media.dataQueue.sync {
        let stream = ValuePipe<CachedMediaResourceRepresentationResult>()
        let resource = AuditCacheResource()
        let key = MediaBoxEncryptionKey(id: 31, key: Data(repeating: 31, count: 32))!
        media.fetchCachedResourceRepresentation = { _, _ in stream.signal() }
        if encrypted {
            media.encryptionKeyProvider = { key }
            media.encryptWrites = true
        }
        let signal = media.cachedResourceRepresentation(resource, representation: AuditCacheVariant(), complete: false, attemptSynchronously: true)
        var path = ""
        let watch = signal.start(next: { path = $0.storagePath })
        defer { watch.dispose(); media.fetchCachedResourceRepresentation = nil }
        stream.putNext(.data(data))
        let replay = first(signal)
        reads = [replay.size, replay.read().map(hex) as Any]
        let original = FileManager.default.contents(atPath: path)!
        if encrypted {
            reads.append(hex(original))
            media.encryptionKeyProvider = nil
            stream.putNext(.data(Data([0xaa])))
            reads.append(FileManager.default.contents(atPath: path).map(hex) as Any)
            media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 32, key: Data(repeating: 32, count: 32)) }
            stream.putNext(.data(Data([0xbb])))
            reads.append(FileManager.default.contents(atPath: path).map(hex) as Any)
        }
        media.encryptionKeyProvider = { key }
        media.encryptWrites = true
        stream.putNext(.data(Data([0xcc])))
        stream.putNext(.done)
        reads += [MediaBoxContent.isEncrypted(path: path), MediaBoxContent.read(path: path).map(hex) as Any]
    }
    return reads
}

func mediaauditProbe(_ op: [Any]) -> [Any] {
    let root = directory + "/media-audit"
    let fm = FileManager.default
    let data = bytes(op[2] as! String)
    try! fm.createDirectory(atPath: root, withIntermediateDirectories: true)
    let mode = op[1] as! String
    if mode == "copy" {
        let source = root + "/source", prefix = (directory as NSString).deletingLastPathComponent + "/"
        try! data.write(to: URL(fileURLWithPath: source))
        let copy = MediaBoxContent.temporaryCopy(path: source, fileName: "lease.bin", keepAlive: 60)!
        let paths = [source, copy].map { $0.replacingOccurrences(of: prefix, with: "", options: .anchored) }
        return [hex(try! Data(contentsOf: URL(fileURLWithPath: copy))), paths]
    }
    if ["lost", "short", "key"].contains(mode) { return auditPartial(root, data, mode) }
    let id = MediaResourceId("audit")
    let media = MediaBox(basePath: root, isMainProcess: mode == "migration")
    let paths = media.storePathsForId(id)
    let gate = DispatchSemaphore(value: 0)
    var reads: [Any] = []
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.totalSize())
        _ = first(media.cacheStorageBox.totalSize())
    }
    switch mode {
    case "append", "protected-append":
        return auditCacheAppend(media, data, encrypted: mode == "protected-append")
    case "index":
        let ref = StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0)
        let stale = (0..<1000).map { Data(("gone-" + String($0)).utf8) } + [Data([0xff])]
        media.storageBox.batchAdd(items: stale.map { (ref, $0, 5, 1) })
        media.storeResourceData(id, data: data, synchronous: true)
        reads.append(first(media.storageBox.enumerateItems(startingWith: nil, limit: 2000)).ids.count)
        let scan = media.updateResourceIndex(otherResourceContentType: 5, lowImpact: true) { gate.signal() }
        auditMediaWait(gate)
        scan.dispose()
        reads.append(first(media.storageBox.enumerateItems(startingWith: nil, limit: 2000)).ids.map(hex))
        reads.append(first(media.storageBox.getAllStats()).total.contentTypes[5]?.size as Any)
    case "links":
        media.storeResourceData(id, data: data, synchronous: true)
        try! fm.linkItem(atPath: paths.complete, toPath: paths.partial)
        let names = ["audit","audit_partial"]
        let known = first(media.collectAllResourceUsage()).filter { names.contains($0.path) }
        reads.append(known.map { $0.size })
        let other = first(media.collectOtherResourceUsage(excludeIds: [], combinedExcludeIds: []))
        reads.append(other.1.filter { names.contains($0) }.sorted())
    case "unavailable":
        try! fm.createSymbolicLink(atPath: paths.complete, withDestinationPath: paths.complete + ".missing")
        func incomplete() {
            let pair = first(media.resourceData(id: id, size: 4, in: 0..<2, notifyAboutIncomplete: true, attemptSynchronously: true))
            reads.append([hex(pair.0), pair.1] as [Any])
        }
        incomplete()
        media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 42, key: Data(repeating: 42, count: 32)) }
        media.encryptWrites = true
        incomplete()
        try! fm.removeItem(atPath: paths.complete)
        var byte: UInt8 = 0
        func read(_ range: Range<Int64>) -> Int? {
            media.internal_readResourceData(id: id, size: 4, in: range, into: &byte, maxCount: 1)
        }
        let map = MediaBoxFileMap()
        map.fill(0..<4)
        map.serialize(manager: MediaBoxFileManager(queue: nil), to: paths.partial + ".meta")
        reads.append(read(0..<1) == nil)
        try! data.write(to: URL(fileURLWithPath: paths.partial))
        reads.append(read(1..<1) == nil)
        reads.append(read(1..<2) as Any)
        reads.append(byte)
        media.storeResourceData(id, data: data, synchronous: true)
        media.encryptionKeyProvider = nil
        reads.append(read(1..<2) == nil)
    case "suffix":
        media.setMaxStoreTimes(general: .max, shortLived: .max, gigabytesLimit: .max)
        media.purgeResourceStorage([]) { gate.signal() }
        reads.append(gate.wait(timeout: .now()) == .success)
        let names = ["audit.", "audit.one two", "audit.long-extension", "audit.pdf", "another.pdf"]
        for name in names { try! data.write(to: URL(fileURLWithPath: root + "/" + name)) }
        media.storeResourceData(id, data: data, synchronous: true)
        let value = first(media.resourceData(id: id))
        reads.append(value.read().map(hex) as Any)
        media.purgeResourceStorage([id], scanDirectories: true) { gate.signal() }
        auditMediaWait(gate)
        reads.append(names.map { fm.fileExists(atPath: root + "/" + $0) })
    case "lease":
        let missing = MediaResourceData(path: paths.complete, offset: 0, size: 0, complete: true)
        reads.append(missing.lease(fileName: "missing") == nil)
        reads.append(MediaBoxContent.temporaryCopy(path: paths.complete, fileName: "missing") == nil)
        media.storeResourceData(id, data: data, synchronous: true)
        let blocked = MediaBoxPlaintextLeaseStore(rootPath: root + "/absent/child")
        reads.append(blocked.lease(sourcePath: paths.complete, fileName: "copy") == nil)
        let store = MediaBoxPlaintextLeaseStore(rootPath: root + "/private")
        store.releaseGracePeriod = 0.001
        let copy = store.lease(sourcePath: paths.complete, fileName: "copy")!
        store.purge(sourcePaths: [paths.partial])
        reads.append(fm.contents(atPath: copy.path).map(hex) as Any)
        copy.release()
        store.purge(sourcePaths: [paths.complete])
        let barrier = MediaBoxPlaintextLease(path: paths.complete, isDecryptedCopy: false, onRelease: { gate.signal() })
        store.retain(barrier, for: 0.01)
        auditMediaWait(gate)
        reads.append(fm.fileExists(atPath: copy.path))
    case "migration":
        let saved = MediaBox.encryptsNewMediaByDefault
        defer {
            MediaBox.encryptsNewMediaByDefault = saved
            setPostboxLogger({ _ in }, sync: {})
        }
        try! Data([9,0,0,0]).write(to: URL(fileURLWithPath: root + "/" + MediaBoxEncryption.configuredMarkerName))
        media.storeResourceData(id, data: data, synchronous: true)
        setPostboxLogger({ message in
            if message.contains("migration of " + root + ":") { gate.signal() }
        }, sync: {})
        MediaBox.encryptsNewMediaByDefault = true
        media.configureEncryption(key: MediaBoxEncryptionKey(id: 51, key: Data(repeating: 51, count: 32))!)
        auditMediaWait(gate)
        reads.append(MediaBoxContent.isEncrypted(path: paths.complete))
        reads.append(MediaBoxContent.read(path: paths.complete).map(hex) as Any)
    default: fatalError("unknown audit operation")
    }
    return reads
}

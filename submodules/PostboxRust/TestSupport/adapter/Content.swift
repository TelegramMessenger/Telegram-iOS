import Foundation
@testable import Postbox
import SwiftSignalKit

private func probePartialContent(_ actions: [[Any]]) -> [Any] {
    let media = box.mediaBox
    let queue = media.dataQueue
    let path = directory + "/probe.partial"
    var reads: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let file = MediaBoxPartialFile(queue: queue, manager: manager, storageBox: media.storageBox,
            resourceId: Data("probe.partial".utf8), path: path, metaPath: path + ".meta",
            completePath: path + ".full", completed: { reads.append(["complete", $0] as [Any]) })!
        var watches: [Disposable] = []
        defer { watches.forEach { $0.dispose() } }
        for a in actions {
            func n(_ i: Int) -> Int64 { (a[i] as! NSNumber).int64Value }
            func range() -> Range<Int64> { n(1)..<n(2) }
            switch a[0] as! String {
            case "write":
                file.write(offset: n(1), data: bytes(a[2] as! String), dataRange: n(3)..<n(4))
            case "size": reads.append(file.storedSize)
            case "truncate": file.truncate(n(1))
            case "progress": file.progressUpdated((a[1] as! NSNumber).floatValue)
            case "reset": file.reset()
            case "read":
                let r = range()
                let direct = file.read(range: r)
                let raw = MediaBoxPartialFile.extractPartialData(manager: manager, path: path, metaPath: path + ".meta", range: r)
                let content = MediaBoxPartialFile.extractPartialContent(manager: manager, path: path, metaPath: path + ".meta", range: r, encryption: media.encryption)
                reads.append([direct, raw, content].map { $0.map(hex) as Any })
            case "watch":
                watches.append(file.data(range: range(), waitUntilAfterInitialFetch: a[3] as! Bool, next: { value in
                    reads.append(["data", value.offset, value.size, value.complete] as [Any])
                }))
            case "ranges":
                watches.append(file.rangeStatus(next: { set in
                    reads.append(set.ranges.map { [$0.lowerBound, $0.upperBound] })
                }, completed: { reads.append("rangesDone") }))
            case "status":
                watches.append(file.status(next: { status in
                    switch status {
                    case .Local: reads.append("local")
                    case let .Remote(progress): reads.append(["remote", progress] as [Any])
                    case let .Fetching(_, progress): reads.append(["fetching", progress] as [Any])
                    case let .Paused(progress): reads.append(["paused", progress] as [Any])
                    }
                }, completed: { reads.append("statusDone") }, size: nil))
            case "request":
                let r = range()
                let priority = MediaBoxFetchPriority(rawValue: Int32(n(3)))!
                watches.append(file.fetched(range: r, priority: priority, fetch: { ranges in
                    Signal { _ in
                        ranges.start(next: { values in
                            reads.append(values.map { [$0.0.lowerBound, $0.0.upperBound, Int64($0.1.rawValue)] })
                        })
                    }
                }, error: { _ in reads.append("error") }, completed: {
                    reads.append(["fetched", r.lowerBound, r.upperBound] as [Any])
                }))
            default: fatalError("unknown partial file action")
            }
        }
    }
    return reads
}

private func probeContentStorage(_ actions: [[Any]]) -> [Any] {
    let media = box.mediaBox
    let id = MediaResourceId("content-probe")
    let path = media.storePathsForId(id).complete
    let cache = media.cachedRepresentationStoragePath(id, keepDuration: .general, representationId: "preview")
    let temp = directory + "/transfer"
    var reads: [Any] = []
    for a in actions {
        switch a[0] as! String {
        case "track": media.trackResourceStorage(id)
        case "suspend": media.suspendResourceStorage([id])
        case "resume": media.resumeResourceStorage(id)
        case "purge":
            let done = DispatchSemaphore(value: 0)
            media.purgeResourceStorage([id], scanDirectories: a[1] as! Bool, completion: { done.signal() })
            guard done.wait(timeout: .now() + 10) == .success else { fatalError("purge timeout") }
        case "put": media.storeResourceData(id, data: bytes(a[1] as! String), synchronous: true)
        case "cache":
            let data = bytes(a[1] as! String)
            reads.append(first(Signal<Bool, NoError> { subscriber in
                media.storeCachedResourceRepresentation(id.stringRepresentation, representationId: "preview", keepDuration: .general, data: data) {
                    subscriber.putNext(!$0.isEmpty)
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }))
        case "temp": reads.append(MediaBoxContent.write(bytes(a[1] as! String), to: temp))
        case "copyIn": reads.append(media.copyResourceData(id, fromTempPath: temp, synchronous: true))
        case "moveIn": media.moveResourceData(id, fromTempPath: temp)
        case "moveOut": media.moveResourceData(id, toTempPath: temp)
        case "state":
            media.dataQueue.sync {}
            let files = [path, cache, temp].map { MediaBoxContent.read(path: $0).map(hex) as Any }
            reads.append([media.isResourceStorageSuspended(id) as Any] + files)
        default: fatalError("unknown storage action")
        }
    }
    return reads
}

func contentProbe(_ op: [Any]) -> [Any] {
    let actions = Array(op.dropFirst(2)) as! [[Any]]
    let mode = op[1] as! String
    if mode == "partial" { return probePartialContent(actions) }
    if mode == "storage" { return probeContentStorage(actions) }
    let root = directory + "/probe-content"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    let path = root + "/payload"
    let destination = directory + "/probe-export"
    let registry = MediaBoxEncryption()
    registry.keyProvider = { MediaBoxEncryptionKey(id: 42, key: Data(repeating: 9, count: 32)) }
    registry.encryptsWrites = mode == "protected"
    MediaBoxEncryptionRegistry.register(basePath: root, encryption: registry)
    defer { withExtendedLifetime(registry) {} }
    var reads: [Any] = []
    for a in actions {
        func n(_ i: Int) -> Int64 { (a[i] as! NSNumber).int64Value }
        switch a[0] as! String {
        case "write": reads.append(MediaBoxContent.write(bytes(a[1] as! String), to: path))
        case "migrate": reads.append(MediaBoxContent.encryptPlainFiles(inDirectory: root))
        case "info":
            reads.append([MediaBoxContent.contentSize(path: path) as Any, MediaBoxContent.isEncrypted(path: path), MediaBoxContent.isProtected(path: path)])
        case "read": reads.append(MediaBoxContent.read(path: path).map(hex) as Any)
        case "slice":
            let value = MediaResourceData(path: path, offset: n(1), size: n(2), complete: false)
            let raw = MediaBoxContent.read(path: path, offset: n(1), count: n(2))
            reads.append([raw.map(hex) as Any, value.read().map(hex) as Any, value.isEncrypted])
        case "append":
            let writer = MediaBoxAppendWriter.open(path: path)
            reads.append((a[1] as! [String]).map { writer?.append(bytes($0)) as Any })
        case "copy":
            do {
                try MediaBoxContent.copyItem(atPath: path, toPath: destination)
                reads.append("copied")
            } catch let error as CocoaError {
                reads.append(error.code.rawValue)
            } catch { reads.append("error") }
        case "export": reads.append(MediaBoxContent.export(path: path, to: destination))
        case "destination": reads.append(FileManager.default.contents(atPath: destination).map(hex) as Any)
        case "lease":
            let store = MediaBoxPlaintextLeaseStore(rootPath: directory + "/probe-leases")
            store.releaseGracePeriod = 0
            let name = a[1] as! String
            guard let one = store.lease(sourcePath: path, fileName: name),
                  let two = store.lease(sourcePath: path, fileName: name),
                  let other = store.lease(sourcePath: path, fileName: "separate.bin") else {
                reads.append(NSNull())
                continue
            }
            let paths = [one.path, two.path, other.path].map { $0.replacingOccurrences(of: directory + "/", with: "", options: .anchored) }
            reads.append([paths, one.isDecryptedCopy, FileManager.default.contents(atPath: one.path).map(hex) as Any] as [Any])
            one.release()
            one.release()
            reads.append(FileManager.default.fileExists(atPath: two.path))
            two.release()
            reads.append(FileManager.default.fileExists(atPath: two.path))
            store.purge(sourcePaths: [path])
            reads.append(FileManager.default.fileExists(atPath: other.path))
            reads.append(store.activeLeasePaths.count)
            other.release()
        default: fatalError("unknown content action")
        }
    }
    return reads
}

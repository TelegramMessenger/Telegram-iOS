import Foundation
import SwiftSignalKit
@testable import Postbox

private final class EdgeResource: MediaResource {
    let id = MediaResourceId("edge")
    let size: Int64? = 8
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private func edgeStatus(_ status: MediaResourceStatus) -> String {
    switch status {
    case .Local: return "local"
    case let .Remote(progress): return "remote-\(Int(progress * 100))"
    case .Paused: return "paused"
    case .Fetching: return "fetching"
    }
}

private func edgeCompleteStatus(_ media: MediaBox, _ resource: EdgeResource, _ data: Data) -> [Any] {
    let events = Atomic<[String]>(value: [])
    let removed = DispatchSemaphore(value: 0)
    let local = DispatchSemaphore(value: 0)
    let notices = media.didRemoveResources.start(next: { removed.signal() })
    func wait(_ gate: DispatchSemaphore) {
        guard gate.wait(timeout: .now() + 5) == .success else { fatalError("media status timeout") }
    }
    wait(removed)
    let listener = MetaDisposable()
    defer { notices.dispose(); listener.dispose() }
    media.dataQueue.sync {
        listener.set(media.resourceStatus(resource).start(next: { status in
            _ = events.modify { $0 + [edgeStatus(status)] }
            if case .Local = status { local.signal() }
        }))
        let deadline = DispatchTime.now() + 5
        while events.with({ $0.isEmpty }) && DispatchTime.now() < deadline {
            media.purgeResourceStorage([resource.id])
            wait(removed)
            media.resumeResourceStorage(resource.id)
        }
        media.storeResourceData(resource.id, data: data, synchronous: true)
    }
    wait(local)
    media.dataQueue.sync {
        media.purgeResourceStorage([MediaResourceId("flush")])
        wait(removed)
    }
    let count = first(media.allFileContexts()).count
    media.purgeResourceStorage([resource.id])
    wait(removed)
    return [events.swap([]), count]
}

func mediaedgeProbe(_ op: [Any]) -> [Any] {
    let media = MediaBox(basePath: directory + "/mediaedge", isMainProcess: false)
    if op[2] as! Bool {
        media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 38, key: Data(repeating: 6, count: 32)) }
        media.encryptWrites = true
    }
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.totalSize())
        _ = first(media.cacheStorageBox.totalSize())
    }
    let resource = EdgeResource()
    let id = resource.id
    let paths = media.storePathsForId(id)
    let data = bytes(op[3] as! String)
    let fm = FileManager.default
    var reads: [Any] = []
    switch op[1] as! String {
    case "completion":
        return edgeCompleteStatus(media, resource, data)
    case "fallback":
        media.storeResourceData(id, range: 0..<Int64(data.count), data: data)
        media.dataQueue.sync {}
        reads.append(edgeStatus(first(media.resourceStatus(resource, approximateSynchronousValue: true))))
        try! fm.createSymbolicLink(atPath: paths.complete, withDestinationPath: paths.complete + ".missing")
        let signal = media.resourceData(id: id, size: Int64(data.count), in: 2..<6, attemptSynchronously: true)
        let watch = signal.start(next: { reads.append([hex($0.0), $0.1] as [Any]) }, completed: { reads.append("done") })
        watch.dispose()
        reads.append(first(media.allFileContexts()).count)
    case "notify":
        let statuses = Atomic<[String]>(value: [])
        let ready = DispatchSemaphore(value: 0)
        let watch = media.resourceStatus(resource, approximateSynchronousValue: true).start(next: { status in
            _ = statuses.modify { $0 + [edgeStatus(status)] }
            ready.signal()
        })
        defer { watch.dispose() }
        for _ in 0..<2 {
            guard ready.wait(timeout: .now() + 5) == .success else { fatalError("media observer timeout") }
        }
        reads.append(first(media.removeCachedResourcesWithResult([id], notify: true)).count)
        reads.append(first(media.removeCachedResources([id], force: true, notify: true)))
        reads.append(first(media.removeCachedResourcesWithResult([id], force: true, notify: true)).map { $0.stringRepresentation })
        reads.append(statuses.swap([]))
    case "cache":
        TempBox.initializeShared(basePath: directory + "/edge-temp", processType: "tests", launchSpecificId: 1)
        let file = TempBox.shared.tempFile(fileName: "source.bin")
        try! data.write(to: URL(fileURLWithPath: file.path))
        media.dataQueue.sync {
            func record(_ path: String) {
                let item = MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)
                reads.append([String(item.path.dropFirst(media.basePath.count)), MediaBoxContent.isEncrypted(path: path), item.read().map(hex) as Any] as [Any])
            }
            media.storeCachedResourceRepresentation(resource, representationId: "tiny", keepDuration: .shortLived, data: data, completion: record)
            media.storeCachedResourceRepresentation(id.stringRepresentation, representationId: "large", keepDuration: .general, tempFile: file, completion: record)
            reads.append(fm.fileExists(atPath: file.path))
        }
    default: fatalError("unknown mediaedge operation")
    }
    return reads
}

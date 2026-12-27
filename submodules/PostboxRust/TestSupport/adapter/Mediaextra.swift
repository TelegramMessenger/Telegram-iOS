import Foundation
import SwiftSignalKit
import Postbox

private final class ExtraMediaResource: MediaResource {
    let id = MediaResourceId("fixture")
    let size: Int64? = 8
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct ExtraMediaVariant: CachedMediaResourceRepresentation {
    let uniqueId = "preview"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool { uniqueId == to.uniqueId }
}

private func extraMediaStatus(_ status: MediaResourceStatus) -> [Any] {
    switch status {
    case .Local: return ["local"]
    case let .Remote(progress): return ["remote",progress]
    case let .Fetching(active,progress): return ["fetching",active,progress]
    case let .Paused(progress): return ["paused",progress]
    }
}

private func extraMediaWait(_ semaphore: DispatchSemaphore) {
    guard semaphore.wait(timeout: .now() + 6) == .success else { fatalError("media observation timeout") }
}

func mediaextraProbe(_ op: [Any]) -> [Any] {
    let media = MediaBox(basePath: directory + "/extra-media", isMainProcess: false)
    if op[2] as! Bool {
        media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 91, key: Data(repeating: 31, count: 32)) }
        media.encryptWrites = true
    }
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.totalSize())
        _ = first(media.cacheStorageBox.totalSize())
    }
    let resource = ExtraMediaResource()
    let id = resource.id
    let data = bytes(op[3] as! String)
    var output: [Any] = []
    switch op[1] as! String {
    case "status":
        let changes = Atomic<[[Any]]>(value: [])
        let ready = DispatchSemaphore(value: 0)
        let listener = media.resourceStatus(resource).start(next: { status in
            _ = changes.modify { $0 + [extraMediaStatus(status)] }
            ready.signal()
        })
        defer { listener.dispose() }
        extraMediaWait(ready)
        output.append(extraMediaStatus(first(media.resourceStatus(resource))))
        output.append(first(media.allFileContexts()).map { ($0.complete as NSString).lastPathComponent })
        media.storeResourceData(id, range: 0..<Int64(data.count), data: data)
        extraMediaWait(ready)
        output.append(extraMediaStatus(first(media.resourceStatus(resource))))
        media.purgeResourceStorage([id])
        extraMediaWait(ready)
        output.append(changes.swap([]))
        media.resumeResourceStorage(id)
        media.storeResourceData(id, data: data, synchronous: true)
        output.append(extraMediaStatus(first(media.resourceStatus(resource))))
        output.append(extraMediaStatus(first(media.resourceStatus(resource, approximateSynchronousValue: true))))
    case "window":
        let isPartial = op[4] as! Bool
        if isPartial {
            media.storeResourceData(id, range: 0..<Int64(data.count), data: data)
            media.dataQueue.sync {}
        } else {
            media.storeResourceData(id, data: data, synchronous: true)
        }
        for window in op[5] as! [[Int]] {
            let range = Int64(window[0])..<Int64(window[1])
            let limit = min(1024, max(0, window[2]))
            var buffer = [UInt8](repeating: 0, count: 1024)
            let count = media.internal_readResourceData(id: id, size: 8, in: range, into: &buffer, maxCount: limit)
            let raw = media.internal_resourceData(id: id, size: 8, in: range)
            let plain = raw.map { hex($0.file.readData(count: $0.length)) }
            output.append([count.map { hex(Data(buffer.prefix($0))) } as Any, plain as Any])
        }
        if !isPartial {
            let path = media.completedResourceStoragePath(resource, pathExtension: "bin")!
            let linked = first(media.resourceData(resource, pathExtension: "jpg", attemptSynchronously: true))
            let slice = MediaResourceData(path: path, offset: 1, size: 3, complete: false)
            output.append([media.readContent(slice).map(hex) as Any, linked.read().map(hex) as Any, linked.isEncrypted])
        }
    case "preview":
        let variant = ExtraMediaVariant()
        media.fetchCachedResourceRepresentation = { _, _ in
            Signal { subscriber in
                subscriber.putNext(.data(Data(data.prefix(2))))
                subscriber.putNext(.data(Data(data.dropFirst(2))))
                subscriber.putNext(.done)
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
        let ready = DispatchSemaphore(value: 0)
        let watch = media.cachedResourceRepresentation(resource, representation: variant, complete: false, fetch: true, attemptSynchronously: true)
            .start(next: { value in
                output.append([value.complete, value.size, value.isEncrypted, value.read().map(hex) as Any] as [Any])
            }, completed: { ready.signal() })
        extraMediaWait(ready)
        watch.dispose()
        let hit = first(media.cachedResourceRepresentation(resource, representation: variant, pathExtension: "jpg", complete: true, fetch: false, attemptSynchronously: true))
        output.append([hit.complete, hit.size, hit.isEncrypted, hit.read().map(hex) as Any])
    case "other":
        let names = ["fixture","fixture_partial","other","cache/extra"]
        for name in names { try! data.write(to: URL(fileURLWithPath: media.basePath + "/" + name)) }
        let held = media.keepResource(id: id).start()
        output.append(first(media.removeOtherCachedResources(paths: [])))
        for _ in 0..<2 {
            let ready = DispatchSemaphore(value: 0)
            let removal = media.removeOtherCachedResources(paths: names).start(completed: { ready.signal() })
            extraMediaWait(ready)
            removal.dispose()
            output.append(names.filter { FileManager.default.fileExists(atPath: media.basePath + "/" + $0) })
            held.dispose()
        }
    default: fatalError("unknown mediaextra action")
    }
    return output
}

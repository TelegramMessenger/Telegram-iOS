import Foundation
import SwiftSignalKit
@testable import Postbox

private final class GapResource: MediaResource {
    let id = MediaResourceId("gap")
    let size: Int64? = 8
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct GapVariant: CachedMediaResourceRepresentation {
    let uniqueId = "v"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool { uniqueId == to.uniqueId }
}

private let gapTemp: TempBox = {
    TempBox.initializeShared(basePath: directory + "/gap-temp", processType: "fixture", launchSpecificId: 1)
    return TempBox.shared
}()

private func gapTempFile(_ data: Data) -> TempBoxFile {
    let file = gapTemp.tempFile(fileName: "input.bin")
    try! data.write(to: URL(fileURLWithPath: file.path))
    return file
}

private func gapWait(_ semaphore: DispatchSemaphore) {
    guard semaphore.wait(timeout: .now() + 6) == .success else { fatalError("media gap signal timeout") }
}

private func gapResult<T,E>(_ signal: Signal<T,E>) -> [String] {
    let done = DispatchSemaphore(value: 0)
    var values: [String] = []
    let watch = signal.start(next: { _ in values.append("value") }, error: { _ in
        values.append("error")
        done.signal()
    }, completed: {
        values.append("done")
        done.signal()
    })
    gapWait(done)
    watch.dispose()
    return values
}

private func gapCursor(_ media: MediaBox, _ data: Data, _ actions: [[Int]]) -> [Any] {
    let root = directory + "/gap-docs"
    try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
    media.protect(directory: root)
    let path = root + "/frames"
    var output: [Any] = [MediaBoxFileCursor(path: path) == nil, MediaBoxAppendWriter.open(path: root) == nil]
    let writer = MediaBoxAppendWriter.open(path: path)!
    output.append([writer.isEncrypted, writer.append(data) as Any])
    let other = MediaBoxAppendWriter.open(path: path)!
    output.append([other.isEncrypted, other.append(Data([0xff])) as Any])
    let cursor = MediaBoxFileCursor(path: path)!
    output.append(cursor.size)
    for a in actions {
        if a.count == 2 { cursor.seek(Int64(a[0])) }
        var buffer = [UInt8](repeating: 0, count: 256)
        let length = cursor.read(&buffer, count: min(a.last!, 256))
        output.append([length, hex(Data(buffer.prefix(max(0,length)))), cursor.position] as [Any])
    }
    let missing = root + "/absent/target"
    output.append(MediaBoxContent.write(data, to: missing))
    output.append(MediaBoxContent.export(path: path, to: root))
    do {
        try MediaBoxContent.copyItem(atPath: path, toPath: missing)
        output.append("copied")
    } catch let e as CocoaError { output.append(e.code.rawValue) }
    catch { output.append("failed") }
    return output
}

private func gapCache(_ media: MediaBox, _ data: Data, _ method: String) -> [Any] {
    let resource = GapResource()
    let variant = GapVariant()
    let token = resource.id.stringRepresentation
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    var starts = 0
    var outputs: [[Any]] = [[],[]]
    func signal(_ ext: String?, _ sync: Bool) -> Signal<MediaResourceData, NoError> {
        media.customResourceData(id: variant.uniqueId, baseResourceId: token, pathExtension: ext, complete: false, fetch: {
            starts += 1
            return pipe.signal()
        }, keepDuration: .general, attemptSynchronously: sync)
    }
    func observe(_ i: Int) -> Disposable {
        signal(nil,true).start(next: { value in
            outputs[i].append([value.complete, value.size, value.read().map(hex) as Any] as [Any])
        }, completed: { outputs[i].append("done") })
    }
    var reads: [Any] = []
    media.dataQueue.sync {
        let firstWatch = observe(0)
        pipe.putNext(.data(Data(data.prefix(2))))
        let secondWatch = observe(1)
        firstWatch.dispose()
        reads.append(media.hasOpenRepresentationContext(resourceId: token))
        if method == "cancel" {
            secondWatch.dispose()
        } else if method == "file" {
            pipe.putNext(.tempFile(gapTempFile(data)))
        } else {
            let path = directory + "/gap-source"
            try! data.write(to: URL(fileURLWithPath: path))
            pipe.putNext(.temporaryPath(path))
        }
        secondWatch.dispose()
        reads.append(media.hasOpenRepresentationContext(resourceId: token))
    }
    if method != "cancel" {
        let hit = first(signal("png",false))
        let variantHit = first(media.cachedResourceRepresentation(resource, representation: variant, complete: true, fetch: false))
        reads.append([hit.complete, String(hit.storagePath.suffix(4)), hit.isEncrypted, variantHit.read().map(hex) as Any])
    }
    return [starts,outputs] + reads
}

private func gapSignal(_ media: MediaBox, _ resource: GapResource, _ variant: GapVariant, _ custom: Bool,
                       _ pipe: ValuePipe<CachedMediaResourceRepresentationResult>) -> Signal<MediaResourceData, NoError> {
    if custom {
        return media.customResourceData(id: variant.uniqueId, baseResourceId: resource.id.stringRepresentation, pathExtension: nil, complete: false,
            fetch: { pipe.signal() }, keepDuration: .general, attemptSynchronously: true)
    }
    media.fetchCachedResourceRepresentation = { _,_ in pipe.signal() }
    return media.cachedResourceRepresentation(resource, representation: variant, complete: false, attemptSynchronously: true)
}

private func gapRelease(_ op: [Any]) -> [Any] {
    var owner: MediaBox? = MediaBox(basePath: directory + "/release", isMainProcess: false)
    weak var weakOwner = owner
    let queue = owner!.dataQueue
    _ = first(combineLatest(owner!.storageBox.totalSize(), owner!.cacheStorageBox.totalSize()))
    let resource = GapResource(), variant = GapVariant()
    let cache = owner!.cachedRepresentationStoragePath(resource.id, representation: variant)
    let source = directory + "/queued-source"
    try! bytes(op[3] as! String).write(to: URL(fileURLWithPath: source))
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    var updates: [Any] = []
    let watch = gapSignal(owner!, resource, variant, op[4] as! Bool, pipe).start(next: {
        updates.append([$0.complete, $0.size] as [Any])
    }, completed: { updates.append("done") })
    let ready = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
    queue.justDispatch {
        ready.signal()
        gapWait(release)
    }
    gapWait(ready)
    owner = nil
    let retained = weakOwner != nil
    let cancel = op[2] as! Bool
    if cancel { watch.dispose() }
    pipe.putNext(.temporaryPath(source))
    release.signal()
    queue.sync {}
    watch.dispose()
    queue.sync {}
    return [retained, weakOwner != nil, updates, [source,cache].map { FileManager.default.contents(atPath: $0).map(hex) as Any }]
}

private func gapDiscard(_ media: MediaBox, _ data: Data, _ custom: Bool) -> [Any] {
    let resource = GapResource(), variant = GapVariant()
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    let signal = gapSignal(media, resource, variant, custom, pipe)
    let ready = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    let changes = Atomic<[Int64]>(value: [])
    let watch = signal.start(next: { value in _ = changes.modify { $0 + [value.size] } })
    defer { watch.dispose() }
    media.dataQueue.sync {}
    let source = directory + "/discard.bin"
    try! data.write(to: URL(fileURLWithPath: source))
    let temp = gapTempFile(data)
    media.dataQueue.justDispatch {
        ready.signal()
        gapWait(release)
    }
    gapWait(ready)
    pipe.putNext(.temporaryPath(source))
    pipe.putNext(.tempFile(temp))
    pipe.putNext(.data(data))
    media.suspendResourceStorage([resource.id])
    release.signal()
    media.dataQueue.sync {}
    let cache = media.cachedRepresentationStoragePath(resource.id, representation: variant)
    return [changes.swap([]), [source,cache].map { FileManager.default.fileExists(atPath: $0) }]
}

private func gapSuspension(_ media: MediaBox, _ data: Data) -> [Any] {
    let resource = GapResource()
    let id = resource.id
    let peer = PeerId(710)
    let location = MediaResourceStorageLocation(peerId: peer, messageId: MessageId(peerId: peer, namespace: 7, id: 50))
    let params = MediaResourceFetchParameters(tag: nil, info: nil, location: location, contentType: 1, isRandomAccessAllowed: true)
    let range = Int64(1)..<4
    let incomplete = first(media.resourceData(resource, size: 8, in: range, mode: .partial))
    var output: [Any] = [[hex(incomplete.0),incomplete.1] as [Any]]
    media.fetchResource = { _,_,_ in .fail(.generic) }
    output.append(gapResult(media.fetchedResourceData(resource, in: range, parameters: params)))
    output.append(gapResult(media.fetchedResource(resource, parameters: params)))
    media.suspendResourceStorage([id])
    output.append(gapResult(media.fetchedResourceData(resource, in: range, parameters: params)))
    output.append(gapResult(media.resourceRangesStatus(resource)))
    output.append(gapResult(media.resourceData(resource, size: 8, in: range, mode: .partial)))
    media.resumeResourceStorage(id)
    media.fetchResource = { _,_,_ in .single(.dataPart(resourceOffset: 0, data: data, range: 0..<Int64(data.count), complete: true)) }
    let listener = media.resourceData(resource, pathExtension: "dat", option: .complete(waitUntilFetchStatus: true), attemptSynchronously: true)
    let values = Atomic<[String]>(value: [])
    let done = DispatchSemaphore(value: 0)
    let watch = listener.start(next: { value in
        if value.complete { _ = values.modify { $0 + [value.read().map(hex) ?? "missing"] } }
    }, completed: { done.signal() })
    output.append(gapResult(media.fetchedResource(resource, parameters: params, implNext: true)))
    gapWait(done)
    watch.dispose()
    output.append(values.swap([]))
    output.append(gapResult(media.fetchedResourceData(resource, in: range, parameters: params)))
    media.suspendResourceStorage([id])
    output.append(gapResult(media.resourceData(resource, pathExtension: "tmp", attemptSynchronously: true)))
    output.append(media.completedResourceStoragePath(resource, pathExtension: "tmp") as Any)
    return output
}

func mediagapsProbe(_ op: [Any]) -> [Any] {
    if op[1] as! String == "release" { return gapRelease(op) }
    let media = MediaBox(basePath: directory + "/gap-media", isMainProcess: false)
    media.configureEncryption(key: MediaBoxEncryptionKey(id: 92, key: Data(repeating: 18, count: 32))!)
    media.encryptWrites = op[2] as! Bool
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.totalSize())
        _ = first(media.cacheStorageBox.totalSize())
    }
    let data = bytes(op[3] as! String)
    switch op[1] as! String {
    case "context": return gapFileContext(media,data)
    case "cursor": return gapCursor(media,data,op[4] as! [[Int]])
    case "cache": return gapCache(media,data,op[4] as! String)
    case "discard": return gapDiscard(media,data,op[4] as! Bool)
    case "suspend": return gapSuspension(media,data)
    case "transfer":
        let resource = GapResource()
        let id = resource.id
        let source = directory + "/input"
        let destination = directory + "/output"
        let copy = MediaResourceId("second")
        var result: [Any] = [media.encryptWrites,media.encryptionKeyProvider?()?.id as Any,media.fileSizeForId(id)]
        try! data.write(to: URL(fileURLWithPath: source))
        result.append(media.copyResourceData(copy, fromTempPath: source, synchronous: false))
        media.moveResourceData(id, fromTempPath: source)
        media.dataQueue.sync {}
        for sync in [true,false] {
            let window = first(media.resourceData(resource, size: 8, in: 2..<12, attemptSynchronously: sync))
            result.append([hex(window.0),window.1] as [Any])
        }
        let old = media.completedResourcePath(resource)
        let alias = media.completedResourcePath(id: copy, pathExtension: "bin")
        result.append([old.map { MediaBoxContent.isEncrypted(path: $0) } as Any, alias.flatMap { MediaBoxContent.read(path: $0) }.map(hex) as Any])
        media.moveResourceData(id, toTempPath: destination)
        media.dataQueue.sync {}
        result.append([source,destination,media.storePathsForId(id).complete].map { FileManager.default.contents(atPath: $0).map(hex) as Any })
        result.append(media.copyResourceData(id, fromTempPath: source, synchronous: true))
        return result
    default: fatalError("unknown mediagaps action")
    }
}

private struct GapMissingCopy: MediaResourceDataFetchCopyLocalItem {
    func copyTo(url: URL) -> Bool { true }
}

private func gapFileContext(_ media: MediaBox, _ data: Data) -> [Any] {
    let queue = media.dataQueue
    var reads: [Any] = []
    queue.sync {
        let manager = MediaBoxFileManager(queue: queue)
        let complete = media.basePath + "/finished"
        let partial = complete + "_partial"
        let meta = partial + ".meta"
        let context = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil, resourceId: Data("finished".utf8),
            path: complete, partialPath: partial, metaPath: meta)!
        var observer: [Any] = []
        let watch = context.data(range: 20..<30, waitUntilAfterInitialFetch: false) { value in
            observer.append([value.offset,value.size,value.complete] as [Any])
        }
        var outcomes: [String] = []
        func deliver(_ result: MediaResourceDataFetchResult) {
            let d = context.fetchedFullRange(fetch: { _ in .single(result) }, error: { _ in outcomes.append("error") }, completed: { outcomes.append("done") })
            d.dispose()
        }
        deliver(.copyLocalItem(GapMissingCopy()))
        deliver(.dataPart(resourceOffset: 0, data: data, range: 0..<Int64(data.count), complete: true))
        watch.dispose()
        reads.append(outcomes)
        reads.append(observer)
        let stale = media.basePath + "/unlinked"
        try! data.write(to: URL(fileURLWithPath: stale))
        let map = MediaBoxFileMap()
        map.fill(0..<Int64(data.count))
        map.truncate(Int64(data.count))
        map.serialize(manager: manager, to: stale + ".meta")
        let restored = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil, resourceId: Data("restored".utf8),
            path: stale + ".done", partialPath: stale, metaPath: stale + ".meta")!
        let ranges = restored.rangeStatus(next: { set in
            reads.append(set.ranges.map { [$0.lowerBound,$0.upperBound] })
        }, completed: { reads.append("rangeComplete") })
        let recovery = restored.fetchedFullRange(fetch: { _ in .fail(.generic) }, error: { _ in reads.append("error") }, completed: { reads.append("linked") })
        recovery.dispose()
        ranges.dispose()
        reads.append(MediaBoxContent.read(path: stale + ".done").map(hex) as Any)
    }
    return reads
}

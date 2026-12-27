import Foundation
import SwiftSignalKit
import Postbox

private let cacheFixture = MediaBox(basePath: directory + "/cache-probe", isMainProcess: false)
private let cacheFixtureTemp: TempBox = {
    TempBox.initializeShared(basePath: directory + "/cache-temp", processType: "tests", launchSpecificId: 1)
    return TempBox.shared
}()

private final class CacheFixtureResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = nil

    init(_ name: String) {
        id = MediaResourceId(name)
    }

    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct CacheFixtureRepresentation: CachedMediaResourceRepresentation {
    let uniqueId: String
    let keepDuration: CachedMediaRepresentationKeepDuration

    func isEqual(to: CachedMediaResourceRepresentation) -> Bool {
        uniqueId == to.uniqueId && keepDuration == to.keepDuration
    }
}

private func cacheRelative(_ path: String) -> String {
    String(path.dropFirst(cacheFixture.basePath.count + 1))
}

private func cacheRead(_ data: MediaResourceData) -> [Any] {
    [cacheRelative(data.storagePath), data.complete, data.offset, data.size,
        cacheFixture.readContent(data).map { hex($0) as Any } ?? NSNull()]
}

private func cacheObservations(_ signal: Signal<MediaResourceData, NoError>) -> [[Any]] {
    first(Signal<[[Any]], NoError> { subscriber in
        let values = Atomic<[[Any]]>(value: [])
        return signal.start(next: { data in
            _ = values.modify { $0 + [cacheRead(data)] }
        }, completed: {
            subscriber.putNext(values.swap([]))
            subscriber.putCompletion()
        })
    })
}

private func cacheTemporaryFile(_ data: Data) -> TempBoxFile {
    let file = cacheFixtureTemp.tempFile(fileName: "representation")
    try! data.write(to: URL(fileURLWithPath: file.path))
    return file
}

private func cacheCatalog(_ box: StorageBox) -> [String] {
    var names: [String] = []
    var next: Data?
    repeat {
        let page = first(box.enumerateItems(startingWith: next, limit: 2))
        names += page.ids.map { String(decoding: $0, as: UTF8.self) }
        next = page.nextStartId
    } while next != nil
    return names.sorted()
}

private func cachePaths(_ resource: CacheFixtureResource, _ representation: CacheFixtureRepresentation) -> [Any] {
    let media = cacheFixture
    let id = resource.id
    let variant = representation.uniqueId
    let duration = representation.keepDuration
    let paths = media.storePathsForId(id)
    let primaryPaths = [paths.complete, paths.partial, media.resourceStoragePath(resource), media.resourcePath(resource)]
    let representationPaths = [
        media.cachedRepresentationStoragePathForId(id.stringRepresentation, representationId: variant, keepDuration: duration),
        media.cachedRepresentationPathForId(id.stringRepresentation, representationId: variant, keepDuration: duration),
        media.cachedRepresentationStoragePath(id, representation: representation),
        media.cachedRepresentationCompletePath(id, representation: representation),
        media.cachedRepresentationStoragePath(id, keepDuration: duration, representationId: variant),
        media.cachedRepresentationCompletePath(id, keepDuration: duration, representationId: variant),
        media.shortLivedResourceCacheStoragePathPrefix(id), media.shortLivedResourceCachePathPrefix(id)
    ]
    return [(primaryPaths + representationPaths).map(cacheRelative),
        [id.stringRepresentation, id.stringRepresentation + "_partial", id.stringRepresentation + "_partial.meta", id.stringRepresentation + ".jpg"].map { MediaBox.idForFileName(name: $0) }]
}

private func customCacheProbe(_ op: [Any]) -> [Any] {
    let id = op[2] as! String
    let base = op[3] as? String
    let duration: CachedMediaRepresentationKeepDuration = (op[4] as! Bool) ? .shortLived : .general
    let extensionName = op[5] as? String
    let complete = op[6] as! Bool
    let calls = Atomic<Int>(value: 0)
    let instructions = op[7] as? [[String]]
    let fetch: (() -> Signal<CachedMediaResourceRepresentationResult, NoError>)? = instructions.map { instructions in
        {
            _ = calls.modify { $0 + 1 }
            return Signal { subscriber in
                for instruction in instructions {
                    switch instruction[0] {
                    case "data": subscriber.putNext(.data(bytes(instruction[1])))
                    case "reset": subscriber.putNext(.reset)
                    case "done": subscriber.putNext(.done)
                    default: fatalError("unknown custom cache fetch operation")
                    }
                }
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
    }
    let results = cacheObservations(cacheFixture.customResourceData(id: id, baseResourceId: base,
        pathExtension: extensionName, complete: complete, fetch: fetch, keepDuration: duration, attemptSynchronously: true))
    return [calls.swap(0), results]
}

private func cacheUsageProbe(_ op: [Any]) -> [Any] {
    let media = cacheFixture
    let fileManager = FileManager.default
    let known = MediaResourceId("known")
    let draft = MediaResourceId("draft")
    let left = MediaResourceId("left")
    let missing = MediaResourceId("missing")
    let draftPath = media.storePathsForId(draft).partial
    let knownPath = media.storePathsForId(known).complete

    func sizeStats(_ box: StorageBox) -> [String: Int64] {
        let stats = first(box.getAllStats()).total.contentTypes
        return Dictionary(uniqueKeysWithValues: stats.filter { $0.value.size != 0 }.map { (String($0.key), $0.value.size) })
    }

    func isFile(_ path: String) -> Bool {
        var isDirectory = ObjCBool(false)
        return fileManager.fileExists(atPath: media.basePath + "/" + path, isDirectory: &isDirectory)
            && !isDirectory.boolValue
    }

    switch op[1] as! String {
    case "seed-usage":
        media.storeResourceData(known, data: bytes("01020304"), synchronous: true)
        media.storeResourceData(left, data: bytes("aabb"), synchronous: true)
        media.storeResourceData(draft, range: 0..<3, data: bytes("102030"))
        media.storeCachedResourceRepresentation("known", representationId: "thumb", keepDuration: .general, data: bytes("001122"))
        media.storeCachedResourceRepresentation("known", representationId: "wave", keepDuration: .shortLived, data: bytes("3344"))
        media.storeCachedResourceRepresentation("left", representationId: "thumb", keepDuration: .general, data: bytes("aabbccdd"))
        media.dataQueue.sync {}
        let date = Date(timeIntervalSince1970: 1_700_000_100)
        for path in [knownPath, draftPath] {
            try! fileManager.setAttributes([.modificationDate: date], ofItemAtPath: path)
        }
        let animation = media.basePath + "/animation-cache/nested"
        try! fileManager.createDirectory(atPath: animation, withIntermediateDirectories: true)
        try! bytes("0011223344").write(to: URL(fileURLWithPath: animation + "/known:frame"))
        try! bytes("001122334455").write(to: URL(fileURLWithPath: animation + "/left:frame"))
        try! bytes("beef").write(to: URL(fileURLWithPath: media.basePath + "/scratch.mbtmp"))
        media.storageBox.batchAdd(items: [
            (StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), Data("known".utf8), 9, 4),
            (StorageBox.Reference(peerId: 0, messageNamespace: 0, messageId: 0), Data("ghost".utf8), 9, 7)
        ])
        return []
    case "resource-usage":
        let sizes = first(media.collectResourceCacheUsage([known, draft, left, missing]))
        let partialAllocation = media.resourceUsage(id: draft)
        return [media.resourceUsage(id: known), media.fileSizeForId(known), media.resourceUsage(id: missing),
            partialAllocation > 0 && sizes[draft] == partialAllocation && media.fileSizeForId(draft) == partialAllocation,
            media.resourceUsageWithInfo(id: known), media.resourceUsageWithInfo(id: draft), media.resourceUsageWithInfo(id: missing),
            sizes[known] as Any, sizes[left] as Any, sizes[missing] as Any]
    case "all-usage":
        let entries = first(media.collectAllResourceUsage()).filter { isFile($0.path) }
        return entries.sorted { $0.path < $1.path }.map { entry in
            [entry.id as Any, entry.path, entry.path.hasSuffix(".meta") ? (entry.size > 0) as Any : entry.size as Any]
        }
    case "other-usage":
        let all = first(media.collectOtherResourceUsage(excludeIds: [], combinedExcludeIds: []))
        let selection = first(media.collectOtherResourceUsage(excludeIds: [known], combinedExcludeIds: [known]))
        return [all.0 - selection.0, all.2 - selection.2, selection.2, selection.1.filter(isFile).sorted()]
    case "index":
        _ = first(Signal<Bool, NoError> { subscriber in
            media.updateResourceIndex(otherResourceContentType: 5, lowImpact: false) {
                subscriber.putNext(true)
                subscriber.putCompletion()
            }
        })
        return [cacheCatalog(media.storageBox), sizeStats(media.storageBox)]
    default: fatalError("unknown cache usage action")
    }
}

func cacheProbe(_ op: [Any]) -> [Any] {
    let media = cacheFixture
    let action = op[1] as! String
    switch action {
    case "custom": return customCacheProbe(op)
    case "seed-usage", "resource-usage", "all-usage", "other-usage", "index": return cacheUsageProbe(op)
    case "cache-index":
        let entries = cacheCatalog(media.cacheStorageBox).map(cacheRelative)
        return [entries.sorted(), first(media.cacheStorageBox.getAllStats()).total.contentTypes[0]?.size ?? 0]
    default: break
    }

    let resource = CacheFixtureResource(op[2] as! String)
    let variant = CacheFixtureRepresentation(uniqueId: op[3] as! String, keepDuration: (op[4] as! Bool) ? .shortLived : .general)
    switch action {
    case "paths": return cachePaths(resource, variant)
    case "store":
        media.storeCachedResourceRepresentation(resource, representation: variant, data: bytes(op[5] as! String))
        media.dataQueue.sync {}
        return []
    case "store-temp":
        let file = cacheTemporaryFile(bytes(op[5] as! String))
        let path = first(Signal<String, NoError> { subscriber in
            media.storeCachedResourceRepresentation(resource.id.stringRepresentation, representationId: variant.uniqueId,
                keepDuration: variant.keepDuration, tempFile: file) { path in
                subscriber.putNext(path)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        })
        cacheFixtureTemp.dispose(file)
        return [cacheRelative(path), FileManager.default.fileExists(atPath: file.path)]
    case "fetch-temp":
        let calls = Atomic<Int>(value: 0)
        media.fetchCachedResourceRepresentation = { _, _ in
            _ = calls.modify { $0 + 1 }
            return .single(.tempFile(cacheTemporaryFile(bytes(op[5] as! String))))
        }
        defer { media.fetchCachedResourceRepresentation = nil }
        let values = cacheObservations(media.cachedResourceRepresentation(resource, representation: variant,
            pathExtension: op[6] as? String, complete: true, fetch: true, attemptSynchronously: true))
        return [calls.swap(0), values]
    case "read":
        return cacheRead(first(media.cachedResourceRepresentation(resource, representation: variant,
            pathExtension: op[5] as? String, complete: true, fetch: false, attemptSynchronously: true)))
    default: fatalError("unknown cache action")
    }
}

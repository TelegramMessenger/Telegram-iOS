import Darwin
import Foundation
import SwiftSignalKit
@testable import Postbox

private final class MediaChecksResource: MediaResource {
    let id = MediaResourceId("fixture")
    let size: Int64? = nil
    func isEqual(to: MediaResource) -> Bool { id == to.id }
}

private struct MediaChecksRepresentation: CachedMediaResourceRepresentation {
    let uniqueId = "preview"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to: CachedMediaResourceRepresentation) -> Bool { uniqueId == to.uniqueId }
}

private func mediaChecksExpiredExtension(_ media: MediaBox, _ data: Data) -> [Any] {
    let id = MediaResourceId("extension")
    let paths = media.storePathsForId(id)
    var observations: [[Any]] = []
    var completed = false
    media.dataQueue.sync {
        let watch = media.resourceData(id: id, pathExtension: "bin", attemptSynchronously: true).start(next: { value in
            observations.append([value.complete, value.size])
            if observations.count == 1 {
                media.suspendResourceStorage([id])
                media.resumeResourceStorage(id)
                media.storeResourceData(id, data: data, synchronous: true)
            }
        }, completed: { completed = true })
        watch.dispose()
    }
    let alias = paths.complete + ".bin"
    let staleAliasExists = FileManager.default.fileExists(atPath: alias)
    let fresh = first(media.resourceData(id: id, pathExtension: "bin", attemptSynchronously: true))
    return [observations, completed, staleAliasExists, fresh.complete, fresh.read() == data]
}

private func mediaChecksBlockedPartial(_ media: MediaBox, _ data: Data) throws -> [Any] {
    let id = "blocked"
    let paths = media.storePathsForId(MediaResourceId(id))
    let files = FileManager.default
    let unavailable = media.basePath + "/absent/child"
    try files.createSymbolicLink(atPath: paths.partial, withDestinationPath: unavailable)
    media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 27, key: Data(repeating: 27, count: 32)) }
    media.encryptWrites = true
    var sizes: [Int64] = []
    var completed = false
    var content: Data?
    var untouched = false
    try media.dataQueue.queue.sync {
        let stream = ValuePipe<CachedMediaResourceRepresentationResult>()
        let watch = media.customResourceData(id: id, baseResourceId: nil, pathExtension: nil,
            complete: false, fetch: { stream.signal() }, keepDuration: .general, attemptSynchronously: true)
            .start(next: { value in
                sizes.append(value.size)
                if value.complete { content = value.read() }
            }, completed: { completed = true })
        defer { watch.dispose() }
        stream.putNext(.data(data))
        untouched = try files.destinationOfSymbolicLink(atPath: paths.partial) == unavailable
            && !files.fileExists(atPath: paths.complete)
        try files.removeItem(atPath: paths.partial)
        stream.putNext(.data(data))
        stream.putNext(.done)
    }
    return [untouched, sizes, completed, content == data]
}

private func mediaChecksReleasedOwner(_ root: String) -> [Any] {
    var media: MediaBox? = MediaBox(basePath: root, isMainProcess: false)
    weak var owner = media
    let queue = media!.dataQueue
    let resource = MediaChecksResource()
    let representation = MediaChecksRepresentation()
    let id = resource.id
    var subscriptions: [Disposable] = []
    var opened = false
    var cancelled = false
    queue.sync {
        guard let media else { return }
        media.fetchCachedResourceRepresentation = { _, _ in .never() }
        subscriptions = [
            media.keepResource(id: id).start(),
            media.cachedResourceRepresentation(resource, representation: representation,
                complete: false, attemptSynchronously: true).start(),
            media.customResourceData(id: "custom", baseResourceId: id.stringRepresentation, pathExtension: nil,
                complete: false, fetch: { .never() }, keepDuration: .general, attemptSynchronously: true).start()
        ]
        opened = media.hasKeepResourceContext(id) && media.hasOpenRepresentationContext(resourceId: id.stringRepresentation)
        media.suspendResourceStorage([id])
        cancelled = !media.hasOpenRepresentationContext(resourceId: id.stringRepresentation)
    }
    media = nil
    let released = owner == nil
    queue.sync {
        for subscription in subscriptions { subscription.dispose() }
    }
    return [opened, cancelled, released]
}

private func mediaChecksRemovalProgress(_ media: MediaBox, _ data: Data) throws -> [Any] {
    let keepId = MediaResourceId("kept")
    let removeId = MediaResourceId("removed")
    let keptPath = media.storePathsForId(keepId).complete
    let removedPath = media.storePathsForId(removeId).complete
    try data.write(to: URL(fileURLWithPath: keptPath))
    try data.write(to: URL(fileURLWithPath: removedPath))
    let keep = media.keepResource(id: keepId).start()
    defer { keep.dispose() }
    let completed = Atomic<Bool>(value: false)
    let watch = media.removeOtherCachedResources(paths: ["kept", "removed"]).start(completed: { _ = completed.swap(true) })
    defer { watch.dispose() }
    media.dataQueue.sync {}
    var mainQueueDrained = false
    DispatchQueue.main.async { mainQueueDrained = true }
    let deadline = Date().addingTimeInterval(2)
    while !mainQueueDrained && deadline.timeIntervalSinceNow > 0 {
        if !RunLoop.current.run(mode: .default, before: deadline) { break }
    }
    let files = FileManager.default
    return [completed.with { $0 }, mainQueueDrained, files.fileExists(atPath: keptPath), files.fileExists(atPath: removedPath)]
}

private func mediaChecksStorageCleanup(_ root: String) -> [Any] {
    var storage: StorageBox? = StorageBox(logger: StorageBox.Logger(impl: { _ in }), basePath: root, isMainProcess: false)
    weak var owner = storage
    let empty = first(storage!.enumerateItems(startingWith: nil, limit: 2))
    let observed = Atomic<[Int64]>(value: [])
    let watch = storage!.totalSize().start(next: { size in _ = observed.modify { $0 + [size] } })
    _ = first(box.mediaBox.cacheStorageBox.totalSize())
    storage = nil
    watch.dispose()
    _ = first(box.mediaBox.cacheStorageBox.totalSize())
    return [empty.ids.isEmpty, empty.nextStartId == nil, observed.swap([]), owner == nil]
}

private func mediaChecksQueuedFetch(_ media: MediaBox, _ data: Data) -> [Any] {
    let queue = media.dataQueue
    let paths = media.storePathsForId(MediaResourceId("queued-fetch"))
    let events = Atomic<[String]>(value: [])
    let delivered = DispatchSemaphore(value: 0)
    var result = false
    queue.sync {
        var file = MediaBoxFileContextV2Impl(queue: queue, manager: media.dataFileManager,
            storageBox: nil, resourceId: Data("queued-fetch".utf8), path: paths.complete,
            partialPath: paths.partial, metaPath: paths.partial + ".meta")
        let size = Int64(data.count)
        let request = file?.fetched(range: 0..<size, priority: .default, fetch: { _ in
            Signal { subscriber in
                DispatchQueue.global().async {
                    subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0..<size, complete: true))
                    subscriber.putError(.generic)
                    delivered.signal()
                }
                return EmptyDisposable
            }
        }, error: { _ in _ = events.modify { $0 + ["error"] } }, completed: {
            _ = events.modify { $0 + ["complete"] }
        })
        result = delivered.wait(timeout: .now() + 3) == .success
        file = nil
        request?.dispose()
    }
    queue.sync {}
    return [result, events.swap([]), FileManager.default.fileExists(atPath: paths.complete)]
}

private func mediaChecksWrite(_ media: MediaBox, _ paths: ResourceStorePaths, _ data: Data, encrypted: Bool) -> [Any] {
    let queue = media.dataQueue
    let meta = paths.partial + ".meta"
    let encryption = MediaBoxEncryption()
    if encrypted {
        encryption.keyProvider = { MediaBoxEncryptionKey(id: 17, key: Data(repeating: 17, count: 32)) }
        encryption.encryptsWrites = true
    }
    var result: [Any] = []
    queue.sync {
        let manager = media.dataFileManager
        MediaBoxFileMap().serialize(manager: manager, to: meta)
        let file = MediaBoxFileContextV2Impl(queue: queue, manager: manager, storageBox: nil,
            resourceId: Data("uncached".utf8), path: paths.complete, partialPath: paths.partial,
            metaPath: meta, encryption: encryption)
        let size = Int64(data.count)
        let request = file?.fetched(range: 0..<size, priority: .default, fetch: { _ in
            .single(.dataPart(resourceOffset: 0, data: data, range: 0..<size, complete: true))
        }, error: { _ in result.append("error") }, completed: { result.append("complete") })
        request?.dispose()
        result.append((try? MediaBoxFileMap.read(manager: manager, path: meta).sum) ?? -1)
        result.append(FileManager.default.fileExists(atPath: paths.complete))
    }
    return result
}

private func mediaChecksNonseekablePartial(_ media: MediaBox, _ data: Data) -> [Any] {
    let paths = media.storePathsForId(MediaResourceId("nonseekable"))
    guard mkfifo(paths.partial, S_IRUSR | S_IWUSR) == 0 else { return ["could not create FIFO"] }
    let reader = open(paths.partial, O_RDONLY | O_NONBLOCK)
    guard reader >= 0 else { return ["could not open FIFO reader"] }
    defer { close(reader) }
    let writer = open(paths.partial, O_WRONLY | O_NONBLOCK)
    guard writer >= 0 else { return ["could not open FIFO writer"] }
    defer { close(writer) }
    let map = paths.partial + ".meta"
    let raw = MediaBoxPartialFile.internal_extractPartialData(manager: MediaBoxFileManager(queue: nil),
        path: paths.partial, metaPath: map, range: 0..<Int64(data.count), isEncryptionConfigured: true)
    return [raw == nil] + mediaChecksWrite(media, paths, data, encrypted: false)
}

private func mediaChecksShortWrite(_ media: MediaBox) -> [Any] {
    var previousLimit = rlimit()
    guard getrlimit(RLIMIT_FSIZE, &previousLimit) == 0 else { return ["could not read file size limit"] }
    let previousHandler = signal(SIGXFSZ, SIG_IGN)
    defer { _ = signal(SIGXFSZ, previousHandler) }
    var limit = previousLimit
    let capacity = 4 * 1024 * 1024
    limit.rlim_cur = rlim_t(capacity)
    guard setrlimit(RLIMIT_FSIZE, &limit) == 0 else { return ["could not set file size limit"] }
    defer { setrlimit(RLIMIT_FSIZE, &previousLimit) }
    let payload = Data(repeating: 0x5c, count: capacity + 1)
    let plain = media.storePathsForId(MediaResourceId("plain-write"))
    let encrypted = media.storePathsForId(MediaResourceId("encrypted-write"))
    return [mediaChecksWrite(media, plain, payload, encrypted: false),
        mediaChecksWrite(media, encrypted, payload, encrypted: true)]
}

private func mediaChecksVanishedMigrationFile(_ media: MediaBox, _ data: Data) throws -> [Any] {
    let path = media.storePathsForId(MediaResourceId("vanished")).complete
    try data.write(to: URL(fileURLWithPath: path))
    media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 31, key: Data(repeating: 31, count: 32)) }
    media.encryptWrites = true
    let initial = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = initial }
    let removed = Atomic<Bool>(value: false)
    MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
    MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
        let entry = initial.readDirectoryEntry(handle)
        if entry == nil && !removed.with({ $0 }) {
            _ = removed.swap(unlink(path) == 0)
            errno = 0
        }
        return entry
    }
    let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
        media.migrateExistingFilesToEncryption { result in
            subscriber.putNext(result)
            subscriber.putCompletion()
        }
        return EmptyDisposable
    })
    return [removed.with { $0 }, result.encrypted, result.failed, result.deferred]
}

func mediaChecks(_ op: [Any], _ directory: String) -> [Any] {
    let mode = op[1] as! String
    let data = bytes(op[2] as! String)
    let root = directory + "/media-checks-" + mode
    if mode == "capacity" { return try! mediaChecksCapacity(root, data) }
    if mode == "released-owner" { return mediaChecksReleasedOwner(root) }
    if mode == "storage-cleanup" { return mediaChecksStorageCleanup(root) }
    let media = MediaBox(basePath: root, isMainProcess: false)
    defer {
        media.dataQueue.sync {}
        _ = first(media.storageBox.totalSize())
        _ = first(media.cacheStorageBox.totalSize())
    }
    do {
        switch mode {
        case "expired-extension": return mediaChecksExpiredExtension(media, data)
        case "blocked-partial": return try mediaChecksBlockedPartial(media, data)
        case "removal-progress": return try mediaChecksRemovalProgress(media, data)
        case "queued-fetch": return mediaChecksQueuedFetch(media, data)
        case "nonseekable-partial": return mediaChecksNonseekablePartial(media, data)
        case "lookup-vanish", "lookup-block": return try mediaChecksLookup(media, root, data, mode == "lookup-vanish")
        case "short-write": return mediaChecksShortWrite(media)
        case "vanished-migration-file": return try mediaChecksVanishedMigrationFile(media, data)
        default: return ["unknown media check"]
        }
    } catch {
        return [String(describing: error)]
    }
}

private func mediaChecksLookup(_ media: MediaBox, _ root: String, _ data: Data, _ vanish: Bool) throws -> [Any] {
    let files = FileManager.default
    let cache = root + "/cache"
    try files.createDirectory(atPath: cache, withIntermediateDirectories: true)
    let name = "migration-lookup-fixture-long-name"
    let path = cache + "/" + name
    try data.write(to: URL(fileURLWithPath: path))
    try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1000)], ofItemAtPath: path)
    media.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 31, key: Data(repeating: 31, count: 32)) }
    media.encryptWrites = true
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.isLocalVolume = { _ in true }
    MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in true }
    MediaBox.migrationEnvironment.clock = { (4_000_000_000_000_000_000, 0) }
    var touched = false
    var blocked = false
    defer { if blocked { precondition(chmod(cache, 0o700) == 0) } }
    MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
        if blocked {
            precondition(chmod(cache, 0o700) == 0)
            blocked = false
        }
        let entry = saved.readDirectoryEntry(handle)
        if !touched && entry?.pointee.d_namlen == UInt16(name.utf8.count) {
            touched = true
            if vanish {
                precondition(unlink(path) == 0)
            } else {
                precondition(chmod(cache, 0o600) == 0)
                blocked = true
            }
        }
        return entry
    }
    func run() -> [Any] {
        let result = first(Signal<MediaBoxEncryptionMigrationResult, NoError> { subscriber in
            media.migrateExistingFilesToEncryption { result in
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        })
        return [result.encrypted, result.failed, result.deferred, files.fileExists(atPath: root + "/" + MediaBoxEncryption.migrationMarkerName)]
    }
    let before = run()
    let original = files.contents(atPath: path).map(hex)
    MediaBox.migrationEnvironment.readDirectoryEntry = saved.readDirectoryEntry
    let retry = run()
    return [touched, before, original as Any, retry, MediaBoxContent.read(path: path).map(hex) as Any]
}

private func mediaChecksCapacity(_ root: String, _ data: Data) throws -> [Any] {
    let files = FileManager.default
    try files.createDirectory(atPath: root, withIntermediateDirectories: true)
    let source = root + "/source", full = root + "/full", sparse = root + "/partial", meta = source + ".meta"
    let payload = Data(repeating: 0x53, count: 8192)
    try payload.write(to: URL(fileURLWithPath: source))
    try data.write(to: URL(fileURLWithPath: full))
    let manager = MediaBoxFileManager(queue: nil)
    MediaBoxFileMap().serialize(manager: manager, to: meta)
    let storage = MediaBoxEncryption()
    storage.keyProvider = { MediaBoxEncryptionKey(id: 31, key: Data(repeating: 31, count: 32)) }
    let cipher = storage.cipher()!
    var observed: [Any] = []
    var saved = rlimit()
    precondition(getrlimit(RLIMIT_FSIZE, &saved) == 0)
    do {
        let handler = signal(SIGXFSZ, SIG_IGN)
        defer { _ = signal(SIGXFSZ, handler) }
        var limit = saved
        limit.rlim_cur = 4096
        precondition(setrlimit(RLIMIT_FSIZE, &limit) == 0)
        defer { precondition(setrlimit(RLIMIT_FSIZE, &saved) == 0) }
        observed.append(storage.encryptFile(from: source, to: full, cipher: cipher))
        observed.append(MediaBox.encryptPartialFile(from: source, metaPath: meta, to: sparse, cipher: cipher))
    }
    observed.append(files.contents(atPath: full).map(hex) as Any)
    observed.append(files.contents(atPath: source) == payload)
    observed.append(try files.contentsOfDirectory(atPath: root).sorted())
    observed.append(storage.encryptFile(from: source, to: full, cipher: cipher))
    observed.append(MediaBox.encryptPartialFile(from: source, metaPath: meta, to: sparse, cipher: cipher))
    if case let .reader(reader) = storage.openReader(path: full) {
        observed.append(reader.readAll() == payload)
    }
    if case let .reader(reader) = storage.openReader(path: sparse) {
        observed.append(reader.contentSize)
    }
    return observed
}

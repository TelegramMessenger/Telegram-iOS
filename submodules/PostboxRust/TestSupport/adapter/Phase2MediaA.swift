import Foundation
import CommonCrypto
@testable import Postbox
import SwiftSignalKit

private final class P2AResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = nil
    init(_ id: String) { self.id = MediaResourceId(id) }
    var streamable: Bool { return false }
    var headerSize: Int32 { return 0 }
    func isEqual(to other: MediaResource) -> Bool { return self.id == other.id }
}

private struct P2AThumbRepresentation: CachedMediaResourceRepresentation {
    let uniqueId = "thumbnail"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to other: CachedMediaResourceRepresentation) -> Bool { return self.uniqueId == other.uniqueId }
}

private struct P2APreviewRepresentation: CachedMediaResourceRepresentation {
    let uniqueId = "preview"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to other: CachedMediaResourceRepresentation) -> Bool { return self.uniqueId == other.uniqueId }
}

private func p2aTempDir(_ tag: String) -> String {
    let path = directory + "/p2a-\(tag)-\(UUID().uuidString)"
    try! FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
    return path
}

private func p2aInitTempBox(_ root: String) {
    TempBox.initializeShared(basePath: root + "/tempbox", processType: "p2a", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
}

private func p2aSettle(_ mediaBox: MediaBox) {
    mediaBox.dataQueue.sync {}
    for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
        let semaphore = DispatchSemaphore(value: 0)
        let disposable = storageBox.get(ids: []).start(completed: { semaphore.signal() })
        _ = semaphore.wait(timeout: .now() + 10.0)
        disposable.dispose()
    }
}

private func p2aExists(_ path: String) -> Bool {
    var info = stat()
    return lstat(path, &info) == 0
}

private func p2aSetAge(_ path: String, seconds: Int) {
    let time = Int(Date().timeIntervalSince1970) - seconds
    var times = [timeval(tv_sec: time, tv_usec: 0), timeval(tv_sec: time, tv_usec: 0)]
    precondition(lutimes(path, &times) == 0)
}

private func p2aPayload(_ count: Int, seed: UInt32 = 1) -> Data {
    var state = seed
    var result = Data(count: count)
    result.withUnsafeMutableBytes { bytes in
        let pointer = bytes.bindMemory(to: UInt8.self)
        for i in 0 ..< count {
            state = state &* 1664525 &+ 1013904223
            pointer[i] = UInt8(truncatingIfNeeded: state >> 24)
        }
    }
    return result
}

private func p2aKey(_ id: UInt32, _ seed: UInt8) -> MediaBoxEncryptionKey {
    return MediaBoxEncryptionKey(id: id, key: Data((0 ..< 32).map { UInt8(truncatingIfNeeded: Int($0) * 7 + Int(seed)) }))!
}

private let p2aMigKey = MediaBoxEncryptionKey(id: 5, key: Data((0 ..< 32).map { UInt8($0 * 3 + 1) }))!

private func p2aHasHeader(_ path: String) -> Bool {
    guard let data = FileManager.default.contents(atPath: path), data.count >= 8 else { return false }
    return data.prefix(8) == Data("TGMBENC1".utf8)
}

private func p2aInode(_ path: String) -> ino_t? {
    var info = stat()
    guard lstat(path, &info) == 0 else { return nil }
    return info.st_ino
}

private func p2aWaitUntil(timeout: TimeInterval = 5.0, _ condition: () -> Bool) {
    let deadline = Date().addingTimeInterval(timeout)
    while !condition() && Date() < deadline {
        Thread.sleep(forTimeInterval: 0.01)
    }
}

private func p2aWaitNextSecond() {
    let now = Date().timeIntervalSince1970
    usleep(useconds_t((floor(now) + 1.0 - now) * 1_000_000) + 20_000)
}

private func p2aCompleteData(_ mediaBox: MediaBox, _ id: MediaResourceId) -> MediaResourceData? {
    var result: MediaResourceData?
    let semaphore = DispatchSemaphore(value: 0)
    let disposable = mediaBox.resourceData(id: id).start(next: { value in
        if value.complete {
            result = value
            semaphore.signal()
        }
    })
    _ = semaphore.wait(timeout: .now() + 5.0)
    disposable.dispose()
    return result
}

private func p2aRangeRead(_ mediaBox: MediaBox, _ id: MediaResourceId, _ range: Range<Int64>, synchronous: Bool) -> (Data, Bool)? {
    var result: (Data, Bool)?
    let semaphore = DispatchSemaphore(value: 0)
    let disposable = mediaBox.resourceData(id: id, size: 0, in: range, mode: .partial, notifyAboutIncomplete: true, attemptSynchronously: synchronous).start(next: { value in
        if result == nil {
            result = value
            semaphore.signal()
        }
    })
    _ = semaphore.wait(timeout: .now() + 5.0)
    disposable.dispose()
    return result
}

private func p2aReferenceKeystreamXor(key: [UInt8], iv: [UInt8], data: Data, offset: Int64) -> Data {
    var result = data
    let firstBlock = offset / 16
    let lastBlock = (offset + Int64(data.count) + 15) / 16
    var stream = [UInt8]()
    for block in firstBlock ..< lastBlock {
        let counter = MediaBoxFileKeystream.counter(iv: iv, blockIndex: block)
        var output = [UInt8](repeating: 0, count: 16 + kCCBlockSizeAES128)
        var moved = 0
        let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode), key, key.count, nil, counter, 16, &output, output.count, &moved)
        precondition(status == CCCryptorStatus(kCCSuccess))
        stream.append(contentsOf: output[0 ..< 16])
    }
    let skip = Int(offset - firstBlock * 16)
    for i in 0 ..< result.count {
        result[i] ^= stream[skip + i]
    }
    return result
}

private final class P2AContextHarness {
    let queue = Queue(name: "p2a.ContextHarness")
    let manager: MediaBoxFileManager
    var context: MediaBoxFileContextV2Impl!
    let fullPath: String
    let partialPath: String
    let metaPath: String

    init(basePath: String, encryption: MediaBoxEncryption? = nil) {
        self.fullPath = basePath + "/resource"
        self.partialPath = basePath + "/resource_partial"
        self.metaPath = basePath + "/resource_partial.meta"
        self.manager = MediaBoxFileManager(queue: self.queue)
        self.queue.sync {
            if let encryption = encryption {
                self.context = MediaBoxFileContextV2Impl(
                    queue: self.queue,
                    manager: self.manager,
                    storageBox: nil,
                    resourceId: Data("resource".utf8),
                    path: self.fullPath,
                    partialPath: self.partialPath,
                    metaPath: self.metaPath,
                    encryption: encryption
                )
            } else {
                self.context = MediaBoxFileContextV2Impl(
                    queue: self.queue,
                    manager: self.manager,
                    storageBox: nil,
                    resourceId: Data("resource".utf8),
                    path: self.fullPath,
                    partialPath: self.partialPath,
                    metaPath: self.metaPath
                )
            }
        }
        precondition(self.context != nil)
    }

    func close() {
        self.queue.sync { self.context = nil }
    }

    func fetch(range: Range<Int64>, results: [MediaResourceDataFetchResult], completeSignal: Bool = false, timeout: Double = 5.0) -> String {
        let semaphore = DispatchSemaphore(value: 0)
        var outcome = "hung"
        var disposable: Disposable?
        self.queue.sync {
            disposable = self.context.fetched(range: range, priority: .default, fetch: { _ in
                return Signal { subscriber in
                    for item in results {
                        subscriber.putNext(item)
                    }
                    if completeSignal {
                        subscriber.putCompletion()
                    }
                    return EmptyDisposable
                }
            }, error: { _ in
                outcome = "failed"
                semaphore.signal()
            }, completed: {
                outcome = "completed"
                semaphore.signal()
            })
        }
        _ = semaphore.wait(timeout: .now() + timeout)
        self.queue.sync { disposable?.dispose() }
        return outcome
    }

    func data(range: Range<Int64>) -> MediaResourceData? {
        var result: MediaResourceData?
        self.queue.sync {
            let disposable = self.context.data(range: range, waitUntilAfterInitialFetch: false, next: { result = $0 })
            disposable.dispose()
        }
        return result
    }
}

private func p2aV2MovedTempFile() -> [Any] {
    let root = p2aTempDir("v2temp")
    p2aInitTempBox(root)
    let harness = P2AContextHarness(basePath: root)
    defer { harness.close() }
    let payload = Data(repeating: 0x22, count: 20)
    let tempFile = TempBox.shared.tempFile(fileName: "download.bin")
    precondition(FileManager.default.createFile(atPath: tempFile.path, contents: payload))
    let outcome = harness.fetch(range: 0 ..< 20, results: [.moveTempFile(file: tempFile)], completeSignal: true)
    let matched = (try? Data(contentsOf: URL(fileURLWithPath: harness.fullPath))) == payload
    return [outcome, matched]
}

private func p2aV2MovedRangeStatusLocal() -> [Any] {
    let root = p2aTempDir("v2status")
    p2aInitTempBox(root)
    let harness = P2AContextHarness(basePath: root)
    defer { harness.close() }
    let payload = Data(repeating: 0x33, count: 20)
    let source = root + "/download.tmp"
    precondition(FileManager.default.createFile(atPath: source, contents: payload))
    var lastRanges: [[Int64]] = []
    var lastStatus = "none"
    let rangeDone = DispatchSemaphore(value: 0)
    var rangeDisp: Disposable?
    var statusDisp: Disposable?
    harness.queue.sync {
        rangeDisp = harness.context.rangeStatus(next: { set in
            lastRanges = set.ranges.map { [$0.lowerBound, $0.upperBound] }
        }, completed: {
            rangeDone.signal()
        })
        statusDisp = harness.context.status(next: { status in
            switch status {
            case .Local: lastStatus = "local"
            case .Remote: lastStatus = "remote"
            case .Fetching: lastStatus = "fetching"
            case .Paused: lastStatus = "paused"
            }
        }, completed: {}, size: 20)
    }
    _ = harness.fetch(range: 0 ..< 20, results: [.moveLocalFile(path: source)], completeSignal: true)
    let completed = rangeDone.wait(timeout: .now() + 5.0) == .success
    harness.queue.sync {
        rangeDisp?.dispose()
        statusDisp?.dispose()
    }
    return [completed, lastRanges, lastStatus]
}

private func p2aV2MovedTrailingSizeNoMeta() -> [Any] {
    let root = p2aTempDir("v2trail")
    p2aInitTempBox(root)
    let harness = P2AContextHarness(basePath: root)
    defer { harness.close() }
    let payload = Data(repeating: 0x55, count: 20)
    let source = root + "/download.tmp"
    precondition(FileManager.default.createFile(atPath: source, contents: payload))
    let outcome = harness.fetch(range: 0 ..< 20, results: [.moveLocalFile(path: source), .resourceSizeUpdated(20)], completeSignal: true)
    return [outcome, FileManager.default.fileExists(atPath: harness.fullPath), FileManager.default.fileExists(atPath: harness.metaPath)]
}

private func p2aV2FailedMoveError() -> [Any] {
    let root = p2aTempDir("v2fail")
    p2aInitTempBox(root)
    let harness = P2AContextHarness(basePath: root)
    defer { harness.close() }
    let outcome = harness.fetch(range: 0 ..< 20, results: [.moveLocalFile(path: root + "/does-not-exist.tmp")], completeSignal: true)
    return [outcome, FileManager.default.fileExists(atPath: harness.fullPath)]
}

private let p2aDay = 24 * 60 * 60

private func p2aLeaveCancelled(_ basePath: String, _ id: String) {
    precondition(FileManager.default.createFile(atPath: basePath + "/" + id + "_partial", contents: nil))
    MediaBoxFileMap().serialize(manager: MediaBoxFileManager(queue: nil), to: basePath + "/" + id + "_partial.meta")
    precondition(p2aExists(basePath + "/" + id + "_partial.meta"))
}

private func p2aRunStaleCleanup(_ mediaBox: MediaBox) -> Int {
    let semaphore = DispatchSemaphore(value: 0)
    var removed = -1
    mediaBox.removeStaleEmptyPartialFiles(olderThan: Int(Date().timeIntervalSince1970) - p2aDay, completion: { count in
        removed = count
        semaphore.signal()
    })
    precondition(semaphore.wait(timeout: .now() + 20.0) == .success)
    return removed
}

private func p2aStaleEmptyNextToComplete() -> [Any] {
    let root = p2aTempDir("stale1")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    precondition(FileManager.default.createFile(atPath: basePath + "/done", contents: Data(repeating: 1, count: 100)))
    p2aSetAge(basePath + "/done", seconds: 2 * p2aDay)
    precondition(FileManager.default.createFile(atPath: basePath + "/done_partial", contents: nil))
    precondition(FileManager.default.createFile(atPath: basePath + "/done_partial.meta", contents: Data(count: 20)))
    p2aSetAge(basePath + "/done_partial", seconds: 2 * p2aDay)
    p2aSetAge(basePath + "/done_partial.meta", seconds: 2 * p2aDay)
    let removed = p2aRunStaleCleanup(mediaBox)
    return [
        removed,
        p2aExists(basePath + "/done"),
        fileSize(basePath + "/done") ?? -1,
        p2aExists(basePath + "/done_partial"),
        p2aExists(basePath + "/done_partial.meta")
    ]
}

private func p2aStaleManyLeftovers() -> [Any] {
    let root = p2aTempDir("stale2")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    for i in 0 ..< 300 {
        let p = basePath + "/bulk-\(i)_partial"
        precondition(FileManager.default.createFile(atPath: p, contents: nil))
        precondition(FileManager.default.createFile(atPath: p + ".meta", contents: Data(count: 20)))
        p2aSetAge(p, seconds: 2 * p2aDay)
        p2aSetAge(p + ".meta", seconds: 2 * p2aDay)
    }
    let removed = p2aRunStaleCleanup(mediaBox)
    let remaining = ((try? FileManager.default.contentsOfDirectory(atPath: basePath)) ?? []).filter { $0.hasPrefix("bulk-") }.count
    let second = p2aRunStaleCleanup(mediaBox)
    return [removed, remaining, second]
}

private func p2aStaleSweepYieldsBetweenBatches() -> [Any] {
    let root = p2aTempDir("stale3")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    let total = 2_000
    for i in 0 ..< total {
        let p = basePath + "/yield-\(i)_partial"
        precondition(FileManager.default.createFile(atPath: p, contents: nil))
        precondition(FileManager.default.createFile(atPath: p + ".meta", contents: Data(count: 20)))
        p2aSetAge(p, seconds: 2 * p2aDay)
        p2aSetAge(p + ".meta", seconds: 2 * p2aDay)
    }
    let countRemaining: () -> Int = {
        return ((try? FileManager.default.contentsOfDirectory(atPath: basePath)) ?? []).filter { $0.hasPrefix("yield-") && $0.hasSuffix("_partial") }.count
    }
    let blocker = DispatchSemaphore(value: 0)
    mediaBox.dataQueue.justDispatch { blocker.wait() }
    let done = DispatchSemaphore(value: 0)
    var removed = -1
    mediaBox.removeStaleEmptyPartialFiles(olderThan: Int(Date().timeIntervalSince1970) - p2aDay, completion: { count in
        removed = count
        done.signal()
    })
    Thread.sleep(forTimeInterval: 2.0)
    var remainingWhenOtherWorkRan = -1
    mediaBox.dataQueue.justDispatch {
        remainingWhenOtherWorkRan = countRemaining()
    }
    blocker.signal()
    let finished = done.wait(timeout: .now() + 25.0) == .success
    return [finished, removed, remainingWhenOtherWorkRan < total, remainingWhenOtherWorkRan > 0, countRemaining()]
}

private func p2aStaleRecentEmptyKept() -> [Any] {
    let root = p2aTempDir("stale4")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    p2aLeaveCancelled(basePath, "recent")
    p2aSetAge(basePath + "/recent_partial", seconds: 3600)
    p2aSetAge(basePath + "/recent_partial.meta", seconds: 3600)
    let removed = p2aRunStaleCleanup(mediaBox)
    return [removed, p2aExists(basePath + "/recent_partial"), p2aExists(basePath + "/recent_partial.meta")]
}

private func p2aStaleOldWithDataKept() -> [Any] {
    let root = p2aTempDir("stale5")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    precondition(FileManager.default.createFile(atPath: basePath + "/started_partial", contents: Data(repeating: 1, count: 1)))
    precondition(FileManager.default.createFile(atPath: basePath + "/started_partial.meta", contents: Data(count: 20)))
    p2aSetAge(basePath + "/started_partial", seconds: 2 * p2aDay)
    p2aSetAge(basePath + "/started_partial.meta", seconds: 2 * p2aDay)
    let removed = p2aRunStaleCleanup(mediaBox)
    return [removed, p2aExists(basePath + "/started_partial"), p2aExists(basePath + "/started_partial.meta")]
}

private func p2aStaleActiveDownloadCancel() -> [Any] {
    let root = p2aTempDir("stale6")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    p2aLeaveCancelled(basePath, "active")
    p2aSetAge(basePath + "/active_partial", seconds: 2 * p2aDay)
    p2aSetAge(basePath + "/active_partial.meta", seconds: 2 * p2aDay)
    let disposable = mediaBox.fetchedResource(P2AResource("active"), parameters: nil).start()
    mediaBox.dataQueue.sync {}
    let existsDuringFetch = p2aExists(basePath + "/active_partial")
    p2aSetAge(basePath + "/active_partial", seconds: 2 * p2aDay)
    p2aSetAge(basePath + "/active_partial.meta", seconds: 2 * p2aDay)
    let removedWhileActive = p2aRunStaleCleanup(mediaBox)
    let keptPartial = p2aExists(basePath + "/active_partial")
    let keptMeta = p2aExists(basePath + "/active_partial.meta")
    disposable.dispose()
    mediaBox.dataQueue.sync {}
    let removedAfterCancel = p2aRunStaleCleanup(mediaBox)
    return [
        existsDuringFetch,
        removedWhileActive,
        keptPartial,
        keptMeta,
        removedAfterCancel,
        p2aExists(basePath + "/active_partial"),
        p2aExists(basePath + "/active_partial.meta")
    ]
}

private func p2aStaleSymlinksDirsKept() -> [Any] {
    let root = p2aTempDir("stale7")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    precondition(FileManager.default.createFile(atPath: basePath + "/target", contents: nil))
    precondition(symlink(basePath + "/target", basePath + "/linked_partial") == 0)
    try! FileManager.default.createDirectory(atPath: basePath + "/folder_partial", withIntermediateDirectories: true)
    for name in ["target", "linked_partial", "folder_partial"] {
        p2aSetAge(basePath + "/" + name, seconds: 2 * p2aDay)
    }
    let removed = p2aRunStaleCleanup(mediaBox)
    return [removed, p2aExists(basePath + "/linked_partial"), p2aExists(basePath + "/folder_partial"), p2aExists(basePath + "/target")]
}

private func p2aStaleRemovedDownloadsAgain() -> [Any] {
    let root = p2aTempDir("stale8")
    p2aInitTempBox(root)
    let basePath = root + "/media"
    let mediaBox = MediaBox(basePath: basePath, isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    p2aLeaveCancelled(basePath, "again")
    p2aSetAge(basePath + "/again_partial", seconds: 2 * p2aDay)
    p2aSetAge(basePath + "/again_partial.meta", seconds: 2 * p2aDay)
    let removed = p2aRunStaleCleanup(mediaBox)
    let disposable = mediaBox.fetchedResource(P2AResource("again"), parameters: nil).start()
    mediaBox.dataQueue.sync {}
    let recreatedMeta = p2aExists(basePath + "/again_partial.meta")
    disposable.dispose()
    mediaBox.dataQueue.sync {}
    return [removed, recreatedMeta]
}

private final class P2ASuspensionEnv {
    let dir: URL
    let mediaBox: MediaBox
    let secret = P2AResource("private-file")
    let ordinary = P2AResource("ordinary-file")
    let representation = P2AThumbRepresentation()

    init(_ tag: String) {
        let root = p2aTempDir(tag)
        self.dir = URL(fileURLWithPath: root + "/media")
        self.mediaBox = MediaBox(basePath: self.dir.path, isMainProcess: true)
    }

    func tearDown() {
        p2aSettle(self.mediaBox)
    }

    func file(_ resource: P2AResource) -> URL {
        return self.dir.appendingPathComponent(resource.id.stringRepresentation)
    }

    func cache(_ resource: P2AResource, partial: Bool = false) -> URL {
        return self.dir.appendingPathComponent("cache/" + resource.id.stringRepresentation + (partial ? "_partial" : "") + ":thumbnail")
    }

    func link(_ resource: P2AResource, _ ext: String) -> URL {
        return self.dir.appendingPathComponent(resource.id.stringRepresentation + "." + ext)
    }

    var journal: URL {
        return self.dir.appendingPathComponent(".purge-journal/pending")
    }

    func blockedQueue(_ body: () -> Void) {
        let started = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        self.mediaBox.dataQueue.async { started.signal(); _ = unblock.wait(timeout: .now() + 5) }
        precondition(started.wait(timeout: .now() + 5) == .success)
        body()
        unblock.signal()
        self.mediaBox.dataQueue.sync {}
    }

    func purge(_ ids: [MediaResourceId], scanDirectories: Bool = false, in box: MediaBox? = nil) {
        let sem = DispatchSemaphore(value: 0)
        (box ?? self.mediaBox).purgeResourceStorage(ids, scanDirectories: scanDirectories, completion: { sem.signal() })
        precondition(sem.wait(timeout: .now() + 5) == .success)
    }

    @discardableResult
    func seed(_ resource: P2AResource, tracked: Bool = true) -> [URL] {
        let name = resource.id.stringRepresentation
        if tracked {
            self.mediaBox.trackResourceStorage(resource.id)
        }
        self.mediaBox.storeResourceData(resource.id, data: Data(name.utf8), synchronous: true)
        _ = self.mediaBox.completedResourcePath(id: resource.id, pathExtension: "jpg")
        self.mediaBox.storeCachedResourceRepresentation(resource, representation: self.representation, data: Data("thumbnail".utf8))
        self.mediaBox.storeCachedResourceRepresentation(name, representationId: "blur", keepDuration: .shortLived, data: Data("blur".utf8))
        self.mediaBox.dataQueue.sync {}
        let linked = self.mediaBox.cachedResourceRepresentation(resource, representation: self.representation, pathExtension: "png", complete: true, attemptSynchronously: true).start()
        self.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in .single(.data(Data("preview".utf8))) }))
        let preview = self.mediaBox.cachedResourceRepresentation(resource, representation: P2APreviewRepresentation(), complete: false, attemptSynchronously: true).start()
        self.mediaBox.dataQueue.sync {}
        self.mediaBox.dataQueue.sync {}
        linked.dispose()
        preview.dispose()
        self.mediaBox.dataQueue.sync {}
        try! Data(name.utf8).write(to: self.dir.appendingPathComponent(name + "_partial"))
        try! Data(name.utf8).write(to: self.dir.appendingPathComponent(name + "_partial.meta"))
        let files = [
            self.file(resource),
            self.link(resource, "jpg"),
            self.dir.appendingPathComponent(name + "_partial"),
            self.dir.appendingPathComponent(name + "_partial.meta"),
            self.cache(resource),
            self.dir.appendingPathComponent("cache/" + name + ":thumbnail.png"),
            self.dir.appendingPathComponent("cache/" + name + "_partial:preview"),
            self.dir.appendingPathComponent("short-cache/" + name + ":blur")
        ]
        for url in files {
            precondition(FileManager.default.fileExists(atPath: url.path))
        }
        return files
    }

    func journalLines() -> [[Any]] {
        guard let text = try? String(contentsOf: self.journal, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [Any] }
    }

    func journalNames() -> Set<String> {
        return Set(self.journalLines().compactMap { $0.first as? String })
    }

    func rewriteJournal(_ transform: ([Any]) -> [Any]) {
        var output = ""
        for fields in self.journalLines() {
            let encoded = try! JSONSerialization.data(withJSONObject: transform(fields))
            output += String(decoding: encoded, as: UTF8.self) + "\n"
        }
        try! output.write(to: self.journal, atomically: true, encoding: .utf8)
    }

    func simulateCrash() {
        guard let text = try? String(contentsOf: self.journal, encoding: .utf8) else { return }
        try! text.replacingOccurrences(of: ",\(getpid()),", with: ",999999,").write(to: self.journal, atomically: true, encoding: .utf8)
    }

    func relaunchAndWait(until files: [URL]) {
        var relaunched: MediaBox? = MediaBox(basePath: self.dir.path, isMainProcess: true)
        p2aWaitUntil { !files.contains { FileManager.default.fileExists(atPath: $0.path) } }
        if let box = relaunched { p2aSettle(box) }
        relaunched = nil
    }
}

private func p2aSuspResumeNoRevive() -> [Any] {
    let env = P2ASuspensionEnv("s1")
    defer { env.tearDown() }
    env.blockedQueue {
        env.mediaBox.storeResourceData(env.secret.id, data: Data("stale-original".utf8))
        env.mediaBox.storeCachedResourceRepresentation(env.secret, representation: env.representation, data: Data("stale-cache".utf8))
        env.mediaBox.suspendResourceStorage([env.secret.id])
        env.mediaBox.resumeResourceStorage(env.secret.id)
    }
    let staleOrig = FileManager.default.fileExists(atPath: env.file(env.secret).path)
    let staleCache = FileManager.default.fileExists(atPath: env.cache(env.secret).path)
    env.mediaBox.storeResourceData(env.secret.id, data: Data("authorized".utf8), synchronous: true)
    env.mediaBox.storeCachedResourceRepresentation(env.secret, representation: env.representation, data: Data("fresh".utf8))
    env.mediaBox.dataQueue.sync {}
    let orig = (try? String(contentsOf: env.file(env.secret), encoding: .utf8)) ?? ""
    let cache = (try? String(contentsOf: env.cache(env.secret), encoding: .utf8)) ?? ""
    return [staleOrig, staleCache, orig, cache]
}

private func p2aSuspUnrelatedWriteCopy() -> [Any] {
    let env = P2ASuspensionEnv("s2")
    defer { env.tearDown() }
    env.mediaBox.suspendResourceStorage([env.secret.id])
    env.mediaBox.storeResourceData(env.ordinary.id, data: Data("ordinary".utf8), synchronous: true)
    env.mediaBox.storeCachedResourceRepresentation(env.ordinary, representation: env.representation, data: Data("ordinary-cache".utf8))
    env.mediaBox.copyResourceData(from: env.ordinary.id, to: env.secret.id)
    env.mediaBox.dataQueue.sync {}
    let orig = (try? String(contentsOf: env.file(env.ordinary), encoding: .utf8)) ?? ""
    let cache = (try? String(contentsOf: env.cache(env.ordinary), encoding: .utf8)) ?? ""
    let secretExists = FileManager.default.fileExists(atPath: env.file(env.secret).path)
    return [orig, cache, secretExists]
}

private func p2aSuspAsyncReprNoPartial() -> [Any] {
    let env = P2ASuspensionEnv("s3")
    defer { env.tearDown() }
    let started = DispatchSemaphore(value: 0)
    let disposed = DispatchSemaphore(value: 0)
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    env.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
        return Signal { subscriber in
            let inner = pipe.signal().start(next: { subscriber.putNext($0) })
            started.signal()
            return ActionDisposable { inner.dispose(); disposed.signal() }
        }
    }))
    let disp = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: true).start()
    precondition(started.wait(timeout: .now() + 5) == .success)
    env.mediaBox.suspendResourceStorage([env.secret.id])
    env.mediaBox.dataQueue.sync {}
    pipe.putNext(.data(Data("late secret".utf8)))
    pipe.putNext(.done)
    env.mediaBox.dataQueue.sync {}
    let wasDisposed = disposed.wait(timeout: .now() + 5) == .success
    let partialExists = FileManager.default.fileExists(atPath: env.cache(env.secret, partial: true).path)
    let completeExists = FileManager.default.fileExists(atPath: env.cache(env.secret).path)
    disp.dispose()
    return [wasDisposed, partialExists, completeExists]
}

private func p2aSuspDropsQueuedRepr() -> [Any] {
    let env = P2ASuspensionEnv("s4")
    defer { env.tearDown() }
    let started = DispatchSemaphore(value: 0)
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    env.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
        started.signal()
        return pipe.signal()
    }))
    let disp = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: true).start()
    precondition(started.wait(timeout: .now() + 5) == .success)
    env.blockedQueue {
        pipe.putNext(.data(Data("late secret".utf8)))
        pipe.putNext(.done)
        env.mediaBox.suspendResourceStorage([env.secret.id])
        env.mediaBox.resumeResourceStorage(env.secret.id)
    }
    let partialExists = FileManager.default.fileExists(atPath: env.cache(env.secret, partial: true).path)
    let completeExists = FileManager.default.fileExists(atPath: env.cache(env.secret).path)
    disp.dispose()
    return [partialExists, completeExists]
}

private func p2aSuspCustomReprOldGen() -> [Any] {
    let env = P2ASuspensionEnv("s5")
    defer { env.tearDown() }
    let started = DispatchSemaphore(value: 0)
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    let disp = env.mediaBox.customResourceData(id: "thumbnail", baseResourceId: env.secret.id.stringRepresentation, pathExtension: nil, complete: true, fetch: {
        started.signal()
        return pipe.signal()
    }, keepDuration: .general, attemptSynchronously: true).start()
    precondition(started.wait(timeout: .now() + 5) == .success)
    env.blockedQueue {
        pipe.putNext(.data(Data("late custom".utf8)))
        pipe.putNext(.done)
        env.mediaBox.suspendResourceStorage([env.secret.id])
        env.mediaBox.resumeResourceStorage(env.secret.id)
    }
    let partialExists = FileManager.default.fileExists(atPath: env.cache(env.secret, partial: true).path)
    let completeExists = FileManager.default.fileExists(atPath: env.cache(env.secret).path)
    disp.dispose()
    return [partialExists, completeExists]
}

private func p2aSuspQueuedTempReprDiscarded() -> [Any] {
    let env = P2ASuspensionEnv("s6")
    defer { env.tearDown() }
    let started = DispatchSemaphore(value: 0)
    let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    env.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
        started.signal()
        return pipe.signal()
    }))
    let disp = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: true).start()
    precondition(started.wait(timeout: .now() + 5) == .success)
    let temporary = env.dir.appendingPathComponent("temporary-thumbnail")
    try! Data("private thumbnail".utf8).write(to: temporary)
    env.blockedQueue {
        pipe.putNext(.temporaryPath(temporary.path))
        env.mediaBox.suspendResourceStorage([env.secret.id])
    }
    let tempExists = FileManager.default.fileExists(atPath: temporary.path)
    let cacheExists = FileManager.default.fileExists(atPath: env.cache(env.secret).path)
    disp.dispose()
    return [tempExists, cacheExists]
}

private func p2aSuspOneNoCancelOtherRepr() -> [Any] {
    let env = P2ASuspensionEnv("s7")
    defer { env.tearDown() }
    let started = DispatchSemaphore(value: 0)
    let secretPipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    let ordinaryPipe = ValuePipe<CachedMediaResourceRepresentationResult>()
    env.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ resource, _ in
        started.signal()
        return resource.id == env.secret.id ? secretPipe.signal() : ordinaryPipe.signal()
    }))
    let secretDisp = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: true).start()
    let ordinaryDisp = env.mediaBox.cachedResourceRepresentation(env.ordinary, representation: env.representation, complete: true).start()
    precondition(started.wait(timeout: .now() + 5) == .success)
    precondition(started.wait(timeout: .now() + 5) == .success)
    env.mediaBox.suspendResourceStorage([env.secret.id])
    env.mediaBox.dataQueue.sync {}
    secretPipe.putNext(.data(Data("private".utf8)))
    ordinaryPipe.putNext(.data(Data("ordinary".utf8)))
    ordinaryPipe.putNext(.done)
    env.mediaBox.dataQueue.sync {}
    let secretPartial = FileManager.default.fileExists(atPath: env.cache(env.secret, partial: true).path)
    let ordinaryContent = (try? String(contentsOf: env.cache(env.ordinary), encoding: .utf8)) ?? ""
    secretDisp.dispose()
    ordinaryDisp.dispose()
    return [secretPartial, ordinaryContent]
}

private func p2aSuspNewFetchRestart() -> [Any] {
    let env = P2ASuspensionEnv("s8")
    defer { env.tearDown() }
    var fetches = 0
    env.mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
        fetches += 1
        return .single(.data(Data("new".utf8)))
    }))
    env.mediaBox.suspendResourceStorage([env.secret.id])
    let completed = DispatchSemaphore(value: 0)
    let blocked = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: true, attemptSynchronously: true).start(completed: { completed.signal() })
    let completedSuspended = completed.wait(timeout: .now() + 5) == .success
    env.mediaBox.dataQueue.sync {}
    let fetchesSuspended = fetches
    env.mediaBox.resumeResourceStorage(env.secret.id)
    let active = env.mediaBox.cachedResourceRepresentation(env.secret, representation: env.representation, complete: false, attemptSynchronously: true).start()
    env.mediaBox.dataQueue.sync {}
    let fetchesResumed = fetches
    let partialContent = (try? String(contentsOf: env.cache(env.secret, partial: true), encoding: .utf8)) ?? ""
    blocked.dispose()
    active.dispose()
    return [completedSuspended, fetchesSuspended, fetchesResumed, partialContent]
}

private func p2aSuspWaitsActiveWrite() -> [Any] {
    let access = MediaBoxResourceAccess()
    let lease = access.lease("private")
    let started = DispatchSemaphore(value: 0)
    let allowFinish = DispatchSemaphore(value: 0)
    let finished = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        access.perform(lease) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
        finished.signal()
    }
    precondition(started.wait(timeout: .now() + 5) == .success)
    let suspended = DispatchSemaphore(value: 0)
    DispatchQueue.global().async { access.suspend(["private"]); suspended.signal() }
    let blockedWhileActive = suspended.wait(timeout: .now() + 0.05) == .timedOut
    allowFinish.signal()
    let writeDone = finished.wait(timeout: .now() + 5) == .success
    let suspendDone = suspended.wait(timeout: .now() + 5) == .success
    var staleRuns = 0
    let staleBeforeResume = access.perform(lease) { staleRuns += 1 }
    access.resume("private")
    let staleAfterResume = access.perform(lease) { staleRuns += 1 }
    let freshAfterResume = access.perform(access.lease("private")) {}
    return [blockedWhileActive, writeDone, suspendDone, staleBeforeResume, staleAfterResume, freshAfterResume, staleRuns]
}

private func p2aSuspUnrelatedNoWaitSlow() -> [Any] {
    let access = MediaBoxResourceAccess()
    let started = DispatchSemaphore(value: 0)
    let allowFinish = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        access.perform(access.lease("slow")) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
    }
    precondition(started.wait(timeout: .now() + 5) == .success)
    let unrelated = DispatchSemaphore(value: 0)
    var otherPerformed = false
    DispatchQueue.global().async {
        let lease = access.lease("other")
        otherPerformed = access.perform(lease) {}
        access.suspend(["third"])
        access.resume("third")
        unrelated.signal()
    }
    let unrelatedDone = unrelated.wait(timeout: .now() + 1) == .success
    allowFinish.signal()
    return [unrelatedDone, otherPerformed]
}

private func p2aSuspInsideOwnWriteNoDeadlock() -> [Any] {
    let access = MediaBoxResourceAccess()
    let finished = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        access.perform(access.lease("private")) {
            access.perform(access.lease("private")) {
                access.suspend(["private"])
            }
        }
        finished.signal()
    }
    let done = finished.wait(timeout: .now() + 2) == .success
    let leaseNil = access.lease("private") == nil
    return [done, leaseNil]
}

private func p2aSuspCompletedPathNoLink() -> [Any] {
    let env = P2ASuspensionEnv("s12")
    defer { env.tearDown() }
    env.mediaBox.storeResourceData(env.secret.id, data: Data("private".utf8), synchronous: true)
    env.mediaBox.storeResourceData(env.ordinary.id, data: Data("ordinary".utf8), synchronous: true)
    env.mediaBox.suspendResourceStorage([env.secret.id])
    let secretPathNil = env.mediaBox.completedResourcePath(id: env.secret.id, pathExtension: "mp4") == nil
    let secretLinkExists = FileManager.default.fileExists(atPath: env.link(env.secret, "mp4").path)
    let ordinaryPathMatches = env.mediaBox.completedResourcePath(id: env.ordinary.id, pathExtension: "mp4") == env.link(env.ordinary, "mp4").path
    let ordinaryContent = (try? String(contentsOf: env.link(env.ordinary, "mp4"), encoding: .utf8)) ?? ""
    return [secretPathNil, secretLinkExists, ordinaryPathMatches, ordinaryContent]
}

private func p2aSuspResourceDataNoLink() -> [Any] {
    let env = P2ASuspensionEnv("s13")
    defer { env.tearDown() }
    env.mediaBox.storeResourceData(env.secret.id, data: Data("private".utf8), synchronous: true)
    env.mediaBox.suspendResourceStorage([env.secret.id])
    var paths: [String] = []
    var completed = false
    let disp = env.mediaBox.resourceData(id: env.secret.id, pathExtension: "mp4", attemptSynchronously: true).start(next: { paths.append($0.path) }, completed: { completed = true })
    let linkExists = FileManager.default.fileExists(atPath: env.link(env.secret, "mp4").path)
    disp.dispose()
    return [completed, paths.count, linkExists]
}

private func p2aSuspPurgeTrackedNoScan() -> [Any] {
    let env = P2ASuspensionEnv("s14")
    defer { env.tearDown() }
    let secretFiles = env.seed(env.secret)
    let ordinaryFiles = env.seed(env.ordinary)
    env.purge([env.secret.id])
    let secretLeft = secretFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    let ordinaryLeft = ordinaryFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    env.mediaBox.storeResourceData(env.secret.id, data: Data("stale".utf8))
    env.mediaBox.dataQueue.sync {}
    let staleWritten = FileManager.default.fileExists(atPath: env.file(env.secret).path)
    return [secretFiles.count, ordinaryFiles.count, secretLeft, ordinaryLeft, staleWritten]
}

private func p2aSuspPurgeScanUntracked() -> [Any] {
    let env = P2ASuspensionEnv("s15")
    defer { env.tearDown() }
    let secretFiles = env.seed(env.secret, tracked: false)
    let ordinaryFiles = env.seed(env.ordinary, tracked: false)
    env.purge([env.secret.id], scanDirectories: true)
    let secretLeft = secretFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    let ordinaryLeft = ordinaryFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    return [secretFiles.count, ordinaryFiles.count, secretLeft, ordinaryLeft]
}

private func p2aSuspRestorePendingPurge() -> [Any] {
    let env = P2ASuspensionEnv("s16")
    defer { env.tearDown() }
    env.mediaBox.storeResourceData(env.secret.id, data: Data("voice".utf8), synchronous: true)
    let purged = DispatchSemaphore(value: 0)
    var restored = false
    env.blockedQueue {
        env.mediaBox.purgeResourceStorage([env.secret.id], completion: { purged.signal() })
        if env.mediaBox.completedResourcePath(id: env.secret.id) == nil || env.mediaBox.isResourceStorageSuspended(env.secret.id) {
            restored = true
            env.mediaBox.resumeResourceStorage(env.secret.id)
            env.mediaBox.storeResourceData(env.secret.id, data: Data("voice".utf8), synchronous: true)
        }
    }
    precondition(purged.wait(timeout: .now() + 5) == .success)
    let suspended = env.mediaBox.isResourceStorageSuspended(env.secret.id)
    let content = (try? String(contentsOf: env.file(env.secret), encoding: .utf8)) ?? ""
    return [restored, suspended, content]
}

private func p2aSuspFirstPhaseBeforeScan() -> [Any] {
    let env = P2ASuspensionEnv("s17")
    defer { env.tearDown() }
    let files = env.seed(env.secret)
    var remaining: [String] = ["not checked"]
    env.blockedQueue {
        env.mediaBox.purgeResourceStorage([env.secret.id], scanDirectories: true)
        env.mediaBox.dataQueue.async {
            remaining = files.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
        }
    }
    return [files.count, remaining.count]
}

private func p2aSuspRelaunchInterruptedPurge() -> [Any] {
    let env = P2ASuspensionEnv("s18")
    defer { env.tearDown() }
    let files = env.seed(env.secret, tracked: false)
    let quit = DispatchSemaphore(value: 0)
    env.mediaBox.dataQueue.async { _ = quit.wait(timeout: .now() + 10) }
    env.mediaBox.purgeResourceStorage([env.secret.id])
    let existsBefore = FileManager.default.fileExists(atPath: env.file(env.secret).path)
    env.simulateCrash()
    env.relaunchAndWait(until: files)
    let leftAfter = files.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    quit.signal()
    env.mediaBox.dataQueue.sync {}
    return [files.count, existsBefore, leftAfter]
}

private func p2aSuspJournalKeepsOtherInstance() -> [Any] {
    let env = P2ASuspensionEnv("s19")
    defer { env.tearDown() }
    let other = MediaBox(basePath: env.dir.path, isMainProcess: false)
    defer { p2aSettle(other) }
    let stalled = DispatchSemaphore(value: 0)
    env.mediaBox.dataQueue.async { _ = stalled.wait(timeout: .now() + 10) }
    env.mediaBox.purgeResourceStorage([env.secret.id])
    env.purge([env.ordinary.id], in: other)
    let text = (try? String(contentsOf: env.journal, encoding: .utf8)) ?? ""
    let hasSecret = text.contains(env.secret.id.stringRepresentation)
    let hasOrdinary = text.contains(env.ordinary.id.stringRepresentation)
    stalled.signal()
    env.mediaBox.dataQueue.sync {}
    return [hasSecret, hasOrdinary]
}

private func p2aSuspDamagedJournalReplaced() -> [Any] {
    let env = P2ASuspensionEnv("s20")
    defer { env.tearDown() }
    env.mediaBox.storeResourceData(env.secret.id, data: Data("private".utf8), synchronous: true)
    try! FileManager.default.createDirectory(at: env.journal.deletingLastPathComponent(), withIntermediateDirectories: true)
    try! Data(("{broken\n[\"" + env.secret.id.stringRepresentation + "\"]\n").utf8).write(to: env.journal)
    var relaunched: MediaBox? = MediaBox(basePath: env.dir.path, isMainProcess: true)
    p2aWaitUntil { !FileManager.default.fileExists(atPath: env.journal.path) }
    let fileExists = FileManager.default.fileExists(atPath: env.file(env.secret).path)
    let journalExists = FileManager.default.fileExists(atPath: env.journal.path)
    if let box = relaunched { p2aSettle(box) }
    relaunched = nil
    return [fileExists, journalExists]
}

private func p2aSuspPurgeNotifiesOffQueue() -> [Any] {
    let env = P2ASuspensionEnv("s21")
    defer { env.tearDown() }
    let lock = NSLock()
    var recording = false
    var events: [(String, Bool)] = []
    let observe: (P2AResource) -> Disposable = { resource in
        return env.mediaBox.resourceStatus(resource.id, resourceSize: nil).start(next: { status in
            guard case .Remote = status else { return }
            let onDataQueue = env.mediaBox.dataQueue.isCurrent()
            lock.lock()
            if recording { events.append((resource.id.stringRepresentation, onDataQueue)) }
            lock.unlock()
        })
    }
    let secretStatus = observe(env.secret)
    let ordinaryStatus = observe(env.ordinary)
    Thread.sleep(forTimeInterval: 0.1)
    lock.lock()
    recording = true
    lock.unlock()
    let purged = DispatchSemaphore(value: 0)
    env.blockedQueue {
        env.mediaBox.purgeResourceStorage([env.secret.id, env.ordinary.id], completion: { purged.signal() })
        env.mediaBox.resumeResourceStorage(env.ordinary.id)
    }
    precondition(purged.wait(timeout: .now() + 5) == .success)
    p2aWaitUntil { lock.lock(); defer { lock.unlock() }; return !events.isEmpty }
    Thread.sleep(forTimeInterval: 0.05)
    lock.lock()
    let ids = events.map(\.0)
    let onQueue = events.map(\.1)
    lock.unlock()
    secretStatus.dispose()
    ordinaryStatus.dispose()
    return [ids, onQueue]
}

private func p2aSuspScanDottedIds() -> [Any] {
    let env = P2ASuspensionEnv("s22")
    defer { env.tearDown() }
    let short = P2AResource("AlbumCoverResource-2-Mr")
    let long = P2AResource("AlbumCoverResource-2-Mr. Brightside-Killers")
    env.mediaBox.storeResourceData(short.id, data: Data("short".utf8), synchronous: true)
    env.mediaBox.storeResourceData(long.id, data: Data("long".utf8), synchronous: true)
    _ = env.mediaBox.completedResourcePath(id: short.id, pathExtension: "jpg")
    _ = env.mediaBox.completedResourcePath(id: long.id, pathExtension: "jpg")
    env.purge([short.id], scanDirectories: true)
    return [
        FileManager.default.fileExists(atPath: env.file(short).path),
        FileManager.default.fileExists(atPath: env.link(short, "jpg").path),
        (try? String(contentsOf: env.file(long), encoding: .utf8)) ?? "",
        (try? String(contentsOf: env.link(long, "jpg"), encoding: .utf8)) ?? ""
    ]
}

private func p2aSuspScanAnyExtDotFree() -> [Any] {
    let env = P2ASuspensionEnv("s23")
    defer { env.tearDown() }
    env.mediaBox.storeResourceData(env.secret.id, data: Data("private".utf8), synchronous: true)
    let links = ["properties", "текст", "tar_gz", "jpg"].map { env.link(env.secret, $0) }
    for url in links {
        try! FileManager.default.linkItem(at: env.file(env.secret), to: url)
    }
    env.purge([env.secret.id], scanDirectories: true)
    return [links.filter { FileManager.default.fileExists(atPath: $0.path) }.count]
}

private func p2aSuspScanColons() -> [Any] {
    let env = P2ASuspensionEnv("s24")
    defer { env.tearDown() }
    let colon = "AlbumCoverResource-2-Re: Song-Artist"
    let plain = "AlbumCoverResource-2-Re"
    let sticker = "telegram-local-file-7"
    let stickerRep = "2animated-sticker-w:240.0-h:240.0-v1"
    let colonCache = env.dir.appendingPathComponent("cache/" + colon + ":thumb")
    let colonPartial = env.dir.appendingPathComponent("cache/" + colon + "_partial:thumb")
    let plainCache = env.dir.appendingPathComponent("cache/" + plain + ":thumb")
    let stickerCache = env.dir.appendingPathComponent("cache/" + sticker + ":" + stickerRep)
    let stickerPartial = env.dir.appendingPathComponent("cache/" + sticker + "_partial:" + stickerRep)
    let unrelated = env.dir.appendingPathComponent("cache/telegram-local-file-70:thumb")
    for url in [colonCache, colonPartial, plainCache, stickerCache, stickerPartial, unrelated] {
        try! Data("cache".utf8).write(to: url)
    }
    env.purge([MediaResourceId(colon)], scanDirectories: true)
    let step1 = [colonCache, colonPartial, plainCache].map { FileManager.default.fileExists(atPath: $0.path) }
    env.purge([MediaResourceId(sticker)], scanDirectories: true)
    let step2 = [stickerCache, stickerPartial, unrelated].map { FileManager.default.fileExists(atPath: $0.path) }
    env.purge([MediaResourceId(plain)], scanDirectories: true)
    let step3 = [FileManager.default.fileExists(atPath: plainCache.path)]
    return [step1, step2, step3]
}

private func p2aSuspSecondLockCycleJournal() -> [Any] {
    let env = P2ASuspensionEnv("s25")
    defer { env.tearDown() }
    let files = env.seed(env.secret)
    let inJournal1 = env.journalNames().contains(env.secret.id.stringRepresentation)
    env.purge([env.secret.id])
    let inJournal2 = env.journalNames().contains(env.secret.id.stringRepresentation)
    env.mediaBox.trackResourceStorage(env.secret.id)
    env.mediaBox.resumeResourceStorage(env.secret.id)
    env.mediaBox.storeResourceData(env.secret.id, data: Data("again".utf8), synchronous: true)
    _ = env.mediaBox.completedResourcePath(id: env.secret.id, pathExtension: "jpg")
    let inJournal3 = env.journalNames().contains(env.secret.id.stringRepresentation)
    env.simulateCrash()
    env.relaunchAndWait(until: Array(files[0 ..< 2]))
    return [
        inJournal1,
        inJournal2,
        inJournal3,
        FileManager.default.fileExists(atPath: files[0].path),
        FileManager.default.fileExists(atPath: files[1].path)
    ]
}

private func p2aSuspLaunchLeavesLiveAlone() -> [Any] {
    let env = P2ASuspensionEnv("s26")
    defer { env.tearDown() }
    let files = env.seed(env.secret)
    var other: MediaBox? = MediaBox(basePath: env.dir.path, isMainProcess: true)
    other?.dataQueue.sync {}
    other?.dataQueue.sync {}
    let survived = files.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    if let box = other { p2aSettle(box) }
    other = nil
    return [files.count, survived]
}

private func p2aSuspPurgeNoWaitPostResume() -> [Any] {
    let access = MediaBoxResourceAccess()
    let generations = access.invalidate(["private"])
    access.resume("private")
    let started = DispatchSemaphore(value: 0)
    let allowFinish = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        access.perform(access.lease("private")) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
    }
    precondition(started.wait(timeout: .now() + 5) == .success)
    let waited = DispatchSemaphore(value: 0)
    DispatchQueue.global().async {
        access.waitForWriters(generations)
        waited.signal()
    }
    let finishedWithoutWaiting = waited.wait(timeout: .now() + 1) == .success
    allowFinish.signal()
    return [finishedWithoutWaiting]
}

private func p2aSuspJournalHiddenInRoot() -> [Any] {
    let env = P2ASuspensionEnv("s28")
    defer { env.tearDown() }
    env.seed(env.secret)
    let visible = try! FileManager.default.contentsOfDirectory(at: env.dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).map(\.lastPathComponent)
    return [!visible.contains { $0.contains("purge") }]
}

private func p2aSuspRelaunchReusedPid() -> [Any] {
    let env = P2ASuspensionEnv("s29")
    defer { env.tearDown() }
    let secretFiles = env.seed(env.secret)
    let ordinaryFiles = env.seed(env.ordinary)
    let sleeper = Process()
    sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
    sleeper.arguments = ["30"]
    try! sleeper.run()
    let otherProcess = sleeper.processIdentifier
    defer {
        sleeper.terminate()
        sleeper.waitUntilExit()
    }
    env.rewriteJournal { fields in
        var updated = fields
        updated[1] = NSNumber(value: (fields[0] as? String) == env.secret.id.stringRepresentation ? otherProcess : 1)
        return updated
    }
    let allFiles = secretFiles + ordinaryFiles
    env.relaunchAndWait(until: allFiles)
    return [allFiles.count, allFiles.filter { FileManager.default.fileExists(atPath: $0.path) }.count]
}

private func p2aSuspRelaunchDeadInstanceSamePid() -> [Any] {
    let env = P2ASuspensionEnv("s30")
    defer { env.tearDown() }
    let files = env.seed(env.secret)
    env.rewriteJournal { fields in
        var updated = fields
        updated[updated.count - 1] = UUID().uuidString
        return updated
    }
    env.relaunchAndWait(until: files)
    return [files.count, files.filter { FileManager.default.fileExists(atPath: $0.path) }.count]
}

private func p2aSuspLockPurgeKeepsBackstop() -> [Any] {
    let env = P2ASuspensionEnv("s31")
    defer { env.tearDown() }
    let name = env.secret.id.stringRepresentation
    env.mediaBox.trackResourceStorage(env.secret.id)
    env.mediaBox.storeResourceData(env.secret.id, data: Data("voice".utf8), synchronous: true)
    _ = env.mediaBox.completedResourcePath(id: env.secret.id, pathExtension: "ogg")
    env.mediaBox.storeCachedResourceRepresentation(name, representationId: "waveform", keepDuration: .general, data: Data("waveform".utf8))
    env.mediaBox.dataQueue.sync {}
    let leftovers = [env.link(env.secret, "ogg"), env.dir.appendingPathComponent("cache/" + name + ":waveform")]
    env.simulateCrash()
    let launched = MediaBox(basePath: env.dir.path, isMainProcess: false)
    defer { p2aSettle(launched) }
    let launchPurge = DispatchSemaphore(value: 0)
    let started = DispatchSemaphore(value: 0)
    let unblock = DispatchSemaphore(value: 0)
    launched.dataQueue.async { started.signal(); _ = unblock.wait(timeout: .now() + 5) }
    precondition(started.wait(timeout: .now() + 5) == .success)
    launched.purgeResourceStorage([env.secret.id], scanDirectories: true, completion: { launchPurge.signal() })
    launched.trackResourceStorage(env.secret.id)
    launched.resumeResourceStorage(env.secret.id)
    launched.storeResourceData(env.secret.id, data: Data("restored".utf8), synchronous: true)
    unblock.signal()
    precondition(launchPurge.wait(timeout: .now() + 5) == .success)
    env.purge([env.secret.id], in: launched)
    let keptAfterLockPurge = leftovers.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    env.relaunchAndWait(until: leftovers)
    let leftAfterBackstop = leftovers.filter { FileManager.default.fileExists(atPath: $0.path) }.count
    return [keptAfterLockPurge, leftAfterBackstop]
}

private func p2aEncKeystreamRef() -> [Any] {
    let key = [UInt8]((0 ..< 32).map { UInt8($0) })
    let ivs: [[UInt8]] = [
        [UInt8]((0 ..< 16).map { UInt8($0 &* 13) }),
        [UInt8](repeating: 0x11, count: 8) + [UInt8](repeating: 0xff, count: 8),
        [UInt8](repeating: 0xff, count: 16)
    ]
    let data = p2aPayload(5000, seed: 7)
    var allOffsets = true
    var allSplits = true
    var allDecrypts = true
    for iv in ivs {
        let keystream = MediaBoxFileKeystream(key: key, iv: iv)
        for (offset, count) in [(0, 5000), (1, 17), (15, 1), (16, 16), (31, 100), (4095, 905), (63, 1)] as [(Int, Int)] {
            var chunk = data.subdata(in: offset ..< offset + count)
            if !keystream.apply(&chunk, at: Int64(offset)) || chunk != p2aReferenceKeystreamXor(key: key, iv: iv, data: data.subdata(in: offset ..< offset + count), offset: Int64(offset)) {
                allOffsets = false
            }
        }
        var whole = data
        if !keystream.apply(&whole, at: 0) { allSplits = false }
        var pieces = Data()
        var position = 0
        for size in [3, 13, 16, 1, 700, 4267] {
            var piece = data.subdata(in: position ..< position + size)
            if !keystream.apply(&piece, at: Int64(position)) { allSplits = false }
            pieces.append(piece)
            position += size
        }
        if pieces != whole { allSplits = false }
        var decrypted = whole.subdata(in: 1234 ..< 4321)
        if !keystream.apply(&decrypted, at: 1234) || decrypted != data.subdata(in: 1234 ..< 4321) {
            allDecrypts = false
        }
    }
    return [allOffsets, allSplits, allDecrypts]
}

private func p2aEncHeaderLayout() -> [Any] {
    let cipher = MediaBoxFileCipher(key: p2aKey(0x01020304, 1))
    let (header, _) = cipher.makeHeader()
    let magicOk = header.prefix(8) == Data("TGMBENC1".utf8)
    let validSelf = cipher.keystream(header: [UInt8](header)) != nil
    let freshNonce = cipher.makeHeader().header.subdata(in: 16 ..< 32) != header.subdata(in: 16 ..< 32)
    let sameIdWrongKeyRejected = MediaBoxFileCipher(key: p2aKey(0x01020304, 2)).keystream(header: [UInt8](header)) == nil
    let otherIdRejected = MediaBoxFileCipher(key: p2aKey(7, 1)).keystream(header: [UInt8](header)) == nil
    var damagedRejected = 0
    for index in [8, 12, 20, 40, 63] {
        var damaged = [UInt8](header)
        damaged[index] ^= 0x01
        if cipher.keystream(header: damaged) == nil { damagedRejected += 1 }
    }
    return [
        header.count,
        magicOk,
        Int(header[8]),
        Int(header[9]),
        Array(header[10 ..< 12]).map { Int($0) },
        Array(header[12 ..< 16]).map { Int($0) },
        validSelf,
        freshNonce,
        sameIdWrongKeyRejected,
        otherIdRejected,
        damagedRejected
    ]
}

private func p2aEncPlainEveryPath() -> [Any] {
    let root = p2aTempDir("enc3")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptionKeyProvider = { p2aKey(1, 1) }
    mediaBox.encryptWrites = false
    defer { p2aSettle(mediaBox) }
    var rawOk = true
    var completeOk = true
    var rangesOk = true
    var internalOk = true
    var readerOk = true
    var cases = 0
    for (name, count) in [("plain-small", 40), ("plain-large", 300_001), ("plain-empty", 0)] {
        cases += 1
        let id = MediaResourceId(name)
        let data = p2aPayload(count, seed: UInt32(count))
        mediaBox.storeResourceData(id, data: data, synchronous: true)
        let path = mediaBox.storePathsForId(id).complete
        if FileManager.default.contents(atPath: path) != data { rawOk = false }
        let rd = p2aCompleteData(mediaBox, id)
        if rd?.path != path || rd?.size != Int64(count) || rd.flatMap({ mediaBox.readContent($0) }) != data {
            completeOk = false
        }
        for range in [0 ..< Int64(count), 0 ..< 10, 5 ..< 70, Int64(max(0, count - 3)) ..< Int64(count) + 100] as [Range<Int64>] {
            let clipped = Int(min(Int64(count), range.lowerBound)) ..< Int(min(Int64(count), range.upperBound))
            for sync in [true, false] {
                let read = p2aRangeRead(mediaBox, id, range, synchronous: sync)
                if read?.0 != data.subdata(in: clipped) || read?.1 != true { rangesOk = false }
            }
        }
        if count > 100 {
            if let (file, length) = mediaBox.internal_resourceData(id: id, size: Int64(count), in: 10 ..< 100) {
                if file.readData(count: length) != data.subdata(in: 10 ..< 100) { internalOk = false }
            } else {
                internalOk = false
            }
        }
        if case let .reader(reader) = mediaBox.contentReader(path: path) {
            if reader.isEncrypted || reader.readAll() != data { readerOk = false }
        } else {
            readerOk = false
        }
    }
    return [cases, rawOk, completeOk, rangesOk, internalOk, readerOk]
}

private func p2aEncWritesFlagOff() -> [Any] {
    let root = p2aTempDir("enc4")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptionKeyProvider = { p2aKey(1, 1) }
    mediaBox.encryptWrites = false
    defer { p2aSettle(mediaBox) }
    let data = p2aPayload(70_000)
    mediaBox.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
    let aOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("a")).complete) == data
    let tempPath = root + "/copy-source"
    precondition(FileManager.default.createFile(atPath: tempPath, contents: data))
    let copied = mediaBox.copyResourceData(MediaResourceId("b"), fromTempPath: tempPath, synchronous: true)
    let bOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("b")).complete) == data
    mediaBox.moveResourceData(MediaResourceId("c"), fromTempPath: tempPath)
    mediaBox.dataQueue.sync {}
    let cOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("c")).complete) == data
    let tempStillExists = FileManager.default.fileExists(atPath: tempPath)
    let sem = DispatchSemaphore(value: 0)
    var storedPath = ""
    mediaBox.storeCachedResourceRepresentation("a", representationId: "repr", keepDuration: .general, data: data, completion: { path in
        storedPath = path
        sem.signal()
    })
    _ = sem.wait(timeout: .now() + 5.0)
    let reprOk = FileManager.default.contents(atPath: storedPath) == data
    mediaBox.storeResourceData(MediaResourceId("p"), range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
    mediaBox.storeResourceData(MediaResourceId("p"), range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
    mediaBox.dataQueue.sync {}
    let partialOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("p")).partial) == data.subdata(in: 0 ..< 200)
    return [aOk, copied, bOk, cOk, tempStillExists, reprOk, partialOk]
}

private func p2aEncNoKeyPlain() -> [Any] {
    let root = p2aTempDir("enc5")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptWrites = true
    defer { p2aSettle(mediaBox) }
    let data = p2aPayload(4096)
    mediaBox.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
    let aOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("a")).complete) == data
    mediaBox.storeResourceData(MediaResourceId("p"), range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
    mediaBox.dataQueue.sync {}
    let pOk = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("p")).partial) == data.subdata(in: 0 ..< 100)
    return [aOk, pOk]
}

private func p2aEncCompleteRoundTrip() -> [Any] {
    let root = p2aTempDir("enc6")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptionKeyProvider = { p2aKey(1, 1) }
    mediaBox.encryptWrites = true
    defer { p2aSettle(mediaBox) }
    let id = MediaResourceId("enc")
    let data = p2aPayload(200_003)
    mediaBox.storeResourceData(id, data: data, synchronous: true)
    let path = mediaBox.storePathsForId(id).complete
    let hasHdr = p2aHasHeader(path)
    let diskSize = fileSize(path) ?? -1
    let cipherDiffers = FileManager.default.contents(atPath: path)?.subdata(in: 64 ..< 1064) != data.subdata(in: 0 ..< 1000)
    let rd = p2aCompleteData(mediaBox, id)
    let logicalSize = rd?.size ?? -1
    let fullReadOk = rd.flatMap { mediaBox.readContent($0) } == data
    let sliceReadOk = mediaBox.readContent(MediaResourceData(path: path, offset: 13, size: 50, complete: true)) == data.subdata(in: 13 ..< 63)
    var rangesOk = true
    for range in [0 ..< 1, 0 ..< 64, 1 ..< 65, 63 ..< 129, 100_000 ..< 200_003, 199_990 ..< 300_000] as [Range<Int64>] {
        let clipped = Int(range.lowerBound) ..< Int(min(Int64(data.count), range.upperBound))
        for sync in [true, false] {
            if p2aRangeRead(mediaBox, id, range, synchronous: sync)?.0 != data.subdata(in: clipped) {
                rangesOk = false
            }
        }
    }
    let internalNil = mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100) == nil
    let tempPath = root + "/moved-out"
    mediaBox.moveResourceData(id, toTempPath: tempPath)
    mediaBox.dataQueue.sync {}
    let exportOk = FileManager.default.contents(atPath: tempPath) == data
    let origExists = FileManager.default.fileExists(atPath: path)
    return [hasHdr, diskSize, cipherDiffers, logicalSize, fullReadOk, sliceReadOk, rangesOk, internalNil, exportOk, origExists]
}

private func p2aEncOversizedRangePartial() -> [Any] {
    let root = p2aTempDir("enc7")
    p2aInitTempBox(root)
    let limit: Int64 = 64 * 1024 * 1024
    let block = Data(repeating: 0x3a, count: 4 * 1024 * 1024)
    let lastByte = Data([0x7f])
    var results: [[Bool]] = []
    for encrypted in [true, false] {
        let mediaBox = MediaBox(basePath: root + "/oversized-\(encrypted)", isMainProcess: false)
        if encrypted { mediaBox.encryptionKeyProvider = { p2aKey(1, 1) } }
        mediaBox.encryptWrites = encrypted
        defer { p2aSettle(mediaBox) }
        let id = MediaResourceId("video")
        let received = DispatchSemaphore(value: 0)
        let completed = DispatchSemaphore(value: 0)
        var emptyAndComplete = false
        let disp = mediaBox.resourceData(id: id, size: limit * 2, in: 0 ..< limit + 1).start(next: { data, done in
            emptyAndComplete = data.isEmpty && done
            received.signal()
        }, completed: {
            completed.signal()
        })
        mediaBox.dataQueue.sync {}
        for offset in stride(from: Int64(0), to: limit, by: block.count) {
            mediaBox.storeResourceData(id, range: offset ..< offset + Int64(block.count), data: block)
        }
        mediaBox.storeResourceData(id, range: limit ..< limit + 1, data: lastByte)
        let gotNext = received.wait(timeout: .now() + 10.0) == .success
        let gotComp = completed.wait(timeout: .now() + 10.0) == .success
        disp.dispose()
        let tailMatch = p2aRangeRead(mediaBox, id, limit ..< limit + 1, synchronous: false)?.0 == lastByte
        results.append([gotNext, gotComp, emptyAndComplete, tailMatch])
    }
    return results
}

private func p2aEncUnverifiableNeverDeleted() -> [Any] {
    let root = p2aTempDir("enc8")
    p2aInitTempBox(root)
    let id = MediaResourceId("enc")
    let data = p2aPayload(10_000)
    let writer = MediaBox(basePath: root + "/writer", isMainProcess: false)
    writer.encryptionKeyProvider = { p2aKey(1, 1) }
    writer.encryptWrites = true
    defer { p2aSettle(writer) }
    writer.storeResourceData(id, data: data, synchronous: true)
    let writerPath = writer.storePathsForId(id).complete
    let writerHasHeader = p2aHasHeader(writerPath)
    let writerRaw = FileManager.default.contents(atPath: writerPath)
    let configs: [(MediaBoxEncryptionKey?, Bool)] = [
        (p2aKey(1, 2), false),
        (p2aKey(2, 1), false),
        (nil, true)
    ]
    var allOk = true
    for (index, (readerKey, encryptWrites)) in configs.enumerated() {
        let reader = MediaBox(basePath: root + "/reader-\(index)", isMainProcess: false)
        if let rk = readerKey { reader.encryptionKeyProvider = { rk } }
        reader.encryptWrites = encryptWrites
        defer { p2aSettle(reader) }
        let path = reader.storePathsForId(id).complete
        try! FileManager.default.copyItem(atPath: writerPath, toPath: path)
        if case .unavailable = reader.contentReader(path: path) {} else { allOk = false }
        if reader.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)) != nil { allOk = false }
        if reader.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100) != nil { allOk = false }
        let read = p2aRangeRead(reader, id, 0 ..< 100, synchronous: true)
        if read?.0 != Data() || read?.1 != false { allOk = false }
        let statusDisp = reader.resourceStatus(id, resourceSize: nil).start()
        let fetchDisp = reader.fetchedResource(P2AResource("enc"), parameters: nil).start()
        reader.dataQueue.sync {}
        statusDisp.dispose()
        fetchDisp.dispose()
        reader.dataQueue.sync {}
        if FileManager.default.contents(atPath: path) != writerRaw { allOk = false }
    }
    return [writerHasHeader, configs.count, allOk]
}

private func p2aEncUnconfiguredMagicPlain() -> [Any] {
    let root = p2aTempDir("enc9")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptWrites = false
    defer { p2aSettle(mediaBox) }
    let configured = mediaBox.encryption.isConfigured
    var data = Data("TGMBENC1".utf8)
    data.append(1)
    data.append(p2aPayload(5000))
    let id = MediaResourceId("magic")
    mediaBox.storeResourceData(id, data: data, synchronous: true)
    let path = mediaBox.storePathsForId(id).complete
    let rawComplete = FileManager.default.contents(atPath: path) == data
    let completeSizeOk = p2aCompleteData(mediaBox, id)?.size == Int64(data.count)
    let readContentOk = mediaBox.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)) == data
    var completeRangesOk = true
    for range in [0 ..< 8, 0 ..< 64, 60 ..< 70, 0 ..< Int64(data.count)] as [Range<Int64>] {
        for sync in [true, false] {
            if p2aRangeRead(mediaBox, id, range, synchronous: sync)?.0 != data.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound)) {
                completeRangesOk = false
            }
        }
    }
    var internalCompleteOk = false
    if let (file, length) = mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 64) {
        internalCompleteOk = file.readData(count: length) == data.subdata(in: 0 ..< 64)
    }
    let partialId = MediaResourceId("magic-partial")
    mediaBox.storeResourceData(partialId, range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
    mediaBox.storeResourceData(partialId, range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
    mediaBox.dataQueue.sync {}
    let partialPath = mediaBox.storePathsForId(partialId).partial
    let rawPartial = FileManager.default.contents(atPath: partialPath) == data.subdata(in: 0 ..< 200)
    let tempManager = MediaBoxFileManager(queue: nil)
    let extractOk = MediaBoxPartialFile.extractPartialData(manager: tempManager, path: partialPath, metaPath: partialPath + ".meta", range: 0 ..< 150) == data.subdata(in: 0 ..< 150)
    let internalExtractOk = MediaBoxPartialFile.internal_extractPartialData(manager: tempManager, path: partialPath, metaPath: partialPath + ".meta", range: 0 ..< 150) != nil
    var partialRangesOk = true
    for sync in [true, false] {
        if p2aRangeRead(mediaBox, partialId, 0 ..< 150, synchronous: sync)?.0 != data.subdata(in: 0 ..< 150) {
            partialRangesOk = false
        }
    }
    let reprDone = DispatchSemaphore(value: 0)
    var reprPath = ""
    mediaBox.storeCachedResourceRepresentation("magic", representationId: "repr", keepDuration: .general, data: data, completion: { p in
        reprPath = p
        reprDone.signal()
    })
    _ = reprDone.wait(timeout: .now() + 5.0)
    let reprRawOk = FileManager.default.contents(atPath: reprPath) == data
    var cached: MediaResourceData?
    let cachedDone = DispatchSemaphore(value: 0)
    let disp = mediaBox.customResourceData(id: "repr", baseResourceId: "magic", pathExtension: nil, complete: true, fetch: nil, keepDuration: .general, attemptSynchronously: true).start(next: { value in
        cached = value
        cachedDone.signal()
    })
    _ = cachedDone.wait(timeout: .now() + 5.0)
    disp.dispose()
    let cachedSizeOk = cached?.size == Int64(data.count)
    let tempPath = root + "/magic-out"
    mediaBox.moveResourceData(id, toTempPath: tempPath)
    mediaBox.dataQueue.sync {}
    let exportOk = FileManager.default.contents(atPath: tempPath) == data
    return [configured, rawComplete, completeSizeOk, readContentOk, completeRangesOk, internalCompleteOk, rawPartial, extractOk, internalExtractOk, partialRangesOk, reprRawOk, cachedSizeOk, exportOk]
}

private func p2aEncPartialRewriteNoReuse() -> [Any] {
    let root = p2aTempDir("enc10")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let data = p2aPayload(4000)
    let harness = P2AContextHarness(basePath: root, encryption: encryption)
    defer { harness.close() }
    let s1 = harness.fetch(range: 0 ..< 4000, results: [
        .resourceSizeUpdated(4000),
        .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 1000), range: 0 ..< 1000, complete: false)
    ], timeout: 0.15)
    let iv: () -> Data? = { FileManager.default.contents(atPath: harness.partialPath)?.subdata(in: 16 ..< 32) }
    let firstIV = iv()
    let firstCipher = FileManager.default.contents(atPath: harness.partialPath)?.subdata(in: 64 ..< 1064)
    let s2 = harness.fetch(range: 0 ..< 4000, results: [
        .dataPart(resourceOffset: 500, data: data.subdata(in: 500 ..< 1500), range: 0 ..< 1000, complete: false)
    ], timeout: 0.15)
    let ivUnchangedAppend = iv() == firstIV
    let cipherUnchangedAppend = FileManager.default.contents(atPath: harness.partialPath)?.subdata(in: 64 ..< 1064) == firstCipher
    let replacement = Data(repeating: 0xab, count: 100)
    let s3 = harness.fetch(range: 0 ..< 4000, results: [.replaceHeader(data: replacement, range: 0 ..< 100)], timeout: 0.15)
    let secondIV = iv()
    let ivRotatedHeader = secondIV != firstIV
    var expected = data.subdata(in: 0 ..< 1500)
    expected.replaceSubrange(0 ..< 100, with: replacement)
    var rotatedReadOk = false
    if case let .reader(rotated) = encryption.openReader(path: harness.partialPath) {
        rotatedReadOk = rotated.readData(offset: 0, count: 1500) == expected
    }
    let rotateTempExists = FileManager.default.fileExists(atPath: harness.partialPath + ".mbrotate")
    let s4 = harness.fetch(range: 0 ..< 4000, results: [
        .dataPart(resourceOffset: 1000, data: Data(repeating: 0x11, count: 100), range: 0 ..< 100, complete: false)
    ], timeout: 0.15)
    let ivRotatedOverwrite = iv() != secondIV
    let s5 = harness.fetch(range: 0 ..< 4000, results: [
        .reset,
        .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 10), range: 0 ..< 10, complete: false)
    ], timeout: 0.15)
    let sizeAfterReset = fileSize(harness.partialPath) ?? -1
    let thirdIV = iv()
    let ivRotatedReset = thirdIV != secondIV
    let s6 = harness.fetch(range: 0 ..< 4000, results: [
        .resourceSizeUpdated(4000),
        .dataPart(resourceOffset: 10, data: data.subdata(in: 10 ..< 4000), range: 0 ..< 3990, complete: false)
    ])
    var completeOk = false
    if case let .reader(complete) = encryption.openReader(path: harness.fullPath) {
        completeOk = complete.readAll() == data
    }
    let partialPending = [s1, s2, s3, s4, s5].allSatisfy { $0 != "completed" }
    return [partialPending, ivUnchangedAppend, cipherUnchangedAppend, ivRotatedHeader, rotatedReadOk, rotateTempExists, ivRotatedOverwrite, sizeAfterReset, ivRotatedReset, s6 == "completed", completeOk]
}

private func p2aEncPartialKeptLockedNoKey() -> [Any] {
    let root = p2aTempDir("enc11")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let data = p2aPayload(1000)
    let writer = P2AContextHarness(basePath: root, encryption: encryption)
    let w1 = writer.fetch(range: 0 ..< 1000, results: [
        .resourceSizeUpdated(1000),
        .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
    ], timeout: 0.15)
    writer.close()
    let before = FileManager.default.contents(atPath: writer.partialPath)
    let noKey = MediaBoxEncryption()
    noKey.encryptsWrites = true
    let locked = P2AContextHarness(basePath: root, encryption: noKey)
    let w2 = locked.fetch(range: 0 ..< 1000, results: [
        .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
    ], timeout: 0.15)
    locked.close()
    return [w1 == "completed", w2 == "completed", FileManager.default.contents(atPath: writer.partialPath) == before, FileManager.default.fileExists(atPath: writer.fullPath)]
}

private func p2aEncPartialOutOfOrder() -> [Any] {
    let root = p2aTempDir("enc12")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let data = p2aPayload(100_000)
    let harness = P2AContextHarness(basePath: root, encryption: encryption)
    let f1 = harness.fetch(range: 50_000 ..< 100_000, results: [
        .resourceSizeUpdated(Int64(data.count)),
        .dataPart(resourceOffset: 70_000, data: data.subdata(in: 70_000 ..< 100_000), range: 0 ..< 30_000, complete: false),
        .dataPart(resourceOffset: 50_001, data: data.subdata(in: 50_000 ..< 70_000), range: 1 ..< 20_000, complete: false),
        .dataPart(resourceOffset: 50_000, data: data.subdata(in: 50_000 ..< 50_001), range: 0 ..< 1, complete: false)
    ]) == "completed"
    let partialHasHdr = p2aHasHeader(harness.partialPath)
    let fullBefore = FileManager.default.fileExists(atPath: harness.fullPath)
    let partialRead = harness.data(range: 60_000 ..< 60_100)
    var partialDecryptOk = false
    if let pr = partialRead, pr.complete, case let .reader(reader) = encryption.openReader(path: pr.path) {
        partialDecryptOk = reader.readData(offset: pr.offset, count: Int(pr.size)) == data.subdata(in: 60_000 ..< 60_100)
    }
    let tempManager = MediaBoxFileManager(queue: nil)
    let extractOk = MediaBoxPartialFile.extractPartialContent(manager: tempManager, path: harness.partialPath, metaPath: harness.metaPath, range: 69_990 ..< 70_010, encryption: encryption) == data.subdata(in: 69_990 ..< 70_010)
    let internalNil = MediaBoxPartialFile.internal_extractPartialData(manager: tempManager, path: harness.partialPath, metaPath: harness.metaPath, range: 69_990 ..< 70_010, isEncryptionConfigured: true) == nil
    harness.close()

    let reopened = P2AContextHarness(basePath: root, encryption: encryption)
    defer { reopened.close() }
    let reopenedRangeComplete = reopened.data(range: 50_000 ..< 50_064)?.complete == true
    let f2 = reopened.fetch(range: 0 ..< 50_000, results: [
        .dataPart(resourceOffset: 1, data: data.subdata(in: 1 ..< 50_000), range: 0 ..< 49_999, complete: false),
        .replaceHeader(data: data.subdata(in: 0 ..< 1), range: 0 ..< 1)
    ]) == "completed"
    let fullAfter = FileManager.default.fileExists(atPath: reopened.fullPath)
    var isEnc = false
    var contentSize: Int64 = -1
    var fullMatches = false
    if case let .reader(complete) = encryption.openReader(path: reopened.fullPath) {
        isEnc = complete.isEncrypted
        contentSize = complete.contentSize
        fullMatches = complete.readAll() == data
    }
    let clippedSize = reopened.data(range: 99_990 ..< 200_000)?.size ?? -1
    var ranges: [[Int64]] = []
    reopened.queue.sync {
        let d = reopened.context.rangeStatus(next: { ranges = $0.ranges.map { [$0.lowerBound, $0.upperBound] } }, completed: {})
        d.dispose()
    }
    return [f1, partialHasHdr, fullBefore, partialDecryptOk, extractOk, internalNil, reopenedRangeComplete, f2, fullAfter, isEnc, contentSize, fullMatches, clippedSize, ranges]
}

private func p2aEncLegacyPlainUnverifiableLocked() -> [Any] {
    let root = p2aTempDir("enc13")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let data = p2aPayload(1000)
    let legacy = P2AContextHarness(basePath: root, encryption: encryption)
    let l1 = legacy.fetch(range: 0 ..< 1000, results: [
        .resourceSizeUpdated(1000),
        .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
    ], timeout: 0.15) == "completed"
    legacy.close()
    let legacyRawOk = FileManager.default.contents(atPath: legacy.partialPath) == data.subdata(in: 0 ..< 400)
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let resumed = P2AContextHarness(basePath: root, encryption: encryption)
    let l2 = resumed.fetch(range: 400 ..< 1000, results: [
        .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
    ]) == "completed"
    resumed.close()
    let plainFullOk = FileManager.default.contents(atPath: resumed.fullPath) == data

    let otherBase = root + "/other"
    try! FileManager.default.createDirectory(atPath: otherBase, withIntermediateDirectories: true)
    let encrypted = P2AContextHarness(basePath: otherBase, encryption: encryption)
    let e1 = encrypted.fetch(range: 0 ..< 1000, results: [
        .resourceSizeUpdated(1000),
        .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
    ], timeout: 0.15) == "completed"
    encrypted.close()
    let encHasHdr = p2aHasHeader(encrypted.partialPath)
    let before = FileManager.default.contents(atPath: encrypted.partialPath)
    let wrongKey = MediaBoxEncryption()
    let otherKey = p2aKey(1, 9)
    wrongKey.keyProvider = { otherKey }
    wrongKey.encryptsWrites = true
    let locked = P2AContextHarness(basePath: otherBase, encryption: wrongKey)
    let e2 = locked.fetch(range: 0 ..< 1000, results: [
        .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
    ], timeout: 0.15) == "completed"
    locked.close()
    return [
        l1, legacyRawOk, l2, plainFullOk,
        e1, encHasHdr, e2,
        FileManager.default.contents(atPath: encrypted.partialPath) == before,
        FileManager.default.fileExists(atPath: encrypted.metaPath),
        FileManager.default.fileExists(atPath: encrypted.fullPath)
    ]
}

private func p2aEncDiscardedMapFreshIV() -> [Any] {
    let root = p2aTempDir("enc14")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let data = p2aPayload(2000)
    var out: [[Any]] = []
    for damage in ["missing", "corrupt", "stale"] {
        let base = root + "/" + damage
        try! FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
        let first = P2AContextHarness(basePath: base, encryption: encryption)
        _ = first.fetch(range: 0 ..< 2000, results: [
            .resourceSizeUpdated(2000),
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 1000), range: 0 ..< 1000, complete: false)
        ], timeout: 0.15)
        first.close()
        let firstIV = FileManager.default.contents(atPath: first.partialPath)?.subdata(in: 16 ..< 32)
        switch damage {
        case "missing": unlink(first.metaPath)
        case "corrupt": precondition(FileManager.default.createFile(atPath: first.metaPath, contents: Data(repeating: 0xff, count: 7)))
        default: truncate(first.partialPath, 64 + 500)
        }
        let second = P2AContextHarness(basePath: base, encryption: encryption)
        let dataComplete = second.data(range: 0 ..< 10)?.complete == true
        let partialZero = fileSize(second.partialPath) ?? -1
        let completed = second.fetch(range: 0 ..< 2000, results: [
            .resourceSizeUpdated(2000),
            .dataPart(resourceOffset: 0, data: data, range: 0 ..< 2000, complete: false)
        ]) == "completed"
        let ivFresh = FileManager.default.contents(atPath: second.fullPath)?.subdata(in: 16 ..< 32) != firstIV
        var readOk = false
        if case let .reader(reader) = encryption.openReader(path: second.fullPath) {
            readOk = reader.readAll() == data
        }
        second.close()
        out.append([dataComplete, partialZero, completed, ivFresh, readOk])
    }
    return out
}

private func p2aEncClearProviderNoCipher() -> [Any] {
    let root = p2aTempDir("enc15")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptionKeyProvider = { p2aKey(1, 1) }
    mediaBox.encryptWrites = true
    defer { p2aSettle(mediaBox) }
    let id = MediaResourceId("enc")
    let data = p2aPayload(10_000)
    mediaBox.storeResourceData(id, data: data, synchronous: true)
    let path = mediaBox.storePathsForId(id).complete
    let hasHdr = p2aHasHeader(path)
    mediaBox.encryptionKeyProvider = nil
    mediaBox.encryptWrites = false
    let stillConfigured = mediaBox.encryption.isConfigured
    let readNil = mediaBox.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)) == nil
    let internalNil = mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100) == nil
    let completeSize = p2aCompleteData(mediaBox, id)?.size ?? -1
    let rSync = p2aRangeRead(mediaBox, id, 0 ..< 100, synchronous: true)
    let rAsync = p2aRangeRead(mediaBox, id, 0 ..< 100, synchronous: false)
    let syncBlocked = rSync?.0 == Data() && rSync?.1 == false
    let asyncBlocked = rAsync?.0 == Data() && rAsync?.1 == false
    mediaBox.storeResourceData(MediaResourceId("after"), data: data, synchronous: true)
    let afterPlain = FileManager.default.contents(atPath: mediaBox.storePathsForId(MediaResourceId("after")).complete) == data
    let origKept = FileManager.default.fileExists(atPath: path)
    return [hasHdr, stillConfigured, readNil, internalNil, completeSize, syncBlocked, asyncBlocked, afterPlain, origKept]
}

private func p2aEncScratchSweptNotIndexed() -> [Any] {
    let root = p2aTempDir("enc16")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    defer { p2aSettle(mediaBox) }
    let base = mediaBox.basePath
    let old = Int(Date().timeIntervalSince1970) - 3600
    let leftovers = [base + "/a.mbtmp", base + "/b_partial.mbrotate", base + "/c.mbcopy", base + "/cache/d:repr.mbtmp", base + "/short-cache/e:repr.mbtmp"]
    let kept = [base + "/f.mbtmpx", base + "/g", base + "/h.mbtmp.jpg"]
    for path in leftovers + kept {
        precondition(FileManager.default.createFile(atPath: path, contents: Data(count: 10)))
        var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
        precondition(lutimes(path, &times) == 0)
    }
    let fresh = base + "/i.mbtmp"
    precondition(FileManager.default.createFile(atPath: fresh, contents: Data(count: 10)))
    let dirPath = base + "/j.mbtmp"
    try! FileManager.default.createDirectory(atPath: dirPath, withIntermediateDirectories: true)
    var usage: [(id: String?, path: String, size: Int64)] = []
    let done = DispatchSemaphore(value: 0)
    let disp = mediaBox.collectAllResourceUsage().start(next: { value in
        usage = value
        done.signal()
    })
    _ = done.wait(timeout: .now() + 5.0)
    disp.dispose()
    let scratchIdsAllNil = usage.filter { MediaBoxEncryption.isScratchFileName($0.path) }.allSatisfy { $0.id == nil }
    let gIndexed = usage.contains(where: { $0.path == "g" && $0.id == "g" })
    MediaBox.removeEncryptionScratchFiles(directories: [base, base + "/cache", base + "/short-cache"], olderThan: Int(Date().timeIntervalSince1970) - 600)
    let leftoversRemaining = leftovers.filter { FileManager.default.fileExists(atPath: $0) }.count
    let keptRemaining = (kept + [fresh, dirPath]).filter { FileManager.default.fileExists(atPath: $0) }.count
    return [scratchIdsAllNil, gIndexed, leftoversRemaining, keptRemaining]
}

private func p2aEncScratchOnlyAfterConfigured() -> [Any] {
    let root = p2aTempDir("enc17")
    p2aInitTempBox(root)
    let old = Int(Date().timeIntervalSince1970) - 3600
    func leaveLeftover(_ base: String) -> String {
        let path = base + "/k.mbtmp"
        precondition(FileManager.default.createFile(atPath: path, contents: Data(count: 10)))
        var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
        precondition(lutimes(path, &times) == 0)
        return path
    }
    var listings: [String] = []
    let countingList: (String, (String) -> Void) -> Void = { path, f in
        listings.append(path)
        MediaBox.enumerateDirectory(path, f)
    }
    let unconfigured = MediaBox(basePath: root + "/unconfigured", isMainProcess: false)
    unconfigured.encryptionKeyProvider = nil
    unconfigured.encryptWrites = false
    defer { p2aSettle(unconfigured) }
    let unconfMarker = FileManager.default.fileExists(atPath: unconfigured.basePath + "/.encryption-configured")
    let unconfLeftover = leaveLeftover(unconfigured.basePath)
    let unconfSwept = MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: unconfigured.basePath, olderThan: old + 60, enumerateDirectory: countingList)
    let unconfListings = listings.count
    let unconfKept = FileManager.default.fileExists(atPath: unconfLeftover)

    var configuredResults: [[Any]] = []
    for (index, (k, ew)) in [(p2aKey(1, 1), false), (nil, true)].enumerated() {
        listings = []
        let configured = MediaBox(basePath: root + "/configured-\(index)", isMainProcess: false)
        if let k = k { configured.encryptionKeyProvider = { k } }
        configured.encryptWrites = ew
        defer { p2aSettle(configured) }
        let markerBefore = FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured")
        configured.encryptionKeyProvider = nil
        configured.encryptWrites = false
        let markerAfterClear = FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured")
        let leftover = leaveLeftover(configured.basePath)
        let swept = MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: configured.basePath, olderThan: old + 60, enumerateDirectory: countingList)
        let exactListings = listings == [configured.basePath, configured.basePath + "/cache", configured.basePath + "/short-cache"]
        let leftoverExists = FileManager.default.fileExists(atPath: leftover)
        let markerKept = FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured")
        configuredResults.append([markerBefore, markerAfterClear, swept, exactListings, leftoverExists, markerKept])
    }
    return [unconfMarker, unconfSwept, unconfListings, unconfKept, configuredResults[0], configuredResults[1], MediaBoxEncryption.isInternalFileName(".encryption-configured")]
}

private func p2aEncRelaunchNoProvider() -> [Any] {
    let root = p2aTempDir("enc18")
    p2aInitTempBox(root)
    let path = root + "/relaunch"
    let data = p2aPayload(20_000)
    let completeId = MediaResourceId("complete")
    let partialId = MediaResourceId("partial")
    let completePath: String
    let partialPath: String
    let partialBefore: Data?
    let hdrComplete: Bool
    let hdrPartial: Bool
    do {
        let writer = MediaBox(basePath: path, isMainProcess: false)
        writer.encryptionKeyProvider = { p2aKey(1, 1) }
        writer.encryptWrites = true
        writer.storeResourceData(completeId, data: data, synchronous: true)
        writer.storeResourceData(partialId, range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
        p2aSettle(writer)
        completePath = writer.storePathsForId(completeId).complete
        partialPath = writer.storePathsForId(partialId).partial
        hdrComplete = p2aHasHeader(completePath)
        hdrPartial = p2aHasHeader(partialPath)
        partialBefore = FileManager.default.contents(atPath: partialPath)
    }
    let relaunched = MediaBox(basePath: path, isMainProcess: false)
    relaunched.encryptWrites = false
    defer { p2aSettle(relaunched) }
    let configured = relaunched.encryption.isConfigured
    let readNil = relaunched.readContent(MediaResourceData(path: completePath, offset: 0, size: Int64(data.count), complete: true)) == nil
    let internalNil = relaunched.internal_resourceData(id: completeId, size: Int64(data.count), in: 0 ..< 100) == nil
    let completeSize = p2aCompleteData(relaunched, completeId)?.size ?? -1
    let rSync = p2aRangeRead(relaunched, completeId, 0 ..< 100, synchronous: true)
    let rAsync = p2aRangeRead(relaunched, completeId, 0 ..< 100, synchronous: false)
    let syncBlocked = rSync?.0 == Data() && rSync?.1 == false
    let asyncBlocked = rAsync?.0 == Data() && rAsync?.1 == false
    relaunched.storeResourceData(partialId, range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
    p2aSettle(relaunched)
    let partialUnchanged = FileManager.default.contents(atPath: partialPath) == partialBefore
    let partialCompleted = FileManager.default.fileExists(atPath: relaunched.storePathsForId(partialId).complete)
    let completeDiskCount = FileManager.default.contents(atPath: completePath)?.count ?? -1
    return [hdrComplete, hdrPartial, configured, readNil, internalNil, completeSize, syncBlocked, asyncBlocked, partialUnchanged, partialCompleted, completeDiskCount]
}

private func p2aEncCleanupKeepsMarkerJournal() -> [Any] {
    let root = p2aTempDir("enc19")
    p2aInitTempBox(root)
    let dir = root + "/scan"
    try! FileManager.default.createDirectory(atPath: dir + "/.purge-journal", withIntermediateDirectories: true)
    let old = Int(Date().timeIntervalSince1970) - 30 * 86_400
    for name in [".encryption-configured", ".purge-journal/entry", "ordinary"] {
        precondition(FileManager.default.createFile(atPath: dir + "/" + name, contents: Data(count: 4)))
        var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
        precondition(lutimes(dir + "/" + name, &times) == 0)
    }
    let future = Int(Date().timeIntervalSince1970) + 3600
    precondition(FileManager.default.createFile(atPath: dir + "/fresh", contents: Data(count: 4)))
    var futureTimes = [timeval(tv_sec: future, tv_usec: 0), timeval(tv_sec: future, tv_usec: 0)]
    precondition(lutimes(dir + "/fresh", &futureTimes) == 0)
    let queue = Queue(name: "p2a.Scan")
    var mappedHasProtected = true
    var mappedHasFresh = false
    queue.sync {
        let database = TempScanDatabase(queue: queue, basePath: root + "/scan-db")!
        database.begin()
        var remaining = 100
        var seen = Set<FileIdentity>()
        _ = scanFiles(at: dir, olderThan: Int32(Date().timeIntervalSince1970), includeSubdirectories: true, performSizeMapping: true, tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
        var mapped: [String] = []
        _ = scanFiles(at: dir, olderThan: 0, includeSubdirectories: true, performSizeMapping: true, tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
        database.commit()
        database.topByAccessTime { _, paths in
            mapped.append(contentsOf: paths)
            return true
        }
        mappedHasProtected = mapped.contains(where: { $0.contains(".encryption-configured") || $0.contains(".purge-journal") })
        mappedHasFresh = mapped.contains(where: { $0.hasSuffix("/fresh") })
        database.dispose()
    }
    return [
        mappedHasProtected,
        mappedHasFresh,
        FileManager.default.fileExists(atPath: dir + "/.encryption-configured"),
        FileManager.default.fileExists(atPath: dir + "/.purge-journal/entry"),
        FileManager.default.fileExists(atPath: dir + "/ordinary")
    ]
}

private func p2aEncIngestMovedCopied() -> [Any] {
    let root = p2aTempDir("enc20")
    p2aInitTempBox(root)
    let encryption = MediaBoxEncryption()
    let key = p2aKey(1, 1)
    encryption.keyProvider = { key }
    encryption.encryptsWrites = true
    let data = p2aPayload(3 * 1024 * 1024 + 5)

    let movedBase = root + "/moved"
    try! FileManager.default.createDirectory(atPath: movedBase, withIntermediateDirectories: true)
    let sourcePath = root + "/local-source"
    precondition(FileManager.default.createFile(atPath: sourcePath, contents: data))
    let moved = P2AContextHarness(basePath: movedBase, encryption: encryption)
    let mDone = moved.fetch(range: 0 ..< 10, results: [.moveLocalFile(path: sourcePath)]) == "completed"
    let sourceLeft = FileManager.default.fileExists(atPath: sourcePath)
    let mHasHdr = p2aHasHeader(moved.fullPath)
    let mSize = moved.data(range: 0 ..< Int64.max)?.size ?? -1
    var mReadOk = false
    if case let .reader(reader) = encryption.openReader(path: moved.fullPath) {
        mReadOk = reader.readAll() == data
    }
    let mTmpLeft = FileManager.default.fileExists(atPath: moved.fullPath + ".mbtmp")
    moved.close()

    let tempBase = root + "/temp"
    try! FileManager.default.createDirectory(atPath: tempBase, withIntermediateDirectories: true)
    let tempFile = TempBox.shared.tempFile(fileName: "ingest.bin")
    precondition(FileManager.default.createFile(atPath: tempFile.path, contents: data))
    let temp = P2AContextHarness(basePath: tempBase, encryption: encryption)
    let tDone = temp.fetch(range: 0 ..< 10, results: [.moveTempFile(file: tempFile)]) == "completed"
    let tHasHdr = p2aHasHeader(temp.fullPath)
    var tReadOk = false
    if case let .reader(reader) = encryption.openReader(path: temp.fullPath) {
        tReadOk = reader.readAll() == data
    }
    temp.close()
    return [mDone, sourceLeft, mHasHdr, mSize, mReadOk, mTmpLeft, tDone, tHasHdr, tReadOk]
}

private func p2aEncReprCopyMovePurge() -> [Any] {
    let root = p2aTempDir("enc21")
    p2aInitTempBox(root)
    let mediaBox = MediaBox(basePath: root + "/media", isMainProcess: false)
    mediaBox.encryptionKeyProvider = { p2aKey(1, 1) }
    mediaBox.encryptWrites = true
    defer { p2aSettle(mediaBox) }
    let data = p2aPayload(50_000)
    let resource = P2AResource("res")

    let stored = DispatchSemaphore(value: 0)
    var storedPath = ""
    mediaBox.storeCachedResourceRepresentation(resource, representationId: "data-repr", keepDuration: .general, data: data, completion: { p in
        storedPath = p
        stored.signal()
    })
    _ = stored.wait(timeout: .now() + 5.0)
    let reprHdr = p2aHasHeader(storedPath)
    let reprReadOk = mediaBox.readContent(MediaResourceData(path: storedPath, offset: 0, size: Int64(data.count), complete: true)) == data

    let tempPath = root + "/repr-temp"
    precondition(FileManager.default.createFile(atPath: tempPath, contents: data))
    let parts: [CachedMediaResourceRepresentationResult] = [.temporaryPath(tempPath)]
    let streamed: [CachedMediaResourceRepresentationResult] = [.data(data.subdata(in: 0 ..< 20_000)), .data(data.subdata(in: 20_000 ..< 50_000)), .done]
    var customResults: [[Any]] = []
    for (name, items) in [("temp", parts), ("streamed", streamed)] {
        var result: MediaResourceData?
        let sem = DispatchSemaphore(value: 0)
        let disp = mediaBox.customResourceData(id: name, baseResourceId: "res", pathExtension: nil, complete: true, fetch: {
            return Signal { subscriber in
                for item in items { subscriber.putNext(item) }
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }, keepDuration: .general, attemptSynchronously: false).start(next: { value in
            if value.complete {
                result = value
                sem.signal()
            }
        })
        _ = sem.wait(timeout: .now() + 5.0)
        disp.dispose()
        let size1 = result?.size ?? -1
        let hdr = result.map { p2aHasHeader($0.path) } ?? false
        let readOk = result.flatMap { mediaBox.readContent($0) } == data
        var cached: MediaResourceData?
        let again = DispatchSemaphore(value: 0)
        let againDisp = mediaBox.customResourceData(id: name, baseResourceId: "res", pathExtension: nil, complete: true, fetch: nil, keepDuration: .general, attemptSynchronously: true).start(next: { value in
            cached = value
            again.signal()
        })
        _ = again.wait(timeout: .now() + 5.0)
        againDisp.dispose()
        customResults.append([size1, hdr, readOk, cached?.size ?? -1])
    }

    mediaBox.storeResourceData(MediaResourceId("from"), data: data, synchronous: true)
    mediaBox.copyResourceData(from: MediaResourceId("from"), to: MediaResourceId("copied"), synchronous: true)
    mediaBox.moveResourceData(from: MediaResourceId("from"), to: MediaResourceId("moved"), synchronous: true)
    let fromExists = FileManager.default.fileExists(atPath: mediaBox.storePathsForId(MediaResourceId("from")).complete)
    let copiedRd = p2aCompleteData(mediaBox, MediaResourceId("copied"))
    let movedRd = p2aCompleteData(mediaBox, MediaResourceId("moved"))
    let copiedReadOk = copiedRd.flatMap { mediaBox.readContent($0) } == data
    let movedReadOk = movedRd.flatMap { mediaBox.readContent($0) } == data
    let purged = DispatchSemaphore(value: 0)
    mediaBox.purgeResourceStorage([MediaResourceId("moved")], completion: { purged.signal() })
    _ = purged.wait(timeout: .now() + 5.0)
    let movedAfterPurge = FileManager.default.fileExists(atPath: mediaBox.storePathsForId(MediaResourceId("moved")).complete)
    return [
        reprHdr,
        reprReadOk,
        customResults[0],
        customResults[1],
        fromExists,
        copiedRd?.size ?? -1,
        copiedReadOk,
        movedRd?.size ?? -1,
        movedReadOk,
        movedAfterPurge
    ]
}

private func p2aMigrate(_ mediaBox: MediaBox, now: Int = Int(Date().timeIntervalSince1970), willCommit: ((String) -> Void)? = nil) -> MediaBoxEncryptionMigrationResult {
    var result = MediaBoxEncryptionMigrationResult()
    let sem = DispatchSemaphore(value: 0)
    mediaBox.migrateExistingFilesToEncryption(now: now, willCommit: willCommit, completion: { value in
        result = value
        sem.signal()
    })
    precondition(sem.wait(timeout: .now() + 25.0) == .success)
    return result
}

private func p2aSetModified(_ path: String, secondsAgo: Int) {
    let date = Date(timeIntervalSinceNow: -Double(secondsAgo))
    try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
}

private func p2aMigEncryptsPlainKeepsLinks() -> [Any] {
    let root = p2aTempDir("mig1")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    let first = p2aPayload(120_000, seed: 1)
    let second = p2aPayload(70, seed: 2)
    let representation = p2aPayload(4000, seed: 3)
    let linkedOk: Bool
    let reprPath: String
    let plainHdrFirst: Bool
    let plainHdrRepr: Bool
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("first"), data: first, synchronous: true)
        plain.storeResourceData(MediaResourceId("second"), data: second, synchronous: true)
        linkedOk = plain.completedResourceStoragePath(id: MediaResourceId("first"), pathExtension: "jpg") == mediaPath + "/first.jpg"
        let sem = DispatchSemaphore(value: 0)
        plain.storeCachedResourceRepresentation("first", representationId: "thumb", keepDuration: .general, data: representation, completion: { _ in sem.signal() })
        precondition(sem.wait(timeout: .now() + 10) == .success)
        plain.dataQueue.sync {}
        reprPath = plain.cachedRepresentationStoragePathForId("first", representationId: "thumb", keepDuration: .general)
        plainHdrFirst = p2aHasHeader(mediaPath + "/first")
        plainHdrRepr = p2aHasHeader(reprPath)
        p2aSettle(plain)
    }
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let res = p2aMigrate(encrypted)
    let allHdr = [mediaPath + "/first", mediaPath + "/first.jpg", mediaPath + "/second", reprPath].allSatisfy { p2aHasHeader($0) }
    let sameInode = p2aInode(mediaPath + "/first") == p2aInode(mediaPath + "/first.jpg")
    let r1 = MediaBoxContent.read(path: mediaPath + "/first") == first
    let r1Link = MediaBoxContent.read(path: mediaPath + "/first.jpg") == first
    let r2 = MediaBoxContent.read(path: mediaPath + "/second") == second
    let rRepr = MediaBoxContent.read(path: reprPath) == representation
    let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: mediaPath)) ?? []).filter { $0.hasSuffix(".mbcopy") || $0.hasSuffix(".mbtmp") }.count
    let again = p2aMigrate(encrypted)
    return [linkedOk, plainHdrFirst, plainHdrRepr, res.encrypted, res.failed, allHdr, sameInode, r1, r1Link, r2, rRepr, leftovers, again.encrypted, again.alreadyEncrypted]
}

private func p2aMigInUseDeferred() -> [Any] {
    let root = p2aTempDir("mig2")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("kept"), data: Data(repeating: 1, count: 100), synchronous: true)
        p2aSettle(plain)
    }
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let keep = encrypted.keepResource(id: MediaResourceId("kept")).start()
    encrypted.dataQueue.sync {}
    let deferred = p2aMigrate(encrypted)
    let hdrWhileKept = p2aHasHeader(mediaPath + "/kept")
    keep.dispose()
    encrypted.dataQueue.sync {}
    let migrated = p2aMigrate(encrypted)
    let hdrAfter = p2aHasHeader(mediaPath + "/kept")
    let contentOk = MediaBoxContent.read(path: mediaPath + "/kept") == Data(repeating: 1, count: 100)
    return [deferred.deferred, hdrWhileKept, migrated.encrypted, hdrAfter, contentOk]
}

private func p2aMigStaleRemovedFreshKept() -> [Any] {
    let root = p2aTempDir("mig3")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("stale"), range: 0 ..< 1000, data: Data(repeating: 2, count: 1000))
        plain.storeResourceData(MediaResourceId("fresh"), range: 0 ..< 1000, data: Data(repeating: 3, count: 1000))
        p2aSettle(plain)
    }
    let stalePartial = mediaPath + "/stale_partial"
    precondition(FileManager.default.fileExists(atPath: stalePartial))
    p2aSetModified(stalePartial, secondsAgo: 8 * p2aDay)
    p2aSetModified(mediaPath + "/fresh_partial", secondsAgo: 2 * 3600)
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let res = p2aMigrate(encrypted)
    return [
        res.removedStalePartials,
        FileManager.default.fileExists(atPath: stalePartial),
        FileManager.default.fileExists(atPath: stalePartial + ".meta"),
        FileManager.default.fileExists(atPath: mediaPath + "/fresh_partial"),
        FileManager.default.fileExists(atPath: mediaPath + "/fresh_partial.meta"),
        p2aHasHeader(mediaPath + "/fresh_partial"),
        MediaBoxContent.read(path: mediaPath + "/fresh_partial", offset: 0, count: 1000) == Data(repeating: 3, count: 1000)
    ]
}

private func p2aMigReplacedKeyRemoved() -> [Any] {
    let root = p2aTempDir("mig4")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    let linkedPath: String
    let reprPath: String
    let prevHdrSealed: Bool
    let prevHdrRepr: Bool
    do {
        let previous = MediaBox(basePath: mediaPath, isMainProcess: false)
        previous.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 4, key: Data(repeating: 9, count: 32))! }
        previous.encryptWrites = true
        previous.storeResourceData(MediaResourceId("sealed"), data: p2aPayload(5000, seed: 5), synchronous: true)
        linkedPath = previous.completedResourceStoragePath(id: MediaResourceId("sealed"), pathExtension: "mp4") ?? (mediaPath + "/sealed.mp4")
        let sem = DispatchSemaphore(value: 0)
        previous.storeCachedResourceRepresentation("sealed", representationId: "thumb", keepDuration: .general, data: Data(repeating: 4, count: 300), completion: { _ in sem.signal() })
        precondition(sem.wait(timeout: .now() + 10) == .success)
        previous.dataQueue.sync {}
        reprPath = previous.cachedRepresentationStoragePathForId("sealed", representationId: "thumb", keepDuration: .general)
        prevHdrSealed = p2aHasHeader(mediaPath + "/sealed")
        prevHdrRepr = p2aHasHeader(reprPath)
        p2aSettle(previous)
    }
    let plainData = p2aPayload(700, seed: 6)
    precondition(FileManager.default.createFile(atPath: mediaPath + "/plain", contents: plainData))

    let current = MediaBox(basePath: mediaPath, isMainProcess: false)
    current.encryptionKeyProvider = { p2aMigKey }
    current.encryptWrites = true
    defer { p2aSettle(current) }
    let sealedUnreadableBefore = MediaBoxContent.read(path: mediaPath + "/sealed") == nil
    let res = p2aMigrate(current)
    current.dataQueue.sync {}
    let purgedSem = DispatchSemaphore(value: 0)
    current.dataQueue.async { purgedSem.signal() }
    precondition(purgedSem.wait(timeout: .now() + 10) == .success)
    let sealedLeft = FileManager.default.fileExists(atPath: mediaPath + "/sealed")
    let linkedLeft = FileManager.default.fileExists(atPath: linkedPath)
    let reprLeft = FileManager.default.fileExists(atPath: reprPath)
    let plainReadOk = MediaBoxContent.read(path: mediaPath + "/plain") == plainData
    let plainHdr = p2aHasHeader(mediaPath + "/plain")
    let suspendedAfter = current.isResourceStorageSuspended(MediaResourceId("sealed"))
    let refetched = p2aPayload(5000, seed: 15)
    current.storeResourceData(MediaResourceId("sealed"), data: refetched, synchronous: true)
    let refetchedHdr = p2aHasHeader(mediaPath + "/sealed")
    let refetchedRead = MediaBoxContent.read(path: mediaPath + "/sealed") == refetched
    let delivered = DispatchSemaphore(value: 0)
    let disp = current.resourceData(id: MediaResourceId("sealed")).start(next: { value in
        if value.complete && value.read() == refetched { delivered.signal() }
    })
    let deliveredOk = delivered.wait(timeout: .now() + 5) == .success
    disp.dispose()
    return [prevHdrSealed, prevHdrRepr, sealedUnreadableBefore, res.removedUnreadable, res.encrypted, sealedLeft, linkedLeft, reprLeft, plainReadOk, plainHdr, suspendedAfter, refetchedHdr, refetchedRead, deliveredOk]
}

private func p2aMigLateLinkDefers() -> [Any] {
    let root = p2aTempDir("mig5")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    let data = p2aPayload(4000, seed: 8)
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("late"), data: data, synchronous: true)
        p2aSettle(plain)
    }
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let lateLink = mediaPath + "/late.mp4"
    let deferred = p2aMigrate(encrypted, willCommit: { path in _ = link(path, lateLink) })
    let hdrAfterDefer = p2aHasHeader(mediaPath + "/late")
    let inodeEqBefore = p2aInode(mediaPath + "/late") == p2aInode(lateLink)
    let migrated = p2aMigrate(encrypted)
    let hdrLate = p2aHasHeader(mediaPath + "/late")
    let hdrLink = p2aHasHeader(lateLink)
    let inodeEqAfter = p2aInode(mediaPath + "/late") == p2aInode(lateLink)
    let readOk = MediaBoxContent.read(path: lateLink) == data
    return [deferred.deferred, deferred.encrypted, hdrAfterDefer, inodeEqBefore, migrated.encrypted, hdrLate, hdrLink, inodeEqAfter, readOk]
}

private func p2aMigFreshPartialSparse() -> [Any] {
    let root = p2aTempDir("mig6")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    let head = p2aPayload(1000, seed: 21)
    let tail = p2aPayload(1000, seed: 22)
    let far: Int64 = 48 * 1024 * 1024
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("sparse"), range: 0 ..< 1000, data: head)
        plain.storeResourceData(MediaResourceId("sparse"), range: far ..< far + 1000, data: tail)
        p2aSettle(plain)
    }
    let partial = mediaPath + "/sparse_partial"
    precondition(!p2aHasHeader(partial))
    let metaBefore = FileManager.default.contents(atPath: partial + ".meta")
    precondition(metaBefore != nil)

    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let recent = p2aMigrate(encrypted)
    let hdrRecent = p2aHasHeader(partial)
    p2aSetModified(partial, secondsAgo: 2 * 3600)
    let res = p2aMigrate(encrypted)
    let hdrMigrated = p2aHasHeader(partial)
    let metaPreserved = FileManager.default.contents(atPath: partial + ".meta") == metaBefore
    let headOk = MediaBoxContent.read(path: partial, offset: 0, count: 1000) == head
    let tailOk = MediaBoxContent.read(path: partial, offset: far, count: 1000) == tail
    var info = stat()
    precondition(lstat(partial, &info) == 0)
    let sizeOk = Int64(info.st_size) == MediaBoxFileCipher.headerLength + far + 1000
    let sparseOk = Int64(info.st_blocks) * 512 < 8 * 1024 * 1024
    let mbcopyExists = FileManager.default.fileExists(atPath: partial + ".mbcopy")

    let middle = p2aPayload(1000, seed: 23)
    encrypted.storeResourceData(MediaResourceId("sparse"), range: 1000 ..< 2000, data: middle)
    encrypted.dataQueue.sync {}
    let hdrAfterWrite = p2aHasHeader(partial)
    let middleOk = MediaBoxContent.read(path: partial, offset: 1000, count: 1000) == middle
    let headStillOk = MediaBoxContent.read(path: partial, offset: 0, count: 1000) == head
    return [recent.deferred, hdrRecent, res.encrypted, res.failed, hdrMigrated, metaPreserved, headOk, tailOk, sizeOk, sparseOk, mbcopyExists, hdrAfterWrite, middleOk, headStillOk]
}

private func p2aMigNoKeyOrWritesOff() -> [Any] {
    let root = p2aTempDir("mig7")
    p2aInitTempBox(root)
    let mediaPath = root + "/media"
    let data = p2aPayload(500, seed: 9)
    let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
    defer { p2aSettle(plain) }
    plain.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
    let before = p2aInode(mediaPath + "/a")
    let r1Zero = p2aMigrate(plain) == MediaBoxEncryptionMigrationResult()
    let keyed = MediaBox(basePath: mediaPath, isMainProcess: false)
    defer { p2aSettle(keyed) }
    keyed.encryptionKeyProvider = { p2aMigKey }
    keyed.encryptWrites = false
    let r2Zero = p2aMigrate(keyed) == MediaBoxEncryptionMigrationResult()
    let sameInode = p2aInode(mediaPath + "/a") == before
    let sameBytes = FileManager.default.contents(atPath: mediaPath + "/a") == data
    return [r1Zero, r2Zero, sameInode, sameBytes]
}

private func p2aMigInternalNeverCandidates() -> [Any] {
    let root = p2aTempDir("mig8")
    let dir = root + "/scan"
    try! FileManager.default.createDirectory(atPath: dir + "/storage", withIntermediateDirectories: true)
    for name in ["resource", "resource.jpg", "resource_partial", "resource_partial.meta", ".encryption-configured", ".hidden", "x.mbtmp", "x.mbcopy"] {
        precondition(FileManager.default.createFile(atPath: dir + "/" + name, contents: Data([1])))
    }
    precondition(link(dir + "/resource", dir + "/resource.link") == 0)
    let groups = MediaBox.migrationGroups(directory: dir)
    let names = Set(groups.flatMap { $0.names }).sorted()
    let linked = groups.first(where: { $0.names.contains("resource") })
    let repr = MediaBoxEncryptionMigrationGroup(directory: dir, names: ["abc:thumb", "abc:thumb_partial"], device: 0, inode: 0, size: 0, modified: timespec())
    return [
        names,
        linked?.names ?? [],
        linked?.primaryName ?? "",
        Array(linked?.resourceIds(isRepresentation: false) ?? []).sorted(),
        Array(repr.resourceIds(isRepresentation: true)).sorted()
    ]
}

private func p2aLegacyGroups(directory: String) -> [MediaBoxEncryptionMigrationGroup] {
    guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else { return [] }
    var groups: [String: (names: [String], info: stat)] = [:]
    var order: [String] = []
    for name in names {
        if name.hasPrefix(".") || MediaBoxEncryption.isInternalFileName(name) || name.hasSuffix(".meta") { continue }
        if name == "storage" || name == "cache-storage" || name == "cache" || name == "short-cache" || name == "animation-cache" { continue }
        var info = stat()
        if lstat(directory + "/" + name, &info) != 0 || (info.st_mode & S_IFMT) != S_IFREG { continue }
        let k = "\(info.st_dev):\(info.st_ino)"
        if groups[k] == nil {
            groups[k] = ([name], info)
            order.append(k)
        } else {
            groups[k]?.names.append(name)
        }
    }
    return order.compactMap { k in
        guard let v = groups[k] else { return nil }
        return MediaBoxEncryptionMigrationGroup(directory: directory, names: v.names.sorted(), device: v.info.st_dev, inode: v.info.st_ino, size: v.info.st_size, modified: v.info.st_mtimespec)
    }
}

private func p2aDescribeGroups(_ groups: [MediaBoxEncryptionMigrationGroup]) -> [String] {
    return groups.map { g in
        "\(g.names.joined(separator: "|")) \(g.device):\(g.inode) \(g.size) \(g.modified.tv_sec).\(g.modified.tv_nsec) \(g.primaryName)"
    }.sorted()
}

private func p2aMigStreamingScanMatchesFull() -> [Any] {
    let root = p2aTempDir("mig9")
    let dir = root + "/stream"
    for folder in ["storage", "cache", "sub"] {
        try! FileManager.default.createDirectory(atPath: dir + "/" + folder, withIntermediateDirectories: true)
    }
    for i in 0 ..< 600 {
        precondition(FileManager.default.createFile(atPath: dir + "/file\(i)", contents: Data(repeating: UInt8(i % 251), count: i % 17)))
    }
    for name in ["a", "b", "c", "p_partial", "p_partial.meta", "q_partial", "abc:thumb", "abc:thumb_partial", ".encryption-configured", ".encryption-migrated", ".hidden", "x.mbtmp", "x.mbcopy", "sub/inner"] {
        precondition(FileManager.default.createFile(atPath: dir + "/" + name, contents: Data(name.utf8)))
    }
    precondition(link(dir + "/a", dir + "/a.jpg") == 0)
    precondition(link(dir + "/b", dir + "/b.mp4") == 0)
    precondition(link(dir + "/b", dir + "/b.mov") == 0)
    precondition(link(dir + "/c", dir + "/sub/c.link") == 0)
    precondition(link(dir + "/file7", dir + "/file7.png") == 0)
    precondition(symlink(dir + "/file1", dir + "/symlinked") == 0)

    let legacy = p2aDescribeGroups(p2aLegacyGroups(directory: dir))
    var batchMatches = 0
    for bs in [1, 7, 256, 10_000] {
        if p2aDescribeGroups(MediaBox.migrationGroups(directory: dir, batchSize: bs)) == legacy {
            batchMatches += 1
        }
    }
    let groups = MediaBox.migrationGroups(directory: dir, batchSize: 7)
    let bNames = groups.first(where: { $0.names.contains("b") })?.names ?? []
    let cNames = groups.first(where: { $0.names.contains("c") })?.names ?? []
    let pNames = groups.first(where: { $0.names.contains("p_partial") })?.names ?? []

    var stopped = 0
    var unchanged = 0
    let stopScan = MediaBox.scanMigrationGroups(directory: dir, changedSince: nil, unchanged: &unchanged, environment: MediaBoxEncryptionMigrationEnvironment(), batchSize: 5, { batch in
        stopped += batch.count
        return stopped < 10
    })
    let stopStatus = stopScan == .stopped ? "stopped" : "other"

    var allUnchanged = 0
    var visited = 0
    let finScan = MediaBox.scanMigrationGroups(directory: dir, changedSince: Int(Int32.max), unchanged: &allUnchanged, environment: MediaBoxEncryptionMigrationEnvironment(), { batch in
        visited += batch.count
        return true
    })
    let finStatus = finScan == .finished ? "finished" : "other"
    let sinceZeroMatches = p2aDescribeGroups(MediaBox.migrationGroups(directory: dir, changedSince: 0)) == legacy
    let missingEmpty = MediaBox.migrationGroups(directory: dir + "/missing").isEmpty
    return [legacy.count, batchMatches, bNames, cNames, pNames, stopStatus, stopped, finStatus, visited, allUnchanged, sinceZeroMatches, missingEmpty]
}

private func p2aMigCompletedSkipsUnchanged() -> [Any] {
    let root = p2aTempDir("mig10")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let firstPlain = p2aPayload(3000, seed: 31)
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("plain"), data: firstPlain, synchronous: true)
        p2aSettle(plain)
    }
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    for i in 0 ..< 5 {
        encrypted.storeResourceData(MediaResourceId("sealed\(i)"), data: p2aPayload(500, seed: UInt32(40 + i)), synchronous: true)
    }
    let markerBefore = FileManager.default.fileExists(atPath: markerPath)
    p2aWaitNextSecond()
    let full = p2aMigrate(encrypted)
    let markerAfter = FileManager.default.fileExists(atPath: markerPath)
    p2aWaitNextSecond()
    let second = p2aMigrate(encrypted)
    let quiet = p2aMigrate(encrypted)
    var expectedQuiet = MediaBoxEncryptionMigrationResult()
    expectedQuiet.unchanged = 6
    expectedQuiet.watermarkLag = 0
    let quietExact = quiet == expectedQuiet

    let late = p2aPayload(800, seed: 32)
    do {
        let olderBuild = MediaBox(basePath: mediaPath, isMainProcess: false)
        olderBuild.storeResourceData(MediaResourceId("late"), data: late, synchronous: true)
        p2aSettle(olderBuild)
    }
    let overwritten = p2aPayload(500, seed: 33)
    let handle = FileHandle(forWritingAtPath: mediaPath + "/sealed3")!
    handle.truncateFile(atOffset: 0)
    handle.write(overwritten)
    handle.closeFile()
    let lateHdrBefore = p2aHasHeader(mediaPath + "/late")
    let sealed3HdrBefore = p2aHasHeader(mediaPath + "/sealed3")

    let found = p2aMigrate(encrypted)
    return [
        markerBefore,
        [full.encrypted, full.alreadyEncrypted, full.unchanged, full.watermarkLag ?? -1],
        markerAfter,
        [second.encrypted, second.alreadyEncrypted, second.unchanged],
        quietExact,
        lateHdrBefore,
        sealed3HdrBefore,
        [found.encrypted, found.unchanged],
        MediaBoxContent.read(path: mediaPath + "/late") == late,
        MediaBoxContent.read(path: mediaPath + "/sealed3") == overwritten,
        MediaBoxContent.read(path: mediaPath + "/plain") == firstPlain
    ]
}

private func p2aMigWatermarkKeyClock() -> [Any] {
    let root = p2aTempDir("mig11")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let cipher = MediaBoxFileCipher(key: p2aMigKey)
    let marker = cipher.migrationMarker(watermark: 1_700_000_000)
    let decodedPos = cipher.migrationWatermark(marker: marker) ?? 0
    let decodedNeg = cipher.migrationWatermark(marker: cipher.migrationMarker(watermark: -5)) ?? 0
    let sameIdOtherKey = MediaBoxFileCipher(key: MediaBoxEncryptionKey(id: p2aMigKey.id, key: Data(repeating: 7, count: 32))!)
    let otherKeyNil = sameIdOtherKey.migrationWatermark(marker: marker) == nil
    var corruptedNil = 0
    for index in [0, 8, 9, 12, 16, 23, 24, 55] {
        var corrupted = marker
        corrupted[index] ^= 1
        if cipher.migrationWatermark(marker: corrupted) == nil { corruptedNil += 1 }
    }
    let shortNil = cipher.migrationWatermark(marker: marker.prefix(55)) == nil
    let internalMarker = MediaBoxEncryption.isInternalFileName(MediaBoxEncryption.migrationMarkerName)

    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let now = Int(Date().timeIntervalSince1970)
    let wroteFuture = MediaBox.writeMigrationWatermark(basePath: mediaPath, cipher: cipher, watermark: now + 1000)
    let futureRejected = MediaBox.migrationWatermark(basePath: mediaPath, cipher: cipher, now: now) == nil
    let futureUnchanged = p2aMigrate(encrypted).unchanged
    let wroteOther = MediaBox.writeMigrationWatermark(basePath: mediaPath, cipher: sameIdOtherKey, watermark: now + 1000)
    let otherRejected = MediaBox.migrationWatermark(basePath: mediaPath, cipher: cipher, now: now + 2000) == nil
    let otherRes = p2aMigrate(encrypted)
    let rewritten = FileManager.default.contents(atPath: markerPath)!
    let rewrittenValid = cipher.migrationWatermark(marker: rewritten) != nil
    let rewrittenRejectedByOther = sameIdOtherKey.migrationWatermark(marker: rewritten) == nil
    let tmpExists = FileManager.default.fileExists(atPath: markerPath + ".mbtmp")
    return [
        marker.count,
        decodedPos,
        decodedNeg,
        otherKeyNil,
        corruptedNil,
        shortNil,
        internalMarker,
        wroteFuture,
        futureRejected,
        futureUnchanged,
        wroteOther,
        otherRejected,
        otherRes.unchanged,
        otherRes.alreadyEncrypted,
        rewrittenValid,
        rewrittenRejectedByOther,
        tmpExists
    ]
}

private func p2aMigInterruptedKeepsWatermark() -> [Any] {
    let root = p2aTempDir("mig12")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let firstAlready: Int
    let earlierMarker: Data
    do {
        let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
        encrypted.encryptionKeyProvider = { p2aMigKey }
        encrypted.encryptWrites = true
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        p2aWaitNextSecond()
        firstAlready = p2aMigrate(encrypted).alreadyEncrypted
        earlierMarker = FileManager.default.contents(atPath: markerPath)!
        p2aSettle(encrypted)
    }
    do {
        let olderBuild = MediaBox(basePath: mediaPath, isMainProcess: false)
        for i in 0 ..< 3 {
            olderBuild.storeResourceData(MediaResourceId("late\(i)"), data: p2aPayload(400, seed: UInt32(50 + i)), synchronous: true)
        }
        p2aSettle(olderBuild)
    }
    p2aWaitNextSecond()

    var interrupted: MediaBox? = MediaBox(basePath: mediaPath, isMainProcess: false)
    interrupted?.encryptionKeyProvider = { p2aMigKey }
    interrupted?.encryptWrites = true
    let isReleased: () -> Bool = { [weak box = interrupted] in box == nil }
    var markerDuringCommit: Data?
    var result = MediaBoxEncryptionMigrationResult()
    let done = DispatchSemaphore(value: 0)
    interrupted?.migrateExistingFilesToEncryption(willCommit: { _ in
        markerDuringCommit = FileManager.default.contents(atPath: markerPath)
        interrupted = nil
    }, completion: { value in
        result = value
        done.signal()
    })
    precondition(done.wait(timeout: .now() + 25.0) == .success)
    let releasedOk = isReleased()
    let duringEq = markerDuringCommit == earlierMarker
    let afterInterruptEq = FileManager.default.contents(atPath: markerPath) == earlierMarker

    let resumed = MediaBox(basePath: mediaPath, isMainProcess: false)
    resumed.encryptionKeyProvider = { p2aMigKey }
    resumed.encryptWrites = true
    defer { p2aSettle(resumed) }
    let finished = p2aMigrate(resumed)
    let allLateHdr = (0 ..< 3).allSatisfy { p2aHasHeader(mediaPath + "/late\($0)") }
    let markerUpdated = FileManager.default.contents(atPath: markerPath) != earlierMarker
    return [firstAlready, releasedOk, result.encrypted, duringEq, afterInterruptEq, finished.encrypted, finished.alreadyEncrypted, finished.unchanged, allLateHdr, markerUpdated]
}

private func p2aMigDeferredHoldsWatermark() -> [Any] {
    let root = p2aTempDir("mig13")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    do {
        let plain = MediaBox(basePath: mediaPath, isMainProcess: false)
        plain.storeResourceData(MediaResourceId("kept"), data: Data(repeating: 5, count: 300), synchronous: true)
        plain.storeResourceData(MediaResourceId("young"), range: 0 ..< 1000, data: Data(repeating: 6, count: 1000))
        p2aSettle(plain)
    }
    p2aWaitNextSecond()
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    let keep = encrypted.keepResource(id: MediaResourceId("kept")).start()
    encrypted.dataQueue.sync {}
    let first = p2aMigrate(encrypted)
    let keptHdrBefore = p2aHasHeader(mediaPath + "/kept")
    p2aWaitNextSecond()
    p2aWaitNextSecond()
    keep.dispose()
    encrypted.dataQueue.sync {}
    let second = p2aMigrate(encrypted, now: Int(Date().timeIntervalSince1970) + 2 * 3600)
    return [
        first.deferred,
        keptHdrBefore,
        second.encrypted,
        second.unchanged,
        MediaBoxContent.read(path: mediaPath + "/kept") == Data(repeating: 5, count: 300),
        MediaBoxContent.read(path: mediaPath + "/young_partial", offset: 0, count: 1000) == Data(repeating: 6, count: 1000)
    ]
}

private func p2aMigFailedDirReadNoWatermark() -> [Any] {
    let root = p2aTempDir("mig14")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let hidden = Data(repeating: 0x42, count: 500)
    let cases: [(String, mode_t?)] = [("short-cache", 0), ("cache", 0o444), ("readdir", nil)]
    var caseResults: [[Any]] = []
    for (index, (folder, mode)) in cases.enumerated() {
        unlink(markerPath)
        let dir = mode == nil ? mediaPath + "/cache" : mediaPath + "/" + folder
        let path = dir + "/hidden\(index):thumb"
        precondition(FileManager.default.createFile(atPath: path, contents: hidden))
        p2aWaitNextSecond()
        if let mode = mode {
            precondition(chmod(dir, mode) == 0)
        } else {
            MediaBox.migrationEnvironment.readDirectoryEntry = { _ in
                errno = EIO
                return nil
            }
        }
        let failed = p2aMigrate(encrypted)
        chmod(dir, 0o755)
        MediaBox.migrationEnvironment.readDirectoryEntry = { readdir($0) }
        let failedLagNil = failed.watermarkLag == nil
        let markerAfterFail = FileManager.default.fileExists(atPath: markerPath)
        let hdrAfterFail = p2aHasHeader(path)
        p2aWaitNextSecond()
        let restored = p2aMigrate(encrypted)
        caseResults.append([
            failedLagNil,
            markerAfterFail,
            hdrAfterFail,
            restored.unchanged,
            restored.watermarkLag != nil,
            p2aHasHeader(path),
            MediaBoxContent.read(path: path) == hidden
        ])
    }
    try! FileManager.default.removeItem(atPath: mediaPath + "/short-cache")
    let missing = p2aMigrate(encrypted)
    return [caseResults[0], caseResults[1], caseResults[2], missing.watermarkLag ?? -1, FileManager.default.fileExists(atPath: markerPath)]
}

private func p2aMigRenamedInAfterScan() -> [Any] {
    let root = p2aTempDir("mig15")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    let probeDir = root + "/probe"
    try! FileManager.default.createDirectory(atPath: probeDir, withIntermediateDirectories: true)
    let probeOk = MediaBox.renameUpdatesChangeTime(directory: probeDir)
    let probeEmpty = ((try? FileManager.default.contentsOfDirectory(atPath: probeDir)) ?? ["?"]).isEmpty
    let missingProbe = MediaBox.renameUpdatesChangeTime(directory: probeDir + "/missing")
    var waited = false
    let probeAfterWait = MediaBox.renameUpdatesChangeTime(directory: probeDir, afterWait: { _ in waited = true })
    let localVol = MediaBox.isLocalVolume(probeDir)

    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let outside = root + "/outside"
    try! FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let first = p2aPayload(600, seed: 61)
    let firstOutside = outside + "/first"
    precondition(FileManager.default.createFile(atPath: firstOutside, contents: first))
    p2aWaitNextSecond()
    let lag1 = p2aMigrate(encrypted).watermarkLag ?? -1
    p2aWaitNextSecond()
    precondition(rename(firstOutside, mediaPath + "/first") == 0)
    let afterRename = p2aMigrate(encrypted)
    let readFirst = MediaBoxContent.read(path: mediaPath + "/first") == first

    MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in false }
    let markerBeforeFalse = FileManager.default.fileExists(atPath: markerPath)
    let second = p2aPayload(600, seed: 62)
    let secondOutside = outside + "/second"
    precondition(FileManager.default.createFile(atPath: secondOutside, contents: second))
    p2aWaitNextSecond()
    let unproven = p2aMigrate(encrypted)
    let markerAfterFalse = FileManager.default.fileExists(atPath: markerPath)
    p2aWaitNextSecond()
    precondition(rename(secondOutside, mediaPath + "/second") == 0)
    let found = p2aMigrate(encrypted)
    let readSecond = MediaBoxContent.read(path: mediaPath + "/second") == second
    return [
        probeOk, probeEmpty, missingProbe, probeAfterWait, waited, localVol,
        lag1, afterRename.encrypted, afterRename.unchanged, readFirst,
        markerBeforeFalse, unproven.unchanged, unproven.alreadyEncrypted, unproven.watermarkLag == nil, markerAfterFalse,
        found.encrypted, found.unchanged, found.watermarkLag == nil, readSecond
    ]
}

private func p2aMigWrittenBehindCursor() -> [Any] {
    let root = p2aTempDir("mig16")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let thumbnail = mediaPath + "/cache/sealed:thumb"
    precondition(FileManager.default.createFile(atPath: thumbnail, contents: Data(repeating: 2, count: 300)))
    let late = p2aPayload(700, seed: 71)
    p2aWaitNextSecond()
    let first = p2aMigrate(encrypted, willCommit: { path in
        if path == thumbnail {
            precondition(FileManager.default.createFile(atPath: mediaPath + "/late", contents: late))
            p2aWaitNextSecond()
        }
    })
    let lateHdrAfterFirst = p2aHasHeader(mediaPath + "/late")
    let second = p2aMigrate(encrypted)
    return [first.encrypted, first.watermarkLag ?? -1, lateHdrAfterFirst, second.encrypted, MediaBoxContent.read(path: mediaPath + "/late") == late]
}

private func p2aMigDefaultSlackTwoSeconds() -> [Any] {
    let root = p2aTempDir("mig17")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    let defaultSlack = MediaBox.migrationEnvironment.watermarkSlack
    let mediaPath = root + "/media"
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    p2aWaitNextSecond()
    p2aWaitNextSecond()
    p2aWaitNextSecond()
    let first = p2aMigrate(encrypted)
    let recent = p2aPayload(400, seed: 81)
    precondition(FileManager.default.createFile(atPath: mediaPath + "/recent", contents: recent))
    let second = p2aMigrate(encrypted)
    return [defaultSlack, first.alreadyEncrypted, first.watermarkLag ?? -1, second.unchanged, second.encrypted, MediaBoxContent.read(path: mediaPath + "/recent") == recent]
}

private func p2aMigClockStepNoWatermark() -> [Any] {
    let root = p2aTempDir("mig18")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let wall = Int64(Date().timeIntervalSince1970) * 1_000_000_000
    var out: [[Any]] = []
    for step in [Int64(5_000_000_000), Int64(-5_000_000_000), Int64(500_000_000)] {
        unlink(markerPath)
        var calls = 0
        MediaBox.migrationEnvironment.clock = {
            calls += 1
            return calls == 1 ? (wall, 0) : (wall + step, 500_000_000)
        }
        let result = p2aMigrate(encrypted)
        out.append([calls, result.alreadyEncrypted, result.watermarkLag != nil, FileManager.default.fileExists(atPath: markerPath)])
    }
    return out
}

private func p2aMigOtherVolumeNoWatermark() -> [Any] {
    let root = p2aTempDir("mig19")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    let sameDevice = MediaBox.migrationDirectoriesShareDevice([root, root + "/missing", directory])
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    let firstLag = p2aMigrate(encrypted).watermarkLag ?? -1
    let markerAfterFirst = FileManager.default.fileExists(atPath: markerPath)

    var otherRoot: String?
    if let envRoot = ProcessInfo.processInfo.environment["MEDIABOX_HFS_ROOT"], !MediaBox.migrationDirectoriesShareDevice([root, envRoot]) {
        otherRoot = envRoot
    } else {
        let cwdBuild = FileManager.default.currentDirectoryPath + "/.build"
        if FileManager.default.fileExists(atPath: cwdBuild), !MediaBox.migrationDirectoriesShareDevice([root, cwdBuild]) {
            otherRoot = cwdBuild
        }
    }
    let plain = p2aPayload(300, seed: 91)
    let diffDevice: Bool
    let targetReadPath: String
    var cleanupDir: String?
    defer {
        if let dir = cleanupDir { try? FileManager.default.removeItem(atPath: dir) }
    }
    if let otherRoot = otherRoot {
        let elsewhere = otherRoot + "/p2a-xvol-" + UUID().uuidString
        try! FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        cleanupDir = elsewhere
        diffDevice = MediaBox.migrationDirectoriesShareDevice([root, elsewhere])
        try! FileManager.default.removeItem(atPath: mediaPath + "/short-cache")
        precondition(symlink(elsewhere, mediaPath + "/short-cache") == 0)
        let fd = open(elsewhere + "/sealed:thumb", O_WRONLY | O_CREAT | O_TRUNC, S_IRUSR | S_IWUSR)
        precondition(fd >= 0)
        let written = plain.withUnsafeBytes { bytes -> Int in
            write(fd, bytes.baseAddress!, bytes.count)
        }
        close(fd)
        precondition(written == plain.count)
        targetReadPath = mediaPath + "/short-cache/sealed:thumb"
    } else {
        diffDevice = MediaBox.migrationDirectoriesShareDevice([root, "/dev"])
        try! FileManager.default.removeItem(atPath: mediaPath + "/short-cache")
        precondition(symlink("/dev", mediaPath + "/short-cache") == 0)
        precondition(FileManager.default.createFile(atPath: mediaPath + "/plain", contents: plain))
        targetReadPath = mediaPath + "/plain"
    }
    let res = p2aMigrate(encrypted)
    let readOk = MediaBoxContent.read(path: targetReadPath) == plain
    return [sameDevice, diffDevice, firstLag, markerAfterFirst, res.unchanged, res.alreadyEncrypted, res.encrypted, res.watermarkLag == nil, FileManager.default.fileExists(atPath: markerPath), readOk]
}

private func p2aMigNonLocalNoWatermark() -> [Any] {
    let root = p2aTempDir("mig20")
    p2aInitTempBox(root)
    let saved = MediaBox.migrationEnvironment
    defer { MediaBox.migrationEnvironment = saved }
    MediaBox.migrationEnvironment.watermarkSlack = 0
    let mediaPath = root + "/media"
    let markerPath = mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    let encrypted = MediaBox(basePath: mediaPath, isMainProcess: false)
    encrypted.encryptionKeyProvider = { p2aMigKey }
    encrypted.encryptWrites = true
    defer { p2aSettle(encrypted) }
    encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
    p2aWaitNextSecond()
    let lag1 = p2aMigrate(encrypted).watermarkLag ?? -1
    let marker1 = FileManager.default.fileExists(atPath: markerPath)
    var asked: [String] = []
    var probed = false
    MediaBox.migrationEnvironment.isLocalVolume = { path in
        asked.append(path)
        return false
    }
    MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in
        probed = true
        return true
    }
    let remote = p2aMigrate(encrypted)
    return [lag1, marker1, asked == [mediaPath], probed, remote.unchanged, remote.alreadyEncrypted, remote.watermarkLag == nil, FileManager.default.fileExists(atPath: markerPath)]
}

func phase2MediaAProbe(_ op: [Any]) -> [Any] {
    switch op[1] as! String {
    case "v2_moved_temp_file": return p2aV2MovedTempFile()
    case "v2_moved_range_status_local": return p2aV2MovedRangeStatusLocal()
    case "v2_moved_trailing_size_no_meta": return p2aV2MovedTrailingSizeNoMeta()
    case "v2_failed_move_error": return p2aV2FailedMoveError()
    case "stale_empty_next_to_complete": return p2aStaleEmptyNextToComplete()
    case "stale_many_leftovers": return p2aStaleManyLeftovers()
    case "stale_sweep_yields_between_batches": return p2aStaleSweepYieldsBetweenBatches()
    case "stale_recent_empty_kept": return p2aStaleRecentEmptyKept()
    case "stale_old_with_data_kept": return p2aStaleOldWithDataKept()
    case "stale_active_download_cancel": return p2aStaleActiveDownloadCancel()
    case "stale_symlinks_dirs_kept": return p2aStaleSymlinksDirsKept()
    case "stale_removed_downloads_again": return p2aStaleRemovedDownloadsAgain()
    case "susp_resume_no_revive": return p2aSuspResumeNoRevive()
    case "susp_unrelated_write_copy": return p2aSuspUnrelatedWriteCopy()
    case "susp_async_repr_no_partial": return p2aSuspAsyncReprNoPartial()
    case "susp_drops_queued_repr": return p2aSuspDropsQueuedRepr()
    case "susp_custom_repr_old_gen": return p2aSuspCustomReprOldGen()
    case "susp_queued_temp_repr_discarded": return p2aSuspQueuedTempReprDiscarded()
    case "susp_one_no_cancel_other_repr": return p2aSuspOneNoCancelOtherRepr()
    case "susp_new_fetch_restart": return p2aSuspNewFetchRestart()
    case "susp_waits_active_write": return p2aSuspWaitsActiveWrite()
    case "susp_unrelated_no_wait_slow": return p2aSuspUnrelatedNoWaitSlow()
    case "susp_inside_own_write_no_deadlock": return p2aSuspInsideOwnWriteNoDeadlock()
    case "susp_completed_path_no_link": return p2aSuspCompletedPathNoLink()
    case "susp_resource_data_no_link": return p2aSuspResourceDataNoLink()
    case "susp_purge_tracked_no_scan": return p2aSuspPurgeTrackedNoScan()
    case "susp_purge_scan_untracked": return p2aSuspPurgeScanUntracked()
    case "susp_restore_pending_purge": return p2aSuspRestorePendingPurge()
    case "susp_first_phase_before_scan": return p2aSuspFirstPhaseBeforeScan()
    case "susp_relaunch_interrupted_purge": return p2aSuspRelaunchInterruptedPurge()
    case "susp_journal_keeps_other_instance": return p2aSuspJournalKeepsOtherInstance()
    case "susp_damaged_journal_replaced": return p2aSuspDamagedJournalReplaced()
    case "susp_purge_notifies_off_queue": return p2aSuspPurgeNotifiesOffQueue()
    case "susp_scan_dotted_ids": return p2aSuspScanDottedIds()
    case "susp_scan_any_ext_dot_free": return p2aSuspScanAnyExtDotFree()
    case "susp_scan_colons": return p2aSuspScanColons()
    case "susp_second_lock_cycle_journal": return p2aSuspSecondLockCycleJournal()
    case "susp_launch_leaves_live_alone": return p2aSuspLaunchLeavesLiveAlone()
    case "susp_purge_no_wait_post_resume": return p2aSuspPurgeNoWaitPostResume()
    case "susp_journal_hidden_in_root": return p2aSuspJournalHiddenInRoot()
    case "susp_relaunch_reused_pid": return p2aSuspRelaunchReusedPid()
    case "susp_relaunch_dead_instance_same_pid": return p2aSuspRelaunchDeadInstanceSamePid()
    case "susp_lock_purge_keeps_backstop": return p2aSuspLockPurgeKeepsBackstop()
    case "enc_keystream_ref": return p2aEncKeystreamRef()
    case "enc_header_layout": return p2aEncHeaderLayout()
    case "enc_plain_every_path": return p2aEncPlainEveryPath()
    case "enc_writes_flag_off": return p2aEncWritesFlagOff()
    case "enc_no_key_plain": return p2aEncNoKeyPlain()
    case "enc_complete_round_trip": return p2aEncCompleteRoundTrip()
    case "enc_oversized_range_partial": return p2aEncOversizedRangePartial()
    case "enc_unverifiable_never_deleted": return p2aEncUnverifiableNeverDeleted()
    case "enc_unconfigured_magic_plain": return p2aEncUnconfiguredMagicPlain()
    case "enc_partial_rewrite_no_reuse": return p2aEncPartialRewriteNoReuse()
    case "enc_partial_kept_locked_nokey": return p2aEncPartialKeptLockedNoKey()
    case "enc_partial_out_of_order": return p2aEncPartialOutOfOrder()
    case "enc_legacy_plain_unverifiable_locked": return p2aEncLegacyPlainUnverifiableLocked()
    case "enc_discarded_map_fresh_iv": return p2aEncDiscardedMapFreshIV()
    case "enc_clear_provider_no_cipher": return p2aEncClearProviderNoCipher()
    case "enc_scratch_swept_not_indexed": return p2aEncScratchSweptNotIndexed()
    case "enc_scratch_only_after_configured": return p2aEncScratchOnlyAfterConfigured()
    case "enc_relaunch_no_provider": return p2aEncRelaunchNoProvider()
    case "enc_cleanup_keeps_marker_journal": return p2aEncCleanupKeepsMarkerJournal()
    case "enc_ingest_moved_copied": return p2aEncIngestMovedCopied()
    case "enc_repr_copy_move_purge": return p2aEncReprCopyMovePurge()
    case "mig_encrypts_plain_keeps_links": return p2aMigEncryptsPlainKeepsLinks()
    case "mig_in_use_deferred": return p2aMigInUseDeferred()
    case "mig_stale_removed_fresh_kept": return p2aMigStaleRemovedFreshKept()
    case "mig_replaced_key_removed": return p2aMigReplacedKeyRemoved()
    case "mig_late_link_defers": return p2aMigLateLinkDefers()
    case "mig_fresh_partial_sparse": return p2aMigFreshPartialSparse()
    case "mig_no_key_or_writes_off": return p2aMigNoKeyOrWritesOff()
    case "mig_internal_never_candidates": return p2aMigInternalNeverCandidates()
    case "mig_streaming_scan_matches_full": return p2aMigStreamingScanMatchesFull()
    case "mig_completed_skips_unchanged": return p2aMigCompletedSkipsUnchanged()
    case "mig_watermark_key_clock": return p2aMigWatermarkKeyClock()
    case "mig_interrupted_keeps_watermark": return p2aMigInterruptedKeepsWatermark()
    case "mig_deferred_holds_watermark": return p2aMigDeferredHoldsWatermark()
    case "mig_failed_dir_read_no_watermark": return p2aMigFailedDirReadNoWatermark()
    case "mig_renamed_in_after_scan": return p2aMigRenamedInAfterScan()
    case "mig_written_behind_cursor": return p2aMigWrittenBehindCursor()
    case "mig_default_slack_two_seconds": return p2aMigDefaultSlackTwoSeconds()
    case "mig_clock_step_no_watermark": return p2aMigClockStepNoWatermark()
    case "mig_other_volume_no_watermark": return p2aMigOtherVolumeNoWatermark()
    case "mig_non_local_no_watermark": return p2aMigNonLocalNoWatermark()
    default: fatalError("unknown phase2MediaAProbe op: \(op)")
    }
}

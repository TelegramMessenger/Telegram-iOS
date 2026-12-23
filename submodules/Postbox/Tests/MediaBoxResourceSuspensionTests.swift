import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

private final class SuspensionResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = nil
    init(_ id: String) { self.id = MediaResourceId(id) }
    func isEqual(to other: MediaResource) -> Bool { return id == other.id }
}

private struct SuspensionRepresentation: CachedMediaResourceRepresentation {
    let uniqueId = "thumbnail"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to other: CachedMediaResourceRepresentation) -> Bool { return uniqueId == other.uniqueId }
}

private struct PreviewRepresentation: CachedMediaResourceRepresentation {
    let uniqueId = "preview"
    let keepDuration = CachedMediaRepresentationKeepDuration.general
    func isEqual(to other: CachedMediaResourceRepresentation) -> Bool { return uniqueId == other.uniqueId }
}

final class MediaBoxResourceSuspensionTests: XCTestCase {
    private var directory: URL!
    private var mediaBox: MediaBox!
    private let secret = SuspensionResource("private-file")
    private let ordinary = SuspensionResource("ordinary-file")
    private let representation = SuspensionRepresentation()

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("media-suspension-" + UUID().uuidString)
        mediaBox = MediaBox(basePath: directory.path, isMainProcess: true)
    }

    override func tearDownWithError() throws {
        mediaBox.dataQueue.sync {}
        for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
            let semaphore = DispatchSemaphore(value: 0)
            let disposable = storageBox.get(ids: []).start(completed: { semaphore.signal() })
            let _ = semaphore.wait(timeout: .now() + 10.0)
            disposable.dispose()
        }
        mediaBox = nil
        try FileManager.default.removeItem(at: directory)
    }

    private func file(_ resource: SuspensionResource) -> URL { directory.appendingPathComponent(resource.id.stringRepresentation) }
    private func cache(_ resource: SuspensionResource, partial: Bool = false) -> URL {
        return directory.appendingPathComponent("cache/" + resource.id.stringRepresentation + (partial ? "_partial" : "") + ":thumbnail")
    }

    private func blockedQueue(_ body: () -> Void) {
        let started = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        mediaBox.dataQueue.async { started.signal(); _ = unblock.wait(timeout: .now() + 5) }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        body()
        unblock.signal()
        mediaBox.dataQueue.sync {}
    }

    func testSuspensionDropsQueuedOriginalAndRepresentationWrites() throws {
        blockedQueue {
            mediaBox.storeResourceData(secret.id, data: Data("private".utf8))
            mediaBox.storeCachedResourceRepresentation(secret, representation: representation, data: Data("thumbnail".utf8))
            mediaBox.suspendResourceStorage([secret.id])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(secret).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
    }

    func testResumeDoesNotReviveWorkQueuedBeforeSuspension() throws {
        blockedQueue {
            mediaBox.storeResourceData(secret.id, data: Data("stale-original".utf8))
            mediaBox.storeCachedResourceRepresentation(secret, representation: representation, data: Data("stale-cache".utf8))
            mediaBox.suspendResourceStorage([secret.id])
            mediaBox.resumeResourceStorage(secret.id)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(secret).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
        mediaBox.storeResourceData(secret.id, data: Data("authorized".utf8), synchronous: true)
        mediaBox.storeCachedResourceRepresentation(secret, representation: representation, data: Data("fresh".utf8))
        mediaBox.dataQueue.sync {}
        XCTAssertEqual(try Data(contentsOf: file(secret)), Data("authorized".utf8))
        XCTAssertEqual(try Data(contentsOf: cache(secret)), Data("fresh".utf8))
    }

    func testUnrelatedResourcesContinueWritingAndCopying() throws {
        mediaBox.suspendResourceStorage([secret.id])
        mediaBox.storeResourceData(ordinary.id, data: Data("ordinary".utf8), synchronous: true)
        mediaBox.storeCachedResourceRepresentation(ordinary, representation: representation, data: Data("ordinary-cache".utf8))
        mediaBox.copyResourceData(from: ordinary.id, to: secret.id)
        mediaBox.dataQueue.sync {}
        XCTAssertEqual(try Data(contentsOf: file(ordinary)), Data("ordinary".utf8))
        XCTAssertEqual(try Data(contentsOf: cache(ordinary)), Data("ordinary-cache".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(secret).path))
    }

    func testAsynchronousRepresentationCannotRecreatePartialFileAfterLock() throws {
        let started = expectation(description: "fetch started")
        let disposed = expectation(description: "fetch cancelled")
        let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
            return Signal { subscriber in
                let inner = pipe.signal().start(next: { subscriber.putNext($0) })
                started.fulfill()
                return ActionDisposable { inner.dispose(); disposed.fulfill() }
            }
        }))
        let disposable = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: true).start()
        wait(for: [started], timeout: 5)
        mediaBox.suspendResourceStorage([secret.id])
        mediaBox.dataQueue.sync {}
        pipe.putNext(.data(Data("late secret".utf8)))
        pipe.putNext(.done)
        mediaBox.dataQueue.sync {}
        wait(for: [disposed], timeout: 5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret, partial: true).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
        disposable.dispose()
    }

    func testSuspensionDropsResultAlreadyQueuedBeforeContextCancellation() throws {
        let started = expectation(description: "fetch started")
        let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
            started.fulfill()
            return pipe.signal()
        }))
        let disposable = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: true).start()
        wait(for: [started], timeout: 5)
        blockedQueue {
            pipe.putNext(.data(Data("late secret".utf8)))
            pipe.putNext(.done)
            mediaBox.suspendResourceStorage([secret.id])
            mediaBox.resumeResourceStorage(secret.id)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret, partial: true).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
        disposable.dispose()
    }

    func testCustomRepresentationCannotWriteThroughOldGeneration() throws {
        let started = expectation(description: "custom fetch started")
        let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        let disposable = mediaBox.customResourceData(id: "thumbnail", baseResourceId: secret.id.stringRepresentation, pathExtension: nil, complete: true, fetch: {
            started.fulfill()
            return pipe.signal()
        }, keepDuration: .general, attemptSynchronously: true).start()
        wait(for: [started], timeout: 5)
        blockedQueue {
            pipe.putNext(.data(Data("late custom".utf8)))
            pipe.putNext(.done)
            mediaBox.suspendResourceStorage([secret.id])
            mediaBox.resumeResourceStorage(secret.id)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret, partial: true).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
        disposable.dispose()
    }

    func testQueuedTemporaryRepresentationIsDiscardedBeforeRename() throws {
        let started = expectation(description: "fetch started")
        let pipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
            started.fulfill()
            return pipe.signal()
        }))
        let disposable = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: true).start()
        wait(for: [started], timeout: 5)
        let temporary = directory.appendingPathComponent("temporary-thumbnail")
        try Data("private thumbnail".utf8).write(to: temporary)
        blockedQueue {
            pipe.putNext(.temporaryPath(temporary.path))
            mediaBox.suspendResourceStorage([secret.id])
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: temporary.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret).path))
        disposable.dispose()
    }

    func testSuspendingOneResourceDoesNotCancelAnotherRepresentation() throws {
        let started = expectation(description: "both fetches started")
        started.expectedFulfillmentCount = 2
        let secretPipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        let ordinaryPipe = ValuePipe<CachedMediaResourceRepresentationResult>()
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ resource, _ in
            started.fulfill()
            return resource.id == self.secret.id ? secretPipe.signal() : ordinaryPipe.signal()
        }))
        let secretDisposable = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: true).start()
        let ordinaryDisposable = mediaBox.cachedResourceRepresentation(ordinary, representation: representation, complete: true).start()
        wait(for: [started], timeout: 5)
        mediaBox.suspendResourceStorage([secret.id])
        mediaBox.dataQueue.sync {}
        secretPipe.putNext(.data(Data("private".utf8)))
        ordinaryPipe.putNext(.data(Data("ordinary".utf8)))
        ordinaryPipe.putNext(.done)
        mediaBox.dataQueue.sync {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: cache(secret, partial: true).path))
        XCTAssertEqual(try Data(contentsOf: cache(ordinary)), Data("ordinary".utf8))
        secretDisposable.dispose()
        ordinaryDisposable.dispose()
    }

    func testNewFetchWhileSuspendedDoesNotStartAndCanRestartAfterResume() throws {
        var fetches = 0
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in
            fetches += 1
            return .single(.data(Data("new".utf8)))
        }))
        mediaBox.suspendResourceStorage([secret.id])
        let completed = expectation(description: "suspended request completes")
        let blocked = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: true, attemptSynchronously: true).start(completed: { completed.fulfill() })
        wait(for: [completed], timeout: 5)
        mediaBox.dataQueue.sync {}
        XCTAssertEqual(fetches, 0)
        mediaBox.resumeResourceStorage(secret.id)
        let active = mediaBox.cachedResourceRepresentation(secret, representation: representation, complete: false, attemptSynchronously: true).start()
        mediaBox.dataQueue.sync {}
        XCTAssertEqual(fetches, 1)
        XCTAssertEqual(try Data(contentsOf: cache(secret, partial: true)), Data("new".utf8))
        blocked.dispose()
        active.dispose()
    }

    func testSuspensionWaitsForActiveWriteBeforeReturning() throws {
        let access = MediaBoxResourceAccess()
        let lease = access.lease("private")
        let started = DispatchSemaphore(value: 0)
        let allowFinish = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            access.perform(lease) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
            finished.signal()
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let suspended = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { access.suspend(["private"]); suspended.signal() }
        XCTAssertEqual(suspended.wait(timeout: .now() + 0.05), .timedOut)
        allowFinish.signal()
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(suspended.wait(timeout: .now() + 5), .success)
        XCTAssertFalse(access.perform(lease) { XCTFail("stale write") })
        access.resume("private")
        XCTAssertFalse(access.perform(lease) { XCTFail("stale write after resume") })
        XCTAssertTrue(access.perform(access.lease("private")) {})
    }

    func testUnrelatedResourceDoesNotWaitBehindSlowWrite() throws {
        let access = MediaBoxResourceAccess()
        let started = DispatchSemaphore(value: 0)
        let allowFinish = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            access.perform(access.lease("slow")) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let unrelated = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            let lease = access.lease("other")
            XCTAssertTrue(access.perform(lease) {})
            access.suspend(["third"])
            access.resume("third")
            unrelated.signal()
        }
        XCTAssertEqual(unrelated.wait(timeout: .now() + 1), .success)
        allowFinish.signal()
    }

    func testSuspendingFromInsideOwnWriteDoesNotDeadlock() throws {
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
        XCTAssertEqual(finished.wait(timeout: .now() + 2), .success)
        XCTAssertNil(access.lease("private"))
    }

    private func link(_ resource: SuspensionResource, _ pathExtension: String) -> URL {
        return directory.appendingPathComponent(resource.id.stringRepresentation + "." + pathExtension)
    }

    func testCompletedResourcePathDoesNotLinkSuspendedResource() throws {
        mediaBox.storeResourceData(secret.id, data: Data("private".utf8), synchronous: true)
        mediaBox.storeResourceData(ordinary.id, data: Data("ordinary".utf8), synchronous: true)
        mediaBox.suspendResourceStorage([secret.id])
        XCTAssertNil(mediaBox.completedResourcePath(id: secret.id, pathExtension: "mp4"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: link(secret, "mp4").path))
        XCTAssertEqual(mediaBox.completedResourcePath(id: ordinary.id, pathExtension: "mp4"), link(ordinary, "mp4").path)
        XCTAssertEqual(try Data(contentsOf: link(ordinary, "mp4")), Data("ordinary".utf8))
    }

    func testResourceDataDoesNotLinkSuspendedResource() throws {
        mediaBox.storeResourceData(secret.id, data: Data("private".utf8), synchronous: true)
        mediaBox.suspendResourceStorage([secret.id])
        var paths: [String] = []
        var completed = false
        let disposable = mediaBox.resourceData(id: secret.id, pathExtension: "mp4", attemptSynchronously: true).start(next: { paths.append($0.path) }, completed: { completed = true })
        XCTAssertTrue(completed)
        XCTAssertEqual(paths, [])
        XCTAssertFalse(FileManager.default.fileExists(atPath: link(secret, "mp4").path))
        disposable.dispose()
    }

    private func purge(_ ids: [MediaResourceId], scanDirectories: Bool = false, in box: MediaBox? = nil) {
        let purged = expectation(description: "purged")
        (box ?? mediaBox).purgeResourceStorage(ids, scanDirectories: scanDirectories, completion: { purged.fulfill() })
        wait(for: [purged], timeout: 5)
    }

    @discardableResult
    private func seed(_ resource: SuspensionResource, tracked: Bool = true) throws -> [URL] {
        let name = resource.id.stringRepresentation
        if tracked {
            mediaBox.trackResourceStorage(resource.id)
        }
        mediaBox.storeResourceData(resource.id, data: Data(name.utf8), synchronous: true)
        _ = mediaBox.completedResourcePath(id: resource.id, pathExtension: "jpg")
        mediaBox.storeCachedResourceRepresentation(resource, representation: representation, data: Data("thumbnail".utf8))
        mediaBox.storeCachedResourceRepresentation(name, representationId: "blur", keepDuration: .shortLived, data: Data("blur".utf8))
        mediaBox.dataQueue.sync {}
        let linked = mediaBox.cachedResourceRepresentation(resource, representation: representation, pathExtension: "png", complete: true, attemptSynchronously: true).start()
        mediaBox.wrappedFetchCachedResourceRepresentation.set(.single({ _, _ in .single(.data(Data("preview".utf8))) }))
        let preview = mediaBox.cachedResourceRepresentation(resource, representation: PreviewRepresentation(), complete: false, attemptSynchronously: true).start()
        mediaBox.dataQueue.sync {}
        mediaBox.dataQueue.sync {}
        linked.dispose()
        preview.dispose()
        mediaBox.dataQueue.sync {}
        try Data(name.utf8).write(to: directory.appendingPathComponent(name + "_partial"))
        try Data(name.utf8).write(to: directory.appendingPathComponent(name + "_partial.meta"))
        let files = [
            file(resource),
            link(resource, "jpg"),
            directory.appendingPathComponent(name + "_partial"),
            directory.appendingPathComponent(name + "_partial.meta"),
            cache(resource),
            directory.appendingPathComponent("cache/" + name + ":thumbnail.png"),
            directory.appendingPathComponent("cache/" + name + "_partial:preview"),
            directory.appendingPathComponent("short-cache/" + name + ":blur")
        ]
        for url in files {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "seeded " + url.lastPathComponent)
        }
        return files
    }

    func testPurgeRemovesTrackedFilesWithoutScanning() throws {
        let secretFiles = try seed(secret)
        let ordinaryFiles = try seed(ordinary)
        purge([secret.id])
        for url in secretFiles {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        for url in ordinaryFiles {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        mediaBox.storeResourceData(secret.id, data: Data("stale".utf8))
        mediaBox.dataQueue.sync {}
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(secret).path))
    }

    func testScanningPurgeRemovesUntrackedLeftovers() throws {
        let secretFiles = try seed(secret, tracked: false)
        let ordinaryFiles = try seed(ordinary, tracked: false)
        purge([secret.id], scanDirectories: true)
        for url in secretFiles {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        for url in ordinaryFiles {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
    }

    func testPurgeDoesNotRemoveDataStoredAfterResume() throws {
        _ = try seed(secret)
        let purged = expectation(description: "purged")
        blockedQueue {
            mediaBox.purgeResourceStorage([secret.id], completion: { purged.fulfill() })
            mediaBox.resumeResourceStorage(secret.id)
            mediaBox.storeResourceData(secret.id, data: Data("authorized".utf8), synchronous: true)
        }
        wait(for: [purged], timeout: 5)
        XCTAssertEqual(try Data(contentsOf: file(secret)), Data("authorized".utf8))
    }

    func testRestoreDecisionRematerializesResourceWhosePurgeIsPending() throws {
        mediaBox.storeResourceData(secret.id, data: Data("voice".utf8), synchronous: true)
        let purged = expectation(description: "purged")
        blockedQueue {
            mediaBox.purgeResourceStorage([secret.id], completion: { purged.fulfill() })
            if mediaBox.completedResourcePath(id: secret.id) == nil || mediaBox.isResourceStorageSuspended(secret.id) {
                mediaBox.resumeResourceStorage(secret.id)
                mediaBox.storeResourceData(secret.id, data: Data("voice".utf8), synchronous: true)
            }
        }
        wait(for: [purged], timeout: 5)
        XCTAssertFalse(mediaBox.isResourceStorageSuspended(secret.id))
        XCTAssertEqual(try Data(contentsOf: file(secret)), Data("voice".utf8))
    }

    func testFirstPhaseRemovesTrackedLinksAndRepresentationsBeforeScan() throws {
        let files = try seed(secret)
        var remaining: [String] = ["not checked"]
        blockedQueue {
            mediaBox.purgeResourceStorage([secret.id], scanDirectories: true)
            mediaBox.dataQueue.async {
                remaining = files.filter { FileManager.default.fileExists(atPath: $0.path) }.map(\.lastPathComponent)
            }
        }
        XCTAssertEqual(remaining, [])
    }

    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(5)
        while !condition() && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }

    func testRelaunchFinishesPurgeInterruptedByQuit() throws {
        let files = try seed(secret, tracked: false)
        let quit = DispatchSemaphore(value: 0)
        mediaBox.dataQueue.async { _ = quit.wait(timeout: .now() + 10) }
        mediaBox.purgeResourceStorage([secret.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: file(secret).path))
        try simulateCrashOfThisProcess()
        var relaunched: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        waitUntil { !files.contains { FileManager.default.fileExists(atPath: $0.path) } }
        for url in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        quit.signal()
        mediaBox.dataQueue.sync {}
        relaunched?.dataQueue.sync {}
        relaunched = nil
    }

    func testRelaunchRemovesTrackedResourceLeftByCrash() throws {
        let files = try seed(secret)
        try seed(ordinary, tracked: false)
        try simulateCrashOfThisProcess()
        var relaunched: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        waitUntil { !files.contains { FileManager.default.fileExists(atPath: $0.path) } }
        for url in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: file(ordinary).path))
        relaunched?.dataQueue.sync {}
        relaunched = nil
    }

    private var journal: URL { directory.appendingPathComponent(".purge-journal/pending") }

    private func journalLines() -> [[Any]] {
        guard let text = try? String(contentsOf: journal, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [Any] }
    }

    private func journalNames() -> Set<String> {
        return Set(journalLines().compactMap { $0.first as? String })
    }

    private func rewriteJournal(_ transform: ([Any]) -> [Any]) throws {
        var output = ""
        for fields in journalLines() {
            output += String(decoding: try JSONSerialization.data(withJSONObject: transform(fields)), as: UTF8.self) + "\n"
        }
        try output.write(to: journal, atomically: true, encoding: .utf8)
    }

    private func relaunchAndWait(until files: [URL]) {
        var relaunched: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        waitUntil { !files.contains { FileManager.default.fileExists(atPath: $0.path) } }
        relaunched?.dataQueue.sync {}
        relaunched = nil
    }

    private func simulateCrashOfThisProcess() throws {
        guard let text = try? String(contentsOf: journal, encoding: .utf8) else { return }
        try text.replacingOccurrences(of: ",\(getpid()),", with: ",999999,").write(to: journal, atomically: true, encoding: .utf8)
    }

    func testJournalKeepsPendingIdsOfAnotherInstance() throws {
        let other = MediaBox(basePath: directory.path, isMainProcess: false)
        let stalled = DispatchSemaphore(value: 0)
        mediaBox.dataQueue.async { _ = stalled.wait(timeout: .now() + 10) }
        mediaBox.purgeResourceStorage([secret.id])
        purge([ordinary.id], in: other)
        let text = (try? String(contentsOf: journal, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains(secret.id.stringRepresentation))
        XCTAssertFalse(text.contains(ordinary.id.stringRepresentation))
        stalled.signal()
        mediaBox.dataQueue.sync {}
        other.dataQueue.sync {}
    }

    func testDamagedJournalIsReplacedAfterFinishingReadableIds() throws {
        mediaBox.storeResourceData(secret.id, data: Data("private".utf8), synchronous: true)
        try FileManager.default.createDirectory(at: journal.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(("{broken\n[\"" + secret.id.stringRepresentation + "\"]\n").utf8).write(to: journal)
        var relaunched: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        waitUntil { !FileManager.default.fileExists(atPath: self.journal.path) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(secret).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        relaunched?.dataQueue.sync {}
        relaunched = nil
    }

    func testPurgeNotifiesStatusOnlyForPurgedResourcesOffTheDataQueue() throws {
        let lock = NSLock()
        var recording = false
        var events: [(String, Bool)] = []
        let observe: (SuspensionResource) -> Disposable = { resource in
            return self.mediaBox.resourceStatus(resource.id, resourceSize: nil).start(next: { status in
                guard case .Remote = status else { return }
                let onDataQueue = self.mediaBox.dataQueue.isCurrent()
                lock.lock()
                if recording { events.append((resource.id.stringRepresentation, onDataQueue)) }
                lock.unlock()
            })
        }
        let secretStatus = observe(secret)
        let ordinaryStatus = observe(ordinary)
        Thread.sleep(forTimeInterval: 0.1)
        lock.lock()
        recording = true
        lock.unlock()
        let purged = expectation(description: "purged")
        blockedQueue {
            mediaBox.purgeResourceStorage([secret.id, ordinary.id], completion: { purged.fulfill() })
            mediaBox.resumeResourceStorage(ordinary.id)
        }
        wait(for: [purged], timeout: 5)
        waitUntil { lock.lock(); defer { lock.unlock() }; return !events.isEmpty }
        Thread.sleep(forTimeInterval: 0.05)
        lock.lock()
        XCTAssertEqual(events.map(\.0), [secret.id.stringRepresentation])
        XCTAssertEqual(events.map(\.1), [false])
        lock.unlock()
        secretStatus.dispose()
        ordinaryStatus.dispose()
    }

    func testScanMatchesDottedIdsExactly() throws {
        let short = SuspensionResource("AlbumCoverResource-2-Mr")
        let long = SuspensionResource("AlbumCoverResource-2-Mr. Brightside-Killers")
        mediaBox.storeResourceData(short.id, data: Data("short".utf8), synchronous: true)
        mediaBox.storeResourceData(long.id, data: Data("long".utf8), synchronous: true)
        _ = mediaBox.completedResourcePath(id: short.id, pathExtension: "jpg")
        _ = mediaBox.completedResourcePath(id: long.id, pathExtension: "jpg")
        purge([short.id], scanDirectories: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file(short).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: link(short, "jpg").path))
        XCTAssertEqual(try Data(contentsOf: file(long)), Data("long".utf8))
        XCTAssertEqual(try Data(contentsOf: link(long, "jpg")), Data("long".utf8))
    }

    func testScanRemovesLinksWithAnyExtensionOfDotFreeId() throws {
        mediaBox.storeResourceData(secret.id, data: Data("private".utf8), synchronous: true)
        let links = ["properties", "текст", "tar_gz", "jpg"].map { link(secret, $0) }
        for url in links {
            try FileManager.default.linkItem(at: file(secret), to: url)
        }
        purge([secret.id], scanDirectories: true)
        for url in links {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
    }

    func testScanMatchesIdsAndRepresentationsWithColons() throws {
        let colon = "AlbumCoverResource-2-Re: Song-Artist"
        let plain = "AlbumCoverResource-2-Re"
        let sticker = "telegram-local-file-7"
        let stickerRepresentation = "2animated-sticker-w:240.0-h:240.0-v1"
        let colonCache = directory.appendingPathComponent("cache/" + colon + ":thumb")
        let colonPartial = directory.appendingPathComponent("cache/" + colon + "_partial:thumb")
        let plainCache = directory.appendingPathComponent("cache/" + plain + ":thumb")
        let stickerCache = directory.appendingPathComponent("cache/" + sticker + ":" + stickerRepresentation)
        let stickerPartial = directory.appendingPathComponent("cache/" + sticker + "_partial:" + stickerRepresentation)
        let unrelated = directory.appendingPathComponent("cache/telegram-local-file-70:thumb")
        for url in [colonCache, colonPartial, plainCache, stickerCache, stickerPartial, unrelated] {
            try Data("cache".utf8).write(to: url)
        }
        purge([MediaResourceId(colon)], scanDirectories: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: colonCache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: colonPartial.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: plainCache.path))
        purge([MediaResourceId(sticker)], scanDirectories: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stickerCache.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stickerPartial.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: unrelated.path))
        purge([MediaResourceId(plain)], scanDirectories: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: plainCache.path))
    }

    func testSecondLockCycleJournalsResourceAgain() throws {
        let files = try seed(secret)
        XCTAssertTrue(journalNames().contains(secret.id.stringRepresentation))
        purge([secret.id])
        XCTAssertFalse(journalNames().contains(secret.id.stringRepresentation))
        mediaBox.trackResourceStorage(secret.id)
        mediaBox.resumeResourceStorage(secret.id)
        mediaBox.storeResourceData(secret.id, data: Data("again".utf8), synchronous: true)
        _ = mediaBox.completedResourcePath(id: secret.id, pathExtension: "jpg")
        XCTAssertTrue(journalNames().contains(secret.id.stringRepresentation))
        try simulateCrashOfThisProcess()
        var relaunched: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        waitUntil { !files[0 ..< 2].contains { FileManager.default.fileExists(atPath: $0.path) } }
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[0].path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: files[1].path))
        relaunched?.dataQueue.sync {}
        relaunched = nil
    }

    func testLaunchLeavesFilesOfLiveInstanceAlone() throws {
        let files = try seed(secret)
        var other: MediaBox? = MediaBox(basePath: directory.path, isMainProcess: true)
        other?.dataQueue.sync {}
        other?.dataQueue.sync {}
        for url in files {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        other = nil
    }

    func testPurgeDoesNotWaitForWritersAdmittedAfterResume() throws {
        let access = MediaBoxResourceAccess()
        let generations = access.invalidate(["private"])
        access.resume("private")
        let started = DispatchSemaphore(value: 0)
        let allowFinish = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            access.perform(access.lease("private")) { started.signal(); _ = allowFinish.wait(timeout: .now() + 5) }
        }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        let waited = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            access.waitForWriters(generations)
            waited.signal()
        }
        XCTAssertEqual(waited.wait(timeout: .now() + 1), .success)
        allowFinish.signal()
    }

    func testJournalStaysOutOfMediaRootListing() throws {
        try seed(secret)
        let visible = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).map(\.lastPathComponent)
        XCTAssertFalse(visible.contains { $0.contains("purge") }, visible.joined(separator: ", "))
    }

    func testRelaunchFinishesEntriesWhosePidNowBelongsToAnotherProcess() throws {
        let secretFiles = try seed(secret)
        let ordinaryFiles = try seed(ordinary)
        var otherProcess: Int32 = 1
        #if os(macOS)
        let sleeper = Process()
        sleeper.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sleeper.arguments = ["30"]
        try sleeper.run()
        otherProcess = sleeper.processIdentifier
        defer { sleeper.terminate() }
        #endif
        try rewriteJournal { fields in
            var fields = fields
            fields[1] = NSNumber(value: (fields[0] as? String) == self.secret.id.stringRepresentation ? otherProcess : 1)
            return fields
        }
        relaunchAndWait(until: secretFiles + ordinaryFiles)
        for url in secretFiles + ordinaryFiles {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
    }

    func testRelaunchFinishesEntriesOfDeadInstanceInThisProcess() throws {
        let files = try seed(secret)
        try rewriteJournal { fields in
            var fields = fields
            fields[fields.count - 1] = UUID().uuidString
            return fields
        }
        relaunchAndWait(until: files)
        for url in files {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
    }

    func testLockPurgeKeepsCrashedSessionEntryForTheLaunchBackstop() throws {
        let name = secret.id.stringRepresentation
        mediaBox.trackResourceStorage(secret.id)
        mediaBox.storeResourceData(secret.id, data: Data("voice".utf8), synchronous: true)
        _ = mediaBox.completedResourcePath(id: secret.id, pathExtension: "ogg")
        mediaBox.storeCachedResourceRepresentation(name, representationId: "waveform", keepDuration: .general, data: Data("waveform".utf8))
        mediaBox.dataQueue.sync {}
        let leftovers = [link(secret, "ogg"), directory.appendingPathComponent("cache/" + name + ":waveform")]
        try simulateCrashOfThisProcess()
        let launched = MediaBox(basePath: directory.path, isMainProcess: false)
        let launchPurge = expectation(description: "launch purge")
        let started = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        launched.dataQueue.async { started.signal(); _ = unblock.wait(timeout: .now() + 5) }
        XCTAssertEqual(started.wait(timeout: .now() + 5), .success)
        launched.purgeResourceStorage([secret.id], scanDirectories: true, completion: { launchPurge.fulfill() })
        launched.trackResourceStorage(secret.id)
        launched.resumeResourceStorage(secret.id)
        launched.storeResourceData(secret.id, data: Data("restored".utf8), synchronous: true)
        unblock.signal()
        wait(for: [launchPurge], timeout: 5)
        purge([secret.id], in: launched)
        for url in leftovers {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        relaunchAndWait(until: leftovers)
        for url in leftovers {
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
        }
        launched.dataQueue.sync {}
    }
}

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
}

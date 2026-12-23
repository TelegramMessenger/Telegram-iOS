import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class MediaBoxEncryptionMigrationTests: XCTestCase {
    private static let tempBoxInitialized: Bool = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "MediaBoxEncryptionMigrationTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
        return true
    }()

    private var basePath: String!
    private var mediaBoxes: [MediaBox] = []

    override func setUp() {
        super.setUp()
        XCTAssertTrue(MediaBoxEncryptionMigrationTests.tempBoxInitialized)
        self.basePath = NSTemporaryDirectory() + "MediaBoxEncryptionMigrationTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for mediaBox in self.mediaBoxes {
            mediaBox.dataQueue.sync {
            }
            for storageBox in [mediaBox.storageBox, mediaBox.cacheStorageBox] {
                let semaphore = DispatchSemaphore(value: 0)
                let disposable = storageBox.get(ids: []).start(completed: {
                    semaphore.signal()
                })
                let _ = semaphore.wait(timeout: .now() + 10.0)
                disposable.dispose()
            }
        }
        self.mediaBoxes = []
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private static let key = MediaBoxEncryptionKey(id: 5, key: Data((0 ..< 32).map { UInt8($0 * 3 + 1) }))!

    private static func payload(_ count: Int, seed: UInt32) -> Data {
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

    private var mediaPath: String {
        return self.basePath + "/media"
    }

    private func makePlainBox() -> MediaBox {
        let mediaBox = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        self.mediaBoxes.append(mediaBox)
        return mediaBox
    }

    private func makeEncryptedBox() -> MediaBox {
        let mediaBox = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        mediaBox.encryptionKeyProvider = { MediaBoxEncryptionMigrationTests.key }
        mediaBox.encryptWrites = true
        self.mediaBoxes.append(mediaBox)
        return mediaBox
    }

    private func migrate(_ mediaBox: MediaBox, now: Int = Int(Date().timeIntervalSince1970), willCommit: ((String) -> Void)? = nil) -> MediaBoxEncryptionMigrationResult {
        var result = MediaBoxEncryptionMigrationResult()
        let done = self.expectation(description: "migration")
        mediaBox.migrateExistingFilesToEncryption(now: now, willCommit: willCommit, completion: { value in
            result = value
            done.fulfill()
        })
        self.wait(for: [done], timeout: 30)
        return result
    }

    private func hasHeader(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path), data.count >= 8 else {
            return false
        }
        return data.prefix(8) == Data("TGMBENC1".utf8)
    }

    private func inode(_ path: String) -> ino_t? {
        var value = stat()
        guard lstat(path, &value) == 0 else {
            return nil
        }
        return value.st_ino
    }

    private func setModified(_ path: String, secondsAgo: Int) {
        let date = Date(timeIntervalSinceNow: -Double(secondsAgo))
        try? FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: path)
    }

    func testMigrationEncryptsPlainFilesAndKeepsEveryLinkOnTheNewFile() {
        let plain = self.makePlainBox()
        let first = MediaBoxEncryptionMigrationTests.payload(120_000, seed: 1)
        let second = MediaBoxEncryptionMigrationTests.payload(70, seed: 2)
        let representation = MediaBoxEncryptionMigrationTests.payload(4000, seed: 3)
        plain.storeResourceData(MediaResourceId("first"), data: first, synchronous: true)
        plain.storeResourceData(MediaResourceId("second"), data: second, synchronous: true)
        let linked = plain.completedResourceStoragePath(id: MediaResourceId("first"), pathExtension: "jpg")
        XCTAssertEqual(linked, self.mediaPath + "/first.jpg")
        let stored = self.expectation(description: "representation")
        plain.storeCachedResourceRepresentation("first", representationId: "thumb", keepDuration: .general, data: representation, completion: { _ in
            stored.fulfill()
        })
        self.wait(for: [stored], timeout: 10)
        plain.dataQueue.sync {
        }
        let representationPath = plain.cachedRepresentationStoragePathForId("first", representationId: "thumb", keepDuration: .general)
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/first"))
        XCTAssertFalse(self.hasHeader(representationPath))
        self.mediaBoxes.removeAll()

        let encrypted = self.makeEncryptedBox()
        let result = self.migrate(encrypted)
        XCTAssertEqual(result.encrypted, 3)
        XCTAssertEqual(result.failed, 0)
        for path in [self.mediaPath + "/first", self.mediaPath + "/first.jpg", self.mediaPath + "/second", representationPath] {
            XCTAssertTrue(self.hasHeader(path), path)
        }
        XCTAssertEqual(self.inode(self.mediaPath + "/first"), self.inode(self.mediaPath + "/first.jpg"))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/first"), first)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/first.jpg"), first)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/second"), second)
        XCTAssertEqual(MediaBoxContent.read(path: representationPath), representation)
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: self.mediaPath))?.filter { $0.hasSuffix(".mbcopy") || $0.hasSuffix(".mbtmp") } ?? []
        XCTAssertEqual(leftovers, [])

        let again = self.migrate(encrypted)
        XCTAssertEqual(again.encrypted, 0)
        XCTAssertEqual(again.alreadyEncrypted, 3)
    }

    func testAFileThatChangesBeforeTheCommitIsLeftAsItIs() {
        let plain = self.makePlainBox()
        let data = MediaBoxEncryptionMigrationTests.payload(9000, seed: 4)
        plain.storeResourceData(MediaResourceId("busy"), data: data, synchronous: true)
        self.mediaBoxes.removeAll()
        let encrypted = self.makeEncryptedBox()
        let replacement = Data("replaced while migrating".utf8)
        let result = self.migrate(encrypted, willCommit: { path in
            try? replacement.write(to: URL(fileURLWithPath: path), options: [.atomic])
        })
        XCTAssertEqual(result.encrypted, 0)
        XCTAssertEqual(result.deferred, 1)
        XCTAssertEqual(FileManager.default.contents(atPath: self.mediaPath + "/busy"), replacement)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.mediaPath + "/busy.mbcopy"))
    }

    func testResourcesInUseAreDeferredUntilTheyAreReleased() {
        let plain = self.makePlainBox()
        plain.storeResourceData(MediaResourceId("kept"), data: Data(repeating: 1, count: 100), synchronous: true)
        self.mediaBoxes.removeAll()
        let encrypted = self.makeEncryptedBox()
        let keep = encrypted.keepResource(id: MediaResourceId("kept")).start()
        encrypted.dataQueue.sync {
        }
        let deferred = self.migrate(encrypted)
        XCTAssertEqual(deferred.deferred, 1)
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/kept"))
        keep.dispose()
        encrypted.dataQueue.sync {
        }
        let migrated = self.migrate(encrypted)
        XCTAssertEqual(migrated.encrypted, 1)
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/kept"))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/kept"), Data(repeating: 1, count: 100))
    }

    func testStalePlaintextPartialsAreRemovedAndFreshOnesKept() {
        let plain = self.makePlainBox()
        plain.storeResourceData(MediaResourceId("stale"), range: 0 ..< 1000, data: Data(repeating: 2, count: 1000))
        plain.storeResourceData(MediaResourceId("fresh"), range: 0 ..< 1000, data: Data(repeating: 3, count: 1000))
        plain.dataQueue.sync {
        }
        self.mediaBoxes.removeAll()
        let stalePartial = self.mediaPath + "/stale_partial"
        XCTAssertTrue(FileManager.default.fileExists(atPath: stalePartial))
        self.setModified(stalePartial, secondsAgo: 8 * 24 * 60 * 60)
        self.setModified(self.mediaPath + "/fresh_partial", secondsAgo: 2 * 60 * 60)
        let encrypted = self.makeEncryptedBox()
        let result = self.migrate(encrypted)
        XCTAssertEqual(result.removedStalePartials, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: stalePartial))
        XCTAssertFalse(FileManager.default.fileExists(atPath: stalePartial + ".meta"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.mediaPath + "/fresh_partial"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.mediaPath + "/fresh_partial.meta"))
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/fresh_partial"))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/fresh_partial", offset: 0, count: 1000), Data(repeating: 3, count: 1000))
    }

    func testFilesSealedWithAReplacedKeyAreRemovedAndPlainOnesStillMigrate() {
        let previous = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        previous.encryptionKeyProvider = { MediaBoxEncryptionKey(id: 4, key: Data(repeating: 9, count: 32))! }
        previous.encryptWrites = true
        self.mediaBoxes.append(previous)
        previous.storeResourceData(MediaResourceId("sealed"), data: MediaBoxEncryptionMigrationTests.payload(5000, seed: 5), synchronous: true)
        let linked = previous.completedResourceStoragePath(id: MediaResourceId("sealed"), pathExtension: "mp4")
        let stored = self.expectation(description: "representation")
        previous.storeCachedResourceRepresentation("sealed", representationId: "thumb", keepDuration: .general, data: Data(repeating: 4, count: 300), completion: { _ in
            stored.fulfill()
        })
        self.wait(for: [stored], timeout: 10)
        previous.dataQueue.sync {
        }
        let representationPath = previous.cachedRepresentationStoragePathForId("sealed", representationId: "thumb", keepDuration: .general)
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/sealed"))
        XCTAssertTrue(self.hasHeader(representationPath))
        self.mediaBoxes.removeAll()
        let plainData = MediaBoxEncryptionMigrationTests.payload(700, seed: 6)
        XCTAssertTrue(FileManager.default.createFile(atPath: self.mediaPath + "/plain", contents: plainData))

        let current = self.makeEncryptedBox()
        XCTAssertNil(MediaBoxContent.read(path: self.mediaPath + "/sealed"))
        let result = self.migrate(current)
        XCTAssertEqual(result.removedUnreadable, 2)
        XCTAssertEqual(result.encrypted, 1)
        current.dataQueue.sync {
        }
        let removed = self.expectation(description: "purge")
        current.dataQueue.async {
            removed.fulfill()
        }
        self.wait(for: [removed], timeout: 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.mediaPath + "/sealed"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: linked ?? self.mediaPath + "/sealed.mp4"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: representationPath))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/plain"), plainData)
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/plain"))

        XCTAssertFalse(current.isResourceStorageSuspended(MediaResourceId("sealed")))
        let refetched = MediaBoxEncryptionMigrationTests.payload(5000, seed: 15)
        current.storeResourceData(MediaResourceId("sealed"), data: refetched, synchronous: true)
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/sealed"))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/sealed"), refetched)
        let delivered = self.expectation(description: "resource data")
        let disposable = current.resourceData(id: MediaResourceId("sealed")).start(next: { value in
            if value.complete && value.read() == refetched {
                delivered.fulfill()
            }
        })
        self.wait(for: [delivered], timeout: 5)
        disposable.dispose()
    }

    func testALinkMadeAfterTheScanDefersTheCommit() {
        let plain = self.makePlainBox()
        let data = MediaBoxEncryptionMigrationTests.payload(4000, seed: 8)
        plain.storeResourceData(MediaResourceId("late"), data: data, synchronous: true)
        self.mediaBoxes.removeAll()
        let encrypted = self.makeEncryptedBox()
        let lateLink = self.mediaPath + "/late.mp4"
        let deferred = self.migrate(encrypted, willCommit: { path in
            let _ = link(path, lateLink)
        })
        XCTAssertEqual(deferred.deferred, 1)
        XCTAssertEqual(deferred.encrypted, 0)
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/late"))
        XCTAssertEqual(self.inode(self.mediaPath + "/late"), self.inode(lateLink))
        let migrated = self.migrate(encrypted)
        XCTAssertEqual(migrated.encrypted, 1)
        XCTAssertTrue(self.hasHeader(self.mediaPath + "/late"))
        XCTAssertTrue(self.hasHeader(lateLink))
        XCTAssertEqual(self.inode(self.mediaPath + "/late"), self.inode(lateLink))
        XCTAssertEqual(MediaBoxContent.read(path: lateLink), data)
    }

    func testFreshPlaintextPartialsAreEncryptedInPlaceAndStaySparse() throws {
        let plain = self.makePlainBox()
        let head = MediaBoxEncryptionMigrationTests.payload(1000, seed: 21)
        let tail = MediaBoxEncryptionMigrationTests.payload(1000, seed: 22)
        let far: Int64 = 48 * 1024 * 1024
        plain.storeResourceData(MediaResourceId("sparse"), range: 0 ..< 1000, data: head)
        plain.storeResourceData(MediaResourceId("sparse"), range: far ..< far + 1000, data: tail)
        plain.dataQueue.sync {
        }
        self.mediaBoxes.removeAll()
        let partial = self.mediaPath + "/sparse_partial"
        XCTAssertFalse(self.hasHeader(partial))
        let metaBefore = FileManager.default.contents(atPath: partial + ".meta")
        XCTAssertNotNil(metaBefore)

        let encrypted = self.makeEncryptedBox()
        let recent = self.migrate(encrypted)
        XCTAssertEqual(recent.deferred, 1)
        XCTAssertFalse(self.hasHeader(partial))
        self.setModified(partial, secondsAgo: 2 * 60 * 60)
        let result = self.migrate(encrypted)
        XCTAssertEqual(result.encrypted, 1)
        XCTAssertEqual(result.failed, 0)
        XCTAssertTrue(self.hasHeader(partial))
        XCTAssertEqual(FileManager.default.contents(atPath: partial + ".meta"), metaBefore)
        XCTAssertEqual(MediaBoxContent.read(path: partial, offset: 0, count: 1000), head)
        XCTAssertEqual(MediaBoxContent.read(path: partial, offset: far, count: 1000), tail)
        var info = stat()
        XCTAssertEqual(lstat(partial, &info), 0)
        XCTAssertEqual(Int64(info.st_size), MediaBoxFileCipher.headerLength + far + 1000)
        XCTAssertLessThan(Int64(info.st_blocks) * 512, 8 * 1024 * 1024)
        XCTAssertFalse(FileManager.default.fileExists(atPath: partial + ".mbcopy"))

        let middle = MediaBoxEncryptionMigrationTests.payload(1000, seed: 23)
        encrypted.storeResourceData(MediaResourceId("sparse"), range: 1000 ..< 2000, data: middle)
        encrypted.dataQueue.sync {
        }
        XCTAssertTrue(self.hasHeader(partial))
        XCTAssertEqual(MediaBoxContent.read(path: partial, offset: 1000, count: 1000), middle)
        XCTAssertEqual(MediaBoxContent.read(path: partial, offset: 0, count: 1000), head)
    }

    func testWithoutAKeyOrWithWritesOffNothingIsTouched() {
        let plain = self.makePlainBox()
        let data = MediaBoxEncryptionMigrationTests.payload(500, seed: 9)
        plain.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
        let before = self.inode(self.mediaPath + "/a")
        let result = self.migrate(plain)
        XCTAssertEqual(result, MediaBoxEncryptionMigrationResult())
        let keyed = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        self.mediaBoxes.append(keyed)
        keyed.encryptionKeyProvider = { MediaBoxEncryptionMigrationTests.key }
        keyed.encryptWrites = false
        XCTAssertEqual(self.migrate(keyed), MediaBoxEncryptionMigrationResult())
        XCTAssertEqual(self.inode(self.mediaPath + "/a"), before)
        XCTAssertEqual(FileManager.default.contents(atPath: self.mediaPath + "/a"), data)
    }

    func testInternalFilesAndDirectoriesAreNeverCandidates() throws {
        let directory = self.basePath + "/scan"
        try FileManager.default.createDirectory(atPath: directory + "/storage", withIntermediateDirectories: true)
        for name in ["resource", "resource.jpg", "resource_partial", "resource_partial.meta", ".encryption-configured", ".hidden", "x.mbtmp", "x.mbcopy"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/" + name, contents: Data([1])))
        }
        XCTAssertEqual(link(directory + "/resource", directory + "/resource.link") == 0, true)
        let groups = MediaBox.migrationGroups(directory: directory)
        let names = Set(groups.flatMap { $0.names })
        XCTAssertEqual(names, ["resource", "resource.jpg", "resource_partial", "resource.link"])
        let linked = groups.first(where: { $0.names.contains("resource") })
        XCTAssertEqual(linked?.names, ["resource", "resource.link"])
        XCTAssertEqual(linked?.primaryName, "resource")
        XCTAssertEqual(linked?.resourceIds(isRepresentation: false), ["resource", "resource.link"])
        let representation = MediaBoxEncryptionMigrationGroup(directory: directory, names: ["abc:thumb", "abc:thumb_partial"], device: 0, inode: 0, size: 0, modified: timespec())
        XCTAssertEqual(representation.resourceIds(isRepresentation: true), ["abc"])
    }
}

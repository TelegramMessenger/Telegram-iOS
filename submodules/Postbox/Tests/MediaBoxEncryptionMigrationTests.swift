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
        MediaBox.migrationEnvironment = MediaBoxEncryptionMigrationEnvironment()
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

    private static func legacyMigrationGroups(directory: String) -> [MediaBoxEncryptionMigrationGroup] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: directory) else {
            return []
        }
        var groups: [String: (names: [String], info: stat)] = [:]
        var order: [String] = []
        for name in names {
            if name.hasPrefix(".") || MediaBoxEncryption.isInternalFileName(name) || name.hasSuffix(".meta") {
                continue
            }
            if name == "storage" || name == "cache-storage" || name == "cache" || name == "short-cache" || name == "animation-cache" {
                continue
            }
            var info = stat()
            if lstat(directory + "/" + name, &info) != 0 || (info.st_mode & S_IFMT) != S_IFREG {
                continue
            }
            let key = "\(info.st_dev):\(info.st_ino)"
            if groups[key] == nil {
                groups[key] = ([name], info)
                order.append(key)
            } else {
                groups[key]?.names.append(name)
            }
        }
        return order.compactMap { key in
            guard let value = groups[key] else {
                return nil
            }
            return MediaBoxEncryptionMigrationGroup(directory: directory, names: value.names.sorted(), device: value.info.st_dev, inode: value.info.st_ino, size: value.info.st_size, modified: value.info.st_mtimespec)
        }
    }

    private static func describe(_ groups: [MediaBoxEncryptionMigrationGroup]) -> [String] {
        return groups.map { group in
            return "\(group.names.joined(separator: "|")) \(group.device):\(group.inode) \(group.size) \(group.modified.tv_sec).\(group.modified.tv_nsec) \(group.primaryName)"
        }.sorted()
    }

    private func waitForNextSecond() {
        let now = Date().timeIntervalSince1970
        usleep(useconds_t((floor(now) + 1.0 - now) * 1_000_000) + 20_000)
    }

    private var markerPath: String {
        return self.mediaPath + "/" + MediaBoxEncryption.migrationMarkerName
    }

    func testStreamingScanFindsTheSameGroupsAsAFullListing() throws {
        let directory = self.basePath + "/stream"
        for folder in ["storage", "cache", "sub"] {
            try FileManager.default.createDirectory(atPath: directory + "/" + folder, withIntermediateDirectories: true)
        }
        for i in 0 ..< 600 {
            XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/file\(i)", contents: Data(repeating: UInt8(i % 251), count: i % 17)))
        }
        for name in ["a", "b", "c", "p_partial", "p_partial.meta", "q_partial", "abc:thumb", "abc:thumb_partial", ".encryption-configured", ".encryption-migrated", ".hidden", "x.mbtmp", "x.mbcopy", "sub/inner"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/" + name, contents: Data(name.utf8)))
        }
        XCTAssertEqual(link(directory + "/a", directory + "/a.jpg"), 0)
        XCTAssertEqual(link(directory + "/b", directory + "/b.mp4"), 0)
        XCTAssertEqual(link(directory + "/b", directory + "/b.mov"), 0)
        XCTAssertEqual(link(directory + "/c", directory + "/sub/c.link"), 0)
        XCTAssertEqual(link(directory + "/file7", directory + "/file7.png"), 0)
        XCTAssertEqual(symlink(directory + "/file1", directory + "/symlinked"), 0)

        let legacy = MediaBoxEncryptionMigrationTests.describe(MediaBoxEncryptionMigrationTests.legacyMigrationGroups(directory: directory))
        XCTAssertEqual(legacy.count, 600 + 7)
        for batchSize in [1, 7, 256, 10_000] {
            XCTAssertEqual(MediaBoxEncryptionMigrationTests.describe(MediaBox.migrationGroups(directory: directory, batchSize: batchSize)), legacy, "\(batchSize)")
        }
        let groups = MediaBox.migrationGroups(directory: directory, batchSize: 7)
        XCTAssertEqual(groups.first(where: { $0.names.contains("b") })?.names, ["b", "b.mov", "b.mp4"])
        XCTAssertEqual(groups.first(where: { $0.names.contains("c") })?.names, ["c"])
        XCTAssertEqual(groups.first(where: { $0.names.contains("p_partial") })?.names, ["p_partial"])

        var stopped = 0
        var unchanged = 0
        XCTAssertEqual(MediaBox.scanMigrationGroups(directory: directory, changedSince: nil, unchanged: &unchanged, environment: MediaBoxEncryptionMigrationEnvironment(), batchSize: 5, { batch in
            stopped += batch.count
            return stopped < 10
        }), .stopped)
        XCTAssertEqual(stopped, 10)

        var allUnchanged = 0
        var visited = 0
        XCTAssertEqual(MediaBox.scanMigrationGroups(directory: directory, changedSince: Int(Int32.max), unchanged: &allUnchanged, environment: MediaBoxEncryptionMigrationEnvironment(), { batch in
            visited += batch.count
            return true
        }), .finished)
        XCTAssertEqual(visited, 0)
        XCTAssertEqual(allUnchanged, legacy.count)
        XCTAssertEqual(MediaBoxEncryptionMigrationTests.describe(MediaBox.migrationGroups(directory: directory, changedSince: 0)), legacy)
        XCTAssertTrue(MediaBox.migrationGroups(directory: directory + "/missing").isEmpty)
    }

    func testACompletedMigrationSkipsUnchangedFilesAndStillFindsPlaintextWrittenLater() throws {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let plain = self.makePlainBox()
        let firstPlain = MediaBoxEncryptionMigrationTests.payload(3000, seed: 31)
        plain.storeResourceData(MediaResourceId("plain"), data: firstPlain, synchronous: true)
        self.mediaBoxes.removeAll()
        let encrypted = self.makeEncryptedBox()
        for i in 0 ..< 5 {
            encrypted.storeResourceData(MediaResourceId("sealed\(i)"), data: MediaBoxEncryptionMigrationTests.payload(500, seed: UInt32(40 + i)), synchronous: true)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath))

        self.waitForNextSecond()
        let full = self.migrate(encrypted)
        XCTAssertEqual(full.encrypted, 1)
        XCTAssertEqual(full.alreadyEncrypted, 5)
        XCTAssertEqual(full.unchanged, 0)
        XCTAssertEqual(full.watermarkLag, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.markerPath))

        self.waitForNextSecond()
        let second = self.migrate(encrypted)
        XCTAssertEqual(second.encrypted, 0)
        XCTAssertEqual(second.alreadyEncrypted, 1)
        XCTAssertEqual(second.unchanged, 5)

        let quiet = self.migrate(encrypted)
        XCTAssertEqual(quiet, { var value = MediaBoxEncryptionMigrationResult(); value.unchanged = 6; value.watermarkLag = 0; return value }())

        let late = MediaBoxEncryptionMigrationTests.payload(800, seed: 32)
        do {
            let olderBuild = MediaBox(basePath: self.mediaPath, isMainProcess: false)
            olderBuild.storeResourceData(MediaResourceId("late"), data: late, synchronous: true)
        }
        let overwritten = MediaBoxEncryptionMigrationTests.payload(500, seed: 33)
        let handle = try XCTUnwrap(FileHandle(forWritingAtPath: self.mediaPath + "/sealed3"))
        handle.truncateFile(atOffset: 0)
        handle.write(overwritten)
        handle.closeFile()
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/late"))
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/sealed3"))

        let found = self.migrate(encrypted)
        XCTAssertEqual(found.encrypted, 2)
        XCTAssertEqual(found.unchanged, 5)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/late"), late)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/sealed3"), overwritten)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/plain"), firstPlain)
    }

    func testTheWatermarkIsBoundToTheKeyAndTheClock() throws {
        let cipher = MediaBoxFileCipher(key: MediaBoxEncryptionMigrationTests.key)
        let marker = cipher.migrationMarker(watermark: 1_700_000_000)
        XCTAssertEqual(marker.count, MediaBoxFileCipher.migrationMarkerLength)
        XCTAssertEqual(cipher.migrationWatermark(marker: marker), 1_700_000_000)
        XCTAssertEqual(cipher.migrationWatermark(marker: cipher.migrationMarker(watermark: -5)), -5)
        let sameIdOtherKey = MediaBoxFileCipher(key: MediaBoxEncryptionKey(id: MediaBoxEncryptionMigrationTests.key.id, key: Data(repeating: 7, count: 32))!)
        XCTAssertNil(sameIdOtherKey.migrationWatermark(marker: marker))
        for index in [0, 8, 9, 12, 16, 23, 24, 55] {
            var corrupted = marker
            corrupted[index] ^= 1
            XCTAssertNil(cipher.migrationWatermark(marker: corrupted), "\(index)")
        }
        XCTAssertNil(cipher.migrationWatermark(marker: marker.prefix(55)))
        XCTAssertTrue(MediaBoxEncryption.isInternalFileName(MediaBoxEncryption.migrationMarkerName))

        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        let now = Int(Date().timeIntervalSince1970)
        XCTAssertTrue(MediaBox.writeMigrationWatermark(basePath: self.mediaPath, cipher: cipher, watermark: now + 1000))
        XCTAssertNil(MediaBox.migrationWatermark(basePath: self.mediaPath, cipher: cipher, now: now))
        XCTAssertEqual(self.migrate(encrypted).unchanged, 0)

        XCTAssertTrue(MediaBox.writeMigrationWatermark(basePath: self.mediaPath, cipher: sameIdOtherKey, watermark: now + 1000))
        XCTAssertNil(MediaBox.migrationWatermark(basePath: self.mediaPath, cipher: cipher, now: now + 2000))
        let otherKey = self.migrate(encrypted)
        XCTAssertEqual(otherKey.unchanged, 0)
        XCTAssertEqual(otherKey.alreadyEncrypted, 1)
        let rewritten = try XCTUnwrap(FileManager.default.contents(atPath: self.markerPath))
        XCTAssertNotNil(cipher.migrationWatermark(marker: rewritten))
        XCTAssertNil(sameIdOtherKey.migrationWatermark(marker: rewritten))
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath + ".mbtmp"))
    }

    func testAnInterruptedMigrationKeepsTheEarlierWatermark() throws {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        self.waitForNextSecond()
        XCTAssertEqual(self.migrate(encrypted).alreadyEncrypted, 1)
        let earlierMarker = try XCTUnwrap(FileManager.default.contents(atPath: self.markerPath))
        self.mediaBoxes.removeAll()

        let olderBuild = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        for i in 0 ..< 3 {
            olderBuild.storeResourceData(MediaResourceId("late\(i)"), data: MediaBoxEncryptionMigrationTests.payload(400, seed: UInt32(50 + i)), synchronous: true)
        }
        self.waitForNextSecond()

        var interrupted: MediaBox? = MediaBox(basePath: self.mediaPath, isMainProcess: false)
        interrupted?.encryptionKeyProvider = { MediaBoxEncryptionMigrationTests.key }
        interrupted?.encryptWrites = true
        let isReleased: () -> Bool = { [weak box = interrupted] in
            return box == nil
        }
        var markerDuringCommit: Data?
        var result = MediaBoxEncryptionMigrationResult()
        let done = self.expectation(description: "interrupted migration")
        interrupted?.migrateExistingFilesToEncryption(willCommit: { _ in
            markerDuringCommit = FileManager.default.contents(atPath: self.markerPath)
            interrupted = nil
        }, completion: { value in
            result = value
            done.fulfill()
        })
        self.wait(for: [done], timeout: 30)
        XCTAssertTrue(isReleased())
        XCTAssertEqual(result.encrypted, 1)
        XCTAssertEqual(markerDuringCommit, earlierMarker)
        XCTAssertEqual(FileManager.default.contents(atPath: self.markerPath), earlierMarker)

        let resumed = self.makeEncryptedBox()
        let finished = self.migrate(resumed)
        XCTAssertEqual(finished.encrypted, 2)
        XCTAssertEqual(finished.alreadyEncrypted, 1)
        XCTAssertEqual(finished.unchanged, 1)
        for i in 0 ..< 3 {
            XCTAssertTrue(self.hasHeader(self.mediaPath + "/late\(i)"))
        }
        XCTAssertNotEqual(FileManager.default.contents(atPath: self.markerPath), earlierMarker)
    }

    func testADeferredFileHoldsTheWatermarkBackUntilItIsMigrated() {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let plain = self.makePlainBox()
        plain.storeResourceData(MediaResourceId("kept"), data: Data(repeating: 5, count: 300), synchronous: true)
        plain.storeResourceData(MediaResourceId("young"), range: 0 ..< 1000, data: Data(repeating: 6, count: 1000))
        plain.dataQueue.sync {
        }
        self.mediaBoxes.removeAll()
        self.waitForNextSecond()
        let encrypted = self.makeEncryptedBox()
        let keep = encrypted.keepResource(id: MediaResourceId("kept")).start()
        encrypted.dataQueue.sync {
        }
        let first = self.migrate(encrypted)
        XCTAssertEqual(first.deferred, 2)
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/kept"))
        self.waitForNextSecond()
        self.waitForNextSecond()
        keep.dispose()
        encrypted.dataQueue.sync {
        }
        let second = self.migrate(encrypted, now: Int(Date().timeIntervalSince1970) + 2 * 60 * 60)
        XCTAssertEqual(second.encrypted, 2)
        XCTAssertEqual(second.unchanged, 0)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/kept"), Data(repeating: 5, count: 300))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/young_partial", offset: 0, count: 1000), Data(repeating: 6, count: 1000))
    }

    private func renameIn(_ name: String, contents: Data) -> String {
        let outside = self.basePath + "/outside"
        try? FileManager.default.createDirectory(atPath: outside, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: outside + "/" + name, contents: contents))
        return outside + "/" + name
    }

    func testAFailedDirectoryReadLeavesNoWatermark() {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        let hidden = Data(repeating: 0x42, count: 500)
        let cases: [(String, mode_t?)] = [("short-cache", 0), ("cache", 0o444), ("readdir", nil)]
        for (index, (folder, mode)) in cases.enumerated() {
            unlink(self.markerPath)
            let directory = mode == nil ? self.mediaPath + "/cache" : self.mediaPath + "/" + folder
            let path = directory + "/hidden\(index):thumb"
            XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: hidden))
            self.waitForNextSecond()
            if let mode = mode {
                XCTAssertEqual(chmod(directory, mode), 0)
            } else {
                MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
                    errno = EIO
                    return nil
                }
            }
            let failed = self.migrate(encrypted)
            chmod(directory, 0o755)
            MediaBox.migrationEnvironment.readDirectoryEntry = { readdir($0) }
            XCTAssertNil(failed.watermarkLag, folder)
            XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath), folder)
            XCTAssertFalse(self.hasHeader(path), folder)
            self.waitForNextSecond()
            let restored = self.migrate(encrypted)
            XCTAssertEqual(restored.unchanged, 0, folder)
            XCTAssertNotNil(restored.watermarkLag, folder)
            XCTAssertTrue(self.hasHeader(path), folder)
            XCTAssertEqual(MediaBoxContent.read(path: path), hidden, folder)
        }

        XCTAssertNoThrow(try FileManager.default.removeItem(atPath: self.mediaPath + "/short-cache"))
        let missing = self.migrate(encrypted)
        XCTAssertEqual(missing.watermarkLag, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.markerPath))
    }

    func testAFileRenamedInAfterAScanIsFoundWhetherOrNotRenameMovesItsChangeTime() {
        let probeDirectory = self.basePath + "/probe"
        try? FileManager.default.createDirectory(atPath: probeDirectory, withIntermediateDirectories: true)
        XCTAssertTrue(MediaBox.renameUpdatesChangeTime(directory: probeDirectory))
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: probeDirectory)) ?? ["?"], [])
        XCTAssertFalse(MediaBox.renameUpdatesChangeTime(directory: probeDirectory + "/missing"))
        var waited = false
        XCTAssertTrue(MediaBox.renameUpdatesChangeTime(directory: probeDirectory, afterWait: { _ in
            waited = true
        }))
        XCTAssertFalse(waited)
        XCTAssertTrue(MediaBox.isLocalVolume(probeDirectory))
        if let root = ProcessInfo.processInfo.environment["MEDIABOX_HFS_ROOT"] {
            let hfsDirectory = root + "/probe-" + UUID().uuidString
            try? FileManager.default.createDirectory(atPath: hfsDirectory, withIntermediateDirectories: true)
            XCTAssertFalse(MediaBox.renameUpdatesChangeTime(directory: hfsDirectory))
            var touched: [String] = []
            XCTAssertFalse(MediaBox.renameUpdatesChangeTime(directory: hfsDirectory, afterWait: { path in
                touched.append(path)
                XCTAssertEqual(setxattr(path, "org.telegram.probe-test", "x", 1, 0, 0), 0)
            }))
            XCTAssertEqual(touched.count, 1)
            XCTAssertFalse(MediaBox.isLocalVolume(root + "/missing"))
            XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: hfsDirectory)) ?? ["?"], [])
            let _ = try? FileManager.default.removeItem(atPath: hfsDirectory)
        }

        MediaBox.migrationEnvironment.watermarkSlack = 0
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        let first = MediaBoxEncryptionMigrationTests.payload(600, seed: 61)
        let firstOutside = self.renameIn("first", contents: first)
        self.waitForNextSecond()
        XCTAssertEqual(self.migrate(encrypted).watermarkLag, 0)
        self.waitForNextSecond()
        XCTAssertEqual(rename(firstOutside, self.mediaPath + "/first"), 0)
        let afterRename = self.migrate(encrypted)
        XCTAssertEqual(afterRename.encrypted, 1)
        XCTAssertEqual(afterRename.unchanged, 1)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/first"), first)

        MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in false }
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.markerPath))
        let second = MediaBoxEncryptionMigrationTests.payload(600, seed: 62)
        let secondOutside = self.renameIn("second", contents: second)
        self.waitForNextSecond()
        let unproven = self.migrate(encrypted)
        XCTAssertEqual(unproven.unchanged, 0)
        XCTAssertEqual(unproven.alreadyEncrypted, 2)
        XCTAssertNil(unproven.watermarkLag)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath))
        self.waitForNextSecond()
        XCTAssertEqual(rename(secondOutside, self.mediaPath + "/second"), 0)
        let found = self.migrate(encrypted)
        XCTAssertEqual(found.encrypted, 1)
        XCTAssertEqual(found.unchanged, 0)
        XCTAssertNil(found.watermarkLag)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/second"), second)
    }

    func testPlaintextWrittenBehindTheScanCursorIsFoundNextTime() {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        let thumbnail = self.mediaPath + "/cache/sealed:thumb"
        XCTAssertTrue(FileManager.default.createFile(atPath: thumbnail, contents: Data(repeating: 2, count: 300)))
        let late = MediaBoxEncryptionMigrationTests.payload(700, seed: 71)
        self.waitForNextSecond()
        let first = self.migrate(encrypted, willCommit: { path in
            if path == thumbnail {
                XCTAssertTrue(FileManager.default.createFile(atPath: self.mediaPath + "/late", contents: late))
                self.waitForNextSecond()
            }
        })
        XCTAssertEqual(first.encrypted, 1)
        XCTAssertEqual(first.watermarkLag, 0)
        XCTAssertFalse(self.hasHeader(self.mediaPath + "/late"))
        let second = self.migrate(encrypted)
        XCTAssertEqual(second.encrypted, 1)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/late"), late)
    }

    func testTheDefaultSlackKeepsTheLastTwoSecondsForTheNextScan() {
        XCTAssertEqual(MediaBox.migrationEnvironment.watermarkSlack, 2)
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        self.waitForNextSecond()
        self.waitForNextSecond()
        self.waitForNextSecond()
        let first = self.migrate(encrypted)
        XCTAssertEqual(first.alreadyEncrypted, 1)
        XCTAssertEqual(first.watermarkLag, 2)
        let recent = MediaBoxEncryptionMigrationTests.payload(400, seed: 81)
        XCTAssertTrue(FileManager.default.createFile(atPath: self.mediaPath + "/recent", contents: recent))
        let second = self.migrate(encrypted)
        XCTAssertEqual(second.unchanged, 1)
        XCTAssertEqual(second.encrypted, 1)
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/recent"), recent)
    }

    func testAClockStepDuringTheScanLeavesNoWatermark() {
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        let wall = Int64(Date().timeIntervalSince1970) * 1_000_000_000
        for (step, written) in [(Int64(5_000_000_000), false), (Int64(-5_000_000_000), false), (Int64(500_000_000), true)] {
            unlink(self.markerPath)
            var calls = 0
            MediaBox.migrationEnvironment.clock = {
                calls += 1
                return calls == 1 ? (wall, 0) : (wall + step, 500_000_000)
            }
            let result = self.migrate(encrypted)
            XCTAssertEqual(calls, 2)
            XCTAssertEqual(result.alreadyEncrypted, 1)
            XCTAssertEqual(result.watermarkLag != nil, written, "\(step)")
            XCTAssertEqual(FileManager.default.fileExists(atPath: self.markerPath), written, "\(step)")
        }
    }

    func testADirectoryOnAnotherVolumeLeavesNoWatermark() throws {
        XCTAssertTrue(MediaBox.migrationDirectoriesShareDevice([self.basePath, self.basePath + "/missing", NSTemporaryDirectory()]))
        guard let root = ProcessInfo.processInfo.environment["MEDIABOX_HFS_ROOT"] else {
            throw XCTSkip("MEDIABOX_HFS_ROOT names no second volume")
        }
        XCTAssertFalse(MediaBox.migrationDirectoriesShareDevice([self.basePath, root]))
        let elsewhere = root + "/short-cache-" + UUID().uuidString
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        defer {
            let _ = try? FileManager.default.removeItem(atPath: elsewhere)
        }
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        XCTAssertEqual(self.migrate(encrypted).watermarkLag, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.markerPath))
        try FileManager.default.removeItem(atPath: self.mediaPath + "/short-cache")
        XCTAssertEqual(symlink(elsewhere, self.mediaPath + "/short-cache"), 0)
        let plain = MediaBoxEncryptionMigrationTests.payload(300, seed: 91)
        XCTAssertTrue(FileManager.default.createFile(atPath: elsewhere + "/sealed:thumb", contents: plain))
        let result = self.migrate(encrypted)
        XCTAssertEqual(result.unchanged, 0)
        XCTAssertEqual(result.alreadyEncrypted, 1)
        XCTAssertEqual(result.encrypted, 1)
        XCTAssertNil(result.watermarkLag)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath))
        XCTAssertEqual(MediaBoxContent.read(path: self.mediaPath + "/short-cache/sealed:thumb"), plain)
    }

    func testANonLocalVolumeLeavesNoWatermark() {
        MediaBox.migrationEnvironment.watermarkSlack = 0
        let encrypted = self.makeEncryptedBox()
        encrypted.storeResourceData(MediaResourceId("sealed"), data: Data(repeating: 1, count: 100), synchronous: true)
        self.waitForNextSecond()
        XCTAssertEqual(self.migrate(encrypted).watermarkLag, 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.markerPath))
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
        let remote = self.migrate(encrypted)
        XCTAssertEqual(asked, [self.mediaPath])
        XCTAssertFalse(probed)
        XCTAssertEqual(remote.unchanged, 0)
        XCTAssertEqual(remote.alreadyEncrypted, 1)
        XCTAssertNil(remote.watermarkLag)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.markerPath))
    }
}

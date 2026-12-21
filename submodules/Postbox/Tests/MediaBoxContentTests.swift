import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class MediaBoxContentTests: XCTestCase {
    private static let tempBoxInitialized: Bool = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "MediaBoxContentTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
        return true
    }()

    private var basePath: String!
    private var mediaBoxes: [MediaBox] = []
    private var encryptsNewMediaByDefault = false

    override func setUp() {
        super.setUp()
        XCTAssertTrue(MediaBoxContentTests.tempBoxInitialized)
        self.encryptsNewMediaByDefault = MediaBox.encryptsNewMediaByDefault
        self.basePath = NSTemporaryDirectory() + "MediaBoxContentTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
        MediaBox.migrationEnvironment.ignoresUnreadableScanWatermark = { false }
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
        MediaBox.encryptsNewMediaByDefault = self.encryptsNewMediaByDefault
        MediaBox.migrationEnvironment = MediaBoxEncryptionMigrationEnvironment()
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private static func key(_ id: UInt32, _ seed: UInt8) -> MediaBoxEncryptionKey {
        return MediaBoxEncryptionKey(id: id, key: Data((0 ..< 32).map { UInt8(truncatingIfNeeded: Int($0) * 11 + Int(seed)) }))!
    }

    private static func payload(_ count: Int, seed: UInt32 = 7) -> Data {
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

    private func makeMediaBox(name: String = "media", key: MediaBoxEncryptionKey?, encryptWrites: Bool) -> MediaBox {
        let mediaBox = MediaBox(basePath: self.basePath + "/" + name, isMainProcess: false)
        if let key = key {
            mediaBox.encryptionKeyProvider = { key }
        }
        mediaBox.encryptWrites = encryptWrites
        self.mediaBoxes.append(mediaBox)
        return mediaBox
    }

    private func hasHeader(_ path: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path), data.count >= 8 else {
            return false
        }
        return data.prefix(8) == Data("TGMBENC1".utf8)
    }

    private func storeEncrypted(_ data: Data, id: String = "resource") -> (MediaBox, String) {
        let mediaBox = self.makeMediaBox(key: MediaBoxContentTests.key(1, 1), encryptWrites: true)
        mediaBox.storeResourceData(MediaResourceId(id), data: data, synchronous: true)
        let path = mediaBox.completedResourceStoragePath(id: MediaResourceId(id))!
        XCTAssertTrue(self.hasHeader(path))
        return (mediaBox, path)
    }

    private func completeResourceData(_ mediaBox: MediaBox, _ id: String) -> MediaResourceData? {
        var result: MediaResourceData?
        let semaphore = DispatchSemaphore(value: 0)
        let disposable = mediaBox.resourceData(id: MediaResourceId(id)).start(next: { value in
            if value.complete {
                result = value
                semaphore.signal()
            }
        })
        let _ = semaphore.wait(timeout: .now() + 5.0)
        disposable.dispose()
        return result
    }

    private func permissions(_ path: String) -> mode_t {
        var value = stat()
        XCTAssertEqual(lstat(path, &value), 0)
        return value.st_mode & 0o777
    }

    func testReadsDecryptThroughTheRegistryAndPlainFilesStayPlain() {
        let data = MediaBoxContentTests.payload(200_000)
        let (mediaBox, path) = self.storeEncrypted(data)
        XCTAssertNotEqual(FileManager.default.contents(atPath: path)?.suffix(data.count), data)
        XCTAssertEqual(MediaBoxContent.read(path: path), data)
        XCTAssertTrue(MediaBoxContent.isEncrypted(path: path))
        XCTAssertTrue(MediaBoxContent.isProtected(path: path))
        XCTAssertEqual(MediaBoxContent.contentSize(path: path), Int64(data.count))
        XCTAssertEqual(MediaBoxContent.read(path: path, offset: 70_001, count: 333), data.subdata(in: 70_001 ..< 70_334))
        XCTAssertEqual(MediaBoxContent.read(path: path, offset: 199_990, count: 100), data.subdata(in: 199_990 ..< 200_000))
        let resourceData = self.completeResourceData(mediaBox, "resource")
        XCTAssertEqual(resourceData?.read(), data)
        XCTAssertEqual(resourceData?.isEncrypted, true)

        let plainPath = self.basePath + "/plain.bin"
        XCTAssertTrue(FileManager.default.createFile(atPath: plainPath, contents: data.prefix(1000)))
        XCTAssertEqual(MediaBoxContent.read(path: plainPath), data.prefix(1000))
        XCTAssertFalse(MediaBoxContent.isEncrypted(path: plainPath))
        XCTAssertFalse(MediaBoxContent.isProtected(path: plainPath))
        XCTAssertNil(MediaBoxContent.read(path: self.basePath + "/missing"))
    }

    func testAKeylessBoxNeverHandsOutCiphertext() {
        let data = MediaBoxContentTests.payload(5000)
        let (_, path) = self.storeEncrypted(data)
        self.mediaBoxes.removeAll()
        let other = self.basePath + "/other"
        try? FileManager.default.createDirectory(atPath: other, withIntermediateDirectories: true)
        let copied = other + "/copied"
        XCTAssertNoThrow(try FileManager.default.copyItem(atPath: path, toPath: copied))
        let keyless = self.makeMediaBox(name: "other", key: nil, encryptWrites: false)
        keyless.encryptWrites = true
        keyless.encryptWrites = false
        XCTAssertNil(MediaBoxContent.read(path: copied))
        XCTAssertTrue(MediaBoxContent.isProtected(path: copied))
        XCTAssertThrowsError(try MediaBoxContent.copyItem(atPath: copied, toPath: self.basePath + "/out"))
        XCTAssertNil(MediaBoxContent.lease(path: copied, fileName: "x"))
    }

    func testPartialResourceDataReadsOnlyItsAvailableRange() {
        let data = MediaBoxContentTests.payload(10_000)
        let mediaBox = self.makeMediaBox(key: MediaBoxContentTests.key(1, 1), encryptWrites: true)
        mediaBox.storeResourceData(MediaResourceId("partial"), range: 0 ..< 4096, data: data.prefix(4096))
        mediaBox.dataQueue.sync {
        }
        let partialPath = mediaBox.storePathsForId(MediaResourceId("partial")).partial
        XCTAssertTrue(self.hasHeader(partialPath))
        let partial = MediaResourceData(path: partialPath, offset: 0, size: 4096, complete: false)
        XCTAssertEqual(partial.read(), data.prefix(4096))
        let window = MediaResourceData(path: partialPath, offset: 100, size: 50, complete: false)
        XCTAssertEqual(window.read(), data.subdata(in: 100 ..< 150))
    }

    func testFFmpegRangeReadsDecryptCompleteAndPartialFiles() {
        let data = MediaBoxContentTests.payload(300_000)
        let (mediaBox, _) = self.storeEncrypted(data, id: "complete")
        var buffer = [UInt8](repeating: 0, count: 1000)
        let count = buffer.withUnsafeMutableBytes { bytes in
            return mediaBox.internal_readResourceData(id: MediaResourceId("complete"), size: Int64(data.count), in: 100_000 ..< 100_900, into: bytes.baseAddress!, maxCount: 500)
        }
        XCTAssertEqual(count, 500)
        XCTAssertEqual(Data(buffer.prefix(500)), data.subdata(in: 100_000 ..< 100_500))
        let tail = buffer.withUnsafeMutableBytes { bytes in
            return mediaBox.internal_readResourceData(id: MediaResourceId("complete"), size: Int64(data.count), in: 299_900 ..< 400_000, into: bytes.baseAddress!, maxCount: 1000)
        }
        XCTAssertEqual(tail, 100)
        XCTAssertEqual(Data(buffer.prefix(100)), data.subdata(in: 299_900 ..< 300_000))

        mediaBox.storeResourceData(MediaResourceId("partial"), range: 0 ..< 8192, data: data.prefix(8192))
        mediaBox.dataQueue.sync {
        }
        let partial = buffer.withUnsafeMutableBytes { bytes in
            return mediaBox.internal_readResourceData(id: MediaResourceId("partial"), size: Int64(data.count), in: 1000 ..< 2000, into: bytes.baseAddress!, maxCount: 1000)
        }
        XCTAssertEqual(partial, 1000)
        XCTAssertEqual(Data(buffer), data.subdata(in: 1000 ..< 2000))
        let beyond = buffer.withUnsafeMutableBytes { bytes in
            return mediaBox.internal_readResourceData(id: MediaResourceId("partial"), size: Int64(data.count), in: 9000 ..< 9500, into: bytes.baseAddress!, maxCount: 500)
        }
        XCTAssertNil(beyond)
    }

    func testCursorReadsAndSeeksLikeAFileDescriptor() {
        let data = MediaBoxContentTests.payload(70_000)
        let (_, path) = self.storeEncrypted(data)
        guard let cursor = MediaBoxFileCursor(path: path) else {
            XCTFail()
            return
        }
        XCTAssertEqual(cursor.size, Int64(data.count))
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        let first = buffer.withUnsafeMutableBytes { cursor.read($0.baseAddress!, count: 1000) }
        XCTAssertEqual(first, 1000)
        XCTAssertEqual(Data(buffer.prefix(1000)), data.prefix(1000))
        let second = buffer.withUnsafeMutableBytes { cursor.read($0.baseAddress!, count: 10) }
        XCTAssertEqual(second, 10)
        XCTAssertEqual(Data(buffer.prefix(10)), data.subdata(in: 1000 ..< 1010))
        cursor.seek(69_990)
        let end = buffer.withUnsafeMutableBytes { cursor.read($0.baseAddress!, count: 64 * 1024) }
        XCTAssertEqual(end, 10)
        XCTAssertEqual(Data(buffer.prefix(10)), data.suffix(10))
        XCTAssertEqual(buffer.withUnsafeMutableBytes { cursor.read($0.baseAddress!, count: 100) }, 0)
        cursor.seek(-5)
        XCTAssertEqual(cursor.position, 0)
    }

    func testCopyItemDecryptsAndKeepsFileManagerSemantics() throws {
        let data = MediaBoxContentTests.payload(50_000)
        let (_, path) = self.storeEncrypted(data)
        let destination = self.basePath + "/copy.bin"
        try MediaBoxContent.copyItem(atPath: path, toPath: destination)
        XCTAssertEqual(FileManager.default.contents(atPath: destination), data)
        XCTAssertThrowsError(try MediaBoxContent.copyItem(atPath: path, toPath: destination)) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
        }
        XCTAssertEqual(FileManager.default.contents(atPath: destination), data)
        XCTAssertThrowsError(try MediaBoxContent.copyItem(atPath: self.basePath + "/missing", toPath: self.basePath + "/never"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.basePath + "/never"))

        let directory = self.basePath + "/folder"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/inner", contents: Data([1, 2, 3])))
        try MediaBoxContent.copyItem(atPath: directory, toPath: self.basePath + "/folder-copy")
        XCTAssertEqual(FileManager.default.contents(atPath: self.basePath + "/folder-copy/inner"), Data([1, 2, 3]))

        let plain = self.basePath + "/plain"
        XCTAssertTrue(FileManager.default.createFile(atPath: plain, contents: data.prefix(10)))
        try MediaBoxContent.copyItem(atPath: plain, toPath: self.basePath + "/plain-copy")
        XCTAssertEqual(FileManager.default.contents(atPath: self.basePath + "/plain-copy"), data.prefix(10))
        XCTAssertThrowsError(try MediaBoxContent.copyItem(atPath: plain, toPath: self.basePath + "/plain-copy")) { error in
            XCTAssertEqual((error as? CocoaError)?.code, .fileWriteFileExists)
        }
        let replaced = self.basePath + "/replaced"
        XCTAssertTrue(FileManager.default.createFile(atPath: replaced, contents: data.prefix(20)))
        guard let openedBeforeRename = MediaBoxContent.reader(path: replaced) else {
            XCTFail()
            return
        }
        XCTAssertEqual(rename(path, replaced), 0)
        XCTAssertEqual(openedBeforeRename.copyPlainFile(to: self.basePath + "/replaced-copy"), 0)
        XCTAssertEqual(FileManager.default.contents(atPath: self.basePath + "/replaced-copy"), data.prefix(20))
    }

    func testExportReplacesTheDestinationAtomically() throws {
        let data = MediaBoxContentTests.payload(30_000)
        let (_, path) = self.storeEncrypted(data)
        let directory = self.basePath + "/exports"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let destination = directory + "/photo.jpg"
        XCTAssertTrue(FileManager.default.createFile(atPath: destination, contents: Data("old".utf8)))
        XCTAssertTrue(MediaBoxContent.export(path: path, to: destination))
        XCTAssertEqual(FileManager.default.contents(atPath: destination), data)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory), ["photo.jpg"])
        XCTAssertFalse(MediaBoxContent.export(path: self.basePath + "/missing", to: directory + "/other"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory), ["photo.jpg"])
    }

    func testLeasesDecryptIntoPrivateFilesAndAreRemovedAfterTheLastRelease() {
        let data = MediaBoxContentTests.payload(40_000)
        let (_, path) = self.storeEncrypted(data)
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0
        guard let first = store.lease(sourcePath: path, fileName: "photo.jpg"), let second = store.lease(sourcePath: path, fileName: "photo.jpg") else {
            XCTFail()
            return
        }
        XCTAssertTrue(first.isDecryptedCopy)
        XCTAssertEqual(first.path, second.path)
        XCTAssertEqual((first.path as NSString).lastPathComponent, "photo.jpg")
        XCTAssertEqual(FileManager.default.contents(atPath: first.path), data)
        XCTAssertEqual(self.permissions(first.path), 0o600)
        XCTAssertEqual(self.permissions((first.path as NSString).deletingLastPathComponent), 0o700)
        XCTAssertEqual(self.permissions(store.processDirectory), 0o700)
        XCTAssertTrue(first.path.hasPrefix(store.processDirectory + "/"))
        let other = store.lease(sourcePath: path, fileName: "other.png")
        XCTAssertNotEqual(other?.path, first.path)
        first.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        first.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: second.path))
        second.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: second.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: (second.path as NSString).deletingLastPathComponent))
        let otherPath = other?.path
        other?.release()
        XCTAssertFalse(FileManager.default.fileExists(atPath: otherPath ?? ""))
        XCTAssertEqual(store.activeLeasePaths, [])
    }

    func testDroppingTheLastLeaseReleasesIt() {
        let data = MediaBoxContentTests.payload(1000)
        let (_, path) = self.storeEncrypted(data)
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0
        var leasePath: String?
        do {
            let lease = store.lease(sourcePath: path, fileName: "a.bin")
            leasePath = lease?.path
            XCTAssertTrue(FileManager.default.fileExists(atPath: leasePath ?? ""))
        }
        XCTAssertNotNil(leasePath)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leasePath ?? "/"))
    }

    func testLeasesOfPlainFilesAreCopiesAndFileNamesAreSanitized() throws {
        let plain = self.basePath + "/plain.mp4"
        XCTAssertTrue(FileManager.default.createFile(atPath: plain, contents: Data([9, 8, 7])))
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0
        guard let lease = store.lease(sourcePath: plain, fileName: "../../escape/../video.mp4") else {
            XCTFail()
            return
        }
        XCTAssertFalse(lease.isDecryptedCopy)
        var info = stat()
        XCTAssertEqual(lstat(lease.path, &info), 0)
        XCTAssertEqual(info.st_mode & S_IFMT, S_IFREG)
        XCTAssertEqual(info.st_nlink, 1)
        XCTAssertEqual(self.permissions(lease.path), 0o600)
        XCTAssertEqual(FileManager.default.contents(atPath: lease.path), Data([9, 8, 7]))
        XCTAssertTrue(FileManager.default.createFile(atPath: plain, contents: Data([1])))
        XCTAssertEqual(FileManager.default.contents(atPath: lease.path), Data([9, 8, 7]))
        XCTAssertEqual((lease.path as NSString).lastPathComponent, "video.mp4")
        XCTAssertTrue(lease.path.hasPrefix(store.processDirectory + "/"))
        let hidden = store.lease(sourcePath: plain, fileName: ".hidden")
        XCTAssertEqual(((hidden?.path ?? "") as NSString).lastPathComponent, "_hidden")
        let empty = store.lease(sourcePath: plain, fileName: "  ")
        XCTAssertEqual(((empty?.path ?? "") as NSString).lastPathComponent, "file")
        lease.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: plain))
        XCTAssertNil(store.lease(sourcePath: self.basePath, fileName: "dir"))
    }

    func testLeaseGraceKeepsTheCopyUntilItExpiresAndAReuseCancelsTheRemoval() {
        let data = MediaBoxContentTests.payload(2000)
        let (_, path) = self.storeEncrypted(data)
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0.3
        let first = store.lease(sourcePath: path, fileName: "a.jpg")!
        let leasePath = first.path
        first.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: leasePath))
        let again = store.lease(sourcePath: path, fileName: "a.jpg")!
        XCTAssertEqual(again.path, leasePath)
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertTrue(FileManager.default.fileExists(atPath: leasePath))
        again.release()
        XCTAssertTrue(FileManager.default.fileExists(atPath: leasePath))
        Thread.sleep(forTimeInterval: 0.5)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leasePath))
    }

    func testPurgeRemovesEveryCopyIncludingRetainedOnesAndBySource() {
        let data = MediaBoxContentTests.payload(3000)
        let (mediaBox, path) = self.storeEncrypted(data)
        mediaBox.storeResourceData(MediaResourceId("second"), data: data.prefix(100), synchronous: true)
        let secondPath = mediaBox.completedResourceStoragePath(id: MediaResourceId("second"))!
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 60
        let held = store.lease(sourcePath: path, fileName: "held.jpg")!
        let retained = store.lease(sourcePath: secondPath, fileName: "retained.jpg")!
        store.retain(retained, for: 60)
        let retainedPath = retained.path
        let bySource = store.lease(sourcePath: secondPath, fileName: "by-source.jpg")!
        store.purge(sourcePaths: [path])
        XCTAssertFalse(FileManager.default.fileExists(atPath: held.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bySource.path))
        store.purgeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: retainedPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: bySource.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.processDirectory))
        XCTAssertEqual(store.activeLeasePaths, [])
        let fresh = store.lease(sourcePath: path, fileName: "fresh.jpg")
        XCTAssertEqual(fresh.flatMap { FileManager.default.contents(atPath: $0.path) }, data)
    }

    func testRetainedCopiesAreReleasedAfterTheirKeepAlive() {
        let data = MediaBoxContentTests.payload(500)
        let (_, path) = self.storeEncrypted(data)
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0
        var leasePath = ""
        do {
            let lease = store.lease(sourcePath: path, fileName: "t.jpg")!
            leasePath = lease.path
            store.retain(lease, for: 0.3)
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: leasePath))
        Thread.sleep(forTimeInterval: 0.6)
        XCTAssertFalse(FileManager.default.fileExists(atPath: leasePath))
    }

    func testAbandonedProcessDirectoriesAreRemovedButLiveOnesStay() throws {
        let root = self.basePath + "/leases"
        let store = MediaBoxPlaintextLeaseStore(rootPath: root)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let parent = getppid()
        let parentStart = MediaBoxPurgeJournal.startTime(of: parent) ?? 0
        let live = root + "/\(parent)-\(parentStart)"
        let reusedPid = root + "/\(parent)-\(parentStart + 1)"
        let dead = root + "/999999-1"
        let garbage = root + "/garbage"
        for directory in [live, reusedPid, dead, garbage, store.processDirectory] {
            try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
            XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/copy", contents: Data([1])))
        }
        XCTAssertEqual(store.removeAbandonedProcessDirectories(), 3)
        XCTAssertTrue(FileManager.default.fileExists(atPath: live))
        XCTAssertTrue(FileManager.default.fileExists(atPath: store.processDirectory))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reusedPid))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dead))
        XCTAssertFalse(FileManager.default.fileExists(atPath: garbage))
    }

    func testMediaKeyIsCreatedOnceByTheOwnerAndOnlyWhenEnabled() {
        let queue = Queue(name: "MediaBoxContentTests.valueBox")
        let dbPath = self.basePath + "/db"
        var first: MediaBoxEncryptionKey?
        queue.sync {
            let valueBox = SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let metadata = MetadataTable(valueBox: valueBox, table: MetadataTable.tableSpec(0), useCaches: false)
            MediaBox.encryptsNewMediaByDefault = false
            XCTAssertNil(postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: true))
            MediaBox.encryptsNewMediaByDefault = true
            XCTAssertNil(postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: false))
            first = postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: true)
            XCTAssertNotNil(first)
            XCTAssertEqual(first?.key.count, 32)
            XCTAssertNotEqual(first?.id, 0)
            XCTAssertEqual(postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: true), first)
            MediaBox.encryptsNewMediaByDefault = false
            XCTAssertEqual(postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: false), first)
            valueBox.internalClose()
        }
        queue.sync {
            let valueBox = SqliteValueBox(basePath: dbPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let metadata = MetadataTable(valueBox: valueBox, table: MetadataTable.tableSpec(0), useCaches: false)
            XCTAssertEqual(metadata.mediaEncryptionKey(), first)
            valueBox.internalClose()
        }
        let otherPath = self.basePath + "/db2"
        queue.sync {
            let valueBox = SqliteValueBox(basePath: otherPath, queue: queue, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in })!
            let metadata = MetadataTable(valueBox: valueBox, table: MetadataTable.tableSpec(0), useCaches: false)
            MediaBox.encryptsNewMediaByDefault = true
            let second = postboxMediaEncryptionKey(metadataTable: metadata, valueBox: valueBox, canCreate: true)
            XCTAssertNotNil(second)
            XCTAssertNotEqual(second?.key, first?.key)
            valueBox.internalClose()
        }
    }

    func testAnEncryptedFileOutsideEveryBoxIsNeverReadAsPlaintext() throws {
        let data = MediaBoxContentTests.payload(3000)
        let (_, path) = self.storeEncrypted(data)
        let elsewhere = self.basePath + "/elsewhere"
        try FileManager.default.createDirectory(atPath: elsewhere, withIntermediateDirectories: true)
        let copied = elsewhere + "/copied"
        try FileManager.default.copyItem(atPath: path, toPath: copied)
        let plain = elsewhere + "/plain"
        XCTAssertTrue(FileManager.default.createFile(atPath: plain, contents: data))
        XCTAssertNil(MediaBoxContent.read(path: copied))
        XCTAssertNil(MediaBoxContent.contentSize(path: copied))
        XCTAssertTrue(MediaBoxContent.isProtected(path: copied))
        XCTAssertThrowsError(try MediaBoxContent.copyItem(atPath: copied, toPath: elsewhere + "/out"))
        XCTAssertNil(MediaBoxContent.lease(path: copied, fileName: "x"))
        XCTAssertEqual(MediaBoxContent.read(path: plain), data)
        XCTAssertFalse(MediaBoxContent.isProtected(path: plain))
    }

    func testAPurgeDuringALeaseDiscardsItsCopyAndLaterLeasesWork() {
        let data = MediaBoxContentTests.payload(2_000_000)
        let (_, path) = self.storeEncrypted(data)
        let store = MediaBoxPlaintextLeaseStore(rootPath: self.basePath + "/leases")
        store.releaseGracePeriod = 0
        var raced: MediaBoxPlaintextLease?
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            started.signal()
            raced = store.lease(sourcePath: path, fileName: "race.bin")
            finished.signal()
        }
        started.wait()
        for _ in 0 ..< 200 {
            store.purgeAll()
        }
        finished.wait()
        if let raced {
            if let contents = FileManager.default.contents(atPath: raced.path) {
                XCTAssertEqual(contents, data)
            }
            raced.release()
        }
        store.purgeAll()
        XCTAssertEqual(store.activeLeasePaths, [])
        XCTAssertEqual((try? FileManager.default.contentsOfDirectory(atPath: store.processDirectory)) ?? [], [])
        let after = store.lease(sourcePath: path, fileName: "after.bin")
        XCTAssertNotNil(after)
        XCTAssertEqual(after.flatMap { FileManager.default.contents(atPath: $0.path) }, data)
        after?.release()
    }

    func testConfiguringTheOwnerRecordsTheKeyIdInTheMarker() {
        MediaBox.encryptsNewMediaByDefault = false
        let markerPath = self.basePath + "/owner/.encryption-configured"
        let first = MediaBox(basePath: self.basePath + "/owner", isMainProcess: true)
        self.mediaBoxes.append(first)
        first.configureEncryption(key: MediaBoxContentTests.key(2, 3))
        XCTAssertEqual(MediaBox.recordedEncryptionKeyId(markerPath: markerPath), 2)
        let reader = MediaBox(basePath: self.basePath + "/owner", isMainProcess: false)
        self.mediaBoxes.append(reader)
        reader.configureEncryption(key: MediaBoxContentTests.key(9, 3))
        XCTAssertEqual(MediaBox.recordedEncryptionKeyId(markerPath: markerPath), 2)
        let second = MediaBox(basePath: self.basePath + "/owner", isMainProcess: true)
        self.mediaBoxes.append(second)
        second.configureEncryption(key: MediaBoxContentTests.key(5, 3))
        XCTAssertEqual(MediaBox.recordedEncryptionKeyId(markerPath: markerPath), 5)
    }

    func testConfiguringABoxEncryptsNewWritesOnlyWhenEnabled() {
        let data = MediaBoxContentTests.payload(9000)
        MediaBox.encryptsNewMediaByDefault = true
        let encrypted = self.makeMediaBox(name: "on", key: nil, encryptWrites: false)
        encrypted.configureEncryption(key: MediaBoxContentTests.key(2, 3))
        XCTAssertTrue(encrypted.isEncryptionConfigured)
        encrypted.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
        let encryptedPath = encrypted.completedResourceStoragePath(id: MediaResourceId("a"))!
        XCTAssertTrue(self.hasHeader(encryptedPath))
        XCTAssertEqual(MediaBoxContent.read(path: encryptedPath), data)

        MediaBox.encryptsNewMediaByDefault = false
        let plain = self.makeMediaBox(name: "off", key: nil, encryptWrites: false)
        plain.configureEncryption(key: MediaBoxContentTests.key(2, 3))
        plain.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
        let plainPath = plain.completedResourceStoragePath(id: MediaResourceId("a"))!
        XCTAssertFalse(self.hasHeader(plainPath))
        XCTAssertEqual(MediaBoxContent.read(path: plainPath), data)
        XCTAssertTrue(FileManager.default.fileExists(atPath: self.basePath + "/off/.encryption-configured"))
    }

    func testProtectedDirectoriesEncryptWritesAndExistingFilesInPlace() throws {
        let mediaBox = self.makeMediaBox(key: MediaBoxContentTests.key(3, 4), encryptWrites: true)
        let directory = self.basePath + "/Wallpapers"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let legacy = MediaBoxContentTests.payload(20_000)
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/legacy.png", contents: legacy))
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/.hidden", contents: Data([1])))
        XCTAssertTrue(MediaBoxContent.write(legacy, to: self.basePath + "/outside.png"))
        XCTAssertFalse(self.hasHeader(self.basePath + "/outside.png"))

        mediaBox.protect(directory: directory)
        let fresh = MediaBoxContentTests.payload(5000, seed: 3)
        XCTAssertTrue(MediaBoxContent.write(fresh, to: directory + "/fresh.png"))
        XCTAssertTrue(self.hasHeader(directory + "/fresh.png"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/fresh.png"), fresh)
        XCTAssertFalse(self.hasHeader(directory + "/legacy.png"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/legacy.png"), legacy)

        XCTAssertEqual(MediaBoxContent.encryptPlainFiles(inDirectory: directory), 1)
        XCTAssertTrue(self.hasHeader(directory + "/legacy.png"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/legacy.png"), legacy)
        XCTAssertEqual(FileManager.default.contents(atPath: directory + "/.hidden"), Data([1]))
        XCTAssertEqual(MediaBoxContent.encryptPlainFiles(inDirectory: directory), 0)
        XCTAssertFalse((try FileManager.default.contentsOfDirectory(atPath: directory)).contains(where: { $0.hasSuffix(".mbtmp") }))

        let keyless = self.basePath + "/keyless"
        try FileManager.default.createDirectory(atPath: keyless, withIntermediateDirectories: true)
        let plainBox = self.makeMediaBox(name: "plain", key: nil, encryptWrites: false)
        plainBox.protect(directory: keyless)
        XCTAssertTrue(MediaBoxContent.write(fresh, to: keyless + "/a.png"))
        XCTAssertFalse(self.hasHeader(keyless + "/a.png"))
        XCTAssertEqual(MediaBoxContent.encryptPlainFiles(inDirectory: keyless), 0)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: keyless), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: keyless + "/a.png"))
    }

    func testFilesSealedWithAPreviousKeyAreRemovedFromProtectedDirectories() throws {
        let directory = self.basePath + "/Wallpapers"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let previous = self.makeMediaBox(name: "previous", key: MediaBoxContentTests.key(3, 4), encryptWrites: true)
        previous.protect(directory: directory)
        XCTAssertTrue(MediaBoxContent.write(Data(repeating: 1, count: 900), to: directory + "/old.png"))
        XCTAssertTrue(self.hasHeader(directory + "/old.png"))
        self.mediaBoxes.removeAll()

        let current = self.makeMediaBox(name: "current", key: MediaBoxContentTests.key(8, 9), encryptWrites: true)
        current.protect(directory: directory)
        XCTAssertTrue(MediaBoxContent.write(Data(repeating: 2, count: 900), to: directory + "/new.png"))
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/plain.png", contents: Data(repeating: 3, count: 900)))
        XCTAssertNil(MediaBoxContent.read(path: directory + "/old.png"))
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/old.png"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/new.png"), Data(repeating: 2, count: 900))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/plain.png"), Data(repeating: 3, count: 900))
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
    }

    private func sealWithPreviousKey(_ directory: String, names: [String]) -> String {
        let sealed = self.basePath + "/sealed-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: sealed, withIntermediateDirectories: true)
        let previous = self.makeMediaBox(name: "previous-" + UUID().uuidString, key: MediaBoxContentTests.key(3, 4), encryptWrites: true)
        previous.protect(directory: sealed)
        for name in names {
            XCTAssertTrue(MediaBoxContent.write(Data(repeating: 1, count: 900), to: sealed + "/" + name))
            XCTAssertTrue(self.hasHeader(sealed + "/" + name))
        }
        self.mediaBoxes.removeAll(where: { $0 === previous })
        return sealed
    }

    private func plant(_ name: String, from sealed: String, into directory: String) {
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/" + name, contents: FileManager.default.contents(atPath: sealed + "/" + name)))
    }

    private func shiftClock(by seconds: Int64) {
        MediaBox.migrationEnvironment.clock = {
            return (Int64(bitPattern: clock_gettime_nsec_np(CLOCK_REALTIME)) + seconds * 1_000_000_000, Int64(bitPattern: clock_gettime_nsec_np(CLOCK_MONOTONIC)))
        }
    }

    func testUnreadableScanSkipsFilesUnchangedSinceItsLastCompleteScan() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealWithPreviousKey(directory, names: ["a", "b", "c"])
        self.plant("a", from: sealed, into: directory)
        let current = self.makeMediaBox(name: "current", key: MediaBoxContentTests.key(8, 9), encryptWrites: true)
        current.protect(directory: directory)
        XCTAssertTrue(MediaBoxContent.write(Data(repeating: 2, count: 900), to: directory + "/new"))
        let markerPath = directory + "/" + MediaBoxEncryption.unreadableScanMarkerName

        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/a"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerPath))
        XCTAssertFalse((try FileManager.default.contentsOfDirectory(atPath: directory)).contains(where: { $0.hasSuffix(".mbtmp") }))

        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/b"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/new"), Data(repeating: 2, count: 900))

        self.shiftClock(by: 0)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerPath))
        self.plant("c", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/c"))
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/new"), Data(repeating: 2, count: 900))
    }

    func testUnreadableScanMarkerIsIgnoredForAnotherKeyOrAForgedMarker() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealWithPreviousKey(directory, names: ["a", "b"])
        let markerPath = directory + "/" + MediaBoxEncryption.unreadableScanMarkerName
        var current: MediaBox? = self.makeMediaBox(name: "current", key: MediaBoxContentTests.key(8, 9), encryptWrites: true)
        current!.protect(directory: directory)
        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerPath))
        XCTAssertTrue(MediaBoxContent.write(Data(repeating: 2, count: 900), to: directory + "/new"))
        self.plant("a", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/a"))

        var marker = try XCTUnwrap(FileManager.default.contents(atPath: markerPath))
        marker[20] ^= 0x01
        XCTAssertTrue(FileManager.default.createFile(atPath: markerPath, contents: marker))
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/a"))

        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/b"))
        self.mediaBoxes.removeAll(where: { $0 === current })
        current = nil
        let rotated = self.makeMediaBox(name: "rotated", key: MediaBoxContentTests.key(10, 11), encryptWrites: true)
        rotated.protect(directory: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/new"))
    }

    func testUnreadableScanKeepsNoWatermarkWithoutAProvenCompletePass() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealWithPreviousKey(directory, names: ["a", "b"])
        let markerPath = directory + "/" + MediaBoxEncryption.unreadableScanMarkerName
        let current = self.makeMediaBox(name: "current", key: MediaBoxContentTests.key(8, 9), encryptWrites: true)
        current.protect(directory: directory)
        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerPath))

        MediaBox.migrationEnvironment.renameUpdatesChangeTime = { _ in false }
        self.plant("a", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerPath))
        MediaBox.migrationEnvironment.renameUpdatesChangeTime = { MediaBox.renameUpdatesChangeTime(directory: $0) }

        MediaBox.migrationEnvironment.isLocalVolume = { _ in false }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerPath))
        MediaBox.migrationEnvironment.isLocalVolume = { MediaBox.isLocalVolume($0) }

        MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
            let entry = readdir(handle)
            if entry == nil {
                errno = EIO
            }
            return entry
        }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerPath))
        MediaBox.migrationEnvironment.readDirectoryEntry = { readdir($0) }

        MediaBox.migrationEnvironment.maxClockDrift = -1
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: markerPath))
        MediaBox.migrationEnvironment.maxClockDrift = 1_000_000_000

        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: markerPath))
        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/b"))
        self.shiftClock(by: 0)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
    }

    private func sealed(with key: MediaBoxEncryptionKey, names: [String]) -> String {
        let sealed = self.basePath + "/sealed-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: sealed, withIntermediateDirectories: true)
        let box = self.makeMediaBox(name: "sealer-" + UUID().uuidString, key: key, encryptWrites: true)
        box.protect(directory: sealed)
        for name in names {
            XCTAssertTrue(MediaBoxContent.write(Data(repeating: 1, count: 900), to: sealed + "/" + name))
        }
        self.mediaBoxes.removeAll(where: { $0 === box })
        return sealed
    }

    private func changeTime(_ path: String) -> Int {
        var info = stat()
        XCTAssertEqual(lstat(path, &info), 0)
        return Int(info.st_ctimespec.tv_sec)
    }

    private func scanWatermark(_ directory: String, key: MediaBoxEncryptionKey) -> Int64? {
        guard let data = FileManager.default.contents(atPath: directory + "/" + MediaBoxEncryption.unreadableScanMarkerName) else {
            return nil
        }
        return MediaBoxFileCipher(key: key).unreadableScanWatermark(marker: data)
    }

    func testUnreadableScanHoldsBackItsWatermarkForAFileItCannotOpen() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealed(with: MediaBoxContentTests.key(3, 4), names: ["x", "b"])
        self.plant("x", from: sealed, into: directory)
        XCTAssertEqual(chmod(directory + "/x", 0), 0)
        self.addTeardownBlock {
            _ = chmod(directory + "/x", 0o600)
        }
        let current = MediaBoxContentTests.key(8, 9)
        let box = self.makeMediaBox(name: "current", key: current, encryptWrites: true)
        box.protect(directory: directory)
        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertEqual(self.scanWatermark(directory, key: current), Int64(self.changeTime(directory + "/x")))
        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
    }

    func testUnreadableScanHoldsBackItsWatermarkForAFileItCannotRemove() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealed(with: MediaBoxContentTests.key(3, 4), names: ["x", "b"])
        self.plant("x", from: sealed, into: directory)
        XCTAssertEqual(chflags(directory + "/x", UInt32(UF_IMMUTABLE)), 0)
        self.addTeardownBlock {
            _ = chflags(directory + "/x", 0)
        }
        let current = MediaBoxContentTests.key(8, 9)
        let box = self.makeMediaBox(name: "current", key: current, encryptWrites: true)
        box.protect(directory: directory)
        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/x"))
        XCTAssertEqual(self.scanWatermark(directory, key: current), Int64(self.changeTime(directory + "/x")))
        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
    }

    func testUnreadableScanHoldsBackItsWatermarkWhenAHeaderReadFails() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealed(with: MediaBoxContentTests.key(3, 4), names: ["b"])
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/p", contents: Data(repeating: 5, count: 900)))
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/s", contents: Data(repeating: 5, count: 7)))
        let current = MediaBoxContentTests.key(8, 9)
        let box = self.makeMediaBox(name: "current", key: current, encryptWrites: true)
        box.protect(directory: directory)
        self.shiftClock(by: 100)
        var failedReads: [Int] = []
        MediaBox.migrationEnvironment.readSignature = { descriptor, buffer, count in
            var info = stat()
            fstat(descriptor, &info)
            failedReads.append(Int(info.st_size))
            errno = EIO
            return -1
        }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertEqual(failedReads, [900])
        XCTAssertEqual(self.scanWatermark(directory, key: current), Int64(self.changeTime(directory + "/p")))
        MediaBox.migrationEnvironment.readSignature = { mediaBoxReadFully($0, $1, $2, 0) }
        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
        let watermark = try XCTUnwrap(self.scanWatermark(directory, key: current))
        XCTAssertEqual(watermark, Int64(Int(Date().timeIntervalSince1970) + 100 - 2), accuracy: 2)
        XCTAssertEqual(MediaBoxContent.read(path: directory + "/p"), Data(repeating: 5, count: 900))
    }

    func testUnreadableScanSometimesIgnoresItsWatermark() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let sealed = self.sealed(with: MediaBoxContentTests.key(3, 4), names: ["b"])
        let current = MediaBoxContentTests.key(8, 9)
        let box = self.makeMediaBox(name: "current", key: current, encryptWrites: true)
        box.protect(directory: directory)
        self.shiftClock(by: 100)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertNotNil(self.scanWatermark(directory, key: current))
        self.plant("b", from: sealed, into: directory)
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/b"))
        MediaBox.migrationEnvironment.ignoresUnreadableScanWatermark = { true }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/b"))
        XCTAssertNotNil(self.scanWatermark(directory, key: current))
    }

    func testUnreadableScanKeyChangeDuringTheScanLeavesNoWatermark() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let first = MediaBoxContentTests.key(8, 9)
        let second = MediaBoxContentTests.key(10, 11)
        let sealed = self.sealed(with: second, names: ["g"])
        self.plant("g", from: sealed, into: directory)
        let box = self.makeMediaBox(name: "current", key: first, encryptWrites: true)
        box.protect(directory: directory)
        self.shiftClock(by: 100)
        var calls = 0
        MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
            calls += 1
            if calls == 1 {
                box.encryptionKeyProvider = { second }
            }
            let entry = readdir(handle)
            if entry == nil {
                box.encryptionKeyProvider = { first }
            }
            return entry
        }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/g"))
        XCTAssertNil(self.scanWatermark(directory, key: first))
        MediaBox.migrationEnvironment.readDirectoryEntry = { readdir($0) }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/g"))
    }

    func testUnreadableScanSameKeyReinstalledDuringTheScanLeavesNoWatermark() throws {
        let directory = self.basePath + "/lottie"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        let current = MediaBoxContentTests.key(8, 9)
        let box = self.makeMediaBox(name: "current", key: current, encryptWrites: true)
        box.protect(directory: directory)
        XCTAssertTrue(MediaBoxContent.write(Data(repeating: 2, count: 900), to: directory + "/new"))
        self.shiftClock(by: 100)
        var calls = 0
        MediaBox.migrationEnvironment.readDirectoryEntry = { handle in
            calls += 1
            if calls == 1 {
                box.encryptionKeyProvider = { current }
            }
            return readdir(handle)
        }
        XCTAssertEqual(MediaBoxContent.removeUnreadableFiles(inDirectory: directory), 0)
        XCTAssertNil(self.scanWatermark(directory, key: current))
    }

    func testAppendWriterEncryptsFramesThatReadBackAtTheirOffsets() throws {
        let mediaBox = self.makeMediaBox(key: MediaBoxContentTests.key(6, 7), encryptWrites: true)
        let directory = self.basePath + "/frames"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        mediaBox.protect(directory: directory)
        let path = directory + "/animation-data"
        XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: nil))
        let first = MediaBoxContentTests.payload(3000, seed: 11)
        let second = MediaBoxContentTests.payload(17, seed: 12)
        let third = MediaBoxContentTests.payload(70_000, seed: 13)
        var offsets: [Int64] = []
        do {
            let writer = try XCTUnwrap(MediaBoxAppendWriter.open(path: path))
            XCTAssertTrue(writer.isEncrypted)
            offsets.append(try XCTUnwrap(writer.append(first)))
            offsets.append(try XCTUnwrap(writer.append(second)))
        }
        do {
            let writer = try XCTUnwrap(MediaBoxAppendWriter.open(path: path))
            XCTAssertTrue(writer.isEncrypted)
            offsets.append(try XCTUnwrap(writer.append(third)))
        }
        XCTAssertEqual(offsets, [0, 3000, 3017])
        XCTAssertTrue(self.hasHeader(path))
        XCTAssertNil(FileManager.default.contents(atPath: path)?.range(of: first.prefix(64)))
        let reader = try XCTUnwrap(MediaBoxContent.reader(path: path))
        XCTAssertEqual(reader.contentSize, Int64(3000 + 17 + 70_000))
        XCTAssertEqual(reader.readData(offset: 3000, count: 17), second)
        XCTAssertEqual(reader.readData(offset: 3017, count: 70_000), third)
        XCTAssertEqual(reader.readData(offset: 0, count: 3000), first)

        let plainPath = self.basePath + "/plain-data"
        let plainWriter = try XCTUnwrap(MediaBoxAppendWriter.open(path: plainPath))
        XCTAssertFalse(plainWriter.isEncrypted)
        XCTAssertEqual(plainWriter.append(first), 0)
        XCTAssertEqual(FileManager.default.contents(atPath: plainPath), first)

        self.mediaBoxes.removeAll()
        let keylessDirectory = self.basePath + "/keyless-frames"
        try FileManager.default.createDirectory(atPath: keylessDirectory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(atPath: path, toPath: keylessDirectory + "/animation-data")
        let keyless = self.makeMediaBox(name: "keyless-box", key: nil, encryptWrites: false)
        keyless.encryptWrites = true
        keyless.encryptWrites = false
        keyless.protect(directory: keylessDirectory)
        XCTAssertNil(MediaBoxAppendWriter.open(path: keylessDirectory + "/animation-data"))
    }

    func testDeprecatedPathAccessorsStillReturnTheStoragePath() {
        let data = MediaBoxContentTests.payload(100)
        let (mediaBox, path) = self.storeEncrypted(data)
        XCTAssertEqual(mediaBox.resourceStoragePath(TestResource("resource")), path)
        XCTAssertEqual(mediaBox.completedResourceStoragePath(TestResource("resource")), path)
        XCTAssertNil(mediaBox.completedResourceStoragePath(TestResource("missing")))
        XCTAssertEqual(MediaResourceData(path: path, offset: 0, size: 100, complete: true).storagePath, path)
    }

    private final class TestResource: MediaResource {
        let id: MediaResourceId

        init(_ id: String) {
            self.id = MediaResourceId(id)
        }

        var size: Int64? {
            return nil
        }

        func isEqual(to: MediaResource) -> Bool {
            return (to as? TestResource)?.id == self.id
        }
    }
}

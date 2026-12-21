import Foundation
import XCTest
import CommonCrypto
import SwiftSignalKit
import RangeSet
@testable import Postbox

final class MediaBoxEncryptionTests: XCTestCase {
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

    private static let tempBoxInitialized: Bool = {
        TempBox.initializeShared(basePath: NSTemporaryDirectory() + "MediaBoxEncryptionTests-TempBox", processType: "tests", launchSpecificId: Int64(Date().timeIntervalSince1970 * 1000))
        return true
    }()

    private var basePath: String!
    private var mediaBoxes: [MediaBox] = []

    override func setUp() {
        super.setUp()
        XCTAssertTrue(MediaBoxEncryptionTests.tempBoxInitialized)
        self.basePath = NSTemporaryDirectory() + "MediaBoxEncryptionTests-" + UUID().uuidString
        try? FileManager.default.createDirectory(atPath: self.basePath, withIntermediateDirectories: true)
    }

    private func settle(_ mediaBox: MediaBox) {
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

    override func tearDown() {
        for mediaBox in self.mediaBoxes {
            self.settle(mediaBox)
        }
        self.mediaBoxes = []
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private static func key(_ id: UInt32, _ seed: UInt8) -> MediaBoxEncryptionKey {
        return MediaBoxEncryptionKey(id: id, key: Data((0 ..< 32).map { UInt8(truncatingIfNeeded: Int($0) * 7 + Int(seed)) }))!
    }

    private static func payload(_ count: Int, seed: UInt32 = 1) -> Data {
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

    private func makeMediaBox(path: String? = nil, key: MediaBoxEncryptionKey?, encryptWrites: Bool) -> MediaBox {
        let mediaBox = MediaBox(basePath: path ?? (self.basePath + "/media"), isMainProcess: false)
        if let key = key {
            mediaBox.encryptionKeyProvider = { key }
        }
        mediaBox.encryptWrites = encryptWrites
        self.mediaBoxes.append(mediaBox)
        return mediaBox
    }

    private func drain(_ mediaBox: MediaBox) {
        mediaBox.dataQueue.sync {
        }
    }

    private func fileBytes(_ path: String) -> Data? {
        return FileManager.default.contents(atPath: path)
    }

    private func hasHeader(_ path: String) -> Bool {
        guard let data = self.fileBytes(path), data.count >= 8 else {
            return false
        }
        return data.prefix(8) == Data("TGMBENC1".utf8)
    }

    private func completeResourceData(_ mediaBox: MediaBox, _ id: MediaResourceId) -> MediaResourceData? {
        var result: MediaResourceData?
        let semaphore = DispatchSemaphore(value: 0)
        let disposable = mediaBox.resourceData(id: id).start(next: { value in
            if value.complete {
                result = value
                semaphore.signal()
            }
        })
        let _ = semaphore.wait(timeout: .now() + 5.0)
        disposable.dispose()
        return result
    }

    private func rangeRead(_ mediaBox: MediaBox, _ id: MediaResourceId, _ range: Range<Int64>, synchronous: Bool) -> (Data, Bool)? {
        var result: (Data, Bool)?
        let semaphore = DispatchSemaphore(value: 0)
        let disposable = mediaBox.resourceData(id: id, size: 0, in: range, mode: .partial, notifyAboutIncomplete: true, attemptSynchronously: synchronous).start(next: { value in
            if result == nil {
                result = value
                semaphore.signal()
            }
        })
        let _ = semaphore.wait(timeout: .now() + 5.0)
        disposable.dispose()
        return result
    }

    private func referenceKeystreamXor(key: [UInt8], iv: [UInt8], data: Data, offset: Int64) -> Data {
        var result = data
        let firstBlock = offset / 16
        let lastBlock = (offset + Int64(data.count) + 15) / 16
        var stream = [UInt8]()
        for block in firstBlock ..< lastBlock {
            let counter = MediaBoxFileKeystream.counter(iv: iv, blockIndex: block)
            var output = [UInt8](repeating: 0, count: 16 + kCCBlockSizeAES128)
            var moved = 0
            let status = CCCrypt(CCOperation(kCCEncrypt), CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionECBMode), key, key.count, nil, counter, 16, &output, output.count, &moved)
            XCTAssertEqual(status, CCCryptorStatus(kCCSuccess))
            stream.append(contentsOf: output[0 ..< 16])
        }
        let skip = Int(offset - firstBlock * 16)
        for i in 0 ..< result.count {
            result[i] ^= stream[skip + i]
        }
        return result
    }

    func testKeystreamMatchesReferenceAtUnalignedOffsetsAndAcrossCounterCarry() {
        let key = [UInt8]((0 ..< 32).map { UInt8($0) })
        let ivs: [[UInt8]] = [
            [UInt8]((0 ..< 16).map { UInt8($0 &* 13) }),
            [UInt8](repeating: 0x11, count: 8) + [UInt8](repeating: 0xff, count: 8),
            [UInt8](repeating: 0xff, count: 16)
        ]
        let data = MediaBoxEncryptionTests.payload(5000, seed: 7)
        for iv in ivs {
            let keystream = MediaBoxFileKeystream(key: key, iv: iv)
            for (offset, count) in [(0, 5000), (1, 17), (15, 1), (16, 16), (31, 100), (4095, 905), (63, 1)] as [(Int, Int)] {
                var chunk = data.subdata(in: offset ..< offset + count)
                XCTAssertTrue(keystream.apply(&chunk, at: Int64(offset)))
                XCTAssertEqual(chunk, self.referenceKeystreamXor(key: key, iv: iv, data: data.subdata(in: offset ..< offset + count), offset: Int64(offset)))
            }
            var whole = data
            XCTAssertTrue(keystream.apply(&whole, at: 0))
            var pieces = Data()
            var position = 0
            for size in [3, 13, 16, 1, 700, 4267] {
                var piece = data.subdata(in: position ..< position + size)
                XCTAssertTrue(keystream.apply(&piece, at: Int64(position)))
                pieces.append(piece)
                position += size
            }
            XCTAssertEqual(pieces, whole)
            var decrypted = whole.subdata(in: 1234 ..< 4321)
            XCTAssertTrue(keystream.apply(&decrypted, at: 1234))
            XCTAssertEqual(decrypted, data.subdata(in: 1234 ..< 4321))
        }
    }

    func testHeaderLayoutAndKeyChecks() {
        let cipher = MediaBoxFileCipher(key: MediaBoxEncryptionTests.key(0x01020304, 1))
        let (header, _) = cipher.makeHeader()
        XCTAssertEqual(header.count, 64)
        XCTAssertEqual(header.prefix(8), Data("TGMBENC1".utf8))
        XCTAssertEqual(header[8], 1)
        XCTAssertEqual(header[9], 0)
        XCTAssertEqual(Array(header[10 ..< 12]), [0, 0])
        XCTAssertEqual(Array(header[12 ..< 16]), [0x04, 0x03, 0x02, 0x01])
        XCTAssertNotNil(cipher.keystream(header: [UInt8](header)))
        XCTAssertNotEqual(cipher.makeHeader().header.subdata(in: 16 ..< 32), header.subdata(in: 16 ..< 32))

        XCTAssertNil(MediaBoxFileCipher(key: MediaBoxEncryptionTests.key(0x01020304, 2)).keystream(header: [UInt8](header)))
        XCTAssertNil(MediaBoxFileCipher(key: MediaBoxEncryptionTests.key(7, 1)).keystream(header: [UInt8](header)))
        for index in [8, 12, 20, 40, 63] {
            var damaged = [UInt8](header)
            damaged[index] ^= 0x01
            XCTAssertNil(cipher.keystream(header: damaged), "byte \(index)")
        }
    }

    func testPlaintextFilesReadIdenticallyThroughEveryPath() {
        let mediaBox = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: false)
        for (name, count) in [("plain-small", 40), ("plain-large", 300_001), ("plain-empty", 0)] {
            let id = MediaResourceId(name)
            let data = MediaBoxEncryptionTests.payload(count, seed: UInt32(count))
            mediaBox.storeResourceData(id, data: data, synchronous: true)
            let path = mediaBox.storePathsForId(id).complete
            XCTAssertEqual(self.fileBytes(path), data)

            let resourceData = self.completeResourceData(mediaBox, id)
            XCTAssertEqual(resourceData?.path, path)
            XCTAssertEqual(resourceData?.size, Int64(count))
            XCTAssertEqual(resourceData.flatMap { mediaBox.readContent($0) }, data)

            for range in [0 ..< Int64(count), 0 ..< 10, 5 ..< 70, Int64(max(0, count - 3)) ..< Int64(count) + 100] as [Range<Int64>] {
                let clipped = Int(min(Int64(count), range.lowerBound)) ..< Int(min(Int64(count), range.upperBound))
                for synchronous in [true, false] {
                    let read = self.rangeRead(mediaBox, id, range, synchronous: synchronous)
                    XCTAssertEqual(read?.0, data.subdata(in: clipped), "\(name) \(range) sync=\(synchronous)")
                    XCTAssertEqual(read?.1, true)
                }
            }
            if count > 100 {
                let internalResult = mediaBox.internal_resourceData(id: id, size: Int64(count), in: 10 ..< 100)
                XCTAssertNotNil(internalResult)
                if let (file, length) = internalResult {
                    XCTAssertEqual(file.readData(count: length), data.subdata(in: 10 ..< 100))
                }
            }
            guard case let .reader(reader) = mediaBox.contentReader(path: path) else {
                XCTFail()
                continue
            }
            XCTAssertFalse(reader.isEncrypted)
            XCTAssertEqual(reader.readAll(), data)
        }
    }

    func testWritesWithFlagOffAreByteIdenticalEvenWithAKey() {
        let mediaBox = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: false)
        let data = MediaBoxEncryptionTests.payload(70_000)

        mediaBox.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("a")).complete), data)

        let tempPath = self.basePath + "/copy-source"
        XCTAssertTrue(FileManager.default.createFile(atPath: tempPath, contents: data))
        XCTAssertTrue(mediaBox.copyResourceData(MediaResourceId("b"), fromTempPath: tempPath, synchronous: true))
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("b")).complete), data)

        mediaBox.moveResourceData(MediaResourceId("c"), fromTempPath: tempPath)
        self.drain(mediaBox)
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("c")).complete), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tempPath))

        let completion = DispatchSemaphore(value: 0)
        var storedPath = ""
        mediaBox.storeCachedResourceRepresentation("a", representationId: "repr", keepDuration: .general, data: data, completion: { path in
            storedPath = path
            completion.signal()
        })
        let _ = completion.wait(timeout: .now() + 5.0)
        XCTAssertEqual(self.fileBytes(storedPath), data)

        mediaBox.storeResourceData(MediaResourceId("p"), range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
        mediaBox.storeResourceData(MediaResourceId("p"), range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
        self.drain(mediaBox)
        let partial = self.fileBytes(mediaBox.storePathsForId(MediaResourceId("p")).partial)
        XCTAssertEqual(partial, data.subdata(in: 0 ..< 200))
    }

    func testNoKeyNeverWritesEncrypted() {
        let mediaBox = self.makeMediaBox(key: nil, encryptWrites: true)
        let data = MediaBoxEncryptionTests.payload(4096)
        mediaBox.storeResourceData(MediaResourceId("a"), data: data, synchronous: true)
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("a")).complete), data)
        mediaBox.storeResourceData(MediaResourceId("p"), range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
        self.drain(mediaBox)
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("p")).partial), data.subdata(in: 0 ..< 100))
    }

    func testEncryptedCompleteFileRoundTripsThroughEveryReadPath() {
        let mediaBox = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: true)
        let id = MediaResourceId("enc")
        let data = MediaBoxEncryptionTests.payload(200_003)
        mediaBox.storeResourceData(id, data: data, synchronous: true)
        let path = mediaBox.storePathsForId(id).complete
        XCTAssertTrue(self.hasHeader(path))
        XCTAssertEqual(fileSize(path), Int64(data.count + 64))
        XCTAssertNotEqual(self.fileBytes(path)?.subdata(in: 64 ..< 1064), data.subdata(in: 0 ..< 1000))

        let resourceData = self.completeResourceData(mediaBox, id)
        XCTAssertEqual(resourceData?.size, Int64(data.count))
        XCTAssertEqual(resourceData.flatMap { mediaBox.readContent($0) }, data)
        XCTAssertEqual(mediaBox.readContent(MediaResourceData(path: path, offset: 13, size: 50, complete: true)), data.subdata(in: 13 ..< 63))

        for range in [0 ..< 1, 0 ..< 64, 1 ..< 65, 63 ..< 129, 100_000 ..< 200_003, 199_990 ..< 300_000] as [Range<Int64>] {
            let clipped = Int(range.lowerBound) ..< Int(min(Int64(data.count), range.upperBound))
            for synchronous in [true, false] {
                XCTAssertEqual(self.rangeRead(mediaBox, id, range, synchronous: synchronous)?.0, data.subdata(in: clipped), "\(range) sync=\(synchronous)")
            }
        }
        XCTAssertNil(mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100))

        let tempPath = self.basePath + "/moved-out"
        mediaBox.moveResourceData(id, toTempPath: tempPath)
        self.drain(mediaBox)
        XCTAssertEqual(self.fileBytes(tempPath), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
    }

    func testOversizedRangeReadFinishesWhenPartialDataArrives() {
        let limit: Int64 = 64 * 1024 * 1024
        let block = Data(repeating: 0x3a, count: 4 * 1024 * 1024)
        let lastByte = Data([0x7f])

        for encrypted in [true, false] {
            let key = encrypted ? MediaBoxEncryptionTests.key(1, 1) : nil
            let mediaBox = self.makeMediaBox(path: self.basePath + "/oversized-\(encrypted)", key: key, encryptWrites: encrypted)
            let id = MediaResourceId("video")
            let received = expectation(description: "oversized range resolved, encrypted=\(encrypted)")
            let completed = expectation(description: "oversized range completed, encrypted=\(encrypted)")
            let disposable = mediaBox.resourceData(id: id, size: limit * 2, in: 0 ..< limit + 1).start(next: { data, complete in
                XCTAssertTrue(data.isEmpty)
                XCTAssertTrue(complete)
                received.fulfill()
            }, completed: {
                completed.fulfill()
            })

            self.drain(mediaBox)
            for offset in stride(from: Int64(0), to: limit, by: block.count) {
                mediaBox.storeResourceData(id, range: offset ..< offset + Int64(block.count), data: block)
            }
            mediaBox.storeResourceData(id, range: limit ..< limit + 1, data: lastByte)

            wait(for: [received, completed], timeout: 10.0)
            disposable.dispose()
            XCTAssertEqual(self.rangeRead(mediaBox, id, limit ..< limit + 1, synchronous: false)?.0, lastByte)
        }
    }

    func testUnverifiableAndKeylessFilesAreUnavailableAndNeverDeleted() {
        let id = MediaResourceId("enc")
        let data = MediaBoxEncryptionTests.payload(10_000)
        let writer = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: true)
        writer.storeResourceData(id, data: data, synchronous: true)
        XCTAssertTrue(self.hasHeader(writer.storePathsForId(id).complete))

        let configurations: [(MediaBoxEncryptionKey?, Bool)] = [
            (MediaBoxEncryptionTests.key(1, 2), false),
            (MediaBoxEncryptionTests.key(2, 1), false),
            (nil, true)
        ]
        for (index, (readerKey, encryptWrites)) in configurations.enumerated() {
            let reader = self.makeMediaBox(path: self.basePath + "/reader-\(index)", key: readerKey, encryptWrites: encryptWrites)
            let path = reader.storePathsForId(id).complete
            XCTAssertNoThrow(try FileManager.default.copyItem(atPath: writer.storePathsForId(id).complete, toPath: path))
            guard case .unavailable = reader.contentReader(path: path) else {
                XCTFail()
                continue
            }
            XCTAssertNil(reader.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)))
            XCTAssertNil(reader.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100))
            let read = self.rangeRead(reader, id, 0 ..< 100, synchronous: true)
            XCTAssertEqual(read?.0, Data())
            XCTAssertEqual(read?.1, false)
            let statusDisposable = reader.resourceStatus(id, resourceSize: nil).start()
            let fetchDisposable = reader.fetchedResource(TestResource("enc"), parameters: nil).start()
            self.drain(reader)
            statusDisposable.dispose()
            fetchDisposable.dispose()
            self.drain(reader)
            XCTAssertEqual(self.fileBytes(path), self.fileBytes(writer.storePathsForId(id).complete), "configuration \(index)")
        }
    }

    func testUnconfiguredMagicContentIsPlainEverywhere() {
        let mediaBox = self.makeMediaBox(key: nil, encryptWrites: false)
        XCTAssertFalse(mediaBox.encryption.isConfigured)
        var data = Data("TGMBENC1".utf8)
        data.append(1)
        data.append(MediaBoxEncryptionTests.payload(5000))
        let id = MediaResourceId("magic")
        mediaBox.storeResourceData(id, data: data, synchronous: true)
        let path = mediaBox.storePathsForId(id).complete
        XCTAssertEqual(self.fileBytes(path), data)
        XCTAssertEqual(self.completeResourceData(mediaBox, id)?.size, Int64(data.count))
        XCTAssertEqual(mediaBox.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)), data)
        for range in [0 ..< 8, 0 ..< 64, 60 ..< 70, 0 ..< Int64(data.count)] as [Range<Int64>] {
            for synchronous in [true, false] {
                XCTAssertEqual(self.rangeRead(mediaBox, id, range, synchronous: synchronous)?.0, data.subdata(in: Int(range.lowerBound) ..< Int(range.upperBound)), "\(range) sync=\(synchronous)")
            }
        }
        if let (file, length) = mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 64) {
            XCTAssertEqual(file.readData(count: length), data.subdata(in: 0 ..< 64))
        } else {
            XCTFail()
        }

        let partialId = MediaResourceId("magic-partial")
        mediaBox.storeResourceData(partialId, range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
        mediaBox.storeResourceData(partialId, range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
        self.drain(mediaBox)
        let partialPath = mediaBox.storePathsForId(partialId).partial
        XCTAssertEqual(self.fileBytes(partialPath), data.subdata(in: 0 ..< 200))
        let tempManager = MediaBoxFileManager(queue: nil)
        XCTAssertEqual(MediaBoxPartialFile.extractPartialData(manager: tempManager, path: partialPath, metaPath: partialPath + ".meta", range: 0 ..< 150), data.subdata(in: 0 ..< 150))
        XCTAssertNotNil(MediaBoxPartialFile.internal_extractPartialData(manager: tempManager, path: partialPath, metaPath: partialPath + ".meta", range: 0 ..< 150))
        for synchronous in [true, false] {
            XCTAssertEqual(self.rangeRead(mediaBox, partialId, 0 ..< 150, synchronous: synchronous)?.0, data.subdata(in: 0 ..< 150))
        }

        let representationDone = DispatchSemaphore(value: 0)
        var representationPath = ""
        mediaBox.storeCachedResourceRepresentation("magic", representationId: "repr", keepDuration: .general, data: data, completion: { path in
            representationPath = path
            representationDone.signal()
        })
        let _ = representationDone.wait(timeout: .now() + 5.0)
        XCTAssertEqual(self.fileBytes(representationPath), data)
        var cached: MediaResourceData?
        let cachedDone = DispatchSemaphore(value: 0)
        let disposable = mediaBox.customResourceData(id: "repr", baseResourceId: "magic", pathExtension: nil, complete: true, fetch: nil, keepDuration: .general, attemptSynchronously: true).start(next: { value in
            cached = value
            cachedDone.signal()
        })
        let _ = cachedDone.wait(timeout: .now() + 5.0)
        disposable.dispose()
        XCTAssertEqual(cached?.size, Int64(data.count))

        let tempPath = self.basePath + "/magic-out"
        mediaBox.moveResourceData(id, toTempPath: tempPath)
        self.drain(mediaBox)
        XCTAssertEqual(self.fileBytes(tempPath), data)
    }

    func testRewritesOfAnEncryptedPartialNeverReuseTheKeystream() {
        let encryption = MediaBoxEncryption()
        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let data = MediaBoxEncryptionTests.payload(4000)
        let harness = ContextHarness(basePath: self.basePath, encryption: encryption)
        XCTAssertFalse(harness.fetch(range: 0 ..< 4000, results: [
            .resourceSizeUpdated(4000),
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 1000), range: 0 ..< 1000, complete: false)
        ], timeout: 0.5))
        let iv: () -> Data? = { self.fileBytes(harness.partialPath)?.subdata(in: 16 ..< 32) }
        let firstIV = iv()
        let firstCiphertext = self.fileBytes(harness.partialPath)?.subdata(in: 64 ..< 1064)

        XCTAssertFalse(harness.fetch(range: 0 ..< 4000, results: [
            .dataPart(resourceOffset: 500, data: data.subdata(in: 500 ..< 1500), range: 0 ..< 1000, complete: false)
        ], timeout: 0.5))
        XCTAssertEqual(iv(), firstIV)
        XCTAssertEqual(self.fileBytes(harness.partialPath)?.subdata(in: 64 ..< 1064), firstCiphertext)

        let replacement = Data(repeating: 0xab, count: 100)
        XCTAssertFalse(harness.fetch(range: 0 ..< 4000, results: [
            .replaceHeader(data: replacement, range: 0 ..< 100)
        ], timeout: 0.5))
        let secondIV = iv()
        XCTAssertNotEqual(secondIV, firstIV)
        var expected = data.subdata(in: 0 ..< 1500)
        expected.replaceSubrange(0 ..< 100, with: replacement)
        guard case let .reader(rotated) = encryption.openReader(path: harness.partialPath) else {
            XCTFail()
            return
        }
        XCTAssertEqual(rotated.readData(offset: 0, count: 1500), expected)
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.partialPath + ".mbrotate"))

        XCTAssertFalse(harness.fetch(range: 0 ..< 4000, results: [
            .dataPart(resourceOffset: 1000, data: Data(repeating: 0x11, count: 100), range: 0 ..< 100, complete: false)
        ], timeout: 0.5))
        XCTAssertNotEqual(iv(), secondIV)

        XCTAssertFalse(harness.fetch(range: 0 ..< 4000, results: [
            .reset,
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 10), range: 0 ..< 10, complete: false)
        ], timeout: 0.5))
        XCTAssertEqual(fileSize(harness.partialPath), 74)
        let thirdIV = iv()
        XCTAssertNotEqual(thirdIV, secondIV)
        XCTAssertTrue(harness.fetch(range: 0 ..< 4000, results: [
            .resourceSizeUpdated(4000),
            .dataPart(resourceOffset: 10, data: data.subdata(in: 10 ..< 4000), range: 0 ..< 3990, complete: false)
        ]))
        guard case let .reader(complete) = encryption.openReader(path: harness.fullPath) else {
            XCTFail()
            return
        }
        XCTAssertEqual(complete.readAll(), data)
        harness.close()
    }

    func testEncryptedPartialIsKeptAndLockedWithoutAKey() {
        let encryption = MediaBoxEncryption()
        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let data = MediaBoxEncryptionTests.payload(1000)
        let writer = ContextHarness(basePath: self.basePath, encryption: encryption)
        XCTAssertFalse(writer.fetch(range: 0 ..< 1000, results: [
            .resourceSizeUpdated(1000),
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
        ], timeout: 0.5))
        writer.close()
        let before = self.fileBytes(writer.partialPath)

        let noKey = MediaBoxEncryption()
        noKey.encryptsWrites = true
        let locked = ContextHarness(basePath: self.basePath, encryption: noKey)
        XCTAssertFalse(locked.fetch(range: 0 ..< 1000, results: [
            .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
        ], timeout: 0.5))
        locked.close()
        XCTAssertEqual(self.fileBytes(writer.partialPath), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: writer.fullPath))
    }

    private typealias Fetch = (Signal<[(Range<Int64>, MediaBoxFetchPriority)], NoError>) -> Signal<MediaResourceDataFetchResult, MediaResourceDataFetchError>

    private final class ContextHarness {
        let queue = Queue(name: "MediaBoxEncryptionTests.Context")
        let manager: MediaBoxFileManager
        var context: MediaBoxFileContextV2Impl!
        let fullPath: String
        let partialPath: String

        init(basePath: String, encryption: MediaBoxEncryption) {
            self.fullPath = basePath + "/resource"
            self.partialPath = basePath + "/resource_partial"
            self.manager = MediaBoxFileManager(queue: self.queue)
            self.queue.sync {
                self.context = MediaBoxFileContextV2Impl(queue: self.queue, manager: self.manager, storageBox: nil, resourceId: "resource".data(using: .utf8)!, path: self.fullPath, partialPath: self.partialPath, metaPath: self.partialPath + ".meta", encryption: encryption)
            }
        }

        func close() {
            self.queue.sync {
                self.context = nil
            }
        }

        func fetch(range: Range<Int64>, results: [MediaResourceDataFetchResult], timeout: Double = 5.0) -> Bool {
            let semaphore = DispatchSemaphore(value: 0)
            var completed = false
            var disposable: Disposable?
            self.queue.sync {
                disposable = self.context.fetched(range: range, priority: .default, fetch: { _ in
                    return Signal { subscriber in
                        for result in results {
                            subscriber.putNext(result)
                        }
                        return EmptyDisposable
                    }
                }, error: { _ in
                    semaphore.signal()
                }, completed: {
                    completed = true
                    semaphore.signal()
                })
            }
            let _ = semaphore.wait(timeout: .now() + timeout)
            self.queue.sync {
                disposable?.dispose()
            }
            return completed
        }

        func data(range: Range<Int64>) -> MediaResourceData? {
            var result: MediaResourceData?
            self.queue.sync {
                let disposable = self.context.data(range: range, waitUntilAfterInitialFetch: false, next: { value in
                    result = value
                })
                disposable.dispose()
            }
            return result
        }
    }

    func testEncryptedPartialOutOfOrderWritesCompleteAndReadAcrossHeaderBoundary() {
        let encryption = MediaBoxEncryption()
        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let data = MediaBoxEncryptionTests.payload(100_000)
        let harness = ContextHarness(basePath: self.basePath, encryption: encryption)

        let firstRange = 50_000 ..< 100_000
        XCTAssertTrue(harness.fetch(range: Int64(firstRange.lowerBound) ..< Int64(firstRange.upperBound), results: [
            .resourceSizeUpdated(Int64(data.count)),
            .dataPart(resourceOffset: 70_000, data: data.subdata(in: 70_000 ..< 100_000), range: 0 ..< 30_000, complete: false),
            .dataPart(resourceOffset: 50_001, data: data.subdata(in: 50_000 ..< 70_000), range: 1 ..< 20_000, complete: false),
            .dataPart(resourceOffset: 50_000, data: data.subdata(in: 50_000 ..< 50_001), range: 0 ..< 1, complete: false)
        ]))
        XCTAssertTrue(self.hasHeader(harness.partialPath))
        XCTAssertFalse(FileManager.default.fileExists(atPath: harness.fullPath))
        let partialRead = harness.data(range: 60_000 ..< 60_100)
        XCTAssertEqual(partialRead?.complete, true)
        if let partialRead = partialRead {
            guard case let .reader(reader) = encryption.openReader(path: partialRead.path) else {
                XCTFail()
                return
            }
            XCTAssertEqual(reader.readData(offset: partialRead.offset, count: Int(partialRead.size)), data.subdata(in: 60_000 ..< 60_100))
        }
        let tempManager = MediaBoxFileManager(queue: nil)
        XCTAssertEqual(MediaBoxPartialFile.extractPartialContent(manager: tempManager, path: harness.partialPath, metaPath: harness.partialPath + ".meta", range: 69_990 ..< 70_010, encryption: encryption), data.subdata(in: 69_990 ..< 70_010))
        XCTAssertNil(MediaBoxPartialFile.internal_extractPartialData(manager: tempManager, path: harness.partialPath, metaPath: harness.partialPath + ".meta", range: 69_990 ..< 70_010, isEncryptionConfigured: true))
        harness.close()

        let reopened = ContextHarness(basePath: self.basePath, encryption: encryption)
        XCTAssertEqual(reopened.data(range: 50_000 ..< 50_064)?.complete, true)
        XCTAssertTrue(reopened.fetch(range: 0 ..< 50_000, results: [
            .dataPart(resourceOffset: 1, data: data.subdata(in: 1 ..< 50_000), range: 0 ..< 49_999, complete: false),
            .replaceHeader(data: data.subdata(in: 0 ..< 1), range: 0 ..< 1)
        ]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: reopened.fullPath))
        guard case let .reader(complete) = encryption.openReader(path: reopened.fullPath) else {
            XCTFail()
            return
        }
        XCTAssertTrue(complete.isEncrypted)
        XCTAssertEqual(complete.contentSize, Int64(data.count))
        XCTAssertEqual(complete.readAll(), data)
        XCTAssertEqual(reopened.data(range: 99_990 ..< 200_000)?.size, 10)
        var rangeStatus: RangeSet<Int64>?
        reopened.queue.sync {
            let _ = reopened.context.rangeStatus(next: { rangeStatus = $0 }, completed: {})
        }
        XCTAssertEqual(rangeStatus, RangeSet(0 ..< Int64(data.count)))
        reopened.close()
    }

    func testLegacyPartialContinuesAsPlaintextAndUnverifiablePartialIsKeptLocked() {
        let encryption = MediaBoxEncryption()
        let data = MediaBoxEncryptionTests.payload(1000)
        let legacy = ContextHarness(basePath: self.basePath, encryption: encryption)
        XCTAssertFalse(legacy.fetch(range: 0 ..< 1000, results: [
            .resourceSizeUpdated(1000),
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
        ], timeout: 0.5))
        legacy.close()
        XCTAssertEqual(self.fileBytes(legacy.partialPath), data.subdata(in: 0 ..< 400))

        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let resumed = ContextHarness(basePath: self.basePath, encryption: encryption)
        XCTAssertTrue(resumed.fetch(range: 400 ..< 1000, results: [
            .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
        ]))
        resumed.close()
        XCTAssertEqual(self.fileBytes(resumed.fullPath), data)

        let otherBase = self.basePath + "/other"
        try? FileManager.default.createDirectory(atPath: otherBase, withIntermediateDirectories: true)
        let encrypted = ContextHarness(basePath: otherBase, encryption: encryption)
        XCTAssertFalse(encrypted.fetch(range: 0 ..< 1000, results: [
            .resourceSizeUpdated(1000),
            .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 400), range: 0 ..< 400, complete: false)
        ], timeout: 0.5))
        encrypted.close()
        XCTAssertTrue(self.hasHeader(encrypted.partialPath))

        let before = self.fileBytes(encrypted.partialPath)
        let wrongKey = MediaBoxEncryption()
        let otherKey = MediaBoxEncryptionTests.key(1, 9)
        wrongKey.keyProvider = { otherKey }
        wrongKey.encryptsWrites = true
        let locked = ContextHarness(basePath: otherBase, encryption: wrongKey)
        XCTAssertFalse(locked.fetch(range: 0 ..< 1000, results: [
            .dataPart(resourceOffset: 400, data: data.subdata(in: 400 ..< 1000), range: 0 ..< 600, complete: false)
        ], timeout: 0.5))
        locked.close()
        XCTAssertEqual(self.fileBytes(encrypted.partialPath), before)
        XCTAssertTrue(FileManager.default.fileExists(atPath: encrypted.partialPath + ".meta"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: encrypted.fullPath))
    }

    func testDiscardedMapStartsAnEncryptedPartialOverWithAFreshKeystream() {
        let encryption = MediaBoxEncryption()
        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let data = MediaBoxEncryptionTests.payload(2000)
        for damage in ["missing", "corrupt", "stale"] {
            let base = self.basePath + "/" + damage
            try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true)
            let first = ContextHarness(basePath: base, encryption: encryption)
            XCTAssertFalse(first.fetch(range: 0 ..< 2000, results: [
                .resourceSizeUpdated(2000),
                .dataPart(resourceOffset: 0, data: data.subdata(in: 0 ..< 1000), range: 0 ..< 1000, complete: false)
            ], timeout: 0.5))
            first.close()
            let firstIV = self.fileBytes(first.partialPath)?.subdata(in: 16 ..< 32)
            switch damage {
            case "missing":
                unlink(first.partialPath + ".meta")
            case "corrupt":
                XCTAssertTrue(FileManager.default.createFile(atPath: first.partialPath + ".meta", contents: Data(repeating: 0xff, count: 7)))
            default:
                truncate(first.partialPath, 64 + 500)
            }
            let second = ContextHarness(basePath: base, encryption: encryption)
            XCTAssertEqual(second.data(range: 0 ..< 10)?.complete, false, damage)
            XCTAssertEqual(fileSize(second.partialPath), 0, damage)
            XCTAssertTrue(second.fetch(range: 0 ..< 2000, results: [
                .resourceSizeUpdated(2000),
                .dataPart(resourceOffset: 0, data: data, range: 0 ..< 2000, complete: false)
            ]), damage)
            XCTAssertNotEqual(self.fileBytes(second.fullPath)?.subdata(in: 16 ..< 32), firstIV, damage)
            if case let .reader(reader) = encryption.openReader(path: second.fullPath) {
                XCTAssertEqual(reader.readAll(), data, damage)
            } else {
                XCTFail(damage)
            }
            second.close()
        }
    }

    func testClearingTheKeyProviderNeverServesCiphertext() {
        let mediaBox = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: true)
        let id = MediaResourceId("enc")
        let data = MediaBoxEncryptionTests.payload(10_000)
        mediaBox.storeResourceData(id, data: data, synchronous: true)
        let path = mediaBox.storePathsForId(id).complete
        XCTAssertTrue(self.hasHeader(path))
        mediaBox.encryptionKeyProvider = nil
        mediaBox.encryptWrites = false
        XCTAssertTrue(mediaBox.encryption.isConfigured)
        XCTAssertNil(mediaBox.readContent(MediaResourceData(path: path, offset: 0, size: Int64(data.count), complete: true)))
        XCTAssertNil(mediaBox.internal_resourceData(id: id, size: Int64(data.count), in: 0 ..< 100))
        XCTAssertEqual(self.completeResourceData(mediaBox, id)?.size, Int64(data.count))
        for synchronous in [true, false] {
            let read = self.rangeRead(mediaBox, id, 0 ..< 100, synchronous: synchronous)
            XCTAssertEqual(read?.0, Data())
            XCTAssertEqual(read?.1, false)
        }
        mediaBox.storeResourceData(MediaResourceId("after"), data: data, synchronous: true)
        XCTAssertEqual(self.fileBytes(mediaBox.storePathsForId(MediaResourceId("after")).complete), data)
        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testEncryptionScratchLeftoversAreSweptAndNeverIndexed() {
        let mediaBox = self.makeMediaBox(key: nil, encryptWrites: false)
        let base = mediaBox.basePath
        let old = Int(Date().timeIntervalSince1970) - 3600
        let leftovers = [base + "/a.mbtmp", base + "/b_partial.mbrotate", base + "/c.mbcopy", base + "/cache/d:repr.mbtmp", base + "/short-cache/e:repr.mbtmp"]
        let kept = [base + "/f.mbtmpx", base + "/g", base + "/h.mbtmp.jpg"]
        for path in leftovers + kept {
            XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data(count: 10)), path)
            var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
            XCTAssertEqual(lutimes(path, &times), 0)
        }
        let fresh = base + "/i.mbtmp"
        XCTAssertTrue(FileManager.default.createFile(atPath: fresh, contents: Data(count: 10)))
        let directory = base + "/j.mbtmp"
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)

        var usage: [(id: String?, path: String, size: Int64)] = []
        let usageDone = DispatchSemaphore(value: 0)
        let disposable = mediaBox.collectAllResourceUsage().start(next: { value in
            usage = value
            usageDone.signal()
        })
        let _ = usageDone.wait(timeout: .now() + 5.0)
        disposable.dispose()
        for item in usage where MediaBoxEncryption.isScratchFileName(item.path) {
            XCTAssertNil(item.id, item.path)
        }
        XCTAssertTrue(usage.contains(where: { $0.path == "g" && $0.id == "g" }))

        MediaBox.removeEncryptionScratchFiles(directories: [base, base + "/cache", base + "/short-cache"], olderThan: Int(Date().timeIntervalSince1970) - 10 * 60)
        for path in leftovers {
            XCTAssertFalse(FileManager.default.fileExists(atPath: path), path)
        }
        for path in kept + [fresh, directory] {
            XCTAssertTrue(FileManager.default.fileExists(atPath: path), path)
        }
    }

    func testScratchSweepRunsOnlyAfterEncryptionWasConfigured() {
        let old = Int(Date().timeIntervalSince1970) - 3600
        func leaveLeftover(_ base: String) -> String {
            let path = base + "/k.mbtmp"
            XCTAssertTrue(FileManager.default.createFile(atPath: path, contents: Data(count: 10)))
            var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
            XCTAssertEqual(lutimes(path, &times), 0)
            return path
        }
        var listings: [String] = []
        let countingList: (String, (String) -> Void) -> Void = { path, f in
            listings.append(path)
            MediaBox.enumerateDirectory(path, f)
        }

        let unconfigured = self.makeMediaBox(path: self.basePath + "/unconfigured", key: nil, encryptWrites: false)
        unconfigured.encryptionKeyProvider = nil
        unconfigured.encryptWrites = false
        XCTAssertFalse(FileManager.default.fileExists(atPath: unconfigured.basePath + "/.encryption-configured"))
        let unconfiguredLeftover = leaveLeftover(unconfigured.basePath)
        XCTAssertFalse(MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: unconfigured.basePath, olderThan: old + 60, enumerateDirectory: countingList))
        XCTAssertEqual(listings, [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: unconfiguredLeftover))

        for (index, (key, encryptWrites)) in [(MediaBoxEncryptionTests.key(1, 1), false), (nil, true)].enumerated() {
            listings = []
            let configured = self.makeMediaBox(path: self.basePath + "/configured-\(index)", key: key, encryptWrites: encryptWrites)
            XCTAssertTrue(FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured"), "\(index)")
            configured.encryptionKeyProvider = nil
            configured.encryptWrites = false
            XCTAssertTrue(FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured"), "\(index)")
            let leftover = leaveLeftover(configured.basePath)
            XCTAssertTrue(MediaBox.removeEncryptionScratchFilesIfConfiguredBefore(basePath: configured.basePath, olderThan: old + 60, enumerateDirectory: countingList))
            XCTAssertEqual(listings, [configured.basePath, configured.basePath + "/cache", configured.basePath + "/short-cache"])
            XCTAssertFalse(FileManager.default.fileExists(atPath: leftover), "\(index)")
            XCTAssertTrue(FileManager.default.fileExists(atPath: configured.basePath + "/.encryption-configured"), "\(index)")
        }
        XCTAssertTrue(MediaBoxEncryption.isInternalFileName(".encryption-configured"))
    }

    func testRelaunchWithoutAProviderKeepsEncryptedFilesUnavailable() {
        let path = self.basePath + "/relaunch"
        let data = MediaBoxEncryptionTests.payload(20_000)
        let completeId = MediaResourceId("complete")
        let partialId = MediaResourceId("partial")
        let writer = self.makeMediaBox(path: path, key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: true)
        writer.storeResourceData(completeId, data: data, synchronous: true)
        writer.storeResourceData(partialId, range: 0 ..< 100, data: data.subdata(in: 0 ..< 100))
        self.settle(writer)
        let completePath = writer.storePathsForId(completeId).complete
        let partialPath = writer.storePathsForId(partialId).partial
        XCTAssertTrue(self.hasHeader(completePath))
        XCTAssertTrue(self.hasHeader(partialPath))
        let partialBefore = self.fileBytes(partialPath)

        let relaunched = self.makeMediaBox(path: path, key: nil, encryptWrites: false)
        XCTAssertTrue(relaunched.encryption.isConfigured)
        XCTAssertNil(relaunched.readContent(MediaResourceData(path: completePath, offset: 0, size: Int64(data.count), complete: true)))
        XCTAssertNil(relaunched.internal_resourceData(id: completeId, size: Int64(data.count), in: 0 ..< 100))
        XCTAssertEqual(self.completeResourceData(relaunched, completeId)?.size, Int64(data.count))
        for synchronous in [true, false] {
            let read = self.rangeRead(relaunched, completeId, 0 ..< 100, synchronous: synchronous)
            XCTAssertEqual(read?.0, Data())
            XCTAssertEqual(read?.1, false)
        }
        relaunched.storeResourceData(partialId, range: 100 ..< 200, data: data.subdata(in: 100 ..< 200))
        self.settle(relaunched)
        XCTAssertEqual(self.fileBytes(partialPath), partialBefore)
        XCTAssertFalse(FileManager.default.fileExists(atPath: relaunched.storePathsForId(partialId).complete))
        XCTAssertEqual(self.fileBytes(completePath)?.count, data.count + 64)
    }

    func testCleanupScanNeverRemovesTheMarkerOrThePurgeJournal() {
        let directory = self.basePath + "/scan"
        try? FileManager.default.createDirectory(atPath: directory + "/.purge-journal", withIntermediateDirectories: true)
        let old = Int(Date().timeIntervalSince1970) - 30 * 86_400
        for name in [".encryption-configured", ".purge-journal/entry", "ordinary"] {
            XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/" + name, contents: Data(count: 4)))
            var times = [timeval(tv_sec: old, tv_usec: 0), timeval(tv_sec: old, tv_usec: 0)]
            XCTAssertEqual(lutimes(directory + "/" + name, &times), 0)
        }
        let future = Int(Date().timeIntervalSince1970) + 3600
        XCTAssertTrue(FileManager.default.createFile(atPath: directory + "/fresh", contents: Data(count: 4)))
        var futureTimes = [timeval(tv_sec: future, tv_usec: 0), timeval(tv_sec: future, tv_usec: 0)]
        XCTAssertEqual(lutimes(directory + "/fresh", &futureTimes), 0)
        let queue = Queue(name: "MediaBoxEncryptionTests.Scan")
        queue.sync {
            guard let database = TempScanDatabase(queue: queue, basePath: self.basePath + "/scan-db") else {
                XCTFail()
                return
            }
            database.begin()
            var remaining = 100
            var seen = Set<FileIdentity>()
            let _ = scanFiles(at: directory, olderThan: Int32(Date().timeIntervalSince1970), includeSubdirectories: true, performSizeMapping: true, tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
            var mapped: [String] = []
            let _ = scanFiles(at: directory, olderThan: 0, includeSubdirectories: true, performSizeMapping: true, tempDatabase: database, reportMemoryUsageInterval: 100, reportMemoryUsageRemaining: &remaining, seenLinkedInodes: &seen)
            database.commit()
            database.topByAccessTime { _, paths in
                mapped.append(contentsOf: paths)
                return true
            }
            XCTAssertFalse(mapped.contains(where: { $0.contains(".encryption-configured") || $0.contains(".purge-journal") }))
            XCTAssertTrue(mapped.contains(where: { $0.hasSuffix("/fresh") }))
            database.dispose()
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/.encryption-configured"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory + "/.purge-journal/entry"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory + "/ordinary"))
    }

    func testEncryptedIngestOfMovedAndCopiedFiles() {
        let encryption = MediaBoxEncryption()
        let key = MediaBoxEncryptionTests.key(1, 1)
        encryption.keyProvider = { key }
        encryption.encryptsWrites = true
        let data = MediaBoxEncryptionTests.payload(3 * 1024 * 1024 + 5)

        let movedBase = self.basePath + "/moved"
        try? FileManager.default.createDirectory(atPath: movedBase, withIntermediateDirectories: true)
        let sourcePath = self.basePath + "/local-source"
        XCTAssertTrue(FileManager.default.createFile(atPath: sourcePath, contents: data))
        let moved = ContextHarness(basePath: movedBase, encryption: encryption)
        XCTAssertTrue(moved.fetch(range: 0 ..< 10, results: [.moveLocalFile(path: sourcePath)]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: sourcePath))
        XCTAssertTrue(self.hasHeader(moved.fullPath))
        XCTAssertEqual(moved.data(range: 0 ..< Int64.max)?.size, Int64(data.count))
        guard case let .reader(reader) = encryption.openReader(path: moved.fullPath) else {
            XCTFail()
            return
        }
        XCTAssertEqual(reader.readAll(), data)
        XCTAssertFalse(FileManager.default.fileExists(atPath: moved.fullPath + ".mbtmp"))
        moved.close()

        let tempBase = self.basePath + "/temp"
        try? FileManager.default.createDirectory(atPath: tempBase, withIntermediateDirectories: true)
        let tempFile = TempBox.shared.tempFile(fileName: "ingest.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: tempFile.path, contents: data))
        let temp = ContextHarness(basePath: tempBase, encryption: encryption)
        XCTAssertTrue(temp.fetch(range: 0 ..< 10, results: [.moveTempFile(file: tempFile)]))
        XCTAssertTrue(self.hasHeader(temp.fullPath))
        if case let .reader(reader) = encryption.openReader(path: temp.fullPath) {
            XCTAssertEqual(reader.readAll(), data)
        } else {
            XCTFail()
        }
        temp.close()
    }

    func testRepresentationsCopyMoveAndPurgeWithEncryption() {
        let mediaBox = self.makeMediaBox(key: MediaBoxEncryptionTests.key(1, 1), encryptWrites: true)
        let data = MediaBoxEncryptionTests.payload(50_000)
        let resource = TestResource("res")

        let stored = DispatchSemaphore(value: 0)
        var storedPath = ""
        mediaBox.storeCachedResourceRepresentation(resource, representationId: "data-repr", keepDuration: .general, data: data, completion: { path in
            storedPath = path
            stored.signal()
        })
        let _ = stored.wait(timeout: .now() + 5.0)
        XCTAssertTrue(self.hasHeader(storedPath))
        XCTAssertEqual(mediaBox.readContent(MediaResourceData(path: storedPath, offset: 0, size: Int64(data.count), complete: true)), data)

        let tempPath = self.basePath + "/repr-temp"
        XCTAssertTrue(FileManager.default.createFile(atPath: tempPath, contents: data))
        let parts: [CachedMediaResourceRepresentationResult] = [.temporaryPath(tempPath)]
        let streamed: [CachedMediaResourceRepresentationResult] = [.data(data.subdata(in: 0 ..< 20_000)), .data(data.subdata(in: 20_000 ..< 50_000)), .done]
        for (name, results) in [("temp", parts), ("streamed", streamed)] {
            var result: MediaResourceData?
            let semaphore = DispatchSemaphore(value: 0)
            let disposable = mediaBox.customResourceData(id: name, baseResourceId: "res", pathExtension: nil, complete: true, fetch: {
                return Signal { subscriber in
                    for item in results {
                        subscriber.putNext(item)
                    }
                    subscriber.putCompletion()
                    return EmptyDisposable
                }
            }, keepDuration: .general, attemptSynchronously: false).start(next: { value in
                if value.complete {
                    result = value
                    semaphore.signal()
                }
            })
            let _ = semaphore.wait(timeout: .now() + 5.0)
            disposable.dispose()
            XCTAssertEqual(result?.size, Int64(data.count), name)
            if let result = result {
                XCTAssertTrue(self.hasHeader(result.path), name)
                XCTAssertEqual(mediaBox.readContent(result), data, name)
            }
            var cached: MediaResourceData?
            let again = DispatchSemaphore(value: 0)
            let againDisposable = mediaBox.customResourceData(id: name, baseResourceId: "res", pathExtension: nil, complete: true, fetch: nil, keepDuration: .general, attemptSynchronously: true).start(next: { value in
                cached = value
                again.signal()
            })
            let _ = again.wait(timeout: .now() + 5.0)
            againDisposable.dispose()
            XCTAssertEqual(cached?.size, Int64(data.count), name)
        }

        mediaBox.storeResourceData(MediaResourceId("from"), data: data, synchronous: true)
        mediaBox.copyResourceData(from: MediaResourceId("from"), to: MediaResourceId("copied"), synchronous: true)
        mediaBox.moveResourceData(from: MediaResourceId("from"), to: MediaResourceId("moved"), synchronous: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mediaBox.storePathsForId(MediaResourceId("from")).complete))
        for name in ["copied", "moved"] {
            let resourceData = self.completeResourceData(mediaBox, MediaResourceId(name))
            XCTAssertEqual(resourceData?.size, Int64(data.count), name)
            XCTAssertEqual(resourceData.flatMap { mediaBox.readContent($0) }, data, name)
        }

        let purged = DispatchSemaphore(value: 0)
        mediaBox.purgeResourceStorage([MediaResourceId("moved")], completion: {
            purged.signal()
        })
        let _ = purged.wait(timeout: .now() + 5.0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: mediaBox.storePathsForId(MediaResourceId("moved")).complete))
    }
}

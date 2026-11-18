import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class GenerationalCacheTests: XCTestCase {
    func testEntriesUnusedForTwoGenerationsAreDropped() {
        let cache = GenerationalCache<Int, String>()
        cache[1] = "one"
        cache[2] = "two"
        cache.age()
        XCTAssertEqual(cache.count, 2)
        XCTAssertEqual(cache[1], "one")
        cache.age()
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache[1], "one")
        XCTAssertNil(cache[2])
    }

    func testAnEntryReadEveryGenerationStays() {
        let cache = GenerationalCache<Int, String>()
        cache[1] = "one"
        for _ in 0 ..< 10 {
            cache.age()
            XCTAssertEqual(cache[1], "one")
        }
        XCTAssertEqual(cache.count, 1)
    }

    func testWritesReplaceTheOldGenerationsValue() {
        let cache = GenerationalCache<Int, String>()
        cache[1] = "first"
        cache.age()
        cache[1] = "second"
        XCTAssertEqual(cache.count, 1)
        XCTAssertEqual(cache[1], "second")
        cache.age()
        cache.age()
        XCTAssertNil(cache[1])
    }

    func testAssigningNilRemovesTheKeyFromBothGenerations() {
        let cache = GenerationalCache<Int, String>()
        cache[1] = "one"
        cache.age()
        cache[1] = nil
        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache[1])
        cache[2] = "two"
        cache[2] = nil
        XCTAssertTrue(cache.isEmpty)
    }

    func testACachedAbsenceIsKeptLikeADictionaryOfOptionals() {
        let cache = GenerationalCache<Int, String?>()
        let missing: String? = nil
        cache[1] = missing
        XCTAssertEqual(cache.count, 1)
        if let cached = cache[1] {
            XCTAssertNil(cached)
        } else {
            XCTFail("a cached absence must be found")
        }
        cache.age()
        if let cached = cache[1] {
            XCTAssertNil(cached)
        } else {
            XCTFail("a cached absence must survive one generation when read")
        }
        cache.age()
        cache.age()
        XCTAssertNil(cache[1] as String??)
    }

    func testRemoveAllEmptiesBothGenerations() {
        let cache = GenerationalCache<Int, String>()
        cache[1] = "one"
        cache.age()
        cache[2] = "two"
        cache.removeAll()
        XCTAssertTrue(cache.isEmpty)
        XCTAssertNil(cache[1])
        XCTAssertNil(cache[2])
    }
}

final class GenerationalTableCacheTests: XCTestCase {
    private var queue: Queue!
    private var basePath: String!
    private var valueBox: SqliteValueBox!

    override func setUp() {
        super.setUp()
        let _ = FixturePeer.register
        self.queue = Queue(name: "GenerationalTableCacheTests")
        self.basePath = NSTemporaryDirectory() + "GenerationalTableCacheTests-" + UUID().uuidString
        self.queue.sync {
            self.valueBox = SqliteValueBox(basePath: self.basePath, queue: self.queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
        }
    }

    override func tearDown() {
        self.queue.sync {
            self.valueBox?.internalClose()
            self.valueBox = nil
        }
        let _ = try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func peerId(_ value: Int64) -> PeerId {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(0), id: PeerId.Id._internalFromInt64Value(value))
    }

    func testUnusedRowsLeaveTheCacheAndAreReadBackFromStorage() {
        self.queue.sync {
            let table = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1400), useCaches: true)
            self.valueBox.begin()
            for index in Int64(1) ... 3 {
                table.set(id: self.peerId(index), data: FixtureCachedPeerData(peerIds: [self.peerId(index + 100)]))
            }
            table.beforeCommit()
            self.valueBox.commit()
            XCTAssertEqual(table.memoryCacheEntryCount, 3)

            var trim = MemoryCacheTrim(interval: 300)
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1000).isEmpty)
            XCTAssertEqual((table.get(self.peerId(1)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(101)])
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1200).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, 3)
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1300).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, 1)

            XCTAssertEqual((table.get(self.peerId(2)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(102)])
            XCTAssertEqual((table.get(self.peerId(3)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(103)])
            XCTAssertEqual(table.memoryCacheEntryCount, 3)
        }
    }

    func testAWriteAgedOutRightAfterItsCommitIsReadBack() {
        self.queue.sync {
            let table = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1401), useCaches: true)
            self.valueBox.begin()
            table.set(id: self.peerId(7), data: FixtureCachedPeerData(peerIds: [self.peerId(70)]))
            table.beforeCommit()
            self.valueBox.commit()
            table.ageMemoryCache()
            table.ageMemoryCache()
            XCTAssertEqual(table.memoryCacheEntryCount, 0)
            XCTAssertEqual((table.get(self.peerId(7)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(70)])
        }
    }

    func testARememberedMissIsForgottenWhenTheCacheAges() {
        self.queue.sync {
            let table = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1402), useCaches: true)
            XCTAssertNil(table.get(self.peerId(9)))
            let other = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1402), useCaches: true)
            self.valueBox.begin()
            other.set(id: self.peerId(9), data: FixtureCachedPeerData(peerIds: [self.peerId(90)]))
            other.beforeCommit()
            self.valueBox.commit()
            XCTAssertNil(table.get(self.peerId(9)))
            table.ageMemoryCache()
            XCTAssertEqual((table.get(self.peerId(9)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(90)])
        }
    }
}

import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

final class MemoryCacheTrimTests: XCTestCase {
    private var queue: Queue!
    private var basePath: String!
    private var valueBox: SqliteValueBox!

    override func setUp() {
        super.setUp()
        let _ = FixturePeer.register
        self.queue = Queue(name: "MemoryCacheTrimTests")
        self.basePath = NSTemporaryDirectory() + "MemoryCacheTrimTests-" + UUID().uuidString
        self.queue.sync {
            self.valueBox = SqliteValueBox(basePath: self.basePath, queue: self.queue, isTemporary: true, isReadOnly: false, useCaches: true, removeDatabaseOnError: true, encryptionParameters: nil, upgradeProgress: { _ in }, inMemory: true)
        }
        XCTAssertNotNil(self.valueBox)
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

    private func filledTable(count: Int) -> CachedPeerDataTable {
        let table = CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1300), useCaches: true)
        self.valueBox.begin()
        for index in 0 ..< count {
            table.set(id: self.peerId(Int64(index + 1)), data: FixtureCachedPeerData(peerIds: [self.peerId(Int64(index + 100_000))]))
        }
        table.beforeCommit()
        self.valueBox.commit()
        return table
    }

    private var tableLimit: Int {
        return CachedPeerDataTable(valueBox: self.valueBox, table: CachedPeerDataTable.tableSpec(1301), useCaches: true).memoryCacheEntryLimit
    }

    func testCachedPeerDataLimit() {
        self.queue.sync {
            XCTAssertEqual(self.tableLimit, 1024)
        }
    }

    func testTableOverItsLimitIsClearedAndStillReadsFromStorage() {
        self.queue.sync {
            let tableLimit = self.tableLimit
            let table = self.filledTable(count: tableLimit + 10)
            XCTAssertEqual(table.memoryCacheEntryCount, tableLimit + 10)
            var trim = MemoryCacheTrim(interval: 300)
            let cleared = trim.run(tables: [table], timestamp: 1000)
            XCTAssertEqual(cleared.count, 1)
            XCTAssertEqual(table.memoryCacheEntryCount, 0)
            XCTAssertEqual((table.get(self.peerId(7)) as? FixtureCachedPeerData)?.peerIds, [self.peerId(100_006)])
            XCTAssertEqual(table.memoryCacheEntryCount, 1)
        }
    }

    func testTableWithinItsLimitKeepsItsCache() {
        self.queue.sync {
            let table = self.filledTable(count: 50)
            var trim = MemoryCacheTrim(interval: 300)
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1000).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, 50)
        }
    }

    private func preferencesKey(_ value: Int32) -> ValueBoxKey {
        let key = ValueBoxKey(length: 4)
        key.setInt32(0, value: value)
        return key
    }

    private func preferencesEntry(_ value: UInt8, count: Int = 16) -> PreferencesEntry {
        return PreferencesEntry(data: Data(repeating: value, count: count))
    }

    func testPreferencesCacheIsClearedAndReadBackFromStorage() {
        self.queue.sync {
            let table = PreferencesTable(valueBox: self.valueBox, table: PreferencesTable.tableSpec(1310), useCaches: true)
            var operations: [PreferencesOperation] = []
            self.valueBox.begin()
            table.set(key: self.preferencesKey(1), value: self.preferencesEntry(1), operations: &operations)
            table.set(key: self.preferencesKey(2), value: self.preferencesEntry(2), operations: &operations)
            table.beforeCommit()
            self.valueBox.commit()
            XCTAssertNil(table.get(key: self.preferencesKey(3)))
            XCTAssertEqual(table.memoryCacheEntryCount, 3)

            table.clearMemoryCache()
            XCTAssertEqual(table.memoryCacheEntryCount, 0)
            XCTAssertEqual(table.get(key: self.preferencesKey(1)), self.preferencesEntry(1))
            XCTAssertEqual(table.get(key: self.preferencesKey(2)), self.preferencesEntry(2))
            XCTAssertNil(table.get(key: self.preferencesKey(3)))
            XCTAssertEqual(table.memoryCacheEntryCount, 3)
        }
    }

    func testPreferencesPendingWritesSurviveAClearBeforeTheyCommit() {
        self.queue.sync {
            let table = PreferencesTable(valueBox: self.valueBox, table: PreferencesTable.tableSpec(1311), useCaches: true)
            var operations: [PreferencesOperation] = []
            self.valueBox.begin()
            table.set(key: self.preferencesKey(1), value: self.preferencesEntry(1), operations: &operations)
            table.beforeCommit()
            self.valueBox.commit()

            self.valueBox.begin()
            table.set(key: self.preferencesKey(1), value: nil, operations: &operations)
            table.set(key: self.preferencesKey(2), value: self.preferencesEntry(2), operations: &operations)
            table.clearMemoryCache()
            table.ageMemoryCache()
            table.ageMemoryCache()
            XCTAssertNil(table.get(key: self.preferencesKey(1)))
            XCTAssertEqual(table.get(key: self.preferencesKey(2)), self.preferencesEntry(2))
            table.beforeCommit()
            self.valueBox.commit()

            table.clearMemoryCache()
            XCTAssertNil(table.get(key: self.preferencesKey(1)))
            XCTAssertEqual(table.get(key: self.preferencesKey(2)), self.preferencesEntry(2))
            XCTAssertEqual(operations.count, 3)
        }
    }

    func testPreferencesClearDropsTheAgedGenerationSoStorageWritesAreSeen() {
        self.queue.sync {
            let table = PreferencesTable(valueBox: self.valueBox, table: PreferencesTable.tableSpec(1313), useCaches: true)
            var operations: [PreferencesOperation] = []
            self.valueBox.begin()
            table.set(key: self.preferencesKey(1), value: self.preferencesEntry(1), operations: &operations)
            table.beforeCommit()
            self.valueBox.commit()
            XCTAssertEqual(table.get(key: self.preferencesKey(1)), self.preferencesEntry(1))
            XCTAssertNil(table.get(key: self.preferencesKey(2)))

            table.ageMemoryCache()
            table.clearMemoryCache()
            XCTAssertEqual(table.memoryCacheEntryCount, 0)
            self.valueBox.begin()
            self.valueBox.set(PreferencesTable.tableSpec(1313), key: self.preferencesKey(1), value: ReadBuffer(data: self.preferencesEntry(7).data))
            self.valueBox.set(PreferencesTable.tableSpec(1313), key: self.preferencesKey(2), value: ReadBuffer(data: self.preferencesEntry(8).data))
            self.valueBox.commit()
            XCTAssertEqual(table.get(key: self.preferencesKey(1)), self.preferencesEntry(7))
            XCTAssertEqual(table.get(key: self.preferencesKey(2)), self.preferencesEntry(8))
        }
    }

    func testPreferencesRowsUnreadForTwoTrimsAgeOutWhileReadRowsStay() {
        self.queue.sync {
            let table = PreferencesTable(valueBox: self.valueBox, table: PreferencesTable.tableSpec(1312), useCaches: true)
            var operations: [PreferencesOperation] = []
            self.valueBox.begin()
            for index in 1 ... 4 {
                table.set(key: self.preferencesKey(Int32(index)), value: self.preferencesEntry(UInt8(index)), operations: &operations)
            }
            table.beforeCommit()
            self.valueBox.commit()
            XCTAssertEqual(table.memoryCacheEntryCount, 4)

            var trim = MemoryCacheTrim(interval: 300)
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1000).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, 4)
            XCTAssertEqual(table.get(key: self.preferencesKey(1)), self.preferencesEntry(1))
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1300).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, 1)
            XCTAssertEqual(table.get(key: self.preferencesKey(1)), self.preferencesEntry(1))
            XCTAssertEqual(table.get(key: self.preferencesKey(4)), self.preferencesEntry(4))
            XCTAssertEqual(table.memoryCacheEntryCount, 2)
        }
    }

    func testTablesAreCheckedAtMostOncePerInterval() {
        self.queue.sync {
            let tableLimit = self.tableLimit
            let table = self.filledTable(count: 10)
            var trim = MemoryCacheTrim(interval: 300)
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1000).isEmpty)
            self.valueBox.begin()
            for index in 0 ..< tableLimit + 10 {
                table.set(id: self.peerId(Int64(index + 1)), data: FixtureCachedPeerData(peerIds: []))
            }
            table.beforeCommit()
            self.valueBox.commit()
            XCTAssertTrue(trim.run(tables: [table], timestamp: 1299).isEmpty)
            XCTAssertEqual(table.memoryCacheEntryCount, tableLimit + 10)
            XCTAssertEqual(trim.run(tables: [table], timestamp: 1300).count, 1)
            XCTAssertEqual(table.memoryCacheEntryCount, 0)
        }
    }
}


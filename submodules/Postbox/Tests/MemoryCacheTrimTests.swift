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


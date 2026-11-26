import Foundation
import XCTest
import SwiftSignalKit
@testable import Postbox

/// `MessageHistoryThreadsTable.threadIds`: the threads of a chat with a message of a namespace stored. Every hole in
/// every space (a too-long answer, a pts jump, a new anchor from a dialog, the account reset per chat) asks it, and a
/// plain channel stores every post under thread 1, so it reads a few keys per thread, never every stored message.
final class MessageHistoryThreadsTableTests: XCTestCase {
    /// The value box, counting the keys its key ranges deliver.
    private final class CountingValueBox: ValueBox {
        let base: SqliteValueBox
        var keysVisited = 0

        init(base: SqliteValueBox) {
            self.base = base
        }

        func begin() { self.base.begin() }
        func commit() { self.base.commit() }
        func checkpoint() { self.base.checkpoint() }
        func beginStats() { self.base.beginStats() }
        func endStats() { self.base.endStats() }
        func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> Bool, limit: Int) {
            self.base.range(table, start: start, end: end, values: { key, value in
                self.keysVisited += 1
                return values(key, value)
            }, limit: limit)
        }
        func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, values: (ValueBoxKey, ReadBuffer) -> ValueBoxFilterResult, limit: Int) {
            self.base.filteredRange(table, start: start, end: end, values: values, limit: limit)
        }
        func filteredRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> ValueBoxFilterResult, limit: Int) {
            self.base.filteredRange(table, start: start, end: end, keys: keys, limit: limit)
        }
        func range(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey, keys: (ValueBoxKey) -> Bool, limit: Int) {
            self.base.range(table, start: start, end: end, keys: { key in
                self.keysVisited += 1
                return keys(key)
            }, limit: limit)
        }
        func scan(_ table: ValueBoxTable, values: (ValueBoxKey, ReadBuffer) -> Bool) { self.base.scan(table, values: values) }
        func scan(_ table: ValueBoxTable, keys: (ValueBoxKey) -> Bool) { self.base.scan(table, keys: keys) }
        func scanInt64(_ table: ValueBoxTable, values: (Int64, ReadBuffer) -> Bool) { self.base.scanInt64(table, values: values) }
        func scanInt64(_ table: ValueBoxTable, keys: (Int64) -> Bool) { self.base.scanInt64(table, keys: keys) }
        func get(_ table: ValueBoxTable, key: ValueBoxKey) -> ReadBuffer? { return self.base.get(table, key: key) }
        func read(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void) -> Void) { self.base.read(table, key: key, process) }
        func readWrite(_ table: ValueBoxTable, key: ValueBoxKey, _ process: (Int, (UnsafeMutableRawPointer, Int, Int) -> Void, (UnsafeRawPointer, Int, Int) -> Void) -> Void) { self.base.readWrite(table, key: key, process) }
        func exists(_ table: ValueBoxTable, key: ValueBoxKey) -> Bool { return self.base.exists(table, key: key) }
        func set(_ table: ValueBoxTable, key: ValueBoxKey, value: MemoryBuffer) { self.base.set(table, key: key, value: value) }
        func remove(_ table: ValueBoxTable, key: ValueBoxKey, secure: Bool) { self.base.remove(table, key: key, secure: secure) }
        func copy(fromTable: ValueBoxTable, fromKey: ValueBoxKey, toTable: ValueBoxTable, toKey: ValueBoxKey) { self.base.copy(fromTable: fromTable, fromKey: fromKey, toTable: toTable, toKey: toKey) }
        func removeRange(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) { self.base.removeRange(table, start: start, end: end) }
        func fullTextSet(_ table: ValueBoxFullTextTable, collectionId: String, itemId: String, contents: String, tags: String) { self.base.fullTextSet(table, collectionId: collectionId, itemId: itemId, contents: contents, tags: tags) }
        func fullTextMatch(_ table: ValueBoxFullTextTable, collectionId: String?, query: String, tags: String?, values: (String, String) -> Bool) { self.base.fullTextMatch(table, collectionId: collectionId, query: query, tags: tags, values: values) }
        func fullTextRemove(_ table: ValueBoxFullTextTable, itemId: String, secure: Bool) { self.base.fullTextRemove(table, itemId: itemId, secure: secure) }
        func removeAllFromTable(_ table: ValueBoxTable) { self.base.removeAllFromTable(table) }
        func removeTable(_ table: ValueBoxTable) { self.base.removeTable(table) }
        func renameTable(_ table: ValueBoxTable, to toTable: ValueBoxTable) { self.base.renameTable(table, to: toTable) }
        func drop() { self.base.drop() }
        func count(_ table: ValueBoxTable, start: ValueBoxKey, end: ValueBoxKey) -> Int { return self.base.count(table, start: start, end: end) }
        func count(_ table: ValueBoxTable) -> Int { return self.base.count(table) }
        func exportEncrypted(to exportBasePath: String, encryptionParameters: ValueBoxEncryptionParameters) { self.base.exportEncrypted(to: exportBasePath, encryptionParameters: encryptionParameters) }
    }

    private var queue: Queue!
    private var basePath: String!
    private var valueBox: SqliteValueBox!

    override func setUp() {
        super.setUp()
        self.queue = Queue(name: "MessageHistoryThreadsTableTests")
        self.basePath = NSTemporaryDirectory() + "MessageHistoryThreadsTableTests-" + UUID().uuidString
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

    private func peerId(_ id: Int64) -> PeerId {
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(2), id: PeerId.Id._internalFromInt64Value(id))
    }

    /// Thread 1 holding 300 posts, threads 2 and 7 one message each, thread 3 only another namespace's, thread 7 both, a
    /// negative thread id, and a second chat: each thread of the namespace once, and a few keys read per thread.
    func testThreadIdsReadsAFewKeysPerThread() {
        let chat = self.peerId(10)
        let other = self.peerId(11)
        var threads: (Set<Int64>, Set<Int64>, Set<Int64>) = ([], [], [])
        var visited = 0
        self.queue.sync {
            let counting = CountingValueBox(base: self.valueBox)
            let table = MessageHistoryThreadsTable(valueBox: counting, table: MessageHistoryThreadsTable.tableSpec(62), useCaches: true)
            counting.begin()
            func add(_ peerId: PeerId, thread: Int64, namespace: MessageId.Namespace, id: Int32) {
                table.add(threadId: thread, index: MessageIndex(id: MessageId(peerId: peerId, namespace: namespace, id: id), timestamp: id))
            }
            for id: Int32 in 1 ... 300 {
                add(chat, thread: 1, namespace: 0, id: id)
            }
            add(chat, thread: 2, namespace: 0, id: 301)
            add(chat, thread: 3, namespace: 1, id: 302)
            add(chat, thread: 7, namespace: 1, id: 303)
            add(chat, thread: 7, namespace: 0, id: 304)
            add(chat, thread: -5, namespace: 0, id: 305)
            add(other, thread: 9, namespace: 0, id: 1)
            counting.commit()

            counting.keysVisited = 0
            threads.0 = table.threadIds(peerId: chat, namespace: 0)
            visited = counting.keysVisited
            threads.1 = table.threadIds(peerId: chat, namespace: 1)
            threads.2 = table.threadIds(peerId: other, namespace: 0)
        }

        XCTAssertEqual(threads.0, [1, 2, 7, -5])
        XCTAssertEqual(threads.1, [3, 7])
        XCTAssertEqual(threads.2, [9])
        XCTAssertLessThanOrEqual(visited, 3 * 5, "threadIds read \(visited) keys for 5 threads (thread 1 holds 300 messages)")
    }
}

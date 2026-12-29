import Foundation
import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

final class EngineTransactionTests: XCTestCase {
    private var postbox: Postbox!
    private var directory: URL!

    override func setUpWithError() throws {
        initializeAccountManagement()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("engine-transaction-tests-" + UUID().uuidString)
        let encryption = ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: try XCTUnwrap(.init(data: Data(count: 32))), salt: try XCTUnwrap(.init(data: Data(count: 16))))
        let opened = try value(openPostbox(basePath: directory.path, seedConfiguration: telegramPostboxSeedConfiguration, encryptionParameters: encryption, timestampForAbsoluteTimeBasedOperations: Int32(Date().timeIntervalSince1970), isMainProcess: true, isTemporary: false, isReadOnly: false, useCopy: false, useCaches: true, removeDatabaseOnError: false)
            |> filter { result in
                if case .upgrading = result { return false }
                return true
            })
        guard case let .postbox(postbox) = opened else {
            throw NSError(domain: "EngineTransactionTests", code: 1)
        }
        self.postbox = postbox
    }

    override func tearDownWithError() throws {
        if let postbox = postbox {
            let _ = try value(postbox.transaction { _ in })
            let _ = try value(postbox.mediaBox.storageBox.all())
            let _ = try value(postbox.mediaBox.cacheStorageBox.all())
            postbox.mediaBox.dataQueue.sync {}
        }
        postbox = nil
        Postbox.sharedQueue.sync {}
        if let directory = directory {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private func value<T>(_ signal: Signal<T, NoError>, file: StaticString = #filePath, line: UInt = #line) throws -> T {
        let completed = expectation(description: "signal completed")
        let result = Atomic<T?>(value: nil)
        let disposable = (signal |> take(1)).start(next: { value in
            let _ = result.swap(value)
        }, completed: { completed.fulfill() })
        defer { disposable.dispose() }
        wait(for: [completed], timeout: 15)
        return try XCTUnwrap(result.with { $0 }, file: file, line: line)
    }

    func testSharedPreferenceTracksReplacementAndRemoval() throws {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: directory.appendingPathComponent("manager").path, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in }, resolve: { current, _ in current }, finishInitialization: {}))
        let key = EngineDataBuffer("theme")
        let second = EngineDataBuffer("night")
        let entry = EnginePreferencesEntry(data: Data([1]))
        let initial = expectation(description: "absent")
        let inserted = expectation(description: "inserted")
        let removed = expectation(description: "removed")
        let events = Atomic<[EnginePreferencesEntry?]>(value: [])
        let watch = TelegramEngine.sharedPreference(accountManager: manager, id: key).start(next: { entry in
            switch events.modify({ $0 + [entry] }).count {
            case 1: initial.fulfill()
            case 2: inserted.fulfill()
            case 3: removed.fulfill()
            default: XCTFail("Unexpected emission")
            }
        })
        defer { watch.dispose() }
        wait(for: [initial], timeout: 5)
        let write = TelegramEngine.updateSharedPreference(accountManager: manager, id: key) { _ in entry }.start()
        defer { write.dispose() }
        wait(for: [inserted], timeout: 5)
        let previous = try value(TelegramEngine.withSharedPreferences(accountManager: manager) { get, update in
            let stored = get(key)
            update(second) { _ in stored }
            update(key) { _ in nil }
            return stored
        })
        wait(for: [removed], timeout: 5)
        XCTAssertEqual(previous, entry)
        XCTAssertEqual(try value(TelegramEngine.sharedPreference(accountManager: manager, id: second)), entry)
        XCTAssertEqual(events.with { $0 }, [nil, entry, nil])
    }

    func testScopedStoredReadsKeepMissingSettingsAndIndexBounds() throws {
        let peerId = SparseFixtures.groupId
        let namespace = Namespaces.Message.Cloud
        let ids = (1 ... 4).map { SparseFixtures.messageId(peerId, $0) }
        let messages = ids.map { id in
            StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: id.id, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
        }
        try value(postbox.transaction { _ = $0.addMessages(messages, location: .Random) })
        let from = MessageIndex(id: ids[2], timestamp: 3)
        let to = MessageIndex.lowerBound(peerId: peerId, namespace: namespace)
        try value(postbox.transaction { transaction in
            let data = EngineStoredData(transaction: transaction, decodeDisplayPeerAsRegularChat: { _ in false })
            XCTAssertNil(data.preference(EngineDataBuffer("never-set")))
            XCTAssertNil(data.notificationSettings(peerId))
            XCTAssertEqual(data.messages(peerId: peerId, namespace: namespace, from: from, includeFrom: true, to: to, limit: 2).map(\.id), [ids[2], ids[1]])
            XCTAssertEqual(data.messages(peerId: peerId, namespace: namespace, from: from, includeFrom: false, to: to, limit: 2).map(\.id), [ids[1], ids[0]])
        })
    }

    func testOrderedItemCacheBatch() throws {
        let blob = EngineItemCacheEntryId(collectionId: -76, key: EngineDataBuffer("blob"))
        let registry = EngineItemCacheEntryId(collectionId: -76, key: EngineDataBuffer("registry"))
        let first = EngineCodableEntry(data: Data([1]))
        let last = EngineCodableEntry(data: Data([2]))
        try value(postbox.transaction { transaction in
            setItemCacheEntries(transaction: transaction, entries: [(registry, first), (blob, first), (blob, nil), (registry, last)])
        })
        let result = try value(postbox.transaction { ($0.retrieveItemCacheEntry(id: blob), $0.retrieveItemCacheEntry(id: registry)) })
        XCTAssertNil(result.0)
        XCTAssertEqual(result.1?.data, last.data)
    }

    func testLocalExistenceUsesTheFullMessageId() throws {
        let id = SparseFixtures.messageId(SparseFixtures.groupId, 37)
        let otherPeer = SparseFixtures.messageId(SparseFixtures.channelId, 37)
        let local = MessageId(peerId: id.peerId, namespace: Namespaces.Message.Local, id: id.id)
        let stored = StoreMessage(id: id, customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 5, flags: [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: [])
        try value(postbox.transaction { _ = $0.addMessages([stored], location: .Random) })
        let read = postbox.transaction { existingMessageIds(transaction: $0, ids: [id, otherPeer, local]) }
        XCTAssertEqual(try value(read), [id])
        try value(postbox.transaction { $0.deleteMessages([id], forEachMedia: nil) })
        XCTAssertEqual(try value(read), [])
    }

    func testSentIdBeforeAndAfterDelivery() throws {
        let peerId = SparseFixtures.groupId
        let local = MessageId(peerId: peerId, namespace: Namespaces.Message.Local, id: 1)
        let cloud = SparseFixtures.messageId(peerId, 42)
        func message(_ id: MessageId) -> StoreMessage {
            return StoreMessage(id: id, customStableId: nil, globallyUniqueId: 123, groupingKey: nil, threadId: nil, timestamp: 100, flags: id == local ? [.Unsent] : [], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "test", attributes: [], media: [])
        }
        try value(postbox.transaction { _ = $0.addMessages([message(local)], location: .Random) })
        let lookup = trackedSentMessageId(postbox: postbox, peerId: peerId, globallyUniqueId: 123)
        let initial = expectation(description: "local")
        let sent = expectation(description: "sent")
        let removed = expectation(description: "removed")
        let events = Atomic<[MessageId?]>(value: [])
        let disposable = lookup.start(next: { id in
            switch events.modify({ $0 + [id] }).count {
            case 1: initial.fulfill()
            case 2: sent.fulfill()
            case 3: removed.fulfill()
            default: XCTFail("Unexpected emission")
            }
        })
        defer { disposable.dispose() }
        wait(for: [initial], timeout: 5)
        try value(postbox.transaction { $0.updateMessage(local, update: { _ in .update(message(cloud)) }) })
        wait(for: [sent], timeout: 5)
        XCTAssertEqual(try value(lookup), cloud)
        try value(postbox.transaction { $0.deleteMessages([cloud], forEachMedia: nil) })
        wait(for: [removed], timeout: 5)
        XCTAssertEqual(events.with { $0 }, [nil, cloud, nil])
    }

    private struct Entry: Codable, Equatable {
        let count: Int32
    }

    func testCacheUpdateAndRemoval() throws {
        let key = ItemCacheEntryId(collectionId: 1, key: ValueBoxKey("test"))
        func change(_ f: @escaping (Entry?) -> Entry?) throws -> Int32? {
            let completed = expectation(description: "cache updated")
            let disposable = updateItemCacheEntry(postbox: postbox, key: key, update: f).start(completed: { completed.fulfill() })
            defer { disposable.dispose() }
            wait(for: [completed], timeout: 5)
            return try value(postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(Entry.self)?.count })
        }
        XCTAssertEqual(try change { Entry(count: ($0?.count ?? 0) + 1) }, 1)
        XCTAssertEqual(try change { Entry(count: ($0?.count ?? 0) + 1) }, 2)
        XCTAssertNil(try change { _ in nil })
    }

    func testDisposalWhileUpdatingSkipsWriteAndRemoval() throws {
        let key = ItemCacheEntryId(collectionId: 1, key: ValueBoxKey("test"))
        let original = try XCTUnwrap(CodableEntry(Entry(count: 1)))
        try value(postbox.transaction { $0.putItemCacheEntry(id: key, entry: original) })
        for next in [Entry(count: 2), nil] {
            let started = expectation(description: "updating")
            let resume = DispatchSemaphore(value: 0)
            let disposable = updateItemCacheEntry(postbox: postbox, key: key) { _ in
                started.fulfill()
                _ = resume.wait(timeout: .now() + 10)
                return next
            }.start()
            wait(for: [started], timeout: 5)
            disposable.dispose()
            resume.signal()
            XCTAssertEqual(try value(postbox.transaction { $0.retrieveItemCacheEntry(id: key)?.get(Entry.self) }), Entry(count: 1))
        }
    }
}

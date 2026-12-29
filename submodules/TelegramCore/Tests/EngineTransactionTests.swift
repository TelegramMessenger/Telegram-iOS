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

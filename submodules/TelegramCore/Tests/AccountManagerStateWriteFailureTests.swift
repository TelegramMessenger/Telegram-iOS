import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

final class AccountManagerStateWriteFailureTests: XCTestCase {
    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "account-manager-state-write-tests-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    private var basePath: String!
    private var accountManager: AccountManager<TelegramAccountManagerTypes>!

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(AccountManagerStateWriteFailureTests.logger)
        self.basePath = NSTemporaryDirectory() + "account-manager-state-write-\(UUID().uuidString)"
        self.accountManager = AccountManager(basePath: self.basePath, isTemporary: false, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in
        }, resolve: { current, _ in
            return current
        }, finishInitialization: {
        }))
        self.openMediaStorage()
    }

    override func tearDown() {
        self.setWritable(true)
        let _ = self.sync(self.accountManager.transaction { _ -> Void in
        })
        self.accountManager = nil
        try? FileManager.default.removeItem(atPath: self.basePath)
        super.tearDown()
    }

    private func sync<T>(_ signal: Signal<T, NoError>) -> T {
        let done = self.expectation(description: "transaction")
        var result: T?
        let _ = signal.start(next: { value in
            result = value
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
        return result!
    }

    private func openMediaStorage() {
        for storageBox in [self.accountManager.mediaBox.storageBox, self.accountManager.mediaBox.cacheStorageBox] {
            let _ = self.sync(storageBox.totalSize() |> take(1))
        }
    }

    private func setWritable(_ writable: Bool) {
        try! FileManager.default.setAttributes([.posixPermissions: writable ? 0o700 : 0o500], ofItemAtPath: self.basePath)
    }

    private func createRecord() -> AccountRecordId {
        return self.sync(self.accountManager.transaction { transaction -> AccountRecordId in
            return transaction.createRecord([])
        })
    }

    private func savedRecords() -> Set<AccountRecordId> {
        return Set((AccountManager<TelegramAccountManagerTypes>.getCurrentRecords(basePath: self.basePath)?.records ?? []).map { $0.id })
    }

    func testTheNextTransactionSavesWhatAFailedWriteLeftOut() {
        let first = self.createRecord()
        XCTAssertEqual(self.savedRecords(), [first])

        self.setWritable(false)
        let second = self.createRecord()
        XCTAssertEqual(self.savedRecords(), [first])
        XCTAssertEqual(Set(self.sync(self.accountManager.accountRecords() |> take(1)).records.map { $0.id }), [first, second])

        self.setWritable(true)
        let _ = self.sync(self.accountManager.transaction { _ -> Void in
        })
        XCTAssertEqual(self.savedRecords(), [first, second])
    }

    func testAFailedWriteIsRetriedWithoutAnotherTransaction() {
        self.setWritable(false)
        let id = self.createRecord()
        XCTAssertEqual(self.savedRecords(), [])

        self.setWritable(true)
        let saved = self.expectation(for: NSPredicate { _, _ in
            return self.savedRecords() == [id]
        }, evaluatedWith: nil)
        self.wait(for: [saved], timeout: 20.0)
    }
}

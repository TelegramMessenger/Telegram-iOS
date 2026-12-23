import XCTest
import Postbox
import SwiftSignalKit
@testable import TelegramCore

// managedCleanupAccounts deletes the account-* directories no record uses. It used to decide that from the records view
// that triggered it and delete later on a utility queue, so on a fresh install the first (empty) view could delete the
// login account's directory under its open postbox; after sign-in the account then reopened empty and the app went back
// to the welcome screen (a race that can produce #176). removeUnusedAccountDirectories takes no view: it reads the records
// in the transaction that lists the directories, which is what closes the race. These pin which directories it keeps.
final class AccountDirectoryCleanupTests: XCTestCase {
    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "account-directory-cleanup-tests-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    private var rootPath: String!
    private var accountManager: AccountManager<TelegramAccountManagerTypes>!

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(AccountDirectoryCleanupTests.logger)
        self.rootPath = NSTemporaryDirectory() + "account-directory-cleanup-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: self.rootPath, withIntermediateDirectories: true)
        self.accountManager = AccountManager(basePath: self.rootPath + "/accounts-metadata", isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: { _ in
        }, resolve: { current, _ in
            return current
        }, finishInitialization: {
        }))
    }

    override func tearDown() {
        // As StateSyncFixture.close: the media box's storage databases open lazily, and a write the account manager's
        // queue still holds into this directory traps once it is removed, so both finish first.
        for storageBox in [self.accountManager.mediaBox.storageBox, self.accountManager.mediaBox.cacheStorageBox] {
            let _ = self.sync(storageBox.totalSize() |> take(1))
        }
        let _ = self.sync(self.accountManager.transaction { _ -> Void in
        })
        self.accountManager = nil
        try? FileManager.default.removeItem(atPath: self.rootPath)
        super.tearDown()
    }

    private func makeAccountDirectory(_ id: AccountRecordId) -> String {
        let path = self.rootPath + "/" + accountRecordIdPathName(id)
        try! FileManager.default.createDirectory(atPath: path + "/postbox/db", withIntermediateDirectories: true)
        return path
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

    private func removeUnused() {
        let done = self.expectation(description: "cleanup")
        let _ = removeUnusedAccountDirectories(accountManager: self.accountManager, rootPath: self.rootPath, currentTemporarySessionId: self.accountManager.temporarySessionId).start(completed: {
            done.fulfill()
        })
        self.wait(for: [done], timeout: 10.0)
    }

    // The fresh-install order: the first records view has no records and no auth, then the auth record and its postbox
    // directory appear before the cleanup runs. The login account's directory must survive.
    func testKeepsDirectoryOfTheCurrentAuth() {
        let initialRecords = self.sync(self.accountManager.accountRecords() |> take(1))
        XCTAssertTrue(initialRecords.records.isEmpty)
        XCTAssertNil(initialRecords.currentAuthAccount)

        let auth = self.sync(self.accountManager.transaction { transaction -> AuthAccountRecord<TelegramAccountManagerTypes.Attribute>? in
            return transaction.createAuth([])
        })!
        let authPath = self.makeAccountDirectory(auth.id)

        self.removeUnused()

        XCTAssertTrue(FileManager.default.fileExists(atPath: authPath))
    }

    func testKeepsDirectoryOfARecord() {
        let id = self.sync(self.accountManager.transaction { transaction -> AccountRecordId in
            return transaction.createRecord([])
        })
        let path = self.makeAccountDirectory(id)

        self.removeUnused()

        XCTAssertTrue(FileManager.default.fileExists(atPath: path))
    }

    func testRemovesDirectoryNoRecordUses() {
        let path = self.makeAccountDirectory(AccountRecordId(rawValue: 12345))
        let otherPath = self.rootPath + "/accounts-metadata"

        self.removeUnused()

        XCTAssertFalse(FileManager.default.fileExists(atPath: path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: otherPath))
    }
}

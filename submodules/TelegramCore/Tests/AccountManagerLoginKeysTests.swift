import Foundation
import XCTest
import SwiftSignalKit
#if os(Windows)
import WinSDK
#endif
@testable import TelegramCore

/// The account manager's copies of the login keys outside the databases: the records' backup copies in `atomic-state`
/// and the `login-tokens` file. A manager reads both forms, writes the form it is told to, and never writes over a
/// copy it cannot open.
final class AccountManagerLoginKeysTests: XCTestCase {
    private static let marker = Data("SEALED:".utf8)

    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "account-manager-login-keys-logs-\(getpid())"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    private var rootPath: String!
    private var managers: [AccountManager<TelegramAccountManagerTypes>] = []

    private var basePath: String {
        return self.rootPath + "/accounts-metadata"
    }

    private var atomicStatePath: String {
        return self.basePath + "/atomic-state"
    }

    private var loginTokensPath: String {
        return self.basePath + "/login-tokens"
    }

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(AccountManagerLoginKeysTests.logger)
        self.rootPath = NSTemporaryDirectory() + "account-manager-login-keys-\(UUID().uuidString)"
        try! FileManager.default.createDirectory(atPath: self.rootPath, withIntermediateDirectories: true)
    }

    override func tearDown() {
        while let manager = self.managers.first {
            self.close(manager)
        }
        try? FileManager.default.removeItem(atPath: self.rootPath)
        super.tearDown()
    }

    // MARK: - Fixtures

    private func fakeCipher(marker: Data = AccountManagerLoginKeysTests.marker) -> LoginKeyCipher {
        return LoginKeyCipher(
            seal: { data in
                return marker + Data(data.map { $0 ^ 0x5A })
            },
            open: { data in
                guard data.starts(with: marker) else {
                    return nil
                }
                return Data(data.dropFirst(marker.count).map { $0 ^ 0x5A })
            }
        )
    }

    private func pattern(_ count: Int, _ a: Int, _ b: Int, _ m: Int) -> Data {
        return Data((0 ..< count).map { UInt8(($0 * a + b) % m) })
    }

    private lazy var backups: [AccountBackupData] = [
        AccountBackupData(
            masterDatacenterId: 2,
            peerId: 777000123,
            masterDatacenterKey: self.pattern(256, 7, 3, 251),
            masterDatacenterKeyId: 1234567890123,
            notificationEncryptionKeyId: Data([1, 2, 3, 4, 5, 6, 7, 8]),
            notificationEncryptionKey: self.pattern(256, 11, 5, 241),
            additionalDatacenterKeys: [4: AccountBackupData.DatacenterKey(id: 4, keyId: 99, key: self.pattern(256, 13, 9, 239))]
        ),
        AccountBackupData(
            masterDatacenterId: 4,
            peerId: 777000456,
            masterDatacenterKey: self.pattern(256, 17, 1, 233),
            masterDatacenterKeyId: 9876543210987,
            notificationEncryptionKeyId: Data([8, 7, 6, 5, 4, 3, 2, 1]),
            notificationEncryptionKey: self.pattern(256, 19, 2, 229),
            additionalDatacenterKeys: [1: AccountBackupData.DatacenterKey(id: 1, keyId: 77, key: self.pattern(256, 23, 4, 227))]
        )
    ]

    private lazy var tokens: [Data] = [self.pattern(64, 29, 6, 223), self.pattern(64, 31, 8, 211)]

    private var secrets: [Data] {
        var result: [Data] = []
        for backup in self.backups {
            result.append(backup.masterDatacenterKey)
            result.append(backup.notificationEncryptionKey!)
            result.append(contentsOf: backup.additionalDatacenterKeys.values.map { $0.key })
        }
        return result
    }

    private func open(cipher: LoginKeyCipher?, seals: Bool = false, prepare: @escaping (Bool) -> Void = { _ in }) -> AccountManager<TelegramAccountManagerTypes> {
        let manager = AccountManager<TelegramAccountManagerTypes>(basePath: self.basePath, isTemporary: true, isReadOnly: false, useCaches: false, removeDatabaseOnError: true, accessChallenge: AccountManagerAccessChallenge(prepare: prepare, resolve: { current, _ in
            return current
        }, finishInitialization: {
        }), loginKeyCipher: cipher, sealsLoginKeys: seals)
        self.managers.append(manager)
        return manager
    }

    /// As AccountDirectoryCleanupTests' tear-down: whatever the manager's queue still holds finishes first.
    private func close(_ manager: AccountManager<TelegramAccountManagerTypes>) {
        for storageBox in [manager.mediaBox.storageBox, manager.mediaBox.cacheStorageBox] {
            let _ = self.sync(storageBox.totalSize() |> take(1))
        }
        let _ = self.sync(manager.transaction { _ -> Void in
        })
        self.managers.removeAll(where: { $0 === manager })
    }

    private func sync<T>(_ signal: Signal<T, NoError>) -> T {
        let done = self.expectation(description: "signal")
        var result: T?
        let _ = signal.start(next: { value in
            if result == nil {
                result = value
                done.fulfill()
            }
        })
        self.wait(for: [done], timeout: 10.0)
        return result!
    }

    /// Two records with backup copies and the login tokens, written by `manager`; the records' ids in `backups`' order.
    @discardableResult
    private func populate(_ manager: AccountManager<TelegramAccountManagerTypes>) -> [AccountRecordId] {
        let backups = self.backups
        let tokens = self.tokens
        return self.sync(manager.transaction { transaction -> [AccountRecordId] in
            var ids: [AccountRecordId] = []
            for (index, backup) in backups.enumerated() {
                ids.append(transaction.createRecord([
                    .sortOrder(AccountSortOrderAttribute(order: Int32(index))),
                    .backupData(AccountBackupDataAttribute(data: backup))
                ]))
            }
            transaction.setStoredLoginTokens(tokens)
            return ids
        })
    }

    /// Writes the records and tokens in plaintext with a manager made for it, and closes it.
    @discardableResult
    private func populatePlain() -> [AccountRecordId] {
        let manager = self.open(cipher: nil)
        let ids = self.populate(manager)
        self.close(manager)
        return ids
    }

    /// Writes the records and tokens, seals them, and closes the manager.
    @discardableResult
    private func populateSealed() -> [AccountRecordId] {
        let ids = self.populatePlain()
        let manager = self.open(cipher: self.fakeCipher())
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        self.close(manager)
        return ids
    }

    private func readBackups(_ manager: AccountManager<TelegramAccountManagerTypes>) -> [AccountRecordId: AccountBackupDataAttribute] {
        return self.sync(manager.transaction { transaction -> [AccountRecordId: AccountBackupDataAttribute] in
            var result: [AccountRecordId: AccountBackupDataAttribute] = [:]
            for record in transaction.getRecords() {
                for attribute in record.attributes {
                    if case let .backupData(backup) = attribute {
                        result[record.id] = backup
                    }
                }
            }
            return result
        })
    }

    private func readTokens(_ manager: AccountManager<TelegramAccountManagerTypes>) -> [Data] {
        return self.sync(manager.transaction { transaction -> [Data] in
            return transaction.getStoredLoginTokens()
        })
    }

    private func assertReadsOriginals(_ manager: AccountManager<TelegramAccountManagerTypes>, _ ids: [AccountRecordId], file: StaticString = #filePath, line: UInt = #line) {
        let backups = self.readBackups(manager)
        XCTAssertEqual(backups.count, 2, file: file, line: line)
        for (index, id) in ids.enumerated() {
            XCTAssertEqual(backups[id]?.data, self.backups[index], "record \(index)", file: file, line: line)
        }
        XCTAssertEqual(self.readTokens(manager), self.tokens, file: file, line: line)
    }

    private func fileNumber(_ path: String) -> UInt64? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        return (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
    }

    private func bytes(_ path: String) -> Data? {
        return try? Data(contentsOf: URL(fileURLWithPath: path))
    }

    /// Each record's backup copy as written: the bytes nested in its `backupData` attribute.
    private func nestedBackups() throws -> [Data] {
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: try XCTUnwrap(self.bytes(self.atomicStatePath))) as? [String: Any])
        let records = try XCTUnwrap(root["records"] as? [[String: Any]])
        var result: [Data] = []
        for record in records {
            for attribute in try XCTUnwrap(record["attributes"] as? [[String: Any]]) {
                if let backup = attribute["backupData"] as? [String: Any] {
                    result.append(try XCTUnwrap(Data(base64Encoded: try XCTUnwrap(backup["data"] as? String))))
                }
            }
        }
        return result
    }

    /// Whether the file holds the secret: in its raw bytes, as base64, or in any string value of its JSON, at any depth,
    /// through up to 4 levels of base64 and the JSON nested in them.
    private func fileHolds(_ path: String, _ secret: Data) -> Bool {
        guard let data = self.bytes(path) else {
            return false
        }
        if self.holds(data, secret) {
            return true
        }
        if let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) {
            return self.holds(object: object, secret, decodes: 0)
        }
        return false
    }

    private func holds(_ data: Data, _ secret: Data) -> Bool {
        return data.range(of: secret) != nil || data.range(of: Data(secret.base64EncodedString().utf8)) != nil
    }

    /// `decodes` counts the base64 decodings on the way: the containers of a parsed JSON are finite.
    private func holds(object: Any, _ secret: Data, decodes: Int) -> Bool {
        if let string = object as? String {
            if self.holds(Data(string.utf8), secret) {
                return true
            }
            if decodes < 4, let decoded = Data(base64Encoded: string) {
                if self.holds(decoded, secret) {
                    return true
                }
                if let nested = try? JSONSerialization.jsonObject(with: decoded, options: [.fragmentsAllowed]) {
                    return self.holds(object: nested, secret, decodes: decodes + 1)
                }
                if let text = String(data: decoded, encoding: .utf8) {
                    return self.holds(object: text, secret, decodes: decodes + 1)
                }
            }
            return false
        } else if let array = object as? [Any] {
            return array.contains(where: { self.holds(object: $0, secret, decodes: decodes) })
        } else if let dictionary = object as? [String: Any] {
            return dictionary.values.contains(where: { self.holds(object: $0, secret, decodes: decodes) })
        }
        return false
    }

    private func assertHoldsNoSecret(file: StaticString = #filePath, line: UInt = #line) {
        for secret in self.secrets {
            XCTAssertFalse(self.fileHolds(self.atomicStatePath, secret), "a secret is in atomic-state", file: file, line: line)
        }
        for token in self.tokens {
            XCTAssertFalse(self.fileHolds(self.loginTokensPath, token), "a token is in login-tokens", file: file, line: line)
        }
    }

    private func assertHoldsEverySecret(file: StaticString = #filePath, line: UInt = #line) {
        for secret in self.secrets {
            XCTAssertTrue(self.fileHolds(self.atomicStatePath, secret), "a secret is missing from atomic-state", file: file, line: line)
        }
        for token in self.tokens {
            XCTAssertTrue(self.fileHolds(self.loginTokensPath, token), "a token is missing from login-tokens", file: file, line: line)
        }
    }

    private func assertOlderBuildReads(file: StaticString = #filePath, line: UInt = #line) throws {
        let nested = try self.nestedBackups()
        XCTAssertEqual(nested.count, 2, file: file, line: line)
        let decoded = try nested.map { try JSONDecoder().decode(AccountBackupData.self, from: $0) }
        XCTAssertEqual(Set(decoded.map { $0.peerId }), Set(self.backups.map { $0.peerId }), file: file, line: line)
        for backup in decoded {
            XCTAssertTrue(self.backups.contains(backup), file: file, line: line)
        }
        let tokens = try XCTUnwrap(self.bytes(self.loginTokensPath), file: file, line: line)
        XCTAssertEqual(try JSONDecoder().decode([Data].self, from: tokens), self.tokens, file: file, line: line)
    }

    // MARK: - Sealing

    func testSealingRewritesEveryCopyAndTheTokens() throws {
        self.populatePlain()
        // The probe finds the secrets before the seal: it can fail.
        self.assertHoldsEverySecret()

        let manager = self.open(cipher: self.fakeCipher())
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        self.assertHoldsNoSecret()
        let nested = try self.nestedBackups()
        XCTAssertEqual(nested.count, 2)
        for bytes in nested {
            XCTAssertThrowsError(try JSONDecoder().decode(AccountBackupData.self, from: bytes))
        }
        let tokens = try XCTUnwrap(self.bytes(self.loginTokensPath))
        XCTAssertThrowsError(try JSONDecoder().decode([Data].self, from: tokens))
    }

    /// Copies made in memory by this manager (not yet decoded from the file) are rewritten too.
    func testSealingRewritesCopiesMadeInThisSession() throws {
        let manager = self.open(cipher: self.fakeCipher())
        self.populate(manager)
        self.assertHoldsEverySecret()

        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        self.assertHoldsNoSecret()
    }

    func testSealingTwiceWritesNothing() throws {
        // In the session that made the copies: what replaced them carries the form it was written in.
        let manager = self.open(cipher: self.fakeCipher())
        let ids = self.populate(manager)
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        let atomicState = try XCTUnwrap(self.fileNumber(self.atomicStatePath))
        let loginTokens = try XCTUnwrap(self.fileNumber(self.loginTokensPath))

        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 0, keptUnopened: 0, loginTokens: false))
        XCTAssertEqual(self.fileNumber(self.atomicStatePath), atomicState)
        XCTAssertEqual(self.fileNumber(self.loginTokensPath), loginTokens)
        self.assertReadsOriginals(manager, ids)
        self.close(manager)

        // And after a reopen, decoded from the file.
        let reopened = self.open(cipher: self.fakeCipher(), seals: true)
        XCTAssertEqual(self.sync(reopened.setLoginKeysSealed(true)), LoginKeysRewrite(records: 0, keptUnopened: 0, loginTokens: false))
        XCTAssertEqual(self.fileNumber(self.atomicStatePath), atomicState)
        XCTAssertEqual(self.fileNumber(self.loginTokensPath), loginTokens)
    }

    /// A rewrite that cannot be written (a full disk; here a read-only directory) is logged, never a crash: the files
    /// stay as they were, and so do the manager's copies, so a later call still rewrites them.
    func testAFailedWriteWhileSealingNeverCrashesAndKeepsTheCopies() throws {
        let ids = self.populatePlain()
        let manager = self.open(cipher: self.fakeCipher())
        self.assertReadsOriginals(manager, ids)
        let atomicState = try XCTUnwrap(self.bytes(self.atomicStatePath))
        let loginTokens = try XCTUnwrap(self.bytes(self.loginTokensPath))

        let basePath = self.basePath
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: basePath)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: basePath)
        }
        // The directory really refuses an atomic write: the check below can fail.
        XCTAssertThrowsError(try Data([1]).write(to: URL(fileURLWithPath: basePath + "/probe"), options: .atomic))

        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 0, keptUnopened: 0, loginTokens: false))
        XCTAssertEqual(self.bytes(self.atomicStatePath), atomicState)
        XCTAssertEqual(self.bytes(self.loginTokensPath), loginTokens)

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: basePath)
        self.assertReadsOriginals(manager, ids)
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        self.assertHoldsNoSecret()
        self.assertReadsOriginals(manager, ids)
    }

    func testAManagerWithTheCipherReadsBothForms() throws {
        let ids = self.populatePlain()

        let manager = self.open(cipher: self.fakeCipher())
        self.assertReadsOriginals(manager, ids)
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        self.assertReadsOriginals(manager, ids)
        self.close(manager)

        let reopened = self.open(cipher: self.fakeCipher())
        self.assertReadsOriginals(reopened, ids)
        let backups = self.readBackups(reopened)
        XCTAssertTrue(backups.values.allSatisfy { $0.isSealed })
    }

    func testAProcessWithoutTheKeyNeverWipesASealedCopy() throws {
        let ids = self.populateSealed()
        let sealedTokens = try XCTUnwrap(self.bytes(self.loginTokensPath))

        let withoutKey = self.open(cipher: nil)
        let unopened = self.readBackups(withoutKey)
        for (index, id) in ids.enumerated() {
            XCTAssertNil(unopened[id]?.data)
            XCTAssertEqual(unopened[id]?.identity, self.backups[index].identity)
        }
        XCTAssertEqual(self.readTokens(withoutKey), [])

        // An unrelated change rewrites atomic-state.
        let before = try XCTUnwrap(self.fileNumber(self.atomicStatePath))
        let _ = self.sync(withoutKey.transaction { transaction -> Void in
            transaction.updateRecord(ids[0], { record in
                guard let record = record else {
                    return nil
                }
                var attributes = record.attributes.filter { attribute in
                    if case .sortOrder = attribute {
                        return false
                    } else {
                        return true
                    }
                }
                attributes.append(.sortOrder(AccountSortOrderAttribute(order: 99)))
                return AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
            })
        })
        XCTAssertNotEqual(self.fileNumber(self.atomicStatePath), before, "atomic-state was not rewritten")
        self.close(withoutKey)

        let withKey = self.open(cipher: self.fakeCipher())
        self.assertReadsOriginals(withKey, ids)
        XCTAssertEqual(self.bytes(self.loginTokensPath), sealedTokens)
    }

    func testAManagerWithoutTheKeyKeepsWhatItCannotOpen() throws {
        let ids = self.populateSealed()
        let atomicState = try XCTUnwrap(self.fileNumber(self.atomicStatePath))
        let sealedTokens = try XCTUnwrap(self.bytes(self.loginTokensPath))

        let withoutKey = self.open(cipher: nil)
        XCTAssertEqual(self.sync(withoutKey.setLoginKeysSealed(false)), LoginKeysRewrite(records: 0, keptUnopened: 2, loginTokens: false))
        XCTAssertEqual(self.sync(withoutKey.setLoginKeysSealed(true)), LoginKeysRewrite(records: 0, keptUnopened: 2, loginTokens: false))
        XCTAssertEqual(self.fileNumber(self.atomicStatePath), atomicState)
        XCTAssertEqual(self.bytes(self.loginTokensPath), sealedTokens)
        self.close(withoutKey)

        // Another key opens nothing either.
        let otherKey = self.open(cipher: self.fakeCipher(marker: Data("OTHER:".utf8)))
        XCTAssertEqual(self.sync(otherKey.setLoginKeysSealed(false)), LoginKeysRewrite(records: 0, keptUnopened: 2, loginTokens: false))
        XCTAssertEqual(self.fileNumber(self.atomicStatePath), atomicState)
        XCTAssertEqual(self.bytes(self.loginTokensPath), sealedTokens)
        self.close(otherKey)

        self.assertReadsOriginals(self.open(cipher: self.fakeCipher()), ids)
    }

    // MARK: - Unsealing

    func testUnsealingWritesWhatAnOlderBuildReads() throws {
        let ids = self.populateSealed()
        self.assertHoldsNoSecret()

        let manager = self.open(cipher: self.fakeCipher(), seals: true)
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(false)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        try self.assertOlderBuildReads()
        self.assertReadsOriginals(manager, ids)
    }

    /// Copies a sealing manager made in memory, written sealed, are unsealed too.
    func testUnsealingRewritesCopiesMadeInThisSession() throws {
        let manager = self.open(cipher: self.fakeCipher(), seals: true)
        self.populate(manager)
        self.assertHoldsNoSecret()

        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(false)), LoginKeysRewrite(records: 2, keptUnopened: 0, loginTokens: true))
        try self.assertOlderBuildReads()
    }

    // MARK: - Login tokens

    func testLoginTokensItCannotOpenAreNeverOverwritten() throws {
        self.populatePlain()
        let tokensJson = try JSONEncoder().encode(self.tokens)
        let otherKeysTokens = try XCTUnwrap(self.fakeCipher(marker: Data("OTHER:".utf8)).seal(tokensJson))
        let garbage = Data("not json at all".utf8)

        for contents in [otherKeysTokens, garbage] {
            try contents.write(to: URL(fileURLWithPath: self.loginTokensPath), options: .atomic)
            let manager = self.open(cipher: self.fakeCipher())
            XCTAssertEqual(self.readTokens(manager), [])
            XCTAssertFalse(self.sync(manager.setLoginKeysSealed(true)).loginTokens)
            XCTAssertEqual(self.bytes(self.loginTokensPath), contents)
            XCTAssertFalse(self.sync(manager.setLoginKeysSealed(false)).loginTokens)
            XCTAssertEqual(self.bytes(self.loginTokensPath), contents)
            self.close(manager)
        }
    }

    func testAbsentLoginTokensStayAbsent() throws {
        let manager = self.open(cipher: self.fakeCipher())
        let backups = self.backups
        let _ = self.sync(manager.transaction { transaction -> Void in
            let _ = transaction.createRecord([.backupData(AccountBackupDataAttribute(data: backups[0]))])
        })
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.loginTokensPath))

        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(true)), LoginKeysRewrite(records: 1, keptUnopened: 0, loginTokens: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.loginTokensPath))
        XCTAssertEqual(self.sync(manager.setLoginKeysSealed(false)), LoginKeysRewrite(records: 1, keptUnopened: 0, loginTokens: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.loginTokensPath))
    }

    // MARK: - Later writes

    /// Replaces a record's backup copy with one made in memory (and changes its sort order, so that the record differs).
    private func replaceBackup(_ manager: AccountManager<TelegramAccountManagerTypes>, _ id: AccountRecordId, _ backup: AccountBackupData, order: Int32) {
        let _ = self.sync(manager.transaction { transaction -> Void in
            transaction.updateRecord(id, { record in
                guard let record = record else {
                    return nil
                }
                var attributes = record.attributes.filter { attribute in
                    switch attribute {
                    case .backupData, .sortOrder:
                        return false
                    default:
                        return true
                    }
                }
                attributes.append(.sortOrder(AccountSortOrderAttribute(order: order)))
                attributes.append(.backupData(AccountBackupDataAttribute(data: backup)))
                return AccountRecord(id: record.id, attributes: attributes, temporarySessionId: record.temporarySessionId)
            })
        })
    }

    private func setTokens(_ manager: AccountManager<TelegramAccountManagerTypes>) {
        let tokens = self.tokens
        let _ = self.sync(manager.transaction { transaction -> Void in
            transaction.setStoredLoginTokens(tokens)
        })
    }

    func testLaterWritesFollowTheForm() throws {
        let manager = self.open(cipher: self.fakeCipher())
        let ids = self.populate(manager)
        let _ = self.sync(manager.setLoginKeysSealed(true))

        // A token list and a backup copy written after the seal are sealed.
        let before = try XCTUnwrap(self.fileNumber(self.atomicStatePath))
        self.setTokens(manager)
        self.replaceBackup(manager, ids[1], self.backups[1], order: 42)
        XCTAssertNotEqual(self.fileNumber(self.atomicStatePath), before, "atomic-state was not rewritten")
        self.assertHoldsNoSecret()
        self.assertReadsOriginals(manager, ids)

        // And in plaintext after an unseal.
        let _ = self.sync(manager.setLoginKeysSealed(false))
        self.setTokens(manager)
        self.replaceBackup(manager, ids[0], self.backups[0], order: 43)
        try self.assertOlderBuildReads()
        self.assertReadsOriginals(manager, ids)
    }

    #if os(Windows)
    // MARK: - Files another program holds

    /// Holds the file as a virus scanner or a backup does, and lets it go after 0.3 seconds.
    private func holdForAMoment(_ path: String, sharing: Int32) throws {
        let handle = CreateFileW(Array(path.utf16) + [0], GENERIC_READ, DWORD(sharing), nil, DWORD(OPEN_EXISTING), 0, nil)
        let holder = try XCTUnwrap(handle == INVALID_HANDLE_VALUE ? nil : handle)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            CloseHandle(holder)
        }
    }

    func testAHeldAtomicStateIsNotReplacedByAnEmptyOne() throws {
        let ids = self.populatePlain()
        let contents = self.bytes(self.atomicStatePath)

        try self.holdForAMoment(self.atomicStatePath, sharing: FILE_SHARE_WRITE | FILE_SHARE_DELETE)
        var isFreshInstallation: Bool?
        let manager = self.open(cipher: nil, prepare: { isFreshInstallation = $0 })
        self.assertReadsOriginals(manager, ids)
        XCTAssertEqual(isFreshInstallation, false)
        XCTAssertEqual(self.bytes(self.atomicStatePath), contents)
    }

    func testChangesWaitForAHeldFile() throws {
        self.populatePlain()
        let manager = self.open(cipher: nil)
        let tokens = Array(self.tokens.prefix(1))

        try self.holdForAMoment(self.loginTokensPath, sharing: FILE_SHARE_READ)
        let _ = self.sync(manager.transaction { $0.setStoredLoginTokens(tokens) })
        XCTAssertEqual(self.readTokens(manager), tokens)

        try self.holdForAMoment(self.loginTokensPath, sharing: 0)
        XCTAssertEqual(self.readTokens(manager), tokens)

        try self.holdForAMoment(self.atomicStatePath, sharing: FILE_SHARE_READ)
        let added = self.sync(manager.transaction { $0.createRecord([]) })
        self.close(manager)
        XCTAssertTrue(self.sync(self.open(cipher: nil).transaction { $0.getRecords().map { $0.id } }).contains(added))
    }
    #endif
}

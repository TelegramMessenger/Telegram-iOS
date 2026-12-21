import Foundation
import XCTest
@testable import DatabaseKey

final class DatabaseKeyStoreTests: XCTestCase {
    private var dir: String!

    override func setUp() {
        super.setUp()
        self.dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: self.dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        chmod(self.dir, 0o700)
        chmod(self.dir + "/.tempkey", 0o600)
        try? FileManager.default.removeItem(atPath: self.dir)
        super.tearDown()
    }

    private var keyPath: String { return self.dir + "/.tempkey" }

    /// As an extension resolves, unless `isMainApp`: the stricter caller.
    private func resolve(_ keychain: DatabaseKeychain, isMainApp: Bool = false, log: @escaping (String) -> Void = { _ in }) -> DatabaseKeyResult {
        return resolveDatabaseKey(files: DatabaseKeyFiles(rootPath: self.dir), keychain: keychain, isMainApp: isMainApp, log: log)
    }

    private static let sqliteMagic = Data("SQLite format 3\0".utf8)
    /// An encrypted Postbox database keeps a 32-byte plaintext header, so it starts with the magic too; bytes 72..<92
    /// are not all zero.
    private static let encryptedDatabase = sqliteMagic + Data(repeating: 0x11, count: 16) + Data((0 ..< 80).map { UInt8(truncatingIfNeeded: $0 * 37 + 1) })
    /// A plaintext SQLite header: bytes 72..<92 are zero.
    private static let plainDatabase = sqliteMagic + Data(repeating: 0x22, count: 56) + Data(count: 20) + Data(repeating: 0x33, count: 16) + Data(count: 100)

    /// Writes `<dir>/<account>/postbox/db/db_sqlite` and returns its path.
    @discardableResult
    private func writeAccountDatabase(_ account: String, _ bytes: Data) -> String {
        let dbDir = self.dir + "/" + account + "/postbox/db"
        try! FileManager.default.createDirectory(atPath: dbDir, withIntermediateDirectories: true)
        let path = dbDir + "/db_sqlite"
        try! bytes.write(to: URL(fileURLWithPath: path))
        return path
    }

    private func lostKeyLines(_ lines: [String]) -> [String] {
        return lines.filter { $0.contains("its data is lost") }
    }

    func testAFreshInstallCreatesOneKeyInTheKeychainAndWritesNoFile() {
        let keychain = FakeDatabaseKeychain()
        guard case let .key(key) = self.resolve(keychain) else { return XCTFail("no key") }
        XCTAssertEqual(key.source, .created)
        XCTAssertEqual(keychain.storedItem?.count, 48)
        XCTAssertEqual(key.key + key.salt, keychain.storedItem)
        XCTAssertFalse(FileManager.default.fileExists(atPath: self.keyPath))
    }

    func testAFileIsUsedAndTheKeychainNeverRead() {
        let bytes = Data((0 ..< 48).map { UInt8($0) })
        try! bytes.write(to: URL(fileURLWithPath: self.keyPath))
        let keychain = FakeDatabaseKeychain()
        guard case let .key(key) = self.resolve(keychain) else { return XCTFail("no key") }
        XCTAssertEqual(key.source, .file)
        XCTAssertEqual(key.key + key.salt, bytes)
        XCTAssertEqual(keychain.readCount, 0)
    }

    func testA32ByteFileIsUpgradedAndPersisted() {
        let old = Data((0 ..< 32).map { UInt8($0) })
        try! old.write(to: URL(fileURLWithPath: self.keyPath))
        let keychain = FakeDatabaseKeychain()
        guard case let .key(first) = self.resolve(keychain) else { return XCTFail("no key") }
        XCTAssertEqual(first.source, .upgradedFile)
        guard case let .key(second) = self.resolve(keychain) else { return XCTFail("no key") }
        XCTAssertEqual(second.source, .file)
        XCTAssertEqual(first.key + first.salt, second.key + second.salt)
        XCTAssertEqual(second.key, old)
        XCTAssertEqual(keychain.readCount, 0)
    }

    func testAFailedUpgradeWriteGivesNoKey() {
        let old = Data((0 ..< 32).map { UInt8($0) })
        try! old.write(to: URL(fileURLWithPath: self.keyPath))
        chmod(self.dir, 0o500)
        let keychain = FakeDatabaseKeychain()
        let result = self.resolve(keychain)
        chmod(self.dir, 0o700)
        guard case .unavailable = result else { return XCTFail("expected unavailable, got \(result)") }
        XCTAssertEqual(try? Data(contentsOf: URL(fileURLWithPath: self.keyPath)), old)
        XCTAssertNil(keychain.storedItem)
        XCTAssertEqual(keychain.addCount, 0)
    }

    func testAnUnreadableFileGivesNoKeyAndTouchesNothing() {
        try! Data(repeating: 5, count: 48).write(to: URL(fileURLWithPath: self.keyPath))
        chmod(self.keyPath, 0o000)
        let keychain = FakeDatabaseKeychain()
        let result = self.resolve(keychain)
        chmod(self.keyPath, 0o600)
        guard case .unavailable = result else { return XCTFail("expected unavailable, got \(result)") }
        XCTAssertEqual(keychain.addCount, 0)
        XCTAssertEqual(keychain.readCount, 0)
    }

    func testALostAddRaceReadsTheWinnersKey() {
        let winner = Data((0 ..< 48).map { UInt8(100 + $0) })
        let keychain = FakeDatabaseKeychain()
        keychain.raceWinner = winner
        guard case let .key(key) = self.resolve(keychain) else { return XCTFail("no key") }
        XCTAssertEqual(key.key + key.salt, winner)
        XCTAssertEqual(key.source, .keychain)
    }

    func testAKeychainReadFailureCreatesNothing() {
        let keychain = FakeDatabaseKeychain()
        keychain.readOverride = .failed(status: -25308)
        guard case .unavailable = self.resolve(keychain) else { return XCTFail("expected unavailable") }
        XCTAssertEqual(keychain.addCount, 0)
    }

    func testConcurrentResolutionsOnAFreshInstallAgreeOnOneKey() {
        let keychain = FakeDatabaseKeychain()
        let lock = NSLock()
        var results: [DatabaseKeyResult] = []
        let group = DispatchGroup()
        for _ in 0 ..< 8 {
            group.enter()
            Thread.detachNewThread {
                let result = resolveDatabaseKey(files: DatabaseKeyFiles(rootPath: self.dir), keychain: keychain, isMainApp: false, log: { _ in })
                lock.lock()
                results.append(result)
                lock.unlock()
                group.leave()
            }
        }
        group.wait()
        XCTAssertEqual(results.count, 8)
        XCTAssertEqual(results.filter { if case let .key(k) = $0 { return k.source == .created } else { return false } }.count, 1)
        XCTAssertNotNil(keychain.storedItem)
        XCTAssertEqual(keychain.addCount, 1)
        for result in results {
            guard case let .key(key) = result else { return XCTFail("no key") }
            XCTAssertEqual(key.key + key.salt, keychain.storedItem)
        }
    }

    func testAnExtensionCreatesNoKeyBesideAnEncryptedDatabase() {
        self.writeAccountDatabase("account-1", DatabaseKeyStoreTests.encryptedDatabase)
        let keychain = FakeDatabaseKeychain()
        var lines: [String] = []
        let result = self.resolve(keychain, isMainApp: false, log: { lines.append($0) })
        XCTAssertEqual(result, .unavailable("no keychain item beside an encrypted account database"))
        XCTAssertEqual(keychain.readCount, 1)
        XCTAssertEqual(keychain.addCount, 0)
        XCTAssertNil(keychain.storedItem)
        XCTAssertEqual(self.lostKeyLines(lines), [])
    }

    func testAnExtensionCreatesNoKeyBesideADatabaseItCannotRead() {
        let path = self.writeAccountDatabase("account-1", DatabaseKeyStoreTests.plainDatabase)
        chmod(path, 0o000)
        let keychain = FakeDatabaseKeychain()
        let result = self.resolve(keychain, isMainApp: false)
        chmod(path, 0o600)
        XCTAssertEqual(result, .unavailable("no keychain item beside an encrypted account database"))
        XCTAssertEqual(keychain.addCount, 0)
        XCTAssertNil(keychain.storedItem)
    }

    func testARootThatCannotBeListedMayHoldAnEncryptedDatabase() {
        let root = self.dir + "/unlistable"
        try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        chmod(root, 0o000)
        let unlistable = accountDatabasesANewKeyWouldLose(rootPath: root)
        chmod(root, 0o700)
        XCTAssertEqual(unlistable, ["\(root) (cannot be listed)"])
        XCTAssertEqual(accountDatabasesANewKeyWouldLose(rootPath: self.dir + "/missing"), [])
    }

    func testAnExtensionStillCreatesBesideAPlaintextDatabase() {
        self.writeAccountDatabase("account-2", DatabaseKeyStoreTests.plainDatabase)
        self.writeAccountDatabase("account-3", DatabaseKeyStoreTests.sqliteMagic)
        try! FileManager.default.createDirectory(atPath: self.dir + "/account-4", withIntermediateDirectories: true)
        let keychain = FakeDatabaseKeychain()
        guard case let .key(key) = self.resolve(keychain, isMainApp: false) else { return XCTFail("no key") }
        XCTAssertEqual(key.source, .created)
        XCTAssertEqual(keychain.addCount, 1)
        XCTAssertEqual(key.key + key.salt, keychain.storedItem)
    }

    func testTheMainAppReadsTheKeychainAgainThenCreatesBesideAnEncryptedDatabase() {
        let encryptedPath = self.writeAccountDatabase("account-1", DatabaseKeyStoreTests.encryptedDatabase)
        self.writeAccountDatabase("account-2", DatabaseKeyStoreTests.plainDatabase)
        self.writeAccountDatabase("account-3", DatabaseKeyStoreTests.sqliteMagic)
        let keychain = FakeDatabaseKeychain()
        var lines: [String] = []
        guard case let .key(key) = self.resolve(keychain, isMainApp: true, log: { lines.append($0) }) else { return XCTFail("no key") }
        XCTAssertEqual(key.source, .created)
        XCTAssertEqual(keychain.readCount, 2)
        XCTAssertEqual(keychain.addCount, 1)
        XCTAssertEqual(key.key + key.salt, keychain.storedItem)
        XCTAssertEqual(self.lostKeyLines(lines), ["DatabaseKey: created a new key while an encrypted account database exists at \(encryptedPath); its data is lost"])
    }

    func testTheMainAppUsesTheItemItsSecondReadFinds() {
        self.writeAccountDatabase("account-1", DatabaseKeyStoreTests.encryptedDatabase)
        let item = Data((0 ..< 48).map { UInt8(50 + $0) })
        let keychain = FakeDatabaseKeychain(item: item)
        // The first read answers a wrong not-found; the second finds the item.
        keychain.readOverride = .notFound
        keychain.onEvent = { name in
            if name == "read" {
                keychain.readOverride = nil
            }
        }
        var lines: [String] = []
        guard case let .key(key) = self.resolve(keychain, isMainApp: true, log: { lines.append($0) }) else { return XCTFail("no key") }
        XCTAssertEqual(key.source, .keychain)
        XCTAssertEqual(key.key + key.salt, item)
        XCTAssertEqual(keychain.readCount, 2)
        XCTAssertEqual(keychain.addCount, 0)
        XCTAssertEqual(self.lostKeyLines(lines), [])
    }

    func testTheMainAppCreatesNothingWhenItsSecondReadFails() {
        self.writeAccountDatabase("account-1", DatabaseKeyStoreTests.encryptedDatabase)
        let keychain = FakeDatabaseKeychain()
        keychain.readOverride = .notFound
        keychain.onEvent = { name in
            if name == "read" {
                keychain.readOverride = .failed(status: -25308)
            }
        }
        guard case .unavailable = self.resolve(keychain, isMainApp: true) else { return XCTFail("expected unavailable") }
        XCTAssertEqual(keychain.readCount, 2)
        XCTAssertEqual(keychain.addCount, 0)
        XCTAssertNil(keychain.storedItem)
    }
}

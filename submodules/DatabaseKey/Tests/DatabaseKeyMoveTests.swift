import Foundation
import XCTest
@testable import DatabaseKey

/// The login keys outside the databases as the account manager keeps them: plain, or sealed with the key of the process
/// that sealed them. A copy sealed with another key stays as it is, as `setLoginKeysSealed` keeps a copy it cannot open.
private final class FakeLoginKeys {
    private(set) var sealedWith: Data?

    init(sealedWith: Data? = nil) {
        self.sealedWith = sealedWith
    }

    func set(sealed: Bool, by key: Data) {
        if sealed {
            if self.sealedWith == nil {
                self.sealedWith = key
            }
        } else if self.sealedWith == key {
            self.sealedWith = nil
        }
    }

    func open(with key: Data) -> Bool {
        return self.sealedWith == nil || self.sealedWith == key
    }
}

final class DatabaseKeyMoveTests: XCTestCase {
    private var dir: String!

    private let b = Data((0 ..< 48).map { UInt8($0) })
    private let k = Data((0 ..< 48).map { UInt8(200 - $0) })

    override func setUp() {
        super.setUp()
        self.dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).path
        try! FileManager.default.createDirectory(atPath: self.dir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        if let names = try? FileManager.default.contentsOfDirectory(atPath: self.dir) {
            for name in names {
                chmod(self.dir + "/" + name, 0o700)
            }
        }
        chmod(self.dir, 0o700)
        try? FileManager.default.removeItem(atPath: self.dir)
        super.tearDown()
    }

    private func makeRoot(_ name: String) -> String {
        let root = self.dir + "/" + name
        try! FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        return root
    }

    private func fileBytes(_ root: String) -> Data? {
        return try? Data(contentsOf: URL(fileURLWithPath: root + "/.tempkey"))
    }

    private func writeFile(_ root: String, _ bytes: Data) {
        try! bytes.write(to: URL(fileURLWithPath: root + "/.tempkey"))
    }

    /// The 48 bytes every process resolves now; nil (and a failure) when none, or when resolving made a new key. These
    /// roots hold no account database, so the main app and an extension resolve alike.
    private func resolvedBytes(_ root: String, _ keychain: FakeDatabaseKeychain, _ context: String, isMainApp: Bool = false) -> Data? {
        guard case let .key(key) = resolveDatabaseKey(files: DatabaseKeyFiles(rootPath: root), keychain: keychain, isMainApp: isMainApp, log: { _ in }) else {
            XCTFail("\(context): no key")
            return nil
        }
        XCTAssertNotEqual(key.source, .created, context)
        return key.key + key.salt
    }

    private func move(_ root: String, _ keychain: FakeDatabaseKeychain, _ loginKeys: FakeLoginKeys, sealingWith key: Data, killSwitch: Bool, stoppingAfter limit: Int = Int.max) -> [DatabaseKeyMoveStep] {
        return performDatabaseKeyMove(files: DatabaseKeyFiles(rootPath: root), keychain: keychain, killSwitch: killSwitch, resolvedKey: key, loginKeys: { sealed in
            loginKeys.set(sealed: sealed, by: key)
            return true
        }, log: { _ in }, stoppingAfter: limit)
    }

    /// One launch of the main app: it resolves its key, its account manager seals with that key, then the move runs.
    private func launch(_ root: String, _ keychain: FakeDatabaseKeychain, _ loginKeys: FakeLoginKeys, killSwitch: Bool, stoppingAfter limit: Int = Int.max, _ context: String) -> [DatabaseKeyMoveStep] {
        guard let key = self.resolvedBytes(root, keychain, context, isMainApp: true) else {
            return []
        }
        return self.move(root, keychain, loginKeys, sealingWith: key, killSwitch: killSwitch, stoppingAfter: limit)
    }

    func testRow1SealsStoresAndDeletesInThatOrder() {
        let root = self.makeRoot("row1")
        self.writeFile(root, self.b)
        let keychain = FakeDatabaseKeychain()
        let loginKeys = FakeLoginKeys()
        var events: [String] = []
        let fileState = { FileManager.default.fileExists(atPath: root + "/.tempkey") ? "file present" : "file gone" }
        keychain.onEvent = { name in
            events.append("\(name), \(fileState())")
        }
        let done = performDatabaseKeyMove(files: DatabaseKeyFiles(rootPath: root), keychain: keychain, killSwitch: false, resolvedKey: self.b, loginKeys: { sealed in
            events.append("\(sealed ? "seal" : "unseal"), \(fileState()), keychain \(keychain.storedItem == nil ? "empty" : "set")")
            loginKeys.set(sealed: sealed, by: self.b)
            return true
        }, log: { _ in })
        XCTAssertEqual(done, [.sealLoginKeys, .storeInKeychain(self.b), .deleteFile])
        XCTAssertEqual(events, [
            "read, file present",
            "seal, file present, keychain empty",
            "add, file present",
            "read, file present"
        ])
        XCTAssertNil(self.fileBytes(root))
        XCTAssertEqual(keychain.storedItem, self.b)
        XCTAssertEqual(loginKeys.sealedWith, self.b)
        XCTAssertEqual(self.resolvedBytes(root, keychain, "after"), self.b)
    }

    func testAKeychainReadBackMismatchStopsBeforeTheFileGoes() {
        let root = self.makeRoot("mismatch")
        self.writeFile(root, self.b)
        let keychain = FakeDatabaseKeychain()
        keychain.readAfterWrite = .found(self.k)
        let loginKeys = FakeLoginKeys()
        let done = self.move(root, keychain, loginKeys, sealingWith: self.b, killSwitch: false)
        XCTAssertEqual(done, [.sealLoginKeys])
        XCTAssertEqual(self.fileBytes(root), self.b)
        XCTAssertEqual(self.resolvedBytes(root, keychain, "after"), self.b)
        XCTAssertTrue(loginKeys.open(with: self.b))
    }

    func testAStaleKeychainItemIsReplacedBeforeTheFileGoes() {
        let root = self.makeRoot("stale")
        self.writeFile(root, self.b)
        let keychain = FakeDatabaseKeychain(item: self.k)
        let loginKeys = FakeLoginKeys()
        let done = self.launch(root, keychain, loginKeys, killSwitch: false, "stale")
        XCTAssertEqual(done, [.sealLoginKeys, .storeInKeychain(self.b), .deleteFile])
        XCTAssertEqual(keychain.updateCount, 1)
        XCTAssertEqual(keychain.storedItem, self.b)
        XCTAssertNil(self.fileBytes(root))
        XCTAssertEqual(loginKeys.sealedWith, self.b)
    }

    func testTheMoveStopsAtTheFirstFailingStep() {
        // A seal that fails: nothing reaches the keychain and the file stays.
        let sealFails = self.makeRoot("seal-fails")
        self.writeFile(sealFails, self.b)
        let keychain1 = FakeDatabaseKeychain()
        let done1 = performDatabaseKeyMove(files: DatabaseKeyFiles(rootPath: sealFails), keychain: keychain1, killSwitch: false, resolvedKey: self.b, loginKeys: { _ in
            return false
        }, log: { _ in })
        XCTAssertEqual(done1, [])
        XCTAssertEqual(keychain1.addCount, 0)
        XCTAssertEqual(keychain1.updateCount, 0)
        XCTAssertNil(keychain1.storedItem)
        XCTAssertEqual(self.fileBytes(sealFails), self.b)

        // An add that fails.
        let addFails = self.makeRoot("add-fails")
        self.writeFile(addFails, self.b)
        let keychain2 = FakeDatabaseKeychain()
        keychain2.addOverride = .failed(status: -34018)
        let loginKeys2 = FakeLoginKeys()
        XCTAssertEqual(self.move(addFails, keychain2, loginKeys2, sealingWith: self.b, killSwitch: false), [.sealLoginKeys])
        XCTAssertEqual(self.fileBytes(addFails), self.b)

        // An update of a stale item that fails.
        let updateFails = self.makeRoot("update-fails")
        self.writeFile(updateFails, self.b)
        let keychain3 = FakeDatabaseKeychain(item: self.k)
        keychain3.updateStatus = -25299
        let loginKeys3 = FakeLoginKeys()
        XCTAssertEqual(self.move(updateFails, keychain3, loginKeys3, sealingWith: self.b, killSwitch: false), [.sealLoginKeys])
        XCTAssertEqual(self.fileBytes(updateFails), self.b)
        XCTAssertEqual(keychain3.storedItem, self.k)
        XCTAssertEqual(self.resolvedBytes(updateFails, keychain3, "update fails"), self.b)

        // The switch on and a file that cannot be written: the login keys stay sealed.
        let writeFails = self.makeRoot("write-fails")
        let keychain4 = FakeDatabaseKeychain(item: self.k)
        let loginKeys4 = FakeLoginKeys(sealedWith: self.k)
        chmod(writeFails, 0o500)
        let done4 = self.move(writeFails, keychain4, loginKeys4, sealingWith: self.k, killSwitch: true)
        chmod(writeFails, 0o700)
        XCTAssertEqual(done4, [])
        XCTAssertEqual(loginKeys4.sealedWith, self.k)
        XCTAssertNil(self.fileBytes(writeFails))
        XCTAssertEqual(keychain4.storedItem, self.k)
    }

    func testACrashAtEveryStepOfTheMoveLeavesEveryLoginKeyReadable() {
        // The switch off, from an install that has only the file.
        let offSteps: [DatabaseKeyMoveStep] = [.sealLoginKeys, .storeInKeychain(self.b), .deleteFile]
        for i in 0 ... offSteps.count {
            let context = "off, a crash after \(i) steps"
            let root = self.makeRoot("off-\(i)")
            self.writeFile(root, self.b)
            let keychain = FakeDatabaseKeychain()
            let loginKeys = FakeLoginKeys()
            XCTAssertEqual(self.launch(root, keychain, loginKeys, killSwitch: false, stoppingAfter: i, context), Array(offSteps.prefix(i)), context)

            XCTAssertEqual(self.resolvedBytes(root, keychain, context), self.b, context)
            XCTAssertTrue(loginKeys.open(with: self.b), context)

            let _ = self.launch(root, keychain, loginKeys, killSwitch: false, context + ", then a whole move")
            XCTAssertEqual(self.resolvedBytes(root, keychain, context), self.b, context)
            XCTAssertTrue(loginKeys.open(with: self.b), context)
            XCTAssertEqual(keychain.storedItem, self.b, context)
            XCTAssertEqual(loginKeys.sealedWith, self.b, context)
            if i == 2 {
                // Row 2: the keychain holds the file's bytes, so the file is kept.
                XCTAssertEqual(self.fileBytes(root), self.b, context)
            } else {
                XCTAssertNil(self.fileBytes(root), context)
            }
        }

        // The switch on, from an install whose key is in the keychain and whose login keys are sealed.
        let onSteps: [DatabaseKeyMoveStep] = [.writeFile(self.k), .unsealLoginKeys]
        for i in 0 ... onSteps.count {
            let context = "on, a crash after \(i) steps"
            let root = self.makeRoot("on-\(i)")
            let keychain = FakeDatabaseKeychain(item: self.k)
            let loginKeys = FakeLoginKeys(sealedWith: self.k)
            XCTAssertEqual(self.launch(root, keychain, loginKeys, killSwitch: true, stoppingAfter: i, context), Array(onSteps.prefix(i)), context)

            XCTAssertEqual(self.resolvedBytes(root, keychain, context), self.k, context)
            XCTAssertTrue(loginKeys.open(with: self.k), context)

            let _ = self.launch(root, keychain, loginKeys, killSwitch: true, context + ", then a whole move")
            XCTAssertEqual(self.resolvedBytes(root, keychain, context), self.k, context)
            XCTAssertEqual(self.fileBytes(root), self.k, context)
            XCTAssertEqual(keychain.storedItem, self.k, context)
            XCTAssertNil(loginKeys.sealedWith, context)
        }
    }

    func testAMoveFindingAnotherKeyThanTheOneThisLaunchResolvedDoesNothing() {
        // A 32-byte upgrade raced past the lock: this launch resolved the legacy key with salt s1, and another process
        // then wrote salt s2 to the file. Moving s2 would leave the databases and the sealed login keys under s1.
        let legacy = Data((0 ..< 32).map { UInt8(7 + $0) })
        let s1 = legacy + Data(repeating: 0xA1, count: 16)
        let s2 = legacy + Data(repeating: 0xB2, count: 16)
        let cases: [(name: String, file: Data?, keychainItem: Data?, killSwitch: Bool, resolved: Data)] = [
            ("the file's bytes, switch off", s2, nil, false, s1),
            ("the file's bytes, switch on", s2, nil, true, s1),
            ("the file's bytes beside a keychain item of the resolved bytes", s2, s1, false, s1),
            ("the keychain's bytes, switch off", nil, self.k, false, self.b),
            ("the keychain's bytes, switch on", nil, self.k, true, self.b)
        ]
        for (index, item) in cases.enumerated() {
            let root = self.makeRoot("another-key-\(index)")
            if let file = item.file {
                self.writeFile(root, file)
            }
            let keychain = FakeDatabaseKeychain(item: item.keychainItem)
            var loginKeyCalls = 0
            var lines: [String] = []
            let done = performDatabaseKeyMove(files: DatabaseKeyFiles(rootPath: root), keychain: keychain, killSwitch: item.killSwitch, resolvedKey: item.resolved, loginKeys: { _ in
                loginKeyCalls += 1
                return true
            }, log: { lines.append($0) })
            XCTAssertEqual(done, [], item.name)
            XCTAssertEqual(loginKeyCalls, 0, item.name)
            XCTAssertEqual(keychain.addCount, 0, item.name)
            XCTAssertEqual(keychain.updateCount, 0, item.name)
            XCTAssertEqual(keychain.storedItem, item.keychainItem, item.name)
            XCTAssertEqual(self.fileBytes(root), item.file, item.name)
            XCTAssertEqual(lines.filter { $0.contains("not the key this launch resolved") }.count, 1, item.name)
        }
    }

    func testTheKillSwitchWritesTheFileBackFromTheKeychain() {
        let root = self.makeRoot("killswitch")
        let keychain = FakeDatabaseKeychain(item: self.k)
        let loginKeys = FakeLoginKeys(sealedWith: self.k)
        let done = self.launch(root, keychain, loginKeys, killSwitch: true, "killswitch")
        XCTAssertEqual(done, [.writeFile(self.k), .unsealLoginKeys])
        XCTAssertEqual(self.fileBytes(root), self.k)
        XCTAssertNil(loginKeys.sealedWith)
        XCTAssertEqual(keychain.storedItem, self.k)
        guard case let .key(key) = resolveDatabaseKey(files: DatabaseKeyFiles(rootPath: root), keychain: keychain, isMainApp: false, log: { _ in }) else {
            return XCTFail("no key")
        }
        XCTAssertEqual(key.source, .file)
        XCTAssertEqual(key.key + key.salt, self.k)
    }

    func testKillSwitchIgnoresTestAccountsAndTakesTheOverride() {
        XCTAssertFalse(databaseKeyKillSwitchIsOn(accounts: [], debugOverride: false))
        XCTAssertFalse(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: false, value: nil)], debugOverride: false))
        XCTAssertFalse(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: true, value: 1)], debugOverride: false))
        XCTAssertFalse(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: true, value: "1"), (isTestingEnvironment: false, value: nil)], debugOverride: false))
        XCTAssertTrue(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: false, value: 0)], debugOverride: false))
        XCTAssertTrue(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: true, value: nil), (isTestingEnvironment: false, value: NSNull())], debugOverride: false))
        XCTAssertTrue(databaseKeyKillSwitchIsOn(accounts: [], debugOverride: true))
        XCTAssertTrue(databaseKeyKillSwitchIsOn(accounts: [(isTestingEnvironment: true, value: nil)], debugOverride: true))
    }
}

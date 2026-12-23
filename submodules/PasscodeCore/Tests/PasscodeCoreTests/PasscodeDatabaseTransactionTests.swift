import XCTest
import LocalAuthentication
@testable import PasscodeCore

private final class TransactionTestStorage: PasscodeStorage {
    var items: [String: Data] = [:]
    var failBeforeCredentialWrite = false
    var failAfterCredentialWrite = false
    var failCredentialRead = false
    var credentialWrites: [Data] = []

    func read(_ account: String, context: LAContext?) throws -> Data? {
        if account == "credential", failCredentialRead { throw PasscodeError.unavailable }
        return items[account]
    }

    func write(_ data: Data, account: String, biometric: Bool) throws {
        if account == "credential", failBeforeCredentialWrite { throw PasscodeError.unavailable }
        items[account] = data
        if account == "credential" {
            credentialWrites.append(data)
            if failAfterCredentialWrite { throw PasscodeError.unavailable }
        }
    }

    func remove(_ account: String) throws {
        items[account] = nil
    }
}

@available(macOS 10.15, *)
final class PasscodeDatabaseTransactionTests: XCTestCase {
    override func setUp() {
        super.setUp()
        PasscodeSession.setApplicationAvailable(true)
    }

    override func tearDown() {
        PasscodeSession.setApplicationAvailable(false)
        super.tearDown()
    }

    private func store(_ storage: TransactionTestStorage) -> PasscodeCredentialStore {
        return PasscodeCredentialStore(storage: storage, iterations: { PasscodeCrypto.minimumIterations })
    }

    func testOldCredentialWithoutTransactionFieldStillAuthenticates() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil)
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(storage.items["credential"])) as? [String: Any])
        json.removeValue(forKey: "databaseTransactionId")
        storage.items["credential"] = try JSONSerialization.data(withJSONObject: json)
        let restarted = store(storage)
        XCTAssertNil(try restarted.committedDatabaseTransactionId())
        XCTAssertNoThrow(try restarted.verify("1234", scope: .appUnlock))
    }

    func testChangedPasscodeAndTransactionMarkerShareOneAtomicRecordWrite() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "old")
        let session = try credential.verify("1234", scope: .managePasscode)
        let previousWrites = storage.credentialWrites.count
        _ = try credential.setPasscode("5678", kind: .digits4, session: session, databaseTransactionId: "new")
        XCTAssertEqual(storage.credentialWrites.count, previousWrites + 1)
        let record = try JSONDecoder().decode(PasscodeCredentialStore.Record.self, from: XCTUnwrap(storage.credentialWrites.last))
        XCTAssertEqual(record.databaseTransactionId, "new")
        XCTAssertEqual(try store(storage).committedDatabaseTransactionId(), "new")
        XCTAssertNoThrow(try store(storage).verify("5678", scope: .appUnlock))
        XCTAssertThrowsError(try store(storage).verify("1234", scope: .appUnlock))
    }

    func testFailureBeforeCredentialWriteKeepsOldPasscodeAndMarker() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "old")
        let oldRecord = storage.items["credential"]
        let session = try credential.verify("1234", scope: .managePasscode)
        storage.failBeforeCredentialWrite = true
        XCTAssertThrowsError(try credential.setPasscode("5678", kind: .digits4, session: session, databaseTransactionId: "new"))
        storage.failBeforeCredentialWrite = false
        XCTAssertEqual(storage.items["credential"], oldRecord)
        XCTAssertEqual(try store(storage).committedDatabaseTransactionId(), "old")
        XCTAssertNoThrow(try store(storage).verify("1234", scope: .appUnlock))
    }

    func testFailureAfterCredentialWriteStillExposesCommittedMarker() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "old")
        let session = try credential.verify("1234", scope: .managePasscode)
        storage.failAfterCredentialWrite = true
        XCTAssertThrowsError(try credential.setPasscode("5678", kind: .digits4, session: session, databaseTransactionId: "new"))
        storage.failAfterCredentialWrite = false
        XCTAssertEqual(try store(storage).committedDatabaseTransactionId(), "new")
        XCTAssertNoThrow(try store(storage).verify("5678", scope: .appUnlock))
        XCTAssertThrowsError(try store(storage).verify("1234", scope: .appUnlock))
    }

    func testPasscodeRemovalPreservesResourceKeyAndCommitsMarkerAtomically() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "old")
        let key = try credential.verify("1234", scope: .resource(namespace: "wallet")).withKey { $0 }
        let session = try credential.verify("1234", scope: .managePasscode)
        let writes = storage.credentialWrites.count
        try credential.disablePasscode(session: session, databaseTransactionId: "removed")
        XCTAssertEqual(storage.credentialWrites.count, writes + 1)
        let restarted = store(storage)
        XCTAssertEqual(try restarted.committedDatabaseTransactionId(), "removed")
        XCTAssertNil(try restarted.protectionSettings().passcode)
        XCTAssertEqual(try restarted.unprotectedSession(namespace: "wallet").withKey { $0 }, key)
    }

    func testFailedPasscodeRemovalDoesNotDropProtectionOrOldMarker() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "old")
        let session = try credential.verify("1234", scope: .managePasscode)
        storage.failBeforeCredentialWrite = true
        XCTAssertThrowsError(try credential.disablePasscode(session: session, databaseTransactionId: "removed"))
        storage.failBeforeCredentialWrite = false
        XCTAssertEqual(try store(storage).committedDatabaseTransactionId(), "old")
        XCTAssertTrue(try store(storage).protectionSettings().enabled)
        XCTAssertNoThrow(try store(storage).verify("1234", scope: .appUnlock))
    }

    func testCommittedMarkerCanBeReadWithoutWalletDeviceSecret() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "committed")
        storage.items["device"] = nil
        let restarted = store(storage)
        XCTAssertEqual(try restarted.committedDatabaseTransactionId(), "committed")
        XCTAssertThrowsError(try restarted.verify("1234", scope: .appUnlock))
    }

    func testUnavailableCredentialDoesNotMasqueradeAsUncommittedTransaction() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "committed")
        storage.failCredentialRead = true
        XCTAssertThrowsError(try credential.committedDatabaseTransactionId())
    }

    func testUnrelatedCredentialUpdatesPreserveDatabaseMarker() throws {
        let storage = TransactionTestStorage()
        let credential = store(storage)
        _ = try credential.setPasscode("1234", kind: .digits4, session: nil, databaseTransactionId: "committed")
        let session = try credential.verify("1234", scope: .managePasscode)
        _ = try credential.setPasscode("5678", kind: .digits4, session: session)
        XCTAssertEqual(try credential.committedDatabaseTransactionId(), "committed")
    }
}

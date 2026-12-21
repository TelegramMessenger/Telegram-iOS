import Foundation
import XCTest
@testable import DatabaseKey

private func bytes(_ count: Int, _ fill: UInt8 = 7) -> Data {
    return Data(repeating: fill, count: count)
}

final class DatabaseKeyRulesTests: XCTestCase {
    private let b = bytes(48, 1)
    private let other = bytes(48, 2)

    func testA48ByteFileIsTheKey() {
        XCTAssertEqual(databaseKeyFileDecision(.bytes(b)), .use(b))
    }

    func testA32ByteFileIsUpgraded() {
        let legacy = bytes(32, 3)
        XCTAssertEqual(databaseKeyFileDecision(.bytes(legacy)), .upgrade(legacyKey: legacy))
    }

    func testAnAbsentFileOrAnotherLengthAsksTheKeychain() {
        XCTAssertEqual(databaseKeyFileDecision(.absent), .askKeychain)
        for length in [0, 16, 47] {
            XCTAssertEqual(databaseKeyFileDecision(.bytes(bytes(length))), .askKeychain, "length \(length)")
        }
    }

    func testAnUnreadableFileGivesNoKey() {
        for code in [EACCES, EIO, EPERM] {
            guard case .unavailable = databaseKeyFileDecision(.unreadable(errno: code)) else {
                XCTFail("errno \(code) must give no key")
                continue
            }
        }
    }

    func testAFoundItemIsTheKeyAndNotFoundCreates() {
        XCTAssertEqual(databaseKeychainDecision(.found(b)), .use(b))
        XCTAssertEqual(databaseKeychainDecision(.notFound), .create)
        guard case .unavailable = databaseKeychainDecision(.found(bytes(12))) else {
            XCTFail("a 12 byte item is not a key")
            return
        }
    }

    func testEveryKeychainFailureGivesNoKey() {
        let statuses: [Int32] = [-25308, -34018, -25291, -25293, -1]
        for status in statuses {
            guard case .unavailable = databaseKeychainDecision(.failed(status: status)) else {
                XCTFail("status \(status) must give no key")
                continue
            }
            guard case .unavailable = databaseKeychainDecisionAfterLostRace(.failed(status: status)) else {
                XCTFail("status \(status) after a lost race must give no key")
                continue
            }
        }
    }

    func testALostRaceNeverCreates() {
        guard case .unavailable = databaseKeychainDecisionAfterLostRace(.notFound) else {
            XCTFail("notFound after a duplicate must not create")
            return
        }
        guard case .unavailable = databaseKeychainDecisionAfterLostRace(.found(bytes(32))) else {
            XCTFail("a 32 byte item is not a key")
            return
        }
        XCTAssertEqual(databaseKeychainDecisionAfterLostRace(.found(b)), .use(b))
    }

    func testAFileBesideADifferentKeychainItemIsTheKey() {
        // The file decision does not look at the keychain at all.
        XCTAssertEqual(databaseKeyFileDecision(.bytes(b)), .use(b))
    }

    func testTheFileReplacesAStaleKeychainItemBeforeItGoes() {
        XCTAssertEqual(
            databaseKeyMove(file: .bytes(b), keychain: .found(other), killSwitch: false),
            [.sealLoginKeys, .storeInKeychain(b), .deleteFile]
        )
    }

    func testTheMoveTable() {
        let k = other
        // Switch off.
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .found(b), killSwitch: false), [])
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .notFound, killSwitch: false), [.sealLoginKeys, .storeInKeychain(b), .deleteFile])
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .found(k), killSwitch: false), [.sealLoginKeys, .storeInKeychain(b), .deleteFile])
        XCTAssertEqual(databaseKeyMove(file: .absent, keychain: .found(k), killSwitch: false), [.sealLoginKeys])
        // Switch on.
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .found(b), killSwitch: true), [.unsealLoginKeys])
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .notFound, killSwitch: true), [.storeInKeychain(b), .unsealLoginKeys])
        XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .found(k), killSwitch: true), [.storeInKeychain(b), .unsealLoginKeys])
        XCTAssertEqual(databaseKeyMove(file: .absent, keychain: .found(k), killSwitch: true), [.writeFile(k), .unsealLoginKeys])
        // A file of another length counts as absent.
        XCTAssertEqual(databaseKeyMove(file: .bytes(bytes(32)), keychain: .found(k), killSwitch: false), [.sealLoginKeys])
        XCTAssertEqual(databaseKeyMove(file: .bytes(bytes(32)), keychain: .found(k), killSwitch: true), [.writeFile(k), .unsealLoginKeys])
        // Nothing to move.
        for killSwitch in [false, true] {
            XCTAssertEqual(databaseKeyMove(file: .unreadable(errno: EIO), keychain: .found(k), killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .unreadable(errno: EIO), keychain: .notFound, killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .failed(status: -25308), killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .absent, keychain: .failed(status: -25308), killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .bytes(b), keychain: .found(bytes(12)), killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .absent, keychain: .found(bytes(12)), killSwitch: killSwitch), [])
            XCTAssertEqual(databaseKeyMove(file: .absent, keychain: .notFound, killSwitch: killSwitch), [])
        }
    }
}

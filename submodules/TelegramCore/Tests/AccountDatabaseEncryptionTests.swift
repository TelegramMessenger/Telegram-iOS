import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// Which account opens encrypt their database: only the main app's own (non-supplementary) one forces it.
final class AccountDatabaseEncryptionTests: XCTestCase {
    private func makeParameters() -> ValueBoxEncryptionParameters {
        let key = ValueBoxEncryptionParameters.Key(data: Data((0 ..< 32).map { UInt8($0) }))!
        let salt = ValueBoxEncryptionParameters.Salt(data: Data((0 ..< 16).map { UInt8(100 + $0) }))!
        let previousKey = ValueBoxEncryptionParameters.Key(data: Data((0 ..< 32).map { UInt8(200 &+ UInt8($0)) }))!
        let previousSalt = ValueBoxEncryptionParameters.Salt(data: Data((0 ..< 16).map { UInt8(50 + $0) }))!
        return ValueBoxEncryptionParameters(forceEncryptionIfNoSet: false, key: key, salt: salt, previous: ValueBoxEncryptionParameters.Previous(key: previousKey, salt: previousSalt))
    }

    func testOnlyTheMainAppsOwnOpenForcesEncryption() {
        let input = makeParameters()
        for encryptsDatabase in [false, true] {
            for supplementary in [false, true] {
                let output = accountPostboxEncryptionParameters(input, encryptsDatabase: encryptsDatabase, supplementary: supplementary)
                XCTAssertEqual(output.forceEncryptionIfNoSet, encryptsDatabase && !supplementary, "encrypts \(encryptsDatabase), supplementary \(supplementary)")
                XCTAssertEqual(output.key.data, input.key.data)
                XCTAssertEqual(output.salt.data, input.salt.data)
                XCTAssertEqual(output.previous?.key.data, input.previous?.key.data)
                XCTAssertEqual(output.previous?.salt.data, input.previous?.salt.data)
            }
        }
    }
}

import Foundation
import XCTest
import Postbox
@testable import TelegramCore

/// The backup copy of an account's login keys inside its record attribute: plain, sealed, or kept verbatim.
final class LoginKeyCodingTests: XCTestCase {
    private static let marker = Data("SEALED:".utf8)

    private static let logger: Logger = {
        let path = NSTemporaryDirectory() + "login-key-coding-logs-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        return logger
    }()

    override func setUp() {
        super.setUp()
        Logger.setSharedLogger(LoginKeyCodingTests.logger)
    }

    private func fakeCipher(marker: Data = LoginKeyCodingTests.marker, sealFails: Bool = false) -> LoginKeyCipher {
        return LoginKeyCipher(
            seal: { data in
                if sealFails {
                    return nil
                }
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

    private let masterKey = Data((0 ..< 256).map { UInt8(($0 * 7 + 3) % 251) })
    private let notificationKey = Data((0 ..< 256).map { UInt8(($0 * 11 + 5) % 241) })
    private let additionalKey = Data((0 ..< 256).map { UInt8(($0 * 13 + 9) % 239) })

    private func makeBackup() -> AccountBackupData {
        return AccountBackupData(
            masterDatacenterId: 2,
            peerId: 777000123,
            masterDatacenterKey: self.masterKey,
            masterDatacenterKeyId: 1234567890123,
            notificationEncryptionKeyId: Data([1, 2, 3, 4, 5, 6, 7, 8]),
            notificationEncryptionKey: self.notificationKey,
            additionalDatacenterKeys: [4: AccountBackupData.DatacenterKey(id: 4, keyId: 99, key: self.additionalKey)]
        )
    }

    private func encode(_ attribute: AccountBackupDataAttribute, cipher: LoginKeyCipher?, seals: Bool) throws -> Data {
        let encoder = JSONEncoder()
        encoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: cipher, seals: seals)
        return try encoder.encode(TelegramAccountRecordAttribute.backupData(attribute))
    }

    private func decode(_ json: Data, cipher: LoginKeyCipher?) throws -> AccountBackupDataAttribute {
        let decoder = JSONDecoder()
        if let cipher = cipher {
            decoder.userInfo[.loginKeyCoding] = LoginKeyCoding(cipher: cipher, seals: false)
        }
        guard case let .backupData(attribute) = try decoder.decode(TelegramAccountRecordAttribute.self, from: json) else {
            XCTFail("not a backup attribute")
            throw NSError(domain: "test", code: 1)
        }
        return attribute
    }

    private func nested(_ json: Data) throws -> Data {
        let root = try JSONSerialization.jsonObject(with: json) as! [String: Any]
        let backup = root["backupData"] as! [String: Any]
        return Data(base64Encoded: backup["data"] as! String)!
    }

    func testAPlainCopyIsEncodedAsToday() throws {
        let original = self.makeBackup()
        let json = try self.encode(AccountBackupDataAttribute(data: original), cipher: self.fakeCipher(), seals: false)
        // The same JSON, key order aside (it is not stable between encoders).
        let nested = try JSONSerialization.jsonObject(with: try self.nested(json)) as! NSDictionary
        let today = try JSONSerialization.jsonObject(with: try JSONEncoder().encode(original)) as! NSDictionary
        XCTAssertEqual(nested, today)
        XCTAssertEqual(try JSONDecoder().decode(AccountBackupData.self, from: try self.nested(json)), original)
    }

    /// Whether any string in `object`, or what it decodes from base64 (again and again), holds the secret's bytes.
    private func holds(_ object: Any, secret: Data) -> Bool {
        if let string = object as? String {
            return self.holds(Data(string.utf8), secret: secret, depth: 0)
        } else if let array = object as? [Any] {
            return array.contains(where: { self.holds($0, secret: secret) })
        } else if let dictionary = object as? [String: Any] {
            return dictionary.values.contains(where: { self.holds($0, secret: secret) })
        }
        return false
    }

    private func holds(_ bytes: Data, secret: Data, depth: Int) -> Bool {
        if bytes.range(of: secret) != nil || bytes.range(of: Data(secret.base64EncodedString().utf8)) != nil {
            return true
        }
        if depth < 4, let text = String(data: bytes, encoding: .utf8), let decoded = Data(base64Encoded: text) {
            return self.holds(decoded, secret: secret, depth: depth + 1)
        }
        return false
    }

    func testASealedCopyHoldsNoSecretBytes() throws {
        let json = try self.encode(AccountBackupDataAttribute(data: self.makeBackup()), cipher: self.fakeCipher(), seals: true)
        let nested = try self.nested(json)
        XCTAssertNotEqual(nested, try JSONEncoder().encode(self.makeBackup()))
        // Every string value, at any depth, holds none of the secrets: as text, as base64, or as base64 of base64.
        for blob in [json, nested] {
            let object = try JSONSerialization.jsonObject(with: blob)
            for secret in [self.masterKey, self.notificationKey, self.additionalKey] {
                XCTAssertFalse(self.holds(object, secret: secret), "a secret is in the JSON")
            }
        }
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: nested) as? [String: Any])
        XCTAssertEqual(Set(root.keys), ["masterDatacenterId", "peerId", "masterDatacenterKeyId", "notificationEncryptionKeyId", "sealedSecrets"])
        let text = String(decoding: nested, as: UTF8.self)
        XCTAssertFalse(text.contains("masterDatacenterKey\""))
        XCTAssertFalse(text.contains("notificationEncryptionKey\""))
        XCTAssertFalse(text.contains("additionalDatacenterKeys"))
        XCTAssertTrue(text.contains("sealedSecrets"))
    }

    func testASealedCopyOpensWithTheCipher() throws {
        let original = self.makeBackup()
        let json = try self.encode(AccountBackupDataAttribute(data: original), cipher: self.fakeCipher(), seals: true)
        let decoded = try self.decode(json, cipher: self.fakeCipher())
        XCTAssertEqual(decoded.data, original)
        XCTAssertTrue(decoded.isSealed)
    }

    func testASealedCopyDecodedWithoutTheKeyKeepsItsIds() throws {
        let original = self.makeBackup()
        let json = try self.encode(AccountBackupDataAttribute(data: original), cipher: self.fakeCipher(), seals: true)
        let decoded = try self.decode(json, cipher: nil)
        XCTAssertNil(decoded.data)
        XCTAssertEqual(decoded.identity, original.identity)
    }

    func testAnOlderBuildReadsASealedCopyAsNoBackup() throws {
        let json = try self.encode(AccountBackupDataAttribute(data: self.makeBackup()), cipher: self.fakeCipher(), seals: true)
        let nested = try self.nested(json)
        XCTAssertThrowsError(try JSONDecoder().decode(AccountBackupData.self, from: nested))
        // Today's decoder of the attribute.
        let older = try JSONDecoder().decode(OlderAttribute.self, from: try JSONEncoder().encode(["data": nested]))
        XCTAssertNil(older.data)
    }

    private struct OlderAttribute: Decodable {
        let data: AccountBackupData?
        enum CodingKeys: String, CodingKey { case data }
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.data = try? JSONDecoder().decode(AccountBackupData.self, from: (try? container.decode(Data.self, forKey: .data)) ?? Data())
        }
    }

    func testACopyThatCannotBeOpenedIsWrittenBackVerbatim() throws {
        let sealedJson = try self.encode(AccountBackupDataAttribute(data: self.makeBackup()), cipher: self.fakeCipher(), seals: true)
        let sealedNested = try self.nested(sealedJson)

        // No cipher.
        let withoutKey = try self.decode(sealedJson, cipher: nil)
        XCTAssertEqual(try self.nested(try self.encode(withoutKey, cipher: nil, seals: false)), sealedNested)

        // A wrong cipher.
        let wrong = self.fakeCipher(marker: Data("OTHER:".utf8))
        let withWrongKey = try self.decode(sealedJson, cipher: wrong)
        XCTAssertNil(withWrongKey.data)
        XCTAssertEqual(try self.nested(try self.encode(withWrongKey, cipher: wrong, seals: false)), sealedNested)

        // Unreadable bytes.
        let garbage = Data("not json at all".utf8)
        let garbageJson = try JSONSerialization.data(withJSONObject: ["backupData": ["data": garbage.base64EncodedString()]])
        let unreadable = try self.decode(garbageJson, cipher: self.fakeCipher())
        XCTAssertNil(unreadable.data)
        XCTAssertNil(unreadable.identity)
        XCTAssertEqual(try self.nested(try self.encode(unreadable, cipher: self.fakeCipher(), seals: true)), garbage)
    }

    func testSealedAndPlainCopiesOfOneBackupAreEqual() throws {
        let original = self.makeBackup()
        let sealed = try self.decode(try self.encode(AccountBackupDataAttribute(data: original), cipher: self.fakeCipher(), seals: true), cipher: self.fakeCipher())
        let plain = try self.decode(try self.encode(AccountBackupDataAttribute(data: original), cipher: nil, seals: false), cipher: nil)
        XCTAssertTrue(sealed.isSealed)
        XCTAssertFalse(plain.isSealed)
        XCTAssertEqual(sealed, plain)
    }

    func testAFailedSealIsWrittenInPlaintext() throws {
        let original = self.makeBackup()
        let json = try self.encode(AccountBackupDataAttribute(data: original), cipher: self.fakeCipher(sealFails: true), seals: true)
        let decoded = try JSONDecoder().decode(AccountBackupData.self, from: try self.nested(json))
        XCTAssertEqual(decoded, original)
    }
}

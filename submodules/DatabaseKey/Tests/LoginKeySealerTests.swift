import Foundation
import XCTest
@testable import DatabaseKey

final class LoginKeySealerTests: XCTestCase {
    private let key = Data(repeating: 1, count: 32)
    private let salt = Data(repeating: 2, count: 16)

    func testSealOpensWithTheSameKey() {
        let sealer = LoginKeySealer(key: key, salt: salt)
        let plain = Data("[\"login\"]".utf8)
        let sealed = sealer.seal(plain)
        XCTAssertNotNil(sealed)
        XCTAssertEqual(LoginKeySealer(key: key, salt: salt).open(sealed!), plain)
    }

    func testEverySealUsesAFreshNonce() {
        let sealer = LoginKeySealer(key: key, salt: salt)
        let plain = Data("same".utf8)
        XCTAssertNotEqual(sealer.seal(plain), sealer.seal(plain))
    }

    func testATamperedByteDoesNotOpen() {
        let sealer = LoginKeySealer(key: key, salt: salt)
        var sealed = sealer.seal(Data("secret".utf8))!
        sealed[sealed.count - 1] ^= 1
        XCTAssertNil(sealer.open(sealed))
        var other = sealer.seal(Data("secret".utf8))!
        other[LoginKeySealer.marker.count + 14] ^= 1
        XCTAssertNil(sealer.open(other))
    }

    func testAnotherKeyDoesNotOpen() {
        let sealed = LoginKeySealer(key: key, salt: salt).seal(Data("secret".utf8))!
        XCTAssertNil(LoginKeySealer(key: Data(repeating: 9, count: 32), salt: salt).open(sealed))
        XCTAssertNil(LoginKeySealer(key: key, salt: Data(repeating: 9, count: 16)).open(sealed))
    }

    func testPlaintextDoesNotOpen() {
        XCTAssertNil(LoginKeySealer(key: key, salt: salt).open(Data("[\"x\"]".utf8)))
    }

    func testASealedValueWithoutItsMarkerDoesNotOpen() {
        let sealer = LoginKeySealer(key: key, salt: salt)
        let sealed = sealer.seal(Data("secret".utf8))!
        XCTAssertNotNil(sealer.open(sealed))
        XCTAssertNil(sealer.open(Data(sealed.dropFirst(LoginKeySealer.marker.count))))
        var wrong = sealed
        wrong[4] = 0x02
        XCTAssertNil(sealer.open(wrong))
    }

    func testTheSealedFormStartsWithTheMarker() {
        let sealed = LoginKeySealer(key: key, salt: salt).seal(Data("x".utf8))!
        XCTAssertEqual(LoginKeySealer.marker, Data([0x54, 0x47, 0x4c, 0x4b, 0x01]))
        XCTAssertEqual(sealed.prefix(5), LoginKeySealer.marker)
        XCTAssertEqual(sealed.count, 5 + 12 + 1 + 16)
    }
}

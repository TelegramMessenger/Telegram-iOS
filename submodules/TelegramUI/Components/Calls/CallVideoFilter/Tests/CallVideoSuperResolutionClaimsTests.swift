import XCTest
@testable import CallVideoFilter

final class CallVideoSuperResolutionClaimsTests: XCTestCase {
    private final class Owner {
    }

    func testNewOwnerRevokesThePrevious() {
        let claims = CallVideoSuperResolutionClaims()
        let a = Owner(), b = Owner()
        var aRevoked = 0, bRevoked = 0
        claims.claim(a, revoked: { aRevoked += 1 })
        claims.claim(b, revoked: { bRevoked += 1 })
        XCTAssertEqual(aRevoked, 1)
        XCTAssertEqual(bRevoked, 0)
        XCTAssertTrue(claims.isHeld(by: b))
        XCTAssertFalse(claims.isHeld(by: a))
    }

    func testReleaseByNonOwnerDoesNothing() {
        let claims = CallVideoSuperResolutionClaims()
        let a = Owner(), b = Owner()
        claims.claim(a, revoked: {})
        claims.release(b)
        XCTAssertTrue(claims.isHeld(by: a))
        claims.release(a)
        XCTAssertFalse(claims.isHeld(by: a))
    }

    func testReclaimDoesNotRevokeItself() {
        let claims = CallVideoSuperResolutionClaims()
        let a = Owner()
        var revoked = 0
        claims.claim(a, revoked: { revoked += 1 })
        claims.claim(a, revoked: { revoked += 1 })
        XCTAssertEqual(revoked, 0)
        XCTAssertTrue(claims.isHeld(by: a))
    }

    func testFreedOwnerIsNotRevoked() {
        let claims = CallVideoSuperResolutionClaims()
        var revoked = 0
        do {
            let a = Owner()
            claims.claim(a, revoked: { revoked += 1 })
        }
        claims.claim(Owner(), revoked: {})
        XCTAssertEqual(revoked, 0)
    }
}

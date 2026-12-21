import XCTest
import DualRoundVideoModel
@testable import DualVideoMessageCamera

final class DualVideoMessageFeaturesTests: XCTestCase {
    private func resolve(key: Any? = nil, premium: Bool, blocked: Bool = false, twoCameras: Bool = true) -> DualVideoMessageFeatures {
        return DualVideoMessageFeatures.resolve(killswitchValue: key, isPremium: premium, isPurchaseBlocked: blocked, isDualSupported: twoCameras)
    }

    /// The server's key wins over everything, then Premium, then the purchase block; Dual needs two cameras.
    func testResolve() {
        XCTAssertEqual(DualVideoMessageFeatures.killswitchKey, "ios_killswitch_disable_dual_video_premium")
        for key in [nil, false, 1.0] as [Any?] {
            for premium in [false, true] {
                for blocked in [false, true] {
                    for twoCameras in [false, true] {
                        let expected: DualVideoMessageFeatures.State
                        switch (key != nil, premium, blocked) {
                        case (true, _, _), (false, true, _):
                            expected = .open
                        case (false, false, false):
                            expected = .locked
                        case (false, false, true):
                            expected = .absent
                        }
                        let features = self.resolve(key: key, premium: premium, blocked: blocked, twoCameras: twoCameras)
                        let name = "key \(String(describing: key)), premium \(premium), blocked \(blocked), two cameras \(twoCameras)"
                        XCTAssertEqual(features.dual, twoCameras ? expected : .absent, name)
                        XCTAssertEqual(features.shapes, expected, name)
                        XCTAssertEqual(features.effects, expected, name)
                        XCTAssertEqual(features.isPremium, premium, name)
                        for feature in DualVideoMessageFeature.allCases {
                            let state: DualVideoMessageFeatures.State
                            switch feature {
                            case .dual:
                                state = features.dual
                            case .shapes:
                                state = features.shapes
                            case .effects:
                                state = features.effects
                            }
                            XCTAssertEqual(features[feature], state, name)
                        }
                    }
                }
            }
        }
    }

    func testFeaturesOnlyOpen() {
        let locked = self.resolve(premium: false)
        let open = self.resolve(premium: true)
        let absent = self.resolve(premium: false, blocked: true)
        XCTAssertEqual(locked.following(open), open)
        XCTAssertEqual(open.following(locked).locked, [])
        XCTAssertEqual(open.following(absent).shapes, .open)
        XCTAssertEqual(locked.following(absent).locked, [.dual, .shapes, .effects])
        // (A lock doesn't come up where there was nothing; the feature itself does, with Premium.)
        XCTAssertEqual(absent.following(locked).shapes, .absent)
        XCTAssertEqual(absent.following(open), open)
        // (Premium itself is followed as it is.)
        XCTAssertFalse(open.following(locked).isPremium)
    }

    /// The server's key opens the features without Premium.
    func testServerKeyIsNotPremium() {
        let opened = self.resolve(premium: false).following(self.resolve(key: true, premium: false))
        XCTAssertEqual(opened.locked, [])
        XCTAssertFalse(opened.isPremium)
    }

    func testPagesAreTheLockedFeatures() {
        XCTAssertEqual(self.resolve(premium: false).locked, [.dual, .shapes, .effects])
        XCTAssertEqual(self.resolve(premium: false, twoCameras: false).locked, [.shapes, .effects])
        XCTAssertEqual(self.resolve(premium: false, blocked: true).locked, [])
        XCTAssertEqual(self.resolve(premium: true).locked, [])
    }

    func testRememberedChoicesWaitForPremium() {
        XCTAssertEqual(self.resolve(premium: false).startShape(remembered: .heart), .circle)
        XCTAssertEqual(self.resolve(premium: false, blocked: true).startShape(remembered: .heart), .circle)
        XCTAssertEqual(self.resolve(premium: true).startShape(remembered: .heart), .heart)
        XCTAssertFalse(self.resolve(premium: false).startsWithEffects(remembered: true))
        XCTAssertTrue(self.resolve(premium: true).startsWithEffects(remembered: true))
        XCTAssertFalse(self.resolve(premium: true).startsWithEffects(remembered: false))
    }
}

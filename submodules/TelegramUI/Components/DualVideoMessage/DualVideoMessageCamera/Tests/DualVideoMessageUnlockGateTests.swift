import XCTest
@testable import DualVideoMessageCamera

/// When the paywall learns that the features are open: once, and not while the app's Premium screen is over it.
final class DualVideoMessageUnlockGateTests: XCTestCase {
    private func features(_ state: DualVideoMessageFeatures.State, isPremium: Bool) -> DualVideoMessageFeatures {
        return DualVideoMessageFeatures(dual: state, shapes: state, effects: state, isPremium: isPremium)
    }

    func testPremiumBehindThePremiumScreen() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertTrue(gate.subscribeTapped())
        XCTAssertNil(gate.featuresChanged(to: self.features(.open, isPremium: true)))
        XCTAssertEqual(gate.premiumScreenClosed(), .unlock(congratulating: true))
    }

    func testPremiumFromElsewhere() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertEqual(gate.featuresChanged(to: self.features(.open, isPremium: true)), .unlock(congratulating: true))
    }

    func testServerKeyUnlocksWithoutCongratulating() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertEqual(gate.featuresChanged(to: self.features(.open, isPremium: false)), .unlock(congratulating: false))
    }

    func testClosedWithoutBuying() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertTrue(gate.subscribeTapped())
        XCTAssertNil(gate.featuresChanged(to: self.features(.locked, isPremium: false)))
        XCTAssertNil(gate.premiumScreenClosed())
        XCTAssertTrue(gate.subscribeTapped())
    }

    func testSecondSubscribeTapOpensNothing() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertTrue(gate.subscribeTapped())
        XCTAssertFalse(gate.subscribeTapped())
    }

    func testUnlocksOnce() {
        var gate = DualVideoMessageUnlockGate()
        XCTAssertNotNil(gate.featuresChanged(to: self.features(.open, isPremium: true)))
        XCTAssertNil(gate.featuresChanged(to: self.features(.open, isPremium: true)))
    }
}

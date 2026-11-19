#if DEBUG

import XCTest
import SwiftSignalKit
@testable import TelegramCore

final class DebugNetworkShaperTests: XCTestCase {
    private func shaper(bitsPerSecond: Double, roundTrip: Double) -> DebugNetworkShaper {
        return DebugNetworkShaper(profile: DebugNetworkShaper.Profile(name: "test", steps: [DebugNetworkShaper.Step(start: 0.0, bitsPerSecond: bitsPerSecond)], roundTrip: roundTrip), startTime: 0.0)
    }

    func testAResponseArrivesAfterTheRoundTripAndItsTransfer() {
        let shaper = self.shaper(bitsPerSecond: 8_000_000.0, roundTrip: 0.1)
        XCTAssertEqual(shaper.holdDuration(bytes: 1_000_000, sentAt: 0.0, now: 0.01), 1.09, accuracy: 1e-9)
    }

    func testResponsesShareTheLink() {
        let shaper = self.shaper(bitsPerSecond: 8_000_000.0, roundTrip: 0.1)
        XCTAssertEqual(shaper.holdDuration(bytes: 1_000_000, sentAt: 0.0, now: 0.01), 1.09, accuracy: 1e-9)
        XCTAssertEqual(shaper.holdDuration(bytes: 1_000_000, sentAt: 0.0, now: 0.01), 2.09, accuracy: 1e-9)
    }

    func testALateResponseIsNotHeld() {
        let shaper = self.shaper(bitsPerSecond: 8_000_000.0, roundTrip: 0.1)
        XCTAssertEqual(shaper.holdDuration(bytes: 1000, sentAt: 0.0, now: 5.0), 0.0)
    }

    func testTheBandwidthFollowsItsSteps() {
        guard let profile = DebugNetworkShaper.Profile.named("step-down") else {
            XCTFail("no step-down profile")
            return
        }
        let shaper = DebugNetworkShaper(profile: profile, startTime: 0.0)
        XCTAssertEqual(shaper.holdDuration(bytes: 125_000, sentAt: 31.0, now: 31.0), 0.08 + 1.0, accuracy: 1e-9)
    }

    func testProfilesByName() {
        let threeG = DebugNetworkShaper.Profile.named("3g")
        XCTAssertEqual(threeG?.roundTrip, 0.3)
        XCTAssertEqual(threeG?.steps, [DebugNetworkShaper.Step(start: 0.0, bitsPerSecond: 1_500_000.0)])
        let custom = DebugNetworkShaper.Profile.named("2000000,150")
        XCTAssertEqual(custom?.steps, [DebugNetworkShaper.Step(start: 0.0, bitsPerSecond: 2_000_000.0)])
        XCTAssertEqual(custom?.roundTrip ?? 0.0, 0.15, accuracy: 1e-12)
        XCTAssertNil(DebugNetworkShaper.Profile.named("bogus"))
    }

    func testNoProfileMeansNoShaper() {
        XCTAssertNil(DebugNetworkShaper.shared)
    }

    // Broadcast part loads (broadcast Plan 6) go through `Download` directly, not MultiplexedRequestManager: a shaped
    // response is held from its subscription as the link would have delivered it.
    func testAShapedResponseIsHeldForTheProfilesDuration() {
        func arrival(bytes: Int) -> Double {
            let shaper = DebugNetworkShaper(profile: DebugNetworkShaper.Profile.named("1000000,100")!, startTime: CFAbsoluteTimeGetCurrent())
            let received = self.expectation(description: "the response")
            let start = CFAbsoluteTimeGetCurrent()
            let arrivedAt = Atomic<Double>(value: 0.0)
            let disposable = shaper.shapedResponse(Signal<Int, NoError>.single(bytes), responseBytes: { $0 }).start(next: { _ in
                let _ = arrivedAt.swap(CFAbsoluteTimeGetCurrent())
            }, completed: {
                received.fulfill()
            })
            self.wait(for: [received], timeout: 3.0)
            disposable.dispose()
            return arrivedAt.with { $0 } - start
        }
        // 125 000 bytes at 1 Mbit/s: one round trip (0.1 s) and 1.0 s of transfer.
        let large = arrival(bytes: 125_000)
        XCTAssertGreaterThanOrEqual(large, 1.08)
        XCTAssertLessThan(large, 1.4)
        let empty = arrival(bytes: 0)
        XCTAssertGreaterThanOrEqual(empty, 0.08)
        XCTAssertLessThan(empty, 0.4)
    }
}

#endif

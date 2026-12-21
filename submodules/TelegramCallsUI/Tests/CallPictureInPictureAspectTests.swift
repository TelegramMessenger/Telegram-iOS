import Foundation
import XCTest
@testable import TelegramCallsUI

// The size a call's Picture in Picture window asks for (spec "Rendering"): the video's resolution turned by its
// resolved rotation, and only changed when the aspect really changes, so the window does not jump on every switch.
final class CallPictureInPictureAspectTests: XCTestCase {
    func testUnrotatedKeepsResolution() {
        XCTAssertEqual(CallPictureInPictureAspect.preferredContentSize(resolution: CGSize(width: 1280.0, height: 720.0), resolvedRotationAngle: 0.0), CGSize(width: 1280.0, height: 720.0))
    }

    func testQuarterTurnSwapsSides() {
        XCTAssertEqual(CallPictureInPictureAspect.preferredContentSize(resolution: CGSize(width: 1280.0, height: 720.0), resolvedRotationAngle: Float.pi * 0.5), CGSize(width: 720.0, height: 1280.0))
        XCTAssertEqual(CallPictureInPictureAspect.preferredContentSize(resolution: CGSize(width: 1280.0, height: 720.0), resolvedRotationAngle: Float.pi * 3.0 / 2.0), CGSize(width: 720.0, height: 1280.0))
        XCTAssertEqual(CallPictureInPictureAspect.preferredContentSize(resolution: CGSize(width: 1280.0, height: 720.0), resolvedRotationAngle: Float.pi), CGSize(width: 1280.0, height: 720.0))
    }

    func testFirstSizeAlwaysApplies() {
        XCTAssertTrue(CallPictureInPictureAspect.shouldUpdate(current: nil, proposed: CGSize(width: 720.0, height: 1280.0)))
    }

    func testSmallAspectChangeIsIgnored() {
        XCTAssertFalse(CallPictureInPictureAspect.shouldUpdate(current: CGSize(width: 1280.0, height: 720.0), proposed: CGSize(width: 1270.0, height: 720.0)))
    }

    func testOrientationFlipApplies() {
        XCTAssertTrue(CallPictureInPictureAspect.shouldUpdate(current: CGSize(width: 1280.0, height: 720.0), proposed: CGSize(width: 720.0, height: 1280.0)))
    }

    func testCameraToScreenShareApplies() {
        XCTAssertTrue(CallPictureInPictureAspect.shouldUpdate(current: CGSize(width: 1280.0, height: 720.0), proposed: CGSize(width: 1200.0, height: 900.0)))
    }
}

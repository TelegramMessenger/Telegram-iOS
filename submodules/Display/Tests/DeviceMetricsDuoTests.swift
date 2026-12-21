import XCTest
import UIKit
@testable import Display

final class DeviceMetricsDuoTests: XCTestCase {
    /// Measured from the simulator's screen masks (iPhone Duo.simdevicetype): the unfolded screen's
    /// corners are about 55pt; the folded screen's outer corners about 58pt and its hinge side about 6pt.
    /// One value per device: the unfolded screen's. Zero made every rounded-corner layout treat the Duo as
    /// a square screen (the input panel's buttons ran into the display corners).
    func test_iPhoneDuo_screenCornerRadius_55() {
        XCTAssertEqual(DeviceMetrics.iPhoneDuo.screenCornerRadius, 55.0)
    }

    /// The unfolded inner screen in either orientation; not the cover screen, and no other device of that size.
    func test_isIPhoneDuoInnerScreen() {
        XCTAssertTrue(DeviceMetrics.iPhoneDuo.isIPhoneDuoInnerScreen(size: CGSize(width: 669.0, height: 951.0)))
        XCTAssertTrue(DeviceMetrics.iPhoneDuo.isIPhoneDuoInnerScreen(size: CGSize(width: 951.0, height: 669.0)))
        XCTAssertFalse(DeviceMetrics.iPhoneDuo.isIPhoneDuoInnerScreen(size: CGSize(width: 466.0, height: 678.0)))
        XCTAssertFalse(DeviceMetrics.iPhoneDuo.isIPhoneDuoInnerScreen(size: CGSize(width: 678.0, height: 466.0)))
        XCTAssertFalse(DeviceMetrics.iPhone18Pro.isIPhoneDuoInnerScreen(size: CGSize(width: 669.0, height: 951.0)))
    }

    /// The window's profile on iPhone Duo is the Duo's whichever screen `UIScreen.main` reports at launch: the cover
    /// screen's size matches the profile, the inner screen's (in either orientation) matches none. A device launched
    /// unfolded is inferred (c/68104's photos, not measured) to report the inner screen, whose layouts then carried no
    /// Duo profile, so every rule for the Duo fell back to a generic phone's (no flip or flash button for a round video
    /// beside the chat list, #276).
    func test_windowProfile_iPhoneDuo_onEitherScreen() {
        for size in [CGSize(width: 466.0, height: 678.0), CGSize(width: 669.0, height: 951.0), CGSize(width: 951.0, height: 669.0)] {
            XCTAssertEqual(DeviceMetrics(windowScreenSize: size, scale: 3.0, statusBarHeight: 0.0, onScreenNavigationHeight: 20.0, modelIdentifier: "iPhone19,4"), .iPhoneDuo, "\(size)")
        }
        // The size-matched profile, which other screen-sized measurements keep, finds no Duo on the inner screen.
        XCTAssertNotEqual(DeviceMetrics(screenSize: CGSize(width: 669.0, height: 951.0), scale: 3.0, statusBarHeight: 0.0, onScreenNavigationHeight: 20.0, modelIdentifier: "iPhone19,4"), .iPhoneDuo)
    }

    /// Every other device keeps the size-matched profile in its window.
    func test_windowProfile_otherDevicesUnchanged() {
        let cases: [(CGSize, CGFloat, CGFloat, CGFloat?, String?)] = [
            (CGSize(width: 402.0, height: 874.0), 3.0, 62.0, 34.0, "iPhone19,2"),
            (CGSize(width: 390.0, height: 844.0), 3.0, 47.0, 34.0, "iPhone17,5"),
            (CGSize(width: 375.0, height: 812.0), 3.0, 50.0, 34.0, "iPhone15,2"),
            (CGSize(width: 1024.0, height: 1366.0), 2.0, 24.0, 20.0, "iPad8,5"),
            (CGSize(width: 669.0, height: 951.0), 3.0, 0.0, 20.0, nil),
            (CGSize(width: 466.0, height: 678.0), 3.0, 0.0, 20.0, nil)
        ]
        for (size, scale, statusBarHeight, onScreenNavigationHeight, modelIdentifier) in cases {
            XCTAssertEqual(DeviceMetrics(windowScreenSize: size, scale: scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, modelIdentifier: modelIdentifier), DeviceMetrics(screenSize: size, scale: scale, statusBarHeight: statusBarHeight, onScreenNavigationHeight: onScreenNavigationHeight, modelIdentifier: modelIdentifier), "\(size) \(modelIdentifier ?? "nil")")
        }
    }
}

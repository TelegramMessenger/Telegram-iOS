import XCTest
import UIKit
@testable import Display

/// `cutoutFrame` is where the profile draws its avatar into the Dynamic Island (Profile v2, slice 2a).
final class DeviceMetricsCutoutTests: XCTestCase {
    /// The iPhone 18 Pro's island as its simulator reports it (`UIScreen._exclusionArea`, read in lldb on 2026-11-11:
    /// {153.667, 14, 94.667, 36.667} on the 402 × 874 screen). It had the iPhone 16 Pro's 126 × 37.33 at 13.67.
    func test_cutout_iPhone18Pro_matchesTheSimulatorsExclusionArea() {
        guard let frame = DeviceMetrics.iPhone18Pro.cutoutFrame else {
            XCTFail("no cutout")
            return
        }
        XCTAssertEqual(frame.minX, 461.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(frame.minY, 14.0, accuracy: 0.001)
        XCTAssertEqual(frame.width, 284.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(frame.height, 110.0 / 3.0, accuracy: 0.001)
    }

    /// The iPhone 16e's notch as its simulator reports it (`UIScreen._exclusionArea`, iOS 27, 2026-11-26:
    /// {114.333, 0, 161.333, 33.667} on the 390 × 844 screen; its screen mask's bottom corners fit a 22.9 pt radius). It
    /// had the notch's width at the screen's edge, 176, so the profile's island stuck out 7 pt on each side.
    func test_cutout_iPhone16e_isItsNotchsBody() {
        let metrics = DeviceMetrics(screenSize: CGSize(width: 390.0, height: 844.0), scale: 3.0, statusBarHeight: 47.0, onScreenNavigationHeight: 34.0, modelIdentifier: "iPhone17,5")
        XCTAssertEqual(metrics, .iPhone13)
        guard let cutout = metrics.cutout(modelIdentifier: "iPhone17,5") else {
            XCTFail("no cutout")
            return
        }
        XCTAssertEqual(cutout.frame.minX, 343.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.minY, 0.0, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.width, 484.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.height, 101.0 / 3.0, accuracy: 0.001)
        XCTAssertEqual(cutout.bottomCornerRadius, 23.0, accuracy: 0.001)
    }

    /// With Display Zoom a 16e's screen is 320 × 693, which only the zoomed iPhone 14 Pro's profile matches: the cutout is
    /// still the 16e's notch, scaled to the screen, not the 14 Pro's Dynamic Island under it.
    func test_cutout_zoomedIPhone16e_isItsScaledNotch() {
        let metrics = DeviceMetrics(screenSize: CGSize(width: 320.0, height: 693.0), scale: 3.0, statusBarHeight: 40.0, onScreenNavigationHeight: 34.0, modelIdentifier: "iPhone17,5")
        XCTAssertEqual(metrics, .iPhone14ProZoomed)
        guard let cutout = metrics.cutout(modelIdentifier: "iPhone17,5") else {
            XCTFail("no cutout")
            return
        }
        let factor: CGFloat = 320.0 / 390.0
        XCTAssertEqual(cutout.frame.minY, 0.0, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.midX, 160.0, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.width, 484.0 / 3.0 * factor, accuracy: 0.001)
        XCTAssertEqual(cutout.frame.height, 101.0 / 3.0 * factor, accuracy: 0.001)
        XCTAssertEqual(cutout.bottomCornerRadius, 23.0 * factor, accuracy: 0.001)
    }

    /// A zoomed iPhone 14 Pro keeps its own (scaled) Dynamic Island.
    func test_cutout_zoomedIPhone14Pro_isItsScaledIsland() {
        let metrics = DeviceMetrics(screenSize: CGSize(width: 320.0, height: 693.0), scale: 3.0, statusBarHeight: 40.0, onScreenNavigationHeight: 34.0, modelIdentifier: "iPhone15,2")
        XCTAssertEqual(metrics, .iPhone14ProZoomed)
        XCTAssertEqual(metrics.cutout(modelIdentifier: "iPhone15,2"), metrics.cutout(modelIdentifier: nil))
        guard let cutout = metrics.cutout(modelIdentifier: "iPhone15,2"), let frame = DeviceMetrics.iPhone14ProZoomed.cutoutFrame else {
            XCTFail("no cutout")
            return
        }
        XCTAssertEqual(cutout.frame, frame)
        XCTAssertEqual(cutout.bottomCornerRadius, frame.height / 2.0, accuracy: 0.001)
    }

    /// A notch's bottom corners are larger than half its height (its sides run up into the screen's edge); a Dynamic
    /// Island is a capsule.
    func test_cutout_cornerRadius_byKind() {
        for device in DeviceMetrics.allCases {
            guard let cutout = device.cutout(modelIdentifier: nil) else {
                continue
            }
            if device.hasTopNotch {
                XCTAssertGreaterThan(cutout.bottomCornerRadius, cutout.frame.height / 2.0, "\(device)")
                XCTAssertEqual(cutout.frame.minY, 0.0, "\(device)")
            } else {
                XCTAssertTrue(device.hasDynamicIsland, "\(device)")
                XCTAssertEqual(cutout.bottomCornerRadius, cutout.frame.height / 2.0, accuracy: 0.001, "\(device)")
            }
        }
    }
}

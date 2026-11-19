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
}

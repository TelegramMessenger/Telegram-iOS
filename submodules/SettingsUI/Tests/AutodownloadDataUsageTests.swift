import XCTest
@testable import SettingsUI

/// Auto-Download's data usage slider: Low, Medium and High, with a Custom stop where the custom preset sorts among them
/// while it exists (ItemList's `AutodownloadDataUsagePickerItem`).
final class AutodownloadDataUsageTests: XCTestCase {
    private func labels(_ customPosition: Int?) -> [String] {
        return autodownloadDataUsageLabels(low: "L", medium: "M", high: "H", custom: "C", customPosition: customPosition)
    }

    func testWithoutACustomStopTheStopsAreThePresets() {
        let presets: [AutomaticDownloadDataUsage] = [.low, .medium, .high]
        for (stop, usage) in presets.enumerated() {
            XCTAssertEqual(autodownloadDataUsageStop(usage, customPosition: nil), stop)
            XCTAssertEqual(autodownloadDataUsage(stop: stop, customPosition: nil), usage)
        }
        XCTAssertNil(autodownloadDataUsage(stop: 3, customPosition: nil))
        XCTAssertEqual(self.labels(nil), ["L", "M", "H"])
    }

    func testACustomStopSitsBetweenThePresets() {
        XCTAssertEqual(self.labels(1), ["L", "C", "M", "H"])
        let order: [AutomaticDownloadDataUsage] = [.low, .custom, .medium, .high]
        for (stop, usage) in order.enumerated() {
            XCTAssertEqual(autodownloadDataUsageStop(usage, customPosition: 1), stop, "\(usage)")
            XCTAssertEqual(autodownloadDataUsage(stop: stop, customPosition: 1), usage, "stop \(stop)")
        }
    }

    func testEveryStopPicksThePresetItShows() {
        let customPositions: [Int?] = [nil, 0, 1, 2, 3]
        for customPosition in customPositions {
            let count = self.labels(customPosition).count
            XCTAssertEqual(count, customPosition == nil ? 3 : 4)
            for stop in 0 ..< count {
                guard let usage = autodownloadDataUsage(stop: stop, customPosition: customPosition) else {
                    XCTFail("stop \(stop) of \(String(describing: customPosition)) picks nothing")
                    continue
                }
                XCTAssertEqual(autodownloadDataUsageStop(usage, customPosition: customPosition), stop, "\(String(describing: customPosition))")
            }
            XCTAssertNil(autodownloadDataUsage(stop: count, customPosition: customPosition))
            XCTAssertNil(autodownloadDataUsage(stop: -1, customPosition: customPosition))
        }
    }

    /// The custom preset with no custom categories to show: ItemList's index, past the three stops. The form's slider
    /// shows the last stop for it.
    func testACustomPresetWithoutCustomCategoriesIsPastTheStops() {
        XCTAssertEqual(autodownloadDataUsageStop(.custom, customPosition: nil), 3)
    }
}

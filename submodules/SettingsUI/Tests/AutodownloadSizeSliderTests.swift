import XCTest
@testable import SettingsUI

/// Auto-Download's size limit slider: piecewise linear between 512 KB, 1 MB, 10 MB, 100 MB and 1.5 GB.
final class AutodownloadSizeSliderTests: XCTestCase {
    private let anchors: [(CGFloat, Int64)] = [
        (0.000, 512 * 1024),
        (0.257, 1024 * 1024),
        (0.520, 10 * 1024 * 1024),
        (0.763, 100 * 1024 * 1024),
        (1.000, 1536 * 1024 * 1024)
    ]

    func testTheAnchorsMapBothWays() {
        for (position, size) in self.anchors {
            XCTAssertEqual(autodownloadSizeSliderPosition(size: size), position, accuracy: 0.0001, "\(size)")
            XCTAssertEqual(autodownloadSize(sliderPosition: position), size, "\(position)")
        }
    }

    /// Unlimited (a stored `Int64.max`) shows at the end of the track.
    func testUnlimitedShowsAtTheEnd() {
        XCTAssertEqual(autodownloadSizeSliderPosition(size: Int64.max), 1.0)
    }

    func testSizesBetweenAnchorsRoundTrip() {
        for size: Int64 in [5 * 1024 * 1024, 50 * 1024 * 1024, 500 * 1024 * 1024] {
            let roundTrip = autodownloadSize(sliderPosition: autodownloadSizeSliderPosition(size: size))
            XCTAssertLessThanOrEqual(abs(Double(roundTrip - size)), Double(size) * 0.01, "\(size) came back as \(roundTrip)")
        }
    }
}
